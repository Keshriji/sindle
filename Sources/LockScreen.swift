import SwiftUI
import AppKit
import Foundation

/// The three lock-screen looks, in the order Needle moves through them.
enum LockMode: Int, CaseIterable {
    case record, cover, lyrics
}

/// Needle's lock layout in its own units: every x, y and size is a percentage of the screen width
/// (1 unit = 1% of the width), exactly like the lock screen demo on needlemac.com. That keeps the
/// record under the clock, the card below it, and the cover/lyrics split the same on every screen.
struct LockMetrics {
    let size: CGSize
    var playerScale: CGFloat = 1.0
    var u: CGFloat { size.width / 100 }
    /// Unit inside the player card once the Size slider is applied.
    var pu: CGFloat { u * playerScale }

    init(size: CGSize, playerScale: CGFloat = 1.0) {
        self.size = size
        self.playerScale = playerScale
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
    }

    /// Pivot for the Size slider: the record/cover/card cluster grows and shrinks together so their slots stay aligned.
    func anchor(_ m: LockMode) -> CGPoint {
        switch m {
        case .record: return CGPoint(x: 50.0 * u, y: 40.5 * u)
        case .cover:  return CGPoint(x: 50.0 * u, y: 39.0 * u)
        case .lyrics: return CGPoint(x: 26.6 * u, y: 43.0 * u)
        }
    }

    func scaled(_ r: CGRect, _ m: LockMode) -> CGRect {
        guard playerScale != 1.0 else { return r }
        let a = anchor(m)
        let w = r.width * playerScale, h = r.height * playerScale
        return CGRect(x: a.x + (r.minX - a.x) * playerScale,
                      y: a.y + (r.minY - a.y) * playerScale,
                      width: w, height: h)
    }

    func record(_ m: LockMode) -> CGRect {
        let base: CGRect
        switch m {
        case .record: base = rect(44.9, 29.9, 10.2, 10.2)
        case .cover:  base = rect(40.6, 44.8, 3.0, 3.0)
        case .lyrics: base = rect(18.4, 47.6, 2.7, 2.7)
        }
        return scaled(base, m)
    }

    func cover(_ m: LockMode) -> CGRect {
        let base: CGRect
        switch m {
        case .record: base = rect(40.2, 42.9, 3.2, 3.2)
        case .cover:  base = rect(40.7, 23.2, 18.6, 18.6)
        case .lyrics: base = rect(13.7, 19.6, 25.8, 25.8)
        }
        return scaled(base, m)
    }

    func card(_ m: LockMode) -> CGRect {
        let base: CGRect
        switch m {
        case .record: base = rect(39.3, 42.2, 21.3, 8.0)
        case .cover:  base = rect(39.7, 44.0, 20.5, 7.8)
        case .lyrics: base = rect(17.6, 47.0, 18.0, 7.2)
        }
        return scaled(base, m)
    }

    func lyrics(_ m: LockMode) -> CGRect { rect(51.4, 19.6, 27.0, 34.0) }

    func coverRadius(_ m: LockMode) -> CGFloat {
        switch m {
        case .record: return 0.4 * pu
        case .cover:  return 1.4 * pu
        case .lyrics: return 1.5 * pu
        }
    }

    func paddings(_ m: LockMode) -> (top: CGFloat, side: CGFloat, bottom: CGFloat) {
        if m == .lyrics { return (0.6 * pu, 0.8 * pu, 0.65 * pu) }
        return (0.75 * pu, 0.85 * pu, 0.8 * pu)
    }

    func slot(_ m: LockMode) -> CGFloat { m == .lyrics ? 2.7 * pu : 3.2 * pu }

    func controlsCenter(_ m: LockMode) -> CGPoint {
        let c = card(m)
        let p = paddings(m)
        return CGPoint(x: c.midX, y: c.maxY - p.bottom - 0.65 * pu)
    }

    /// The tappable strip of the progress bar, in the same coordinates as `card`.
    func progressRect(_ m: LockMode) -> CGRect {
        let c = card(m), p = paddings(m)
        let inner = c.height - p.top - p.bottom
        let gap = max(0, (inner - slot(m) - 0.9 * pu - 1.3 * pu) / 2)
        let y = c.minY + p.top + slot(m) + gap
        let x0 = c.minX + p.side + 2.1 * pu + 0.55 * pu
        let x1 = c.maxX - p.side - 2.1 * pu - 0.55 * pu
        return CGRect(x: x0, y: y, width: max(1, x1 - x0), height: 0.9 * pu)
    }

    func controlCenters(_ m: LockMode) -> [CGPoint] {
        let c = controlsCenter(m)
        let gap = 3.6 * pu
        return [CGPoint(x: c.x - gap, y: c.y), c, CGPoint(x: c.x + gap, y: c.y)]
    }
}

/// A hit on the art or card while the Mac is locked. The panel itself is click-through, so the
/// controller watches mouse-downs globally and converts them with the same metrics the view uses.
enum LockHit { case advance, previous, playpause, next, none }

func lockHit(_ p: CGPoint, _ m: LockMetrics, _ mode: LockMode, controls: Bool) -> LockHit {
    if controls {
        let centers = m.controlCenters(mode)
        let r = 2.0 * m.u
        for (i, c) in centers.enumerated() where abs(p.x - c.x) <= r && abs(p.y - c.y) <= r {
            switch i {
            case 0: return .previous
            case 1: return .playpause
            default: return .next
            }
        }
    }
    if m.cover(mode).insetBy(dx: -8, dy: -8).contains(p) { return .advance }
    if mode == .record, m.record(mode).insetBy(dx: -8, dy: -8).contains(p) { return .advance }
    let card = m.card(mode)
    if card.contains(p), p.y < card.minY + card.height * 0.55 { return .advance }
    return .none
}

// MARK: - screen

struct LockScreenView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    let audio: AudioLevel
    var isPreview: Bool = false
    var forceClock: Bool = false
    var forceLyrics: Bool = false
    var onClosePreview: (() -> Void)? = nil

    @ObservedObject var s = SettingsStore.shared
    @State private var tint = Color.white
    @State private var palette: AlbumPalette = .fallback
    @State private var burst = 0

    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel,
         isPreview: Bool = false, forceClock: Bool = false, forceLyrics: Bool = false,
         onClosePreview: (() -> Void)? = nil) {
        self.player = player
        self.lyrics = lyrics
        self.audio = audio
        self.isPreview = isPreview
        self.forceClock = forceClock
        self.forceLyrics = forceLyrics
        self.onClosePreview = onClosePreview
    }

    private var mode: LockMode { forceLyrics ? .lyrics : (LockMode(rawValue: s.lockStage) ?? .lyrics) }
    private var track: Track? { player.track }
    private var playing: Bool { track?.isPlaying ?? false }
    private var lineIndex: Int? { lyrics.index(at: lockLivePos(track)) }
    private var showClock: Bool { s.lockClockOn && (isPreview || forceClock || s.lockClockOnLock) }
    private var pausedArt: Bool { s.lockPauseFade && track != nil && !playing }

    var body: some View {
        GeometryReader { geo in
            let m = LockMetrics(size: geo.size, playerScale: CGFloat(s.lockPlayerScale))
            let mode = self.mode
            let full = fullStage(mode)
            let mistOrLensClear = mode == .lyrics
                && ((s.lyricStyle == 5 && !s.lockCardOnMist)
                    || (s.lyricStyle == SettingsStore.ExtraLyricStyle.lens.rawValue && !s.lockCardOnLens))
            let clear = mistOrLensClear || (forceLyrics
                ? (full && s.lyricStyle != 5 && s.lyricStyle != SettingsStore.ExtraLyricStyle.lens.rawValue
                   && s.lockHideCardOnFull && !s.lockCardOnFull)
                : s.stageClear)
            ZStack(alignment: .topLeading) {
                backdrop(m, mode, full)
                    .contentShape(Rectangle())
                    .onTapGesture { if full { advance() } }

                cover(m, mode).opacity(full ? 0 : 1)
                lyricsColumn(m, mode).opacity(full ? 0 : 1).zIndex(1)
                if full { stage(m).zIndex(2).allowsHitTesting(false) }

                if showClock {
                    LockClockView(baseSize: m.u * 6.2)
                        .frame(width: geo.size.width * 0.8)
                        .offset(x: geo.size.width * 0.1, y: geo.size.height * 0.085)
                        .allowsHitTesting(false)
                        .zIndex(4)
                        .transition(.opacity)
                }

                if s.glowOn && s.glowOnLock && !isPreview {
                    LockBeatGlow(audio: audio, tint: tint, playing: playing).zIndex(5)
                }

                card(m, mode)
                    .opacity(clear ? 0 : 1)
                    .animation(.easeOut(duration: 0.5), value: clear)
                    .zIndex(10)
                record(m, mode)
                    .opacity(clear ? 0 : 1)
                    .animation(.easeOut(duration: 0.5), value: clear)
                    .zIndex(11)

                if isPreview, let onClosePreview {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            Button { advance() } label: {
                                Label("Next look", systemImage: "arrow.right.circle.fill").font(.system(size: 12, weight: .medium))
                            }.buttonStyle(.plain)
                            Text("·").foregroundStyle(.white.opacity(0.4))
                            Button(action: onClosePreview) {
                                Label("Close preview (Esc)", systemImage: "xmark.circle.fill").font(.system(size: 12, weight: .medium))
                            }.buttonStyle(.plain)
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
                        .padding(.bottom, 28)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .zIndex(20)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .task(id: track?.artworkURL) {
            let p = await CoverLoader.palette(for: track?.artworkURL)
            withAnimation(.easeInOut(duration: 0.8)) { tint = p.tint; palette = p }
        }
        .onChange(of: lineIndex) { _, _ in burst += 1 }
    }

    private func fullStage(_ mode: LockMode) -> Bool {
        mode == .lyrics && s.isFullScreenLyricStyle
    }

    /// The network wants a lighter, creamier tone than the huge words do: the cover colour mixed with white.
    private func graphColour(_ i: Int) -> Color {
        let base = wordColour(i)
        guard s.lyricColorMode == 1 else { return base }
        let a: NSColor = NSColor(base).usingColorSpace(.sRGB) ?? NSColor.white
        return Color(nsColor: a.blended(withFraction: 0.5, of: NSColor.white) ?? a)
    }

    private func wordColour(_ i: Int) -> Color {
        if s.lyricBackground == 2 && s.lyricColorMode == 0 { return Color(white: 0.12) }
        return lyricColour(s.lyricColorMode, tint: tint, custom: Color(red: s.lyricR, green: s.lyricG, blue: s.lyricB), index: i)
    }

    @ViewBuilder
    private func stage(_ m: LockMetrics) -> some View {
        let style = s.lyricStyle
        if let effect = WordEffect.fromLyricStyle(style) {
            EffectWordStage(effect: effect, lines: lyrics.lines,
                            livePosition: { lockLivePos(track) }, size: m.size, colourFor: wordColour)
                .frame(width: m.size.width, height: m.size.height)
        } else if style == SettingsStore.ExtraLyricStyle.bloom.rawValue {
            BloomStage(lines: lyrics.lines, livePosition: { lockLivePos(track) },
                       size: m.size, colourFor: wordColour)
                .frame(width: m.size.width, height: m.size.height)
        } else if style == SettingsStore.ExtraLyricStyle.water.rawValue {
            WaterLyricStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if style == SettingsStore.ExtraLyricStyle.wave.rawValue {
            WaveLinesStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size, fullScreen: true)
        } else if style == SettingsStore.ExtraLyricStyle.lens.rawValue {
            LensStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if style == 5 {
            MistStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if style == 4 || style == 1 {
            ZStack {
                if s.constellationBehind {
                    ConstellationGraph(lyrics: lyrics, track: track, audio: audio, colourFor: wordColour, dim: true)
                }
                if style == 4 {
                    AuraDrum(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                } else {
                    BigWordStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                }
            }
            .frame(width: m.size.width, height: m.size.height)
        } else {
            ConstellationGraph(lyrics: lyrics, track: track, audio: audio, colourFor: graphColour)
                .frame(width: m.size.width, height: m.size.height)
        }
    }

    @ViewBuilder
    private func backdrop(_ m: LockMetrics, _ mode: LockMode, _ full: Bool) -> some View {
        if full {
            fullBackdrop(m)
                .frame(width: m.size.width, height: m.size.height)
        } else {
            // Record stage defaults to the Mac's own lock wallpaper so its clock and wallpaper still read naturally;
            // Cover and split-lyrics stages wash the screen in the album's colours (or the chosen background).
            let chosen = (mode == .record && s.lockBackground == 1) ? 0 : s.lockBackground
            AlbumBackdrop(url: track?.artworkURL, audio: audio, palette: palette,
                          mode: chosen, blur: s.lockBgBlur, saturation: s.lockBgSaturation,
                          dim: mode == .record ? s.lockDim * 0.35 : 0.24 + s.lockDim * 0.32,
                          beat: s.lockBgBeat, playing: playing, stars: s.starsOn && mode == .lyrics)
                .frame(width: m.size.width, height: m.size.height)
                .animation(.easeInOut(duration: 0.9), value: mode)
        }
    }

    @ViewBuilder
    private func fullBackdrop(_ m: LockMetrics) -> some View {
        let style = s.lyricStyle
        switch s.lyricBackground {
        case 0: // Black
            AlbumBackdrop(url: nil, audio: audio, palette: palette, mode: 4, dim: 0)
        case 2: // White
            AlbumBackdrop(url: nil, audio: audio, palette: palette, mode: 5, dim: 0)
        case 3: // Aura
            AlbumBackdrop(url: track?.artworkURL, audio: audio, palette: palette, mode: 3, dim: s.lockDim * 0.4, playing: playing)
        case 4: // Live scene behind the words
            LiveWallpaperScene(url: track?.artworkURL, style: s.liveWallpaperStyle, audio: audio,
                               palette: palette, reaction: s.liveReaction, speed: s.liveSpeed)
        default:
            signatureBackdrop(style)
        }
    }

    @ViewBuilder
    private func signatureBackdrop(_ style: Int) -> some View {
        if WordEffect.fromLyricStyle(style) != nil {
            WordBackdrop(url: track?.artworkURL, audio: audio, tint: tint)
        } else if style == SettingsStore.ExtraLyricStyle.bloom.rawValue {
            BloomBackdrop(url: track?.artworkURL, tint: tint, audio: audio,
                          lines: lyrics.lines, livePosition: { lockLivePos(track) })
        } else if style == SettingsStore.ExtraLyricStyle.water.rawValue {
            WaterBackdrop(url: track?.artworkURL, tint: tint, audio: audio)
        } else if style == SettingsStore.ExtraLyricStyle.wave.rawValue {
            AlbumBackdrop(url: track?.artworkURL, audio: audio, palette: palette, mode: 1,
                          blur: max(0.6, s.lockBgBlur), saturation: 1.3, dim: 0.55, playing: playing, stars: s.starsOn)
        } else if style == SettingsStore.ExtraLyricStyle.lens.rawValue {
            LensBackdrop(url: track?.artworkURL, audio: audio)
        } else if style == 5 {
            MistBackdrop(url: track?.artworkURL, tint: tint, audio: audio, amount: s.mistFog, lyrics: lyrics, track: track)
        } else if style == 4 {
            AuraBackdrop(url: track?.artworkURL, tint: tint, audio: audio)
        } else if style == 1 {
            BigWordsBackdrop(url: track?.artworkURL)
        } else {
            SmokyBackdrop(url: track?.artworkURL, audio: audio, tint: tint)
        }
    }

    private func card(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let r = m.card(mode)
        return LockCard(player: player, size: r.size, u: m.pu, mode: mode,
                        titleOn: s.lockTitleOn, controlsOn: s.lockControlsOn,
                        onAdvance: { advance() })
            .offset(x: r.minX, y: r.minY)
            .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8), value: mode)
            .animation(.spring(response: 0.45, dampingFraction: 0.82), value: s.lockPlayerScale)
    }

    @ViewBuilder
    private func record(_ m: LockMetrics, _ mode: LockMode) -> some View {
        if mode == .record || s.lockRecordOn {
            let r = recordRect(m, mode)
            SpinningRecord(url: track?.artworkURL, size: r.width, playing: playing)
                .shadow(color: .black.opacity(0.4), radius: 0.8 * m.pu, y: 0.4 * m.pu)
                .offset(x: r.minX, y: r.minY)
                .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8), value: mode)
                .onTapGesture { advance() }
        }
    }

    private func recordRect(_ m: LockMetrics, _ mode: LockMode) -> CGRect {
        let base = m.record(mode)
        guard mode == .record else { return base }
        let scale = min(max(CGFloat(s.lockRecordSize / 160), 0.6), 1.4)
        let w = base.width * scale
        let h = base.height * scale
        return CGRect(x: base.midX - w / 2, y: base.midY - h / 2, width: w, height: h)
    }

    private func cover(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let r = m.cover(mode)
        let radius = m.coverRadius(mode)
        return CoverArt(url: track?.artworkURL)
            .frame(width: r.width, height: r.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .scaleEffect(pausedArt ? 0.94 : 1.0)
            .opacity(pausedArt ? 0.78 : 1.0)
            .saturation(pausedArt ? 0.75 : 1.0)
            .shadow(color: .black.opacity(mode == .record ? 0.2 : 0.35),
                    radius: mode == .record ? 0.2 * m.pu : 1.4 * m.pu,
                    y: 0.4 * m.pu)
            .offset(x: r.minX, y: r.minY)
            .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8), value: mode)
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: pausedArt)
            .contentShape(Rectangle())
            .onTapGesture { advance() }
    }

    private func lyricsColumn(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let r = m.lyrics(mode)
        return LockScreenLyrics(lyrics: lyrics, track: track, size: r.size, u: m.u,
                                style: s.lyricStyle, tint: tint, colorMode: s.lyricColorMode,
                                custom: Color(red: s.lyricR, green: s.lyricG, blue: s.lyricB),
                                nextOn: s.lockNextLineOn, scatter: s.lyricScatter, burst: burst)
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
            .opacity(mode == .lyrics ? 1 : 0)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.5).delay(mode == .lyrics ? 0.25 : 0), value: mode)
    }

    private func advance() {
        let next = LockMode(rawValue: (mode.rawValue + 1) % 3) ?? .record
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8)) {
            s.lockStage = next.rawValue
        }
    }
}

// MARK: - card

struct LockCard: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject private var s = SettingsStore.shared
    let size: CGSize
    let u: CGFloat
    let mode: LockMode
    let titleOn: Bool
    let controlsOn: Bool
    var onAdvance: () -> Void

    private var track: Track? { player.track }
    private var pad: (top: CGFloat, side: CGFloat, bottom: CGFloat) {
        if mode == .lyrics { return (0.6 * u, 0.8 * u, 0.65 * u) }
        return (0.75 * u, 0.85 * u, 0.8 * u)
    }
    private var slot: CGFloat { mode == .lyrics ? 2.7 * u : 3.2 * u }
    /// Where the song is at `date`: the last reading plus the time since it, so the bar and the clock keep moving
    /// between the once-a-second reads instead of stepping.
    private func livePosition(_ date: Date) -> Double {
        guard let t = track else { return 0 }
        let since: Double = t.isPlaying ? max(0, date.timeIntervalSince(t.polledAt)) : 0
        return min(t.duration, t.position + since)
    }
    private func progress(at date: Date) -> Double {
        guard let t = track, t.duration > 0 else { return 0 }
        return min(max(livePosition(date) / t.duration, 0), 1)
    }
    private var cardTitle: String {
        let title = track?.title ?? ""
        return title.isEmpty ? "Nothing playing" : title
    }
    private func elapsed(at date: Date) -> String { fmt(livePosition(date)) }
    private func remaining(at date: Date) -> String {
        "-" + fmt(max(0, (track?.duration ?? 0) - livePosition(date)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topRow.frame(height: slot)
            Spacer(minLength: 0)
            progressRow.frame(height: 0.9 * u)
            Spacer(minLength: 0)
            if controlsOn { controls.frame(height: 1.3 * u) }
        }
        .padding(EdgeInsets(top: pad.top, leading: pad.side, bottom: pad.bottom, trailing: pad.side))
        // With Opacity at 0 ("No Card") the song, bar and buttons sit directly on the picture with a soft shadow.
        .shadow(color: .black.opacity(s.lockCardOpacity < 0.2 ? 0.65 : 0.0),
                radius: s.lockCardOpacity < 0.2 ? 0.35 * u : 0, y: s.lockCardOpacity < 0.2 ? 1 : 0)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(cardBackground)
    }

    private var topRow: some View {
        HStack(spacing: 0.8 * u) {
            Color.clear.frame(width: slot, height: slot)
            if titleOn {
                VStack(alignment: .leading, spacing: 0.18 * u) {
                    Text(cardTitle)
                        .font(.system(size: 1.02 * u, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track?.artist ?? "")
                        .font(.system(size: 0.88 * u))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onAdvance() }
    }

    private var progressRow: some View {
        LockTimeline(every: 0.25) { tl in
            let frac: CGFloat = CGFloat(progress(at: tl.date))
            HStack(spacing: 0.55 * u) {
                Text(elapsed(at: tl.date)).frame(width: 2.1 * u, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(.white.opacity(0.92))
                            .frame(width: geo.size.width * frac)
                    }
                    .frame(height: 0.24 * u)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        guard let t = track, t.duration > 0 else { return }
                        player.seek(to: Double(min(max(v.location.x / max(geo.size.width, 1), 0), 1)) * t.duration)
                    })
                }
                .frame(height: 0.9 * u)
                Text(remaining(at: tl.date)).frame(width: 2.1 * u, alignment: .trailing)
            }
            .font(.system(size: 0.66 * u, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 0.2 * u) {
                button("backward.fill", "previous track")
                button(player.track?.isPlaying == true ? "pause.fill" : "play.fill", "playpause")
                button("forward.fill", "next track")
            }
            HStack {
                Spacer()
                Image(systemName: "airplayaudio")
                    .font(.system(size: 1.05 * u))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private func button(_ icon: String, _ cmd: String) -> some View {
        Button { player.send(cmd) } label: {
            Image(systemName: icon)
                .font(.system(size: 1.2 * u, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 3.4 * u, height: 3.4 * u)               // a generous target, not just the glyph
                .background(Circle().fill(.white.opacity(player.flash == cmd ? 0.22 : 0)))
                .contentShape(Circle())
                .scaleEffect(player.flash == cmd ? 0.84 : 1)
                .animation(.spring(response: 0.22, dampingFraction: 0.6), value: player.flash)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 1.3 * u, style: .continuous)
        Group {
            switch s.lockGlass {
            case 1: // Frosted
                shape.fill(Material.regular)
                    .overlay(shape.fill(Color.black.opacity(0.30)))
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.05)],
                                                       startPoint: .top, endPoint: .bottom)))
                    .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
            case 2: // Dark
                shape.fill(Color(white: 0.08).opacity(0.96))
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear],
                                                       startPoint: .top, endPoint: .center)))
                    .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
            default: // Liquid
                LiquidGlassBackground(shape: shape, frost: 0, darkness: 0.22)
            }
        }
        .opacity(s.lockCardOpacity)
        .shadow(color: .black.opacity(0.22 * s.lockCardOpacity), radius: 0.6 * u, y: 0.3 * u)
    }

    private func fmt(_ value: Double) -> String {
        let v = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", v / 60, v % 60)
    }
}

// MARK: - cover

struct CoverArt: View {
    let url: URL?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                CachedCover(url: url, placeholderOpacity: 0.20)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                LinearGradient(colors: [.clear, .white.opacity(0.13), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .blendMode(.screen)
                RadialGradient(colors: [.white.opacity(0.20), .clear],
                               center: .topLeading, startRadius: 0,
                               endRadius: max(geo.size.width, geo.size.height) * 0.8)
                    .blendMode(.screen)
                LinearGradient(colors: [.white.opacity(0.07), .clear],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.30))
                    .blendMode(.screen)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - record

struct SpinningRecord: View {
    let url: URL?
    let size: CGFloat
    let playing: Bool
    @State private var base = 0.0
    @State private var anchor = Date()

    var body: some View {
        LockTimeline(every: 1.0 / 30.0) { tl in
            let elapsed = tl.date.timeIntervalSince(anchor)
            let angle = playing ? (base + elapsed * 100).truncatingRemainder(dividingBy: 360) : base
            disc.rotationEffect(.degrees(angle))
        }
        .frame(width: size, height: size)
        .onChange(of: playing) { _, p in
            if p {
                anchor = Date()
            } else {
                base = (base + Date().timeIntervalSince(anchor) * 100).truncatingRemainder(dividingBy: 360)
            }
        }
    }

    private var disc: some View {
        ZStack {
            Circle().fill(Color(red: 0.055, green: 0.05, blue: 0.05))
            ForEach(0..<26, id: \.self) { i in
                Circle()
                    .stroke(Color.white.opacity(0.035), lineWidth: 0.5)
                    .frame(width: size * (0.32 + CGFloat(i) * 0.026))
            }
            Circle().fill(AngularGradient(colors: [.white.opacity(0.10), .clear, .white.opacity(0.05),
                                                   .clear, .white.opacity(0.10)], center: .center))
            CachedCover(url: url, maxSide: 400)
                .frame(width: size * 0.34, height: size * 0.34)
                .clipShape(Circle())
            Circle().fill(.black).frame(width: size * 0.045)
            Circle().stroke(.white.opacity(0.08), lineWidth: 0.8)
                .frame(width: max(0, size - 1), height: max(0, size - 1))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

// MARK: - lyrics column

struct LockScreenLyrics: View {
    @ObservedObject var lyrics: LyricsStore
    @ObservedObject private var s = SettingsStore.shared
    let track: Track?
    let size: CGSize
    let u: CGFloat
    let style: Int
    let tint: Color
    let colorMode: Int
    let custom: Color
    let nextOn: Bool
    let scatter: Double
    let burst: Int

    /// Where the song is right now: the last reading plus the time since, plus the timing offset from Settings.
    private var livePos: Double {
        guard let t = track else { return 0 }
        return t.position + (t.isPlaying ? Date().timeIntervalSince(t.polledAt) : 0) + SettingsStore.shared.lyricOffset
    }
    private var idx: Int? { track != nil ? lyrics.index(at: livePos) : nil }
    private var lineHeight: CGFloat { 1.78 * u * 1.22 + 2 * 1.15 * u }
    private var current: String { text(idx ?? -1) }

    var body: some View {
        LockTimeline(every: 0.1) { _ in content }
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private var content: some View {
        Group {
            if lyrics.lines.isEmpty {
                Text("No synced lyrics found")
                    .font(.system(size: 1.4 * u, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch style {
                case 1, 5, 14, 17: bigWords
                case 2: lens
                case 3: terminal
                case 4: aura
                case 15, 16:
                    WaveLinesStage(lyrics: lyrics, track: track,
                                   colourFor: { i in lyricColour(colorMode, tint: tint, custom: custom, index: i) },
                                   size: size, fullScreen: false)
                case 6...13:
                    if let effect = WordEffect.fromLyricStyle(style) {
                        EffectWordStage(effect: effect, lines: lyrics.lines,
                                        livePosition: { livePos }, size: size,
                                        colourFor: { i in lyricColour(colorMode, tint: tint, custom: custom, index: i) })
                    } else {
                        stars
                    }
                default: stars
                }
            }
        }
    }

    private func text(_ i: Int) -> String {
        guard i >= 0, i < lyrics.lines.count else { return "" }
        return lyrics.lines[i].s
    }

    private var onLight: Bool { s.lyricBackground == 2 }

    private var currentColour: Color {
        if onLight && colorMode == 0 { return Color(white: 0.10) }
        return lyricColour(colorMode, tint: tint, custom: custom, index: idx ?? 0)
    }

    private func colour(_ i: Int) -> Color {
        if let idx, i == idx { return currentColour }
        return onLight ? Color.black.opacity(nextOn ? 0.42 : 0.15) : .white.opacity(nextOn ? 0.36 : 0.12)
    }

    private var progress: Double {
        guard let t = track, let i = idx, i < lyrics.lines.count else { return 0 }
        let start = lyrics.lines[i].t
        let end = i + 1 < lyrics.lines.count ? lyrics.lines[i + 1].t : start + 4
        return max(0, min(0.999, (livePos - start) / max(end - start, 0.5)))
    }

    private var stars: some View {
        ZStack {
            scrolling
            LockBurst(u: u).id(burst).allowsHitTesting(false)
        }
        .mask(LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.16),
            .init(color: .black, location: 0.84),
            .init(color: .clear, location: 1)
        ], startPoint: .top, endPoint: .bottom))
    }

    private var scrolling: some View {
        VStack(spacing: 0) {
            ForEach(lyrics.lines.indices, id: \.self) { i in
                Text(text(i).isEmpty ? "♪" : text(i))
                    .font(.system(size: 1.78 * u, weight: .bold))
                    .foregroundStyle(colour(i))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(width: size.width, height: lineHeight, alignment: .leading)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .offset(y: size.height / 2 - (CGFloat(idx ?? 0) * lineHeight + lineHeight / 2))
        .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.9), value: idx)
    }

    private var bigWords: some View {
        let words = current.split(separator: " ").map(String.init)
        let k = words.isEmpty ? 0 : min(words.count - 1, Int(progress * Double(words.count)))
        let word = words.isEmpty ? "♪" : words[k]
        return Text(word)
            .font(.system(size: 4.2 * u, weight: .black, design: .rounded))
            .foregroundStyle(currentColour)
            .shadow(color: .white.opacity(0.35), radius: 1.2 * u)
            .lineLimit(2)
            .minimumScaleFactor(0.3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .offset(x: CGFloat((k * 73) % 100 - 50) * CGFloat(scatter) * 0.12 * u,
                    y: CGFloat((k * 41) % 100 - 50) * CGFloat(scatter) * 0.05 * u)
            .id((idx ?? -1) * 1000 + k)
            .transition(.asymmetric(insertion: .scale(scale: 1.25).combined(with: .opacity), removal: .opacity))
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: k)
    }

    private var lens: some View {
        VStack(spacing: 0.7 * u) {
            ForEach(-2...2, id: \.self) { d in
                Text(text((idx ?? -1) + d).isEmpty ? " " : text((idx ?? -1) + d))
                    .font(.system(size: (d == 0 ? 3.2 : 1.8) * u,
                                  weight: d == 0 ? .heavy : .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(d == 0 ? 1 : 0.55 - Double(abs(d)) * 0.15))
                    .blur(radius: CGFloat(abs(d)) * (0.04 + 0.32 * SettingsStore.shared.lensBend) * u)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: idx)
    }

    private var terminal: some View {
        let count = current.count
        let n = Int(Double(count) * min(1, progress * 1.6))
        return LockTimeline(every: 0.5) { tl in
            let on = Int(tl.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Text("> " + String(current.prefix(n)) + (on ? "▌" : " "))
                .font(.system(size: 2.2 * u, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.green)
                .shadow(color: .green.opacity(0.7), radius: 0.6 * u)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Aura turns the line into a constellation: every word is a glowing star, the stars light up as
    /// the line is sung, and a soft thread joins them — the Needle Aura look, animated per word.
    private var aura: some View {
        let words = current.split(separator: " ").map(String.init)
        return ConstellationLyrics(words: words.isEmpty ? ["♪"] : words,
                                   progress: progress,
                                   seed: idx ?? -1,
                                   soft: true,
                                   scale: max(0.5, min(1.0, 0.062 * u)),
                                   tint: currentColour)
            .padding(0.4 * u)
            .id(idx ?? -1)
            .transition(.opacity)
    }
}

struct LockBurst: View {
    let u: CGFloat
    @State private var go = false

    var body: some View {
        ZStack {
            ForEach(0..<14, id: \.self) { i in
                let a = Double(i) / 14 * 2 * Double.pi
                Image(systemName: "sparkle")
                    .font(.system(size: (0.9 + CGFloat(i % 3) * 0.35) * u))
                    .foregroundStyle(i % 2 == 0 ? Color.yellow : Color.white)
                    .offset(x: go ? CGFloat(cos(a)) * 14 * u : 0,
                            y: go ? CGFloat(sin(a)) * 7 * u : 0)
                    .scaleEffect(go ? 0.3 : 1)
                    .opacity(go ? 0 : 1)
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 1.1)) { go = true } }
    }
}
