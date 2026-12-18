import AppKit
import Combine
import CoreGraphics

/// Original key-click sounds played from the macOS system sound bank, so no audio is bundled or copied.
/// Each set is a pair of system sounds: the first plays when a key goes down, the second when it comes up.
///
/// Why this used to be silent:
///  - a shared `NSSound` ignores play() while it is still playing, so fast typing made almost no sound;
///  - the key monitor was made once at launch, and a global monitor created before the permission was granted
///    never starts receiving events, even after it is granted;
///  - keys typed inside Spindle's own windows never reach a global monitor;
///  - nothing told you the permission was missing.
final class KeySoundEngine: ObservableObject {
    static let shared = KeySoundEngine()

    /// True when macOS lets Spindle see key presses (Input Monitoring or Accessibility).
    @Published private(set) var trusted = false

    private static let sets: [[String]] = [
        ["Tink", "Pop"],        // Office
        ["Morse", "Funk"],      // Retro
        ["Bottle", "Ping"]      // Soft
    ]
    private static let poolSize = 6

    private var pool: [String: [NSSound]] = [:]
    private var cursor: [String: Int] = [:]
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var watch: Timer?

    func start() {
        guard watch == nil else { return }
        trusted = Self.hasAccess()
        installMonitors()
        // Permission can be granted at any time. A monitor made before that never wakes up, so it is rebuilt
        // the moment access appears.
        watch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Self.hasAccess()
            if now != self.trusted {
                self.trusted = now
                self.installMonitors()
            }
        }
    }

    private static func hasAccess() -> Bool {
        AXIsProcessTrusted() || CGPreflightListenEventAccess()
    }

    private func installMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            self?.handle(e)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            self?.handle(e)
            return e
        }
    }

    private func handle(_ e: NSEvent) {
        guard SettingsStore.shared.keySoundsOn else { return }
        if e.type == .keyDown {
            guard !e.isARepeat else { return }
            play(down: true)
        } else {
            play(down: false)
        }
    }

    /// Asks macOS for key access. If it has already been refused, the prompt cannot appear again, so the right
    /// page of System Settings is opened instead.
    func requestAccess() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = CGRequestListenEventAccess()
            let ok = Self.hasAccess()
            DispatchQueue.main.async {
                self.trusted = ok
                if ok { self.installMonitors() }
                else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    /// A click for the Settings "test" button, independent of the permission.
    func test() {
        play(down: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { self.play(down: false) }
    }

    private func play(down: Bool) {
        let set = SettingsStore.shared.keySoundSet
        let names = Self.sets[min(max(set, 0), Self.sets.count - 1)]
        let name = down ? names[0] : names[min(1, names.count - 1)]
        guard let sound = next(name) else { return }
        sound.volume = Float(min(max(SettingsStore.shared.keySoundVolume, 0), 1)) * (down ? 1 : 0.7)
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    /// Several copies of each sound, used in turn, so a new click never has to wait for the last one to finish.
    private func next(_ name: String) -> NSSound? {
        if pool[name] == nil {
            guard let proto = NSSound(named: NSSound.Name(name)) else { return nil }
            pool[name] = (0..<Self.poolSize).compactMap { _ in proto.copy() as? NSSound }
        }
        guard let list = pool[name], !list.isEmpty else { return nil }
        let i = (cursor[name] ?? 0) % list.count
        cursor[name] = i + 1
        return list[i]
    }
}
