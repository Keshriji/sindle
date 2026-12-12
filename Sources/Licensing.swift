import SwiftUI
import AppKit
import Security

/// A simple supporter licence. Spindle does not gate any feature behind it; this only records a code
/// and shows how long the free period has been running.
///
/// Trial start date and the licensed flag are stored in the macOS Keychain, not in UserDefaults or a
/// plain file, so deleting the app's preferences does not reset the trial. The only way to clear the
/// trial is to activate a valid 16-digit licence code.
final class Licensing: ObservableObject {
    static let shared = Licensing()

    @Published var code: String { didSet { UserDefaults.standard.set(code, forKey: "spindle.code") } }
    @Published var licensed: Bool { didSet { storeLicensed(licensed) } }

    let freeDays = 14
    private let firstRun: Date

    static let service = "com.spindle.licensing"

    init() {
        let d = UserDefaults.standard
        code = d.string(forKey: "spindle.code") ?? ""

        // Migrate legacy UserDefaults trial date into the Keychain once.
        if let legacy = d.object(forKey: "spindle.firstRun") as? Date {
            if Keychain.data(account: "firstRun") == nil {
                Keychain.set(Data(String(legacy.timeIntervalSince1970).utf8), account: "firstRun")
            }
            d.removeObject(forKey: "spindle.firstRun")
        }

        if let stored = Keychain.data(account: "firstRun"),
           let text = String(data: stored, encoding: .utf8),
           let ts = Double(text) {
            firstRun = Date(timeIntervalSince1970: ts)
        } else {
            firstRun = Date()
            Keychain.set(Data(String(firstRun.timeIntervalSince1970).utf8), account: "firstRun")
        }

        licensed = Keychain.data(account: "licensed") == Data("1".utf8)
    }

    var daysLeft: Int {
        let used = Calendar.current.dateComponents([.day], from: firstRun, to: Date()).day ?? 0
        return max(0, freeDays - used)
    }

    var summary: String {
        licensed ? "Licensed — thank you" : "Free days left: \(daysLeft)"
    }

    /// Returns true only when the code is exactly 16 digits and passes the Luhn check.
    func redeem() -> Bool {
        let digits = code.filter { $0.isNumber }
        guard digits.count == 16, luhnValid(digits) else { return false }
        licensed = true
        Keychain.set(Data(digits.utf8), account: "code")
        return true
    }

    private func storeLicensed(_ value: Bool) {
        Keychain.set(Data(value ? "1".utf8 : "0".utf8), account: "licensed")
    }

    private func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        for (i, ch) in digits.reversed().enumerated() {
            guard let d = ch.wholeNumberValue else { return false }
            if i % 2 == 1 {
                let doubled = d * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += d
            }
        }
        return sum % 10 == 0
    }
}

struct CodeSheetView: View {
    @ObservedObject var license = Licensing.shared
    var close: () -> Void
    @State private var message = ""

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "key.fill").font(.system(size: 30)).foregroundStyle(.tint)
            Text("Activate Spindle").font(.title3.bold())
            Text(license.summary).font(.caption).foregroundStyle(.secondary)
            TextField("16-digit code", text: $license.code)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Close", action: close)
                Button("Redeem") {
                    if license.redeem() {
                        message = ""
                        close()
                    } else {
                        message = "Code must be 16 digits and valid."
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
    }
}

enum CodeSheetController {
    private static var win: NSWindow?

    static func show() {
        if win == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: CodeSheetView(close: { win?.close() })))
            w.title = "Enter a code"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Keychain helper

private enum Keychain {
    static func set(_ value: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Licensing.service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = value
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func data(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Licensing.service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
}
