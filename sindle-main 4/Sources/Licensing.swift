import SwiftUI
import AppKit
import Security
import Foundation
import LocalAuthentication
import IOKit

/// Spindle's licence, checked against the Spindle panel on the web.
///
/// The app sends the key and a per-Mac ID to the panel. The panel is the only place that decides:
/// it looks the key up, checks that it is active, that it is a Mac key, and how many Macs already
/// use it. The app only remembers what the panel said, so copying the app's saved files does not
/// make a licence.
///
/// The free period also comes from the panel, so a fresh Mac gets the days the panel gives.
@MainActor
final class Licensing: ObservableObject {
    static let shared = Licensing()

    enum State: Equatable {
        case trial(daysLeft: Int)
        case expired
        case licensed
    }

    /// The Spindle panel. Fixed and HTTPS only: a UserDefaults override would let any local
    /// process point the licence check at a fake server and grant itself a licence.
    static let apiBase = "https://spindle-panel.abheeekeshriii.workers.dev"

    @Published private(set) var state: State = .trial(daysLeft: 2)
    /// The key being typed in the sheet, shown as SPDL-XXXX-XXXX-XXXX-XXXX.
    @Published var code: String = ""
    @Published private(set) var busy = false
    /// What the panel said about this licence, for the settings card.
    @Published private(set) var devicesUsed = 0
    @Published private(set) var maxDevices = 2
    @Published private(set) var licensedEmail = ""
    /// A one-line message when the panel could not be reached.
    @Published private(set) var notice: String?

    /// Days the free period lasts when the panel cannot be reached at all.
    let fallbackFreeDays = 2
    /// How long a licensed Mac keeps working with no network.
    let offlineGraceDays = 14

    private var trialEnds: Date?
    private var firstRun: Date
    private var lastCheck: Date?

    static let service = "com.spindle.licensing"

    init() {
        // Clear stale keychain entries left by older ad-hoc signatures so they
        // never prompt for a password.
        Keychain.cleanupStale()
        let now = Date()
        // The earliest first-run date wins, so wiping one store (or the app's files) cannot restart the trial.
        let stored = [Keychain.text(account: "firstRun").flatMap(Double.init),
                      Keychain.sharedValue("firstRun").flatMap(Double.init)].compactMap { $0 }
        if let earliest = stored.min() {
            firstRun = Date(timeIntervalSince1970: earliest)
        } else {
            firstRun = now
        }
        Keychain.set(String(firstRun.timeIntervalSince1970), account: "firstRun")
        Keychain.setShared("firstRun", String(firstRun.timeIntervalSince1970))
        let ends = [Keychain.text(account: "trialEnds").flatMap(Double.init),
                    Keychain.sharedValue("trialEnds").flatMap(Double.init)].compactMap { $0 }
        if let earliest = ends.min() {
            trialEnds = Date(timeIntervalSince1970: earliest)
            Keychain.set(String(earliest), account: "trialEnds")
        }
        if let t = Keychain.text(account: "lastCheck").flatMap(Double.init) {
            lastCheck = Date(timeIntervalSince1970: t)
        }
        if let n = Keychain.text(account: "maxDevices").flatMap(Int.init) { maxDevices = n }
        if let n = Keychain.text(account: "devicesUsed").flatMap(Int.init) { devicesUsed = n }
        licensedEmail = Keychain.text(account: "email") ?? ""
        refresh()
    }

    // MARK: - what the app shows

    var isLicensed: Bool { state == .licensed }

    var key: String { Keychain.text(account: "key") ?? "" }
    var storedCode: String { Self.format(key) }

    var daysLeft: Int {
        switch state {
        case .licensed: return 0
        case .expired: return 0
        case .trial(let left): return left
        }
    }

    /// Free time left in seconds, from the saved expiry and a clock that cannot be turned back. nil when licensed.
    /// This is the single source for the countdown in the notch: it never uses a number typed into the UI.
    func trialSecondsLeft() -> TimeInterval? {
        switch state {
        case .licensed: return nil
        case .expired: return 0
        case .trial:
            if Keychain.text(account: "serverExpired") == "1" { return 0 }
            return max(0, trialEndsOn.timeIntervalSince(Self.trustedNow()))
        }
    }

    var trialEndsOn: Date {
        if let t = trialEnds { return t }
        return Calendar.current.date(byAdding: .day, value: fallbackFreeDays, to: firstRun) ?? firstRun
    }

    var summary: String {
        switch state {
        case .licensed:
            var text = "Licensed"
            if !licensedEmail.isEmpty { text += " to \(licensedEmail)" }
            if maxDevices > 0 { text += " — \(devicesUsed) of \(maxDevices) Macs" }
            return text
        case .expired:
            return "The free days are over. Enter the code we emailed you."
        case .trial(let left):
            return left == 1 ? "Last free day" : "\(left) free days left"
        }
    }

    var shortState: String {
        switch state {
        case .licensed: return "Licensed"
        case .expired: return "Free days over"
        case .trial(let left): return left == 1 ? "Free — last day" : "Free — \(left) days left"
        }
    }

    // MARK: - the server

    /// The ID the panel counts against the two-Mac limit. Derived from this Mac's hardware UUID,
    /// so deleting the app or its files does not free a slot or reset the trial (Needle-style).
    var deviceID: String {
        if let hw = Self.hardwareUUID(), !hw.isEmpty { return hw }
        // Fallback for the rare case where IOKit is unavailable.
        let key = "device"
        if let id = Keychain.text(account: key), !id.isEmpty { return id }
        let id = UUID().uuidString
        Keychain.set(id, account: key)
        return id
    }

    private static func hardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let cf = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString,
                                                      kCFAllocatorDefault, 0) else { return nil }
        let value = cf.takeRetainedValue()
        return value as? String
    }

    private var deviceName: String { Host.current().localizedName ?? "Mac" }

    private func post(_ path: String, _ body: [String: Any], timeout: TimeInterval = 12) async throws -> (Int, [String: Any]) {
        guard let url = URL(string: Self.apiBase + path), url.scheme == "https" else { throw LicenceError.offline }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return (status, json)
        } catch {
            throw LicenceError.offline
        }
    }

    enum LicenceError: Error { case offline }

    // MARK: - actions

    /// Sends the typed key to the panel. Returns nil when the panel accepted it, or the panel's
    /// reason in plain words when it did not.
    func activate(rawCode: String? = nil) async -> String? {
        var input = rawCode ?? code
        if input.isEmpty {
            input = NSPasteboard.general.string(forType: .string) ?? ""
        }
        let typed = Self.digits(input)
        guard !typed.isEmpty else {
            return "Type the code from your email."
        }
        let key = Self.format(typed)
        busy = true
        defer { busy = false; notice = nil }
        do {
            let (status, json) = try await post("/api/licence/activate", [
                "key": key,
                "device_id": deviceID,
                "device_name": deviceName,
                "platform": "mac",
            ])
            if status == 200, json["valid"] as? Bool == true {
                saveLicensed(key: key, json: json)
                code = ""
                return nil
            }
            return (json["error"] as? String) ?? "The licence server refused this code."
        } catch {
            return "No connection to the licence server. Check your internet and try again."
        }
    }

    /// Gives this Mac's slot back, so the same code can be used on another Mac.
    func deactivate() async {
        let key = self.key
        var ok = key.isEmpty
        if !key.isEmpty {
            busy = true
            do {
                let (status, _) = try await post("/api/licence/deactivate", [
                    "key": key, "device_id": deviceID, "platform": "mac",
                ])
                ok = (status == 200)
            } catch { ok = false }
            busy = false
        }
        if ok { clearLicence() }
        else { notice = "Couldn't reach the licence server. The licence is still active." }
    }

    /// Asks the panel about the saved key and the free days. Called at launch and when the app
    /// comes back to the front. With no network, a licensed Mac keeps working for a while.
    func sync() async {
        await ping()
        guard !key.isEmpty, isLicensed else { return }
        await validate()
    }

    /// The panel's own free-day count, its message and whether this Mac is licensed.
    func ping() async {
        do {
            let (status, json) = try await post("/api/app/ping", [
                "device_id": deviceID,
                "platform": "mac",
                "app_version": Self.appVersion,
                "os": ProcessInfo.processInfo.operatingSystemVersionString,
                "device_name": deviceName,
            ], timeout: 10)
            guard status == 200 else { return }
            notice = nil
            if json["licensed"] as? Bool == true {
                Keychain.set("1", account: "licensed")
                Keychain.remove(account: "serverExpired")
                if key.isEmpty, let k = json["key"] as? String, Self.looksLikeKey(k) {
                    Keychain.set(Self.format(k), account: "key")      // the panel knows this Mac: restore the key
                }
                // Do not mark licensed here: sync() validates the stored key afterwards.
            } else if json["licensed"] as? Bool == false, key.isEmpty {
                Keychain.remove(account: "licensed")                  // a hand-edited "licensed" flag with no key
            }
            if let trial = json["trial"] as? [String: Any] {
                if let ends = trial["ends"] as? Double, ends.isFinite, ends > 0, ends < 4_102_444_800 {
                    trialEnds = Date(timeIntervalSince1970: ends)
                    Keychain.set(String(ends), account: "trialEnds")
                    Keychain.setShared("trialEnds", String(ends))
                }
                if let left = trial["seconds_left"] as? Double, left.isFinite {
                    if left <= 0, !isLicensed {
                        Keychain.set("1", account: "serverExpired")
                        // A reinstall that lost its local files must not look like a fresh trial.
                        let past = Date().addingTimeInterval(-1)
                        if trialEnds == nil || trialEnds! > past {
                            trialEnds = past
                            Keychain.set(String(past.timeIntervalSince1970), account: "trialEnds")
                            Keychain.setShared("trialEnds", String(past.timeIntervalSince1970))
                        }
                        state = .expired
                    } else if left > 0 {
                        Keychain.remove(account: "serverExpired")
                    }
                }
            }
            if json["blocked"] as? Bool == true {
                notice = "This Mac is blocked. Write to support."
                clearLicence(keepNotice: true)
            }
            // Validation of a stored key happens in sync(), after ping(). Calling validate()
            // here re-entered ping() and overflowed the stack.
            refresh()
        } catch {
            // No network: keep what the Keychain says and let the local trial run.
            refresh()
        }
    }

    private func validate() async {
        do {
            let (status, json) = try await post("/api/licence/validate", [
                "key": key, "device_id": deviceID, "platform": "mac",
            ])
            if status == 200, json["valid"] as? Bool == true {
                applyLicenceInfo(json)
                touchCheck()
                refresh()
                return
            }
            let reason = json["reason"] as? String ?? ""
            if reason == "not_activated" {
                // The panel forgot this Mac (a device reset, or a reinstall of the key's slot).
                let again = await activateStoredKey()
                if again { return }
            }
            if status == 200, json["valid"] as? Bool != true {
                notice = (json["error"] as? String) ?? notice
                clearLicence(keepNotice: true)
            }
            if status == 403 || status == 404 || status == 429 {
                // The panel answered: it is sure the key cannot be used.
                notice = json["error"] as? String
                clearLicence(keepNotice: true)
            }
        } catch {
            // Offline: allow a grace period, then stop trusting the saved flag until the server answers.
            if let last = lastCheck,
               Self.trustedNow().timeIntervalSince(last) > Double(offlineGraceDays) * 86_400 {
                notice = "Cannot reach the licence server. Connect to the internet to keep Spindle licensed."
                clearLicence(keepNotice: true)
            }
        }
    }

    private func activateStoredKey() async -> Bool {
        let saved = key
        guard !saved.isEmpty else { return false }
        do {
            let (status, json) = try await post("/api/licence/activate", [
                "key": saved, "device_id": deviceID, "device_name": deviceName, "platform": "mac",
            ])
            if status == 200, json["valid"] as? Bool == true {
                saveLicensed(key: saved, json: json)
                return true
            }
            if let message = json["error"] as? String { notice = message }
        } catch {}
        return false
    }

    // MARK: - local state

    private func saveLicensed(key: String, json: [String: Any]) {
        Keychain.set(key, account: "key")
        Keychain.set("1", account: "licensed")
        Keychain.set(String(Date().timeIntervalSince1970), account: "activatedAt")
        Keychain.set(String(Date().timeIntervalSince1970), account: "lastCheck")
        lastCheck = Date()
        applyLicenceInfo(json)
        refresh()
    }

    private func applyLicenceInfo(_ json: [String: Any]) {
        guard let info = json["licence"] as? [String: Any] else { return }
        if let email = info["email"] as? String {
            licensedEmail = email
            Keychain.set(email, account: "email")
        }
        if let max = info["max_devices"] as? Int {
            maxDevices = max
            Keychain.set(String(max), account: "maxDevices")
        }
        if let used = info["devices_used"] as? Int {
            devicesUsed = used
            Keychain.set(String(used), account: "devicesUsed")
        }
    }

    private func touchCheck() {
        lastCheck = Date()
        Keychain.set(String(Date().timeIntervalSince1970), account: "lastCheck")
    }

    private func clearLicence(keepNotice: Bool = false) {
        Keychain.remove(account: "key")
        Keychain.remove(account: "licensed")
        Keychain.remove(account: "activatedAt")
        licensedEmail = ""
        devicesUsed = 0
        if !keepNotice { notice = nil }
        refresh()
    }

    /// Reads the saved state. No network here.
    func refresh() {
        // A hand-edited "licensed" flag with a made-up key does not count, and an old offline
        // licence stops working after the grace period.
        if Keychain.text(account: "licensed") == "1", Self.looksLikeKey(key) {
            if let last = lastCheck, Self.trustedNow().timeIntervalSince(last) <= Double(offlineGraceDays) * 86_400 {
                state = .licensed
                return
            }
        }
        // Never trust a clock that was turned back: remember the latest time we have seen.
        let now = Self.trustedNow()
        let ends = trialEnds ?? Calendar.current.date(byAdding: .day, value: fallbackFreeDays, to: firstRun) ?? firstRun
        let secondsLeft = ends.timeIntervalSince(now)
        // The panel said the free period is over for this Mac (it knows the Mac by its hardware ID, so
        // deleting the app and its files does not start a new one). That answer sticks until the panel says otherwise.
        let serverExpired = Keychain.text(account: "serverExpired") == "1"
        if serverExpired || secondsLeft <= 0 {
            state = .expired
        } else {
            // Round UP: 23 hours left is still "1 free day left", not "expired".
            state = .trial(daysLeft: max(1, Int((secondsLeft / 86_400).rounded(.up))))
        }
    }

    /// Now, but never earlier than the latest moment this app has seen (stops "set the clock back" resets).
    private static func trustedNow() -> Date {
        let now = Date()
        let seen = Keychain.text(account: "lastSeen").flatMap(Double.init) ?? 0
        let best = max(now.timeIntervalSince1970, seen)
        if best > seen { Keychain.set(String(best), account: "lastSeen") }
        return Date(timeIntervalSince1970: best)
    }

    // MARK: - the key text

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    /// Letters and numbers only, uppercase: SPDL-4F2A-9C31-88DE-1B07 becomes SPDL4F2A9C3188DE1B07.
    static func digits(_ raw: String) -> String {
        let clean = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        return String(clean.prefix(20))
    }

    /// Groups the dashes as the panel writes them: SPDL-4F2A-9C31-88DE-1B07.
    static func format(_ raw: String) -> String {
        let d = digits(raw)
        var out = ""
        for (i, ch) in d.enumerated() {
            if i == 4 || i == 8 || i == 12 || i == 16 { out += "-" }
            out.append(ch)
        }
        return out
    }

    /// True for SPDL plus 16 letters or numbers.
    static func looksLikeKey(_ raw: String) -> Bool {
        let d = digits(raw)
        return d.count == 20 && d.hasPrefix("SPDL")
    }
}

// MARK: - the licence page (welcome-style card)

/// The black rounded card, like the welcome page: close button, the Spindle mark, a title, the code field
/// and one white pill button. Shown inside the notch when the free days are over or "Enter code…" is chosen.
struct LicenceEntryView: View {
    @ObservedObject var license = Licensing.shared
    var width: CGFloat = 420      // wider in the notch, still drawn with one uniform scale so text is not stretched
    var close: () -> Void

    @State private var rawCode = ""
    @State private var message = ""
    @State private var busy = false
    @State private var done = false
    @FocusState private var focused: Bool

    private let recoverURL = URL(string: "https://spindlemac.in/recover.html")!

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                .padding(.top, 18).padding(.trailing, 18)

                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.0)],
                                             center: .center, startRadius: 8, endRadius: 110))
                        .frame(width: 220, height: 220)
                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                        .frame(width: 168, height: 168)
                    SpindleMark()
                        .frame(height: 112)
                }
                .padding(.bottom, 22)

                if !done {
                    Text("Your free 2 days trial are over")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.bottom, 8)
                }

                Text(done ? "Thank You" : "Enter Your Licence Key")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                Text(done ? "This Mac is licensed. Spindle is ready." : "Enter the code we emailed you to keep using Spindle.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(width: 330)
                    .padding(.top, 10)

                if !done {
                    TextField("SPDL-XXXX-XXXX-XXXX-XXXX", text: $rawCode)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.vertical, 13)
                        .frame(width: 330)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                        .focused($focused)
                        .disabled(busy)
                        .onSubmit { activate() }
                        .simultaneousGesture(TapGesture().onEnded {
                            NSApp.activate(ignoringOtherApps: true)
                            IslandPanel.current?.makeKeyAndOrderFront(nil)
                        })
                        .padding(.top, 22)

                    let note = message.isEmpty ? (license.notice ?? "") : message
                    if !note.isEmpty {
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.42))
                            .multilineTextAlignment(.center)
                            .frame(width: 330)
                            .padding(.top, 10)
                    }
                }

                Button(action: done ? close : activate) {
                    Group {
                        if busy {
                            ProgressView().controlSize(.small).tint(.black)
                        } else {
                            Text(done ? "Close" : "Activate")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.black)
                        }
                    }
                    .frame(width: 330, height: 50)
                    .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .padding(.top, 20)

                if !done {
                    Button("Lost your code? Get it again") { NSWorkspace.shared.open(recoverURL) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.top, 14)
                }

                Spacer(minLength: 26)
            }
        }
        .frame(width: width, height: 620)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onExitCommand { close() }
    }

    private func activate() {
        guard !busy else { return }
        message = ""
        busy = true
        Task {
            var input = rawCode
            if input.isEmpty {
                input = NSPasteboard.general.string(forType: .string) ?? ""
            }
            if let problem = await license.activate(rawCode: input) {
                message = problem
                busy = false
                return
            }
            busy = false
            done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { close() }
        }
    }
}

extension Notification.Name { static let openLicencePage = Notification.Name("openLicencePage") }

/// Opens the licence entry inside the notch (never as a separate window).
@MainActor
enum NotchLicence {
    static func show() {
        if let d = NSApp.delegate as? AppDelegate { d.openLicencePage() }
        else { NotificationCenter.default.post(name: .openLicencePage, object: nil) }
    }
}

// MARK: - Keychain (file-backed in Application Support, persists across app reinstalls)

private enum Keychain {
    /// Accounts this app stores. Kept for compatibility with older cleanup code.
    static let knownAccounts = ["firstRun", "trialEnds", "lastCheck", "maxDevices",
                                "devicesUsed", "email", "key", "licensed", "device",
                                "activatedAt", "serverExpired", "lastSeen"]

    private static let fileName = "spindle-license.plist"

    private static var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Spindle", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(fileName)
    }

    private static func loadDict() -> [String: String] {
        guard let data = try? Data(contentsOf: storeURL),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String] else {
            return [:]
        }
        return obj
    }

    private static func saveDict(_ dict: [String: String]) {
        if let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) {
            try? data.write(to: storeURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
        }
    }

    static func set(_ text: String, account: String) {
        var d = loadDict()
        d[account] = text
        saveDict(d)
    }

    static func text(account: String) -> String? {
        loadDict()[account]
    }

    static func remove(account: String) {
        var d = loadDict()
        d.removeValue(forKey: account)
        saveDict(d)
    }

    // A second copy of the trial dates outside the app's own folder. Dragging Spindle to the Bin, or even
    // clearing ~/Library/Application Support/Spindle, leaves this behind, so the trial cannot restart.
    private static var sharedURL: URL {
        URL(fileURLWithPath: "/Users/Shared/.com.spindle.trial.plist")
    }
    private static func loadShared() -> [String: String] {
        guard let data = try? Data(contentsOf: sharedURL),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String] else { return [:] }
        return obj
    }
    static func sharedValue(_ account: String) -> String? { loadShared()[account] }
    static func setShared(_ account: String, _ text: String) {
        var d = loadShared()
        if let old = d[account], let a = Double(old), let b = Double(text), account == "firstRun", a <= b { return }   // keep the earliest
        d[account] = text
        if let data = try? PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0) {
            try? data.write(to: sharedURL, options: .atomic)
            // Owner can write; other local users can only read this shared file.
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sharedURL.path)
        }
    }

    /// Fixes file permissions left by older builds and removes the old UserDefaults copies
    /// (they held the licence key in an easy-to-edit place).
    static func cleanupStale() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sharedURL.path)
        for a in knownAccounts { UserDefaults.standard.removeObject(forKey: "spindle.lic." + a) }
    }
}

