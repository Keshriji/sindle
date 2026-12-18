import Foundation
import IOKit.ps

struct Headphones: Equatable {
    var name: String
    var left: Int?, right: Int?, caseLevel: Int?, main: Int?
}
struct Toast: Equatable { let icon: String; let text: String; var battery: Int? = nil; var charging = false; var level: Double? = nil; var trial = false }

/// Headphone battery, Mac battery/charging, and Focus mode. Shows a short toast in the island on changes.
final class StatusStore: ObservableObject {
    @Published var headphones: Headphones?
    @Published var charging = false
    @Published var batteryPercent: Int?
    @Published var focus: String?
    @Published var toast: Toast?
    private var timers: [Timer] = []
    private var toastWork: DispatchWorkItem?
    private var quiet = true          // no toasts for the first few seconds after launch
    /// Set by the island while it is open (the person is using it): the trial note waits.
    var islandBusy = false
    private var lastTrialText: String?
    private var lastTrialShown = Date.distantPast
    private var bluetoothRunning = false
    private var trialPending = false
    private var trialRetry = false
    private var trialTries = 0

    func start() {
        readPower(); pollBluetooth(); pollFocus()
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<StatusStore>.fromOpaque(ctx).takeUnretainedValue().readPower()
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        timers = [
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.pollBluetooth() },   // system_profiler is expensive
            Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.pollFocus() }
        ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.quiet = false }
        // The trial note: first a few seconds after launch, then re-checked every minute.
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in Task { @MainActor in self?.checkTrial() } }
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkTrial() }
        })
    }

    // MARK: trial countdown in the notch

    /// Compares the real remaining trial time with what was last shown and queues a note when it is worth showing:
    /// the first time this launch, when the wording changes (days > hours > minutes > expired) and at least 30 minutes
    /// have passed, or at once when the trial ends. Never every few seconds, never while the island is in use.
    @MainActor func checkTrial() {
        // Licensed, or the trial is over: the notch shows the expired note itself (IslandView), so no pop-up here.
        guard let secs = Licensing.shared.trialSecondsLeft(), secs > 0 else {
            if toast?.trial == true { toastWork?.cancel(); toast = nil }
            lastTrialText = nil; trialPending = false
            return
        }
        guard SettingsStore.shared.trialNoticeOn else { return }
        let text = TrialNotice.text(seconds: secs)
        guard text != lastTrialText else { presentTrialIfPossible(); return }
        let first = lastTrialText == nil
        if first || (secs <= 0) || Date().timeIntervalSince(lastTrialShown) > 30 * 60 {
            lastTrialText = text
            trialPending = true
            trialTries = 0
        }
        presentTrialIfPossible()
    }

    @MainActor private func presentTrialIfPossible() {
        guard trialPending, let text = lastTrialText else { return }
        // Another pop-up is up, the island is open, or the launch quiet period is not over: wait (up to about 3 minutes).
        if toast != nil || islandBusy || quiet {
            trialTries += 1
            if trialTries < 45, !trialRetry {
                trialRetry = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                    Task { @MainActor in self?.trialRetry = false; self?.presentTrialIfPossible() }
                }
            }
            return
        }
        trialPending = false
        lastTrialShown = Date()
        let expired = TrialNotice.isExpired(text)
        toastWork?.cancel()
        toast = Toast(icon: expired ? "exclamationmark.circle" : "hourglass", text: text, trial: true)
        let w = DispatchWorkItem { [weak self] in if self?.toast?.trial == true { self?.toast = nil } }   // then it simply goes away
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(2, SettingsStore.shared.trialNoticeSeconds), execute: w)
    }

    /// Volume and brightness pop-up: icon on the left of the notch, level bar on the right.
    func showHUD(icon: String, level: Double) {
        show(Toast(icon: icon, text: "\(Int((level * 100).rounded()))%", level: level), seconds: 1.4)
    }

    func show(_ t: Toast, seconds: Double = 3) {
        let set = SettingsStore.shared
        guard !quiet, set.toastsOn else { return }
        switch t.icon {
        case "headphones":             guard set.toastHeadphones else { return }
        case "bolt.fill", "battery.50": guard set.toastCharging else { return }
        case "moon.fill":              guard set.toastFocus else { return }
        default:                       if t.level != nil, t.icon != "sun.max.fill" { guard set.toastVolume else { return } }
        }
        toastWork?.cancel()
        toast = t
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    // MARK: power
    func readPower() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        var pct: Int?
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
               let cur = d[kIOPSCurrentCapacityKey] as? Int { pct = cur }
        }
        var type = ""
        if let t = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() { type = t as String }
        let ac = (type == kIOPSACPowerValue)
        var isCharging = ac
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
               let c = d[kIOPSIsChargingKey] as? Bool { isCharging = c }
        }
        let was = charging
        batteryPercent = pct
        charging = isCharging
        if ac != was {
            show(Toast(icon: ac ? "bolt.fill" : "battery.50",
                       text: ac ? "Charging \(pct ?? 0)%" : "On battery \(pct ?? 0)%",
                       battery: pct ?? 0, charging: ac))
        }
    }

    // MARK: Bluetooth (system_profiler lists battery levels of connected devices)
    func pollBluetooth() {
        guard !bluetoothRunning else { return }
        bluetoothRunning = true
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { DispatchQueue.main.async { self.bluetoothRunning = false }; return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            func pct(_ v: Any?) -> Int? { (v as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "")) } }
            var found: Headphones?
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = root["SPBluetoothDataType"] as? [[String: Any]],
               let connected = arr.first?["device_connected"] as? [[String: Any]] {
                outer: for entry in connected {
                    for (name, v) in entry {
                        guard let d = v as? [String: Any] else { continue }
                        let hp = Headphones(name: name,
                                            left: pct(d["device_batteryLevelLeft"]),
                                            right: pct(d["device_batteryLevelRight"]),
                                            caseLevel: pct(d["device_batteryLevelCase"]),
                                            main: pct(d["device_batteryLevelMain"]))
                        if hp.left != nil || hp.main != nil || (d["device_minorType"] as? String) == "Headphones" {
                            found = hp; break outer
                        }
                    }
                }
            }
            DispatchQueue.main.async { self.setHeadphones(found); self.bluetoothRunning = false }
        }
    }

    private func setHeadphones(_ hp: Headphones?) {
        let appeared = headphones == nil && hp != nil
        if headphones != hp { headphones = hp }
        if appeared, let hp {
            let level = hp.left ?? hp.main
            show(Toast(icon: "headphones", text: "\(hp.name)" + (level.map { " \($0)%" } ?? " connected")))
        }
    }

    // MARK: Focus (needs Full Disk Access to read the Focus database)
    func pollFocus() {
        DispatchQueue.global(qos: .utility).async {
            let dir = NSHomeDirectory() + "/Library/DoNotDisturb/DB/"
            var name: String?
            if let d = FileManager.default.contents(atPath: dir + "Assertions.json"),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let data = j["data"] as? [[String: Any]],
               let recs = data.first?["storeAssertionRecords"] as? [[String: Any]],
               let rec = recs.first {
                let id = ((rec["assertionDetails"] as? [String: Any])?["assertionDetailsModeIdentifier"] as? String) ?? ""
                name = Self.focusName(id, dir)
            }
            DispatchQueue.main.async {
                guard self.focus != name else { return }
                let was = self.focus
                self.focus = name
                if let n = name, was == nil { self.show(Toast(icon: "moon.fill", text: n)) }
            }
        }
    }

    private static func focusName(_ id: String, _ dir: String) -> String {
        if let d = FileManager.default.contents(atPath: dir + "ModeConfigurations.json"),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let data = j["data"] as? [[String: Any]],
           let cfg = data.first?["modeConfigurations"] as? [String: Any],
           let mode = (cfg[id] as? [String: Any])?["mode"] as? [String: Any],
           let n = mode["name"] as? String { return n }
        return id.contains("donotdisturb") ? "Do Not Disturb" : "Focus"
    }
}
