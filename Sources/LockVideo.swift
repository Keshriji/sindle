import SwiftUI
import AVKit
import AVFoundation
import AppKit

// Video: a lock-screen lyric style that plays a bundled video looped as the full-screen
// backdrop, with the chosen lyric stage drawn over it.

enum LockVideoResource {
    static func url() -> URL? {
        if let u = Bundle.main.url(forResource: "LockVideo", withExtension: "mp4") { return u }
        if let u = Bundle.module.url(forResource: "LockVideo", withExtension: "mp4", subdirectory: "Resources") { return u }
        if let u = Bundle.module.url(forResource: "LockVideo", withExtension: "mp4") { return u }
        return nil
    }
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
