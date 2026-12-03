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
    let player: AVPlayer
    init() {
        if let url = LockVideoResource.url() {
            let item = AVPlayerItem(url: url)
            player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
            player.play()
        } else {
            player = AVPlayer()
        }
    }
}

struct VideoBackdrop: View {
    let audio: AudioLevel
    @StateObject private var holder = VideoBackdropPlayer()

    var body: some View {
        ZStack {
            Color.black
            VideoLayerView(player: holder.player)
        }
        .ignoresSafeArea()
    }
}

struct VideoLayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        view.wantsLayer = true
        view.layer = layer
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView.layer as? AVPlayerLayer)?.player = player
    }
}
