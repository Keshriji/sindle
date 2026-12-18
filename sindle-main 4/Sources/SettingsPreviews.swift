import SwiftUI
import AppKit

// MARK: - sample playback for the previews

/// A private player, lyric list and audio meter for the previews in Settings. The previews never touch the real player or the
/// real lock screen: they play a loop of sample synced lyrics (with the current song's title and cover when something is playing).
@MainActor
final class PreviewRig: ObservableObject {
    let player = NowPlaying()
    let lyrics = LyricsStore()
    let audio = AudioLevel()
    private var timer: Timer?
    private var started = Date()
    private var real: Track?
    private let cycle: Double

    static let sample: [LyricLine] = {
        let words = ["Every word arrives on time", "Stay until the morning", "Hold the night a little longer",
                     "Let the quiet turn to gold", "We were never in a hurry", "Say it slow and say it twice",
                     "Light is falling on the floor", "Take it all and let it ring"]
        return words.enumerated().map { LyricLine(t: Double($0.offset) * 3.6, s: $0.element) }
    }()

    init() {
        cycle = (Self.sample.last?.t ?? 0) + 5
        lyrics.lines = Self.sample
    }

    func start(real: Track?) {
        self.real = real
        started = Date()
        tick()
        timer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        t.tolerance = 0.2                                  // lets macOS batch the wake-up
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Releases the timer when the preview leaves the screen.
    func stop() { timer?.invalidate(); timer = nil }

    func update(real: Track?) { self.real = real; tick() }

    private func tick() {
        var t = Track()
        t.title = (real?.title.isEmpty == false) ? real!.title : "Euphoria"
        t.artist = (real?.artist.isEmpty == false) ? real!.artist : "Sample Artist"
        t.artworkURL = real?.artworkURL
        t.position = Date().timeIntervalSince(started).truncatingRemainder(dividingBy: cycle)
        t.duration = cycle
        t.source = "Preview"
        t.polledAt = Date()
        t.isPlaying = true
        player.track = t
    }
}

// MARK: - the lock screen, live

/// The real lock-screen view, scaled into Settings. Every control that changes it (record, cover, lyrics, style, background,
/// colours, clock, glass, sounds off the screen) shows here at once.
struct LockLivePreview: View {
    var forced: LockMode?
    var realTrack: Track?
    @StateObject private var rig = PreviewRig()

    var body: some View {
        LockScreenView(player: rig.player, lyrics: rig.lyrics, audio: rig.audio, forcedMode: forced)
            .allowsHitTesting(false)
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
            .onAppear { rig.start(real: realTrack) }
            .onDisappear { rig.stop() }
            .onChange(of: realTrack?.title) { _, _ in rig.update(real: realTrack) }
            .accessibilityLabel("Live preview of the lock screen")
    }
}

// MARK: - the island, drawn from the current settings

/// A small mock of the island (closed, or open as the compact player or the wide dashboard), driven by the real settings.
struct IslandMock: View {
    var open = true
    var big = false
    var glass = false
    var record = false
    var floating = false
    var scale = 1.0
    var heart = true
    var url: URL?
    var playing = true

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.32, green: 0.26, blue: 0.5), Color(red: 0.12, green: 0.14, blue: 0.26)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Capsule().fill(Color.black).frame(width: 34, height: 6).offset(y: -3)      // the camera notch
            island
                .scaleEffect(scale, anchor: .top)
                .offset(y: floating ? 10 : 0)
        }
        .clipped()
    }

    private var w: CGFloat { open ? (big ? 150 : 104) : 56 }
    private var h: CGFloat { open ? (big ? 62 : 40) : 12 }
    private var shape: AnyShape {
        floating ? AnyShape(RoundedRectangle(cornerRadius: open ? 14 : 6, style: .continuous))
                 : AnyShape(UnevenRoundedRectangle(bottomLeadingRadius: open ? 14 : 6, bottomTrailingRadius: open ? 14 : 6))
    }

    private var island: some View {
        ZStack {
            if glass {
                shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                shape.fill(Color.black.opacity(0.35))
                shape.stroke(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            } else {
                shape.fill(Color.black)
                shape.stroke(Color.white.opacity(0.10), lineWidth: 0.6)
            }
            if open { content.padding(.horizontal, 7).padding(.vertical, 5) }
        }
        .frame(width: w, height: h)
        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
    }

    private var art: some View {
        Group {
            if record { MiniVinyl(url: url, size: big ? 34 : 24, playing: playing) }
            else {
                AsyncImage(url: url) { phase in
    switch phase {
    case .success(let image): image.resizable().scaledToFill()
    default: Color(white: 0.3)
    }
}
                    .frame(width: big ? 36 : 26, height: big ? 36 : 26).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
        }
    }

    private var content: some View {
        HStack(spacing: 6) {
            art
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(.white.opacity(0.9)).frame(width: 34, height: 3)
                Capsule().fill(.white.opacity(0.4)).frame(width: 24, height: 2.5)
                HStack(spacing: 4) {
                    if heart { Image(systemName: "heart").font(.system(size: 5)) }
                    Image(systemName: "backward.fill").font(.system(size: 5))
                    Image(systemName: "pause.fill").font(.system(size: 6))
                    Image(systemName: "forward.fill").font(.system(size: 5))
                }
                .foregroundStyle(.white.opacity(0.85))
            }
            if big {
                Spacer(minLength: 0)
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.14)).frame(width: 30, height: 14)
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.14)).frame(width: 30, height: 14)
                }
            }
        }
    }
}

// MARK: - beat glow, live

/// The real Beat Glow drawing on a miniature screen: thickness, brightness, softness, motion, colour and style all show.
struct GlowLivePreview: View {
    @ObservedObject var player: NowPlaying
    @StateObject private var rig = PreviewRig()

    var body: some View {
        let ref = CGSize(width: 1440, height: 900)
        GeometryReader { geo in
            let k = geo.size.width / ref.width
            ZStack {
                LinearGradient(colors: [Color(white: 0.10), Color(white: 0.03)], startPoint: .top, endPoint: .bottom)
                Capsule().fill(.black).frame(width: 34, height: 6).frame(maxHeight: .infinity, alignment: .top)
                GlowView(player: player, audio: rig.audio, preview: true)
                    .frame(width: ref.width, height: ref.height)
                    .scaleEffect(k, anchor: .topLeading)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
            }
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .accessibilityLabel("Live preview of Beat Glow")
    }
}

// MARK: - desktop styles, live

/// One desktop widget style drawn by the real widget view, scaled down. It follows the real player, so the record turns when music plays.
struct DesktopStyleMini: View {
    let style: Int
    @ObservedObject var player: NowPlaying
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.20), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            DesktopWidgetView(player: player, forcedStyle: style)
                .frame(width: 220, height: 220)
                .scaleEffect(0.30)
                .frame(width: 66, height: 66)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - headphones

struct HeadphoneTile: View {
    let symbol: String
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.18), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.white)
                .rotation3DEffect(.degrees(-14), axis: (x: 0, y: 1, z: 0))
        }
    }
}

// MARK: - equaliser, live

/// The island's equaliser bars exactly as the Sound settings describe them (count, style, colour, sensitivity), on a demo pattern.
struct EqLivePreview: View {
    @ObservedObject var s = SettingsStore.shared
    @StateObject private var rig = PreviewRig()
    var body: some View {
        EqualizerBars(audio: rig.audio, playing: true, count: s.eqBars, rainbow: s.eqColorMode == 1, gain: s.eqSensitivity,
                      maxHeight: 40, barWidth: 8, gap: 5, pixel: s.eqStyle == 1)
            .frame(maxWidth: .infinity).frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black))
    }
}
