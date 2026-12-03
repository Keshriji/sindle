import SwiftUI
import AVKit
import AVFoundation
import AppKit

// Video: a lock-screen lyric style that plays a bundled video looped as the full-screen
// backdrop, with the chosen lyric stage drawn over it.

enum LockVideoResource {
    /// The bundled loop, looked up by hand on purpose: SwiftPM's generated `Bundle.module` calls
    /// `fatalError` when the resource bundle is not next to the binary, and inside Spindle.app the
    /// bundle lives in Contents/Resources — so touching `Bundle.module` there quit the whole app the
    /// moment the Video lock style was drawn. Here a missing file is just a missing file.
    static let resolved: URL? = {
        let file = "LockVideo", ext = "mp4"
        var roots: [URL] = []
        if let r = Bundle.main.resourceURL { roots.append(r) }        // Spindle.app/Contents/Resources
        roots.append(Bundle.main.bundleURL)                           // bare `swift build` output
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() { roots.append(exe) }
        for root in roots {
            if let u = Bundle(url: root.appendingPathComponent("Spindle_Spindle.bundle"))?
                .url(forResource: file, withExtension: ext, subdirectory: "Resources") { return u }
            let flat = root.appendingPathComponent("\(file).\(ext)")
            if FileManager.default.fileExists(atPath: flat.path) { return flat }
        }
        return nil
    }()

    static func url() -> URL? { resolved }
}

final class VideoBackdropPlayer: ObservableObject {
    let player: AVQueuePlayer
    private var looper: AVPlayerLooper?

    init() {
        if let url = LockVideoResource.url() {
            let item = AVPlayerItem(url: url)
            let queue = AVQueuePlayer(playerItem: item)
            queue.isMuted = true
            queue.automaticallyWaitsToMinimizeStalling = false
            looper = AVPlayerLooper(player: queue, templateItem: item)
            player = queue
            player.play()
        } else {
            player = AVQueuePlayer()
        }
    }
}

struct VideoBackdrop: View {
    let audio: AudioLevel
    @StateObject private var holder = VideoBackdropPlayer()

    var body: some View {
        ZStack {
            Color.black
            if LockVideoResource.url() != nil {
                VideoLayerView(player: holder.player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .onAppear { holder.player.play() }
    }
}

final class VideoLayerNSView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = playerLayer
        playerLayer.videoGravity = .resizeAspectFill
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}

struct VideoLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = VideoLayerNSView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let v = nsView as? VideoLayerNSView {
            v.playerLayer.player = player
            v.playerLayer.frame = v.bounds
        }
    }
}
