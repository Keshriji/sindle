import SwiftUI
import AppKit

/// Checks the public latest-build release and downloads its DMG. The build is signed and notarised by
/// the same workflow, so opening the downloaded image is enough to install it.
final class Updater: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = Updater()

    @Published var status = ""
    @Published var available: String?
    @Published var downloading = false

    private var task: URLSessionDownloadTask?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    private let api = URL(string: "https://api.github.com/repos/Keshriji/sindle/releases/tags/latest-build")!

    func check() {
        status = "Checking…"
        var req = URLRequest(url: api)
        req.setValue("Spindle/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data,
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let assets = j["assets"] as? [[String: Any]],
                  let dmg = assets.first(where: { ($0["name"] as? String) == "Spindle.dmg" }),
                  let url = dmg["browser_download_url"] as? String,
                  let remote = Self.releaseDownloadURL(url) else {
                DispatchQueue.main.async { self.status = "Couldn't check for updates" }
                return
            }
            let when = (j["published_at"] as? String) ?? ""
            DispatchQueue.main.async {
                self.available = remote.absoluteString
                self.status = when.isEmpty ? "A new build is available" : "Build from \(when.prefix(10))"
            }
        }.resume()
    }

    /// Only our own GitHub release download link is accepted from the release JSON.
    private static func releaseDownloadURL(_ raw: String) -> URL? {
        guard let u = URL(string: raw), u.scheme?.lowercased() == "https",
              u.host?.lowercased() == "github.com",
              u.path.hasPrefix("/Keshriji/sindle/releases/download/") else { return nil }
        return u
    }

    func download() {
        guard let s = available, let url = Self.releaseDownloadURL(s), !downloading else { return }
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

    /// The Team ID of the certificate that signs Spindle builds. A downloaded DMG must carry a
    /// valid signature from this team before the app opens it.
    private static let teamID = "TSVFXJA3GQ"

    /// Checks the DMG code signature and team with the system `codesign` tool.
    private static func verify(_ url: URL) -> Bool {
        let req = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path + "/"
        guard url.isFileURL, url.standardizedFileURL.path.hasPrefix(tmp) else { return false }
        // size cap
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size > 200_000_000 { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["--verify", "--strict", "--deep", "-R=\(req)", url.path]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return false }
        // notarization check
        let sp = Process()
        sp.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        sp.arguments = ["-a", "-t", "open", "--context", "context:primary-signature", url.path]
        sp.standardOutput = Pipe()
        sp.standardError = Pipe()
        do { try sp.run() } catch { return false }
        sp.waitUntilExit()
        return sp.terminationStatus == 0
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("Spindle-\(Int(Date().timeIntervalSince1970)).dmg")
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.moveItem(at: location, to: dest)
        DispatchQueue.global(qos: .utility).async {
            let trusted = Self.verify(dest)
            DispatchQueue.main.async {
                self.downloading = false
                if trusted {
                    self.status = "Downloaded"
                    NSWorkspace.shared.open(dest)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                    self.status = "Download failed: the update is not signed by Spindle"
                }
            }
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

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.circle").font(.system(size: 30)).foregroundStyle(.tint)
            Text("Spindle updates").font(.title3.bold())
            Text(updater.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Button("Check again") { updater.check() }
                Button("Download") { updater.download() }
                    .disabled(updater.available == nil || updater.downloading)
                Button("Close", action: close)
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear { if updater.status.isEmpty { updater.check() } }
    }
}

enum UpdaterController {
    private static var win: NSWindow?

    static func show() {
        if win == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: UpdateSheetView(close: { win?.close() })))
            w.title = "Spindle updates"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }
}
