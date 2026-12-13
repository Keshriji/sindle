import SwiftUI
import AppKit
import Security
import Foundation
import LocalAuthentication

/// Spindle's licence, checked against the Spindle panel on the web.
///
/// The app sends the key and a per-Mac ID to the panel. The panel is the only place that decides:
/// it looks the key up, checks that it is active, that it is a Mac key, and how many Macs already
/// use it. The app only remembers what the panel said, so copying the app's saved files does not
/// make a licence.
///
/// The free period also comes from the panel, so a fresh Mac gets the days the panel gives.
final class Licensing: ObservableObject {
    static let shared = Licensing()

    enum State: Equatable {
        case trial(daysLeft: Int)
        case expired
        case licensed
    }

    /// The Spindle panel. Override in UserDefaults `spindle.api` to test against another server.
    static var apiBase: String {
        UserDefaults.standard.string(forKey: "spindle.api") ?? "https://spindle-panel.abheeekeshriii.workers.dev"
    }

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
        if let t = Keychain.text(account: "firstRun").flatMap(Double.init) {
            firstRun = Date(timeIntervalSince1970: t)
        } else {
            firstRun = now
            Keychain.set(String(now.timeIntervalSince1970), account: "firstRun")
        }
        if let t = Keychain.text(account: "trialEnds").flatMap(Double.init) {
            trialEnds = Date(timeIntervalSince1970: t)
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
            if left <= 0 { return "Last free day" }
            return left == 1 ? "1 free day left" : "\(left) free days left"
        }
    }

    var shortState: String {
        switch state {
        case .licensed: return "Licensed"
        case .expired: return "Free days over"
        case .trial(let left): return "Free — \(left) days left"
        }
    }

    // MARK: - the server

    /// The ID the panel counts against the two-Mac limit. One per Mac, kept in the Keychain, so
    /// deleting the app does not free a slot.
    var deviceID: String {
        if let id = Keychain.text(account: "device"), !id.isEmpty { return id }
        let id = UUID().uuidString
        Keychain.set(id, account: "device")
        return id
    }

    private var deviceName: String { Host.current().localizedName ?? "Mac" }

    private func post(_ path: String, _ body: [String: Any], timeout: TimeInterval = 12) async throws -> (Int, [String: Any]) {
        guard let url = URL(string: Self.apiBase + path) else { throw LicenceError.offline }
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
        if !key.isEmpty {
            busy = true
            _ = try? await post("/api/licence/deactivate", [
                "key": key, "device_id": deviceID, "platform": "mac",
            ])
            busy = false
        }
        clearLicence()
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
            if let trial = json["trial"] as? [String: Any] {
                if let ends = trial["ends"] as? Double {
                    trialEnds = Date(timeIntervalSince1970: ends)
                    Keychain.set(String(ends), account: "trialEnds")
                }
                if let left = trial["seconds_left"] as? Double, left <= 0, !isLicensed {
                    state = .expired
                }
            }
            if json["blocked"] as? Bool == true {
                notice = "This Mac is blocked. Write to support."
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
            if status == 403 || status == 404 || status == 429 {
                // The panel answered: it is sure the key cannot be used.
                notice = json["error"] as? String
                clearLicence(keepNotice: true)
            }
        } catch {
            // Offline: allow a grace period, then ask again.
            if let last = lastCheck,
               Date().timeIntervalSince(last) > Double(offlineGraceDays) * 86_400 {
                notice = "Cannot reach the licence server. Connect to the internet to keep Spindle licensed."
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
        if Keychain.text(account: "licensed") == "1", !key.isEmpty {
            state = .licensed
            return
        }
        let ends = trialEnds ?? Calendar.current.date(byAdding: .day, value: fallbackFreeDays, to: firstRun) ?? firstRun
        let left = max(0, Calendar.current.dateComponents([.day], from: Date(), to: ends).day ?? 0)
        state = left > 0 ? .trial(daysLeft: left) : .expired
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

// MARK: - the sheet

struct CodeSheetView: View {
    @ObservedObject var license = Licensing.shared
    var close: () -> Void

    @State private var message = ""
    @State private var done = false
    @State private var rawCode = ""

    private let recoverURL = URL(string: "https://sparkling-springgreen-wolverine-54.hostingersite.com/recover.html")!

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: done ? "checkmark.seal.fill" : "key.fill")
                .font(.system(size: 30))
                .foregroundStyle(done ? Color.green : Color.accentColor)

            Text(done ? "Thank you" : "Enter your code").font(.title3.bold())
            Text(done ? "This Mac is licensed." : "The code we emailed you after the purchase. \(license.summary)")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: 320)

            if !done {
                TextField("SPDL-XXXX-XXXX-XXXX-XXXX", text: $rawCode)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center)
                .frame(width: 300)
                .disabled(license.busy)
                .onSubmit { activate() }

                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.red)
                        .multilineTextAlignment(.center).frame(width: 320)
                }

                Button("Lost your code? Get it again") { NSWorkspace.shared.open(recoverURL) }
                    .buttonStyle(.link).font(.caption)
            }

            HStack {
                if done {
                    Button("Close", action: close).keyboardShortcut(.defaultAction)
                } else {
                    Button("Close", action: close)
                    Button(action: activate) {
                        if license.busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Activate")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(license.busy)
                }
            }
        }
        .padding(24)
        .frame(width: 400)
    }

    private func activate() {
        guard !license.busy else { return }
        message = ""
        Task {
            if let problem = await license.activate(rawCode: rawCode) {
                message = problem
                return
            }
            done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { close() }
        }
    }
}

enum CodeSheetController {
    private static var win: NSWindow?

    static func show() {
        win?.close()
        win = nil
        let w = NSWindow(contentViewController: NSHostingController(rootView: CodeSheetView(close: { win?.close(); win = nil })))
        w.title = "Enter your code"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        win = w
        Licensing.shared.code = ""
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Keychain

private enum Keychain {
    /// A context that never shows authentication UI, so keychain reads fail gracefully.
    static func authContext() -> LAContext {
        let c = LAContext()
        c.interactionNotAllowed = true
        return c
    }

    /// Accounts this app stores. Used to sweep stale entries left by older ad-hoc signatures.
    static let knownAccounts = ["firstRun", "trialEnds", "lastCheck", "maxDevices",
                                "devicesUsed", "email", "key", "licensed", "device"]

    static func set(_ text: String, account: String) {
        // Delete any existing item first. Use UI-fail so a stale item from an old
        // ad-hoc signature cannot trigger a keychain password prompt.
        let delQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Licensing.service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
            kSecUseAuthenticationContext as String: Keychain.authContext(),
        ]
        SecItemDelete(delQuery as CFDictionary)
        var attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Licensing.service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(text.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func text(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Licensing.service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
            kSecUseAuthenticationContext as String: Keychain.authContext(),
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }
        // A stale item from an older ad-hoc signature cannot be read without a prompt.
        // Remove it (without UI) so it stops triggering prompts, then treat as missing.
        if status == errSecInteractionNotAllowed || status == errSecAuthFailed ||
           status == errSecUserCanceled || status == errSecNoAccessForItem {
            let delQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Licensing.service,
                kSecAttrAccount as String: account,
                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
                kSecUseAuthenticationContext as String: Keychain.authContext(),
            ]
            SecItemDelete(delQuery as CFDictionary)
        }
        return nil
    }

    static func remove(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Licensing.service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
            kSecUseAuthenticationContext as String: Keychain.authContext(),
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Sweep stale entries left by older ad-hoc signatures: for each known account,
    /// try to read it without UI; if it cannot be read without a prompt, delete it.
    static func cleanupStale() {
        for account in knownAccounts {
            _ = text(account: account)
        }
    }
}

// MARK: - activation dialog shown when the trial expires (Needle-style)

struct ActivateView: View {
    @ObservedObject var license = Licensing.shared
    var close: () -> Void
    @State private var rawCode = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 18) {
            SpindleMark()
                .frame(height: 72)
                .padding(.top, 6)

            Text("Welcome to Activate Spindle")
                .font(.title2.bold())
                .foregroundStyle(.white)

            Text("Your free days are over. Enter the code we emailed you to keep using Spindle.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.gray)
                .frame(width: 320)

            TextField("SPDL-XXXX-XXXX-XXXX-XXXX", text: $rawCode)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center)
                .frame(width: 300)
                .disabled(busy)

            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(.red)
                    .multilineTextAlignment(.center).frame(width: 320)
            }

            Button(action: activate) {
                if busy {
                    ProgressView().controlSize(.small).tint(.black)
                } else {
                    Text("Activate").foregroundStyle(.black).font(.headline)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .frame(width: 220)
            .disabled(busy)
        }
        .padding(28)
        .frame(width: 420, height: 460)
        .background(Color.black)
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
            close()
        }
    }
}

enum ActivateController {
    private static var win: NSWindow?
    private static var dismissed = false
    private static var delegate: CloseDelegate?

    private final class CloseDelegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            win = nil
            dismissed = true
        }
    }

    static func show() {
        if dismissed { return }
        if win != nil { return }   // already on screen; do not re-enter
        let w = NSWindow(contentViewController: NSHostingController(rootView: ActivateView(close: { win?.close(); win = nil; ActivateController.dismissed = true })))
        let d = CloseDelegate()
        delegate = d
        w.delegate = d
        w.title = "Welcome to Activate Spindle"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.backgroundColor = .black
        w.center()
        win = w
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }
}
