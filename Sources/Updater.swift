import SwiftUI
import AppKit

/// Checks the public `latest-build` release and downloads its DMG. Compares the release's published date with
/// the release this copy was first run against, so checking doesn't claim an update for the build already installed.
final class Updater: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = Updater()

    @Published var status = ""
    @Published var available: String?
    @Published var availableDate: Date?
    @Published var downloading = false
    @Published var checking = false
    @Published var upToDate = false
    @Published private(set) var lastChecked: Date?

    private var task: URLSessionDownloadTask?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    private let api = URL(string: "https://api.github.com/repos/Keshriji/sindle/releases/tags/latest-build")!
    private static let seenKey = "spindle.releaseSeenAt"

    func check(quiet: Bool = false) {
        guard !checking else { return }
        checking = true
        if !quiet { status = "Checking…" }
        var req = URLRequest(url: api, timeoutInterval: 12)
        req.setValue("Spindle/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data,
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let assets = j["assets"] as? [[String: Any]],
                  let dmg = assets.first(where: { ($0["name"] as? String) == "Spindle.dmg" }),
                  let url = dmg["browser_download_url"] as? String else {
                DispatchQueue.main.async {
                    self.checking = false
                    self.lastChecked = Date()
                    if !quiet { self.status = "Couldn't check for updates" }
                }
                return
            }
            let when = (j["published_at"] as? String) ?? ""
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let remoteDate = iso.date(from: when) ?? ISO8601DateFormatter().date(from: when)

            let defaults = UserDefaults.standard
            if defaults.object(forKey: Self.seenKey) == nil, let remoteDate {
                defaults.set(remoteDate, forKey: Self.seenKey)
            }
            let seen = defaults.object(forKey: Self.seenKey) as? Date ?? .distantPast
            let newer = remoteDate.map { $0.timeIntervalSince(seen) > 60 } ?? false
            let day = remoteDate?.formatted(date: .abbreviated, time: .omitted) ?? ""

            DispatchQueue.main.async {
                self.checking = false
                self.lastChecked = Date()
                if newer {
                    self.upToDate = false
                    self.available = url
                    self.availableDate = remoteDate
                    self.status = day.isEmpty ? "A new build is available" : "New build from \(day)"
                } else {
                    self.upToDate = true
                    self.available = nil
                    self.availableDate = nil
                    self.status = quiet ? "" : (day.isEmpty ? "You're up to date" : "Up to date · build from \(day)")
                }
            }
        }.resume()
    }

    func download() {
        guard let s = available, let url = URL(string: s), !downloading else { return }
        downloading = true
        status = "Downloading…"
        task = session.downloadTask(with: url)
        task?.resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { self.status = "Downloading \(Int(p * 100))%" }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("Spindle-\(Int(Date().timeIntervalSince1970)).dmg")
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.moveItem(at: location, to: dest)
        DispatchQueue.main.async {
            self.downloading = false
            self.available = nil
            self.upToDate = true
            if let d = self.availableDate { UserDefaults.standard.set(d, forKey: Self.seenKey) }
            self.status = "Downloaded — drag Spindle into Applications"
            NSWorkspace.shared.open(dest)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        DispatchQueue.main.async {
            self.downloading = false
            self.status = "Download failed"
        }
    }
}

struct UpdateSheetView: View {
    @ObservedObject var updater = Updater.shared
    var close: () -> Void

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    var body: some View {
        ZStack {
            VisualEffectView(material: .hudWindow)
            LinearGradient(colors: [Color.accentColor.opacity(0.25), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(Color.white.opacity(0.10)).frame(width: 62, height: 62)
                    Image(systemName: updater.upToDate ? "checkmark.seal.fill" : "arrow.down.circle.fill")
                        .font(.system(size: 30)).foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                Text("Spindle updates").font(.system(size: 20, weight: .bold))
                Text("Current version \(version)").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(updater.status.isEmpty ? "Check for a newer build from GitHub Releases." : updater.status)
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center).frame(minHeight: 34)
                HStack(spacing: 10) {
                    Button("Close", action: close)
                    if updater.available != nil {
                        Button(updater.downloading ? "Downloading…" : "Download Update") { updater.download() }
                            .buttonStyle(.borderedProminent).disabled(updater.downloading)
                    } else {
                        Button(updater.checking ? "Checking…" : "Check Now") { updater.check() }
                            .buttonStyle(.borderedProminent).disabled(updater.checking)
                    }
                }
                .controlSize(.large)
            }
            .padding(28)
        }
        .frame(width: 400, height: 290)
        .environment(\.colorScheme, .dark)
        .onAppear { if updater.status.isEmpty && !updater.checking { updater.check() } }
    }
}

enum UpdaterController {
    private static var win: NSWindow?

    static func show() {
        if win == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: UpdateSheetView(close: { win?.close() })))
            w.title = "Spindle updates"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isOpaque = false
            w.backgroundColor = .clear
            w.isReleasedWhenClosed = false
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
        Updater.shared.check()
    }
}
