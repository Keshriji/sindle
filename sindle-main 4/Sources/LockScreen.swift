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
    var u: CGFloat { size.width / 100 }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
    }

    func record(_ m: LockMode) -> CGRect {
        switch m {
        case .record: return rect(44.9, 29.9, 10.2, 10.2)
        case .cover:  return rect(40.6, 44.8, 3.0, 3.0)
        case .lyrics: return rect(18.4, 47.6, 2.7, 2.7)
        }
    }

    /// The record as drawn: in record mode it follows the size slider in Settings (lockRecordSize / 160, clamped).
    func recordRect(_ m: LockMode, size: Double) -> CGRect {
        let base = record(m)
        guard m == .record else { return base }
        let scale = min(max(CGFloat(size / 160), 0.6), 1.4)
        let w = base.width * scale, h = base.height * scale
        return CGRect(x: base.midX - w / 2, y: base.midY - h / 2, width: w, height: h)
    }

    func cover(_ m: LockMode) -> CGRect {
        switch m {
        case .record: return rect(40.2, 42.9, 3.2, 3.2)
        case .cover:  return rect(40.7, 23.2, 18.6, 18.6)
        case .lyrics: return rect(13.7, 19.6, 25.8, 25.8)
        }
    }

    func card(_ m: LockMode) -> CGRect {
        switch m {
        case .record: return rect(39.3, 42.2, 21.3, 8.0)
        case .cover:  return rect(39.7, 44.0, 20.5, 7.8)
        case .lyrics: return rect(17.6, 47.0, 18.0, 7.2)
        }
    }

    func lyrics(_ m: LockMode) -> CGRect { rect(51.4, 19.6, 27.0, 34.0) }

    func coverRadius(_ m: LockMode) -> CGFloat {
        switch m {
        case .record: return 0.4 * u
        case .cover:  return 1.4 * u
        case .lyrics: return 1.5 * u
        }
    }

    func paddings(_ m: LockMode) -> (top: CGFloat, side: CGFloat, bottom: CGFloat) {
        if m == .lyrics { return (0.6 * u, 0.8 * u, 0.65 * u) }
        return (0.75 * u, 0.85 * u, 0.8 * u)
    }

    func slot(_ m: LockMode) -> CGFloat { m == .lyrics ? 2.7 * u : 3.2 * u }

    func controlsCenter(_ m: LockMode) -> CGPoint {
        let c = card(m)
        let p = paddings(m)
        return CGPoint(x: c.midX, y: c.maxY - p.bottom - 0.65 * u)
    }

    /// The tappable strip of the progress bar, in the same coordinates as `card`.
    func progressRect(_ m: LockMode) -> CGRect {
        let c = card(m), p = paddings(m)
        let inner = c.height - p.top - p.bottom
        let gap = max(0, (inner - slot(m) - 0.9 * u - 1.3 * u) / 2)
        let y = c.minY + p.top + slot(m) + gap
        let x0 = c.minX + p.side + 2.1 * u + 0.55 * u - 1.5
        let x1 = c.maxX - p.side - 2.1 * u - 0.55 * u + 1.5
        return CGRect(x: x0, y: y, width: max(1, x1 - x0), height: 0.9 * u)
    }

    func controlCenters(_ m: LockMode) -> [CGPoint] {
        let c = controlsCenter(m)
        let gap = 3.6 * u
        return [CGPoint(x: c.x - gap, y: c.y), c, CGPoint(x: c.x + gap, y: c.y)]
    }
}

/// A hit on the art or card while the Mac is locked. The panel itself is click-through, so the
/// controller watches mouse-downs globally and converts them with the same metrics the view uses.
enum LockHit { case advance, previous, playpause, next, none }

func lockHit(_ p: CGPoint, _ m: LockMetrics, _ mode: LockMode, controls: Bool,
             recordOn: Bool = true, recordSize: Double = 160) -> LockHit {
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
    if (mode == .record || recordOn), m.recordRect(mode, size: recordSize).insetBy(dx: -8, dy: -8).contains(p) { return .advance }
    let card = m.card(mode)
    if card.contains(p), p.y < card.minY + card.height * 0.55 { return .advance }
    return .none
}

// MARK: - screen

struct LockScreenView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    let audio: AudioLevel
    @ObservedObject var s = SettingsStore.shared
    @State private var tint = Color.white
    @State private var burst = 0

    /// Set by the settings previews to show one stage whatever the real setting says. nil on the real lock screen.
    var forcedMode: LockMode?

    init(player: NowPlaying, lyrics: LyricsStore, audio: AudioLevel, forcedMode: LockMode? = nil) {
        self.player = player
        self.lyrics = lyrics
        self.audio = audio
        self.forcedMode = forcedMode
    }

    private var mode: LockMode { forcedMode ?? LockMode(rawValue: s.lockStage) ?? .lyrics }
    private var track: Track? { player.track }
    /// Settings > Lyrics > Background > White: everything drawn over the backdrop turns dark.
    private var light: Bool { mode == .lyrics && s.lyricBgStyle == 3 }
    private var lineIndex: Int? {
        guard let t = track else { return nil }
        let live = t.position + (t.isPlaying ? Date().timeIntervalSince(t.polledAt) : 0) + SettingsStore.shared.lyricOffset
        return lyrics.index(at: live)
    }

    var body: some View {
        GeometryReader { geo in
            let m = LockMetrics(size: geo.size)
            let mode = self.mode
            let full = fullStage(mode)
            ZStack(alignment: .topLeading) {
                backdrop(m, mode, full)
                cover(m, mode).opacity(full ? 0 : 1)
                if showsClock(mode) {
                    // Apple's own clock look, in every lyric style (the art window covers the system clock).
                    LyricsClockView(containerHeight: m.size.height, onLight: light)
                        .position(x: m.size.width / 2, y: m.size.height * 0.17)
                        .allowsHitTesting(false)
                        .zIndex(1.5)
                }
                lyricsColumn(m, mode).opacity(full ? 0 : 1).zIndex(1)
                if full { stage(m).invertIf(light).zIndex(2) }                         // Aura and Stars fill the whole screen
                if s.glowOn && s.glowOnLock {
                    LockBeatGlow(audio: audio, tint: tint, playing: track?.isPlaying ?? false, onLight: light).zIndex(5)
                }
                if full { slotCover(m, mode).opacity(s.mistClear ? 0 : 1).zIndex(10.5) }      // the card's own album picture in lyrics mode
                card(m, mode).opacity(s.mistClear ? 0 : 1).animation(.easeOut(duration: 0.5), value: s.mistClear).zIndex(10)      // always above the lyrics, whatever the lyric style
                record(m, mode).opacity(s.mistClear ? 0 : 1).animation(.easeOut(duration: 0.5), value: s.mistClear).zIndex(11)    // and the small record peeks through the card's slot
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .task(id: track?.artworkURL) {
            if let c = await AlbumColor.from(track?.artworkURL) { tint = c }
        }
        .onChange(of: lineIndex) { _, _ in burst += 1 }
    }

    /// The glass clock shows unless the style already draws its own (Fly Through 2's "Clock and track").
    private func showsClock(_ mode: LockMode) -> Bool {
        guard s.lockClockOn else { return false }
        if mode == .lyrics && s.lyricStyle == 10 && s.flyClock { return false }
        return true
    }

    /// In lyrics mode the big cover is hidden by the full-screen styles, which left the card's picture slot empty.
    /// The album picture sits in that slot instead (Needle's lyrics card).
    @ViewBuilder
    private func slotCover(_ m: LockMetrics, _ mode: LockMode) -> some View {
        if mode == .lyrics {
            let c = m.card(mode), p = m.paddings(mode), side = m.slot(mode)
            CoverArt(url: track?.artworkURL)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 0.6 * m.u, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 0.6 * m.u, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                .offset(x: c.minX + p.side, y: c.minY + p.top)
                .contentShape(Rectangle())
                .onTapGesture { advance() }
        }
    }

    /// Aura and Stars take over the whole screen while the lyrics are showing.
    private func fullStage(_ mode: LockMode) -> Bool {
        mode == .lyrics && (s.lyricStyle == 0 || s.lyricStyle == 1 || s.lyricStyle == 4 || s.lyricStyle == 5 || s.lyricStyle == 6 || s.lyricStyle == 7 || s.lyricStyle == 8 || s.lyricStyle == 9 || s.lyricStyle == 10 || s.lyricStyle == 11 || s.lyricStyle == 12 || s.lyricStyle == 13 || s.lyricStyle == 14 || s.lyricStyle == 15)
    }

    /// The network wants a lighter, creamier tone than the huge words do: the cover colour mixed with white.
    private func graphColour(_ i: Int) -> Color {
        let base = wordColour(i)
        guard s.lyricColorMode == 1 else { return base }
        let a: NSColor = NSColor(base).usingColorSpace(.sRGB) ?? NSColor.white
        return Color(nsColor: a.blended(withFraction: 0.5, of: NSColor.white) ?? a)
    }

    /// Colour of word number `i`, from the Settings choice (white, cover colour, custom or rainbow).
    private func wordColour(_ i: Int) -> Color {
        let c = lyricColour(s.lyricColorMode, tint: tint, custom: Color(red: s.lyricR, green: s.lyricG, blue: s.lyricB), index: i)
        // On white the whole stage is drawn inverted (see invertIf), so hand it the inverse of the colour we want.
        return light ? lightBackgroundInput(c, mode: s.lyricColorMode) : c
    }

    @ViewBuilder
    private func stage(_ m: LockMetrics) -> some View {
        if s.lyricStyle == 15 {
            GlobeLyricsView(lyrics: lyrics, track: track, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 14 {
            PolarisLyricsLockView(lyrics: lyrics, track: track, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 13 {
            TidelineLyricsLockView(lyrics: lyrics, track: track, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 12 {
            KineticSingleWordLyricsView(lyrics: lyrics, track: track, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 11 {
            SpiralLyricsView(lyrics: lyrics, track: track, size: m.size, showFrame: s.spiralFrame)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 10 {
            KineticLyricsView(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 9 {
            OrbitLyricsView(lyrics: lyrics, track: track, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 8 {
            ChromeLyricsView(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 7 {
            WebStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 6 {
            LensStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 5 {
            MistStage(lyrics: lyrics, track: track, colourFor: wordColour, size: m.size)
                .frame(width: m.size.width, height: m.size.height)
        } else if s.lyricStyle == 4 || s.lyricStyle == 1 {
            ZStack {
                if s.constellationBehind {
                    ConstellationGraph(lyrics: lyrics, track: track, audio: audio, colourFor: wordColour, dim: true)
                }
                if s.lyricStyle == 4 {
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

    /// The background behind the lyrics follows Settings > Lyrics > Background: Classic (each style's own original
    /// backdrop), Fluid (the album gradient) or Direct (the cover, untouched). Cover and record stages keep the softly
    /// blurred cover.
    @ViewBuilder
    private func backdrop(_ m: LockMetrics, _ mode: LockMode, _ full: Bool) -> some View {
        if full {
            LyricsBackdrop(url: track?.artworkURL) {
                Group {
                    if s.lyricStyle == 9 {
                        ChromeBackdrop(url: track?.artworkURL, audio: audio)
                    } else if s.lyricStyle == 8 {
                        ChromeBackdrop(url: track?.artworkURL, audio: audio)
                    } else if s.lyricStyle == 7 {
                        WebBackdrop(url: track?.artworkURL, audio: audio)
                    } else if s.lyricStyle == 6 {
                        LensBackdrop(url: track?.artworkURL, audio: audio)
                    } else if s.lyricStyle == 5 {
                        MistBackdrop(url: track?.artworkURL, tint: tint, audio: audio, amount: s.mistFog, lyrics: lyrics, track: track)
                    } else if s.lyricStyle == 4 {
                        AuraBackdrop(url: track?.artworkURL, tint: tint, audio: audio)
                    } else if s.lyricStyle == 1 {
                        BigWordsBackdrop(url: track?.artworkURL)
                    } else {
                        SmokyBackdrop(url: track?.artworkURL, audio: audio, tint: tint)
                    }
                }
            }
            .frame(width: m.size.width, height: m.size.height)
        } else {
            classicBackdrop(m, mode)
        }
    }

    private func classicBackdrop(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let bg: Int = s.lyricBgStyle
        let lyricsOver: Bool = mode == .lyrics && bg != 0            // Fluid, Direct, White or Black replaces the blurred cover
        var overlay: Double = 0.30 + s.lockDim * 0.2
        if mode == .lyrics && (bg == 1 || bg == 3 || bg == 4) { overlay = 0 }
        if mode == .lyrics && bg == 2 { overlay = s.lockDim * 0.45 }
        return ZStack {
            AsyncImage(url: track?.artworkURL) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                default: Color.clear
                }
            }
            .frame(width: m.size.width * 1.12, height: m.size.height * 1.12)
            .blur(radius: 3.2 * m.u)
            .saturation(1.25)                            // Needle's backdrop: blur 3.2cqw, saturate 1.25
            .brightness(-0.38)
            .position(x: m.size.width / 2, y: m.size.height / 2)
            .opacity(mode == .record || lyricsOver ? 0 : 1)
            .animation(.easeInOut(duration: 1.6), value: mode)
            .animation(.easeInOut(duration: 0.6), value: bg)

            // Fluid: fades in over the cover backdrop, and stops drawing when it is not showing.
            LyricsFluidBackdrop(url: track?.artworkURL, paused: !(mode == .lyrics && bg == 1))
                .frame(width: m.size.width, height: m.size.height)
                .opacity(mode == .lyrics && bg == 1 ? 1 : 0)
                .animation(.easeInOut(duration: 1.6), value: mode)
                .animation(.easeInOut(duration: 0.6), value: bg)

            // Direct: the cover as it is.
            DirectLyricsBackdrop(url: track?.artworkURL)
                .frame(width: m.size.width, height: m.size.height)
                .opacity(mode == .lyrics && bg == 2 ? 1 : 0)
                .animation(.easeInOut(duration: 1.6), value: mode)
                .animation(.easeInOut(duration: 0.6), value: bg)

            // White / Black: a plain sheet, no cover, no dimming.
            (bg == 3 ? Color.white : Color.black)
                .frame(width: m.size.width, height: m.size.height)
                .opacity(mode == .lyrics && (bg == 3 || bg == 4) ? 1 : 0)
                .animation(.easeInOut(duration: 0.6), value: bg)
                .animation(.easeInOut(duration: 1.6), value: mode)

            if s.starsOn && mode == .lyrics && bg != 3 {      // white stars would vanish on white
                StarField().opacity(0.7)
            }
            Color.black.opacity(overlay)
                .animation(.easeInOut(duration: 1.6), value: mode)
                .animation(.easeInOut(duration: 0.6), value: bg)
        }
        .frame(width: m.size.width, height: m.size.height)
        .clipped()
    }

    private func card(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let r = m.card(mode)
        return LockCard(player: player, size: r.size, u: m.u, mode: mode,
                        titleOn: s.lockTitleOn, controlsOn: s.lockControlsOn,
                        onAdvance: { advance() }, onLight: light)
            .offset(x: r.minX, y: r.minY)
            .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8), value: mode)
    }

    @ViewBuilder
    private func record(_ m: LockMetrics, _ mode: LockMode) -> some View {
        // In lyrics mode the card's slot holds the album picture instead of the little record.
        if mode == .record || (s.lockRecordOn && mode != .lyrics) {
            let r = recordRect(m, mode)
            SpinningRecord(url: track?.artworkURL, size: r.width, playing: track?.isPlaying ?? false)
                .shadow(color: .black.opacity(0.4), radius: 0.8 * m.u, y: 0.4 * m.u)
                .offset(x: r.minX, y: r.minY)
                .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8), value: mode)
                .contentShape(Circle())
                .onTapGesture { advance() }
        }
    }

    private func recordRect(_ m: LockMetrics, _ mode: LockMode) -> CGRect { m.recordRect(mode, size: s.lockRecordSize) }

    private func cover(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let r = m.cover(mode)
        let radius = m.coverRadius(mode)
        return CoverArt(url: track?.artworkURL)
            .frame(width: r.width, height: r.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(mode == .record ? 0.2 : 0.35),
                    radius: mode == .record ? 0.2 * m.u : 1.4 * m.u,
                    y: 0.4 * m.u)
            .offset(x: r.minX, y: r.minY)
            .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8), value: mode)
            .contentShape(Rectangle())
            .onTapGesture { advance() }
    }

    private func lyricsColumn(_ m: LockMetrics, _ mode: LockMode) -> some View {
        let r = m.lyrics(mode)
        return LockScreenLyrics(lyrics: lyrics, track: track, size: r.size, u: m.u,
                                style: s.lyricStyle, tint: light ? .white : tint, colorMode: light ? 0 : s.lyricColorMode,
                                custom: Color(red: s.lyricR, green: s.lyricG, blue: s.lyricB),
                                nextOn: s.lockNextLineOn, scatter: s.lyricScatter, burst: burst)
            .invertIf(light && s.lyricStyle != 3)
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
            .opacity(mode == .lyrics ? 1 : 0)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.5).delay(mode == .lyrics ? 0.25 : 0), value: mode)
    }


    private func advance() {
        if forcedMode != nil { return }
        let next = LockMode(rawValue: (mode.rawValue + 1) % 3) ?? .record
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.8)) {
            s.lockStage = next.rawValue
        }
    }
}

// MARK: - clock widget

/// The lock screen's glass: clear and bright like the system clock's digits, with the wallpaper softly bent through it,
/// a sheen across the upper left and a crisp rim. Settings > Lock screen > Glass: Liquid, Clear (less frost) or Solid.
struct LockGlassPane: View {
    let radius: CGFloat
    let u: CGFloat
    var interactive: Bool = false
    var onLight: Bool = false

    var body: some View {
        let glass = SettingsStore.shared.lockGlass
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if glass == 2 {
                shape.fill(Color(white: 0.10).opacity(0.96))
                    .overlay(shape.strokeBorder(.white.opacity(0.13), lineWidth: 1))
            } else {
                // Liquid: fully see-through, like Apple's lock-screen card. Frosted: a light frosted pane.
                if glass == 1 {
                    LiquidGlassBackground(shape: shape, frost: 1, darkness: 0.18, tint: .white, notchFade: false, interactive: interactive)
                } else {
                    ZStack {
                        LiquidGlassBackground(shape: shape, frost: 0, darkness: 0, tint: .white,
                                              notchFade: false, interactive: interactive, transparent: true)
                        if glass == 0 {
                            shape.fill(LinearGradient(colors: [.white.opacity(0.07), .clear],
                                                      startPoint: .topLeading, endPoint: UnitPoint(x: 0.5, y: 0.5)))
                                .blendMode(.plusLighter)
                        }
                        if onLight {      // a white rim vanishes on white: give the glass a faint dark edge instead
                            shape.fill(Color.black.opacity(0.04))
                            shape.strokeBorder(Color.black.opacity(0.14), lineWidth: 0.8)
                        }
                    }
                }
            }
        }
        .shadow(color: .black.opacity(glass == 2 ? 0.25 : 0.06), radius: 1.4 * u, y: 0.85 * u)   // a see-through pane casts almost no shadow
    }
}

// MARK: - card

struct LockCard: View {
    @ObservedObject var player: NowPlaying
    let size: CGSize
    let u: CGFloat
    let mode: LockMode
    let titleOn: Bool
    let controlsOn: Bool
    var onAdvance: () -> Void
    /// A white lyrics background: the card's text and icons turn dark.
    var onLight: Bool = false
    private var ink: Color { onLight ? Color(white: 0.08) : .white }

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
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(track?.artist ?? "")
                        .font(.system(size: 0.88 * u))
                        .foregroundStyle(ink.opacity(0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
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
                        Capsule().fill(ink.opacity(0.22))
                        Capsule().fill(ink.opacity(0.92))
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
            .foregroundStyle(ink.opacity(0.6))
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
                    .foregroundStyle(ink.opacity(0.7))
            }
        }
    }

    private func button(_ icon: String, _ cmd: String) -> some View {
        Button { player.send(cmd) } label: {
            Image(systemName: icon)
                .font(.system(size: 1.2 * u, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 3.4 * u, height: 3.4 * u)               // a generous target, not just the glyph
                .background(Circle().fill(ink.opacity(player.flash == cmd ? 0.22 : 0)))
                .contentShape(Circle())
                .scaleEffect(player.flash == cmd ? 0.84 : 1)
                .animation(.spring(response: 0.22, dampingFraction: 0.6), value: player.flash)
        }
        .buttonStyle(.plain)
    }

    /// The card is the same clear glass as the clock's digits (`LockGlassPane`) in all three modes. "Liquid" is the full
    /// effect, "Clear" the same pane with less frost, and "Solid" a plain dark card.
    private var cardBackground: some View {
        LockGlassPane(radius: 1.3 * u, u: u, interactive: true, onLight: onLight)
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
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default:
                        LinearGradient(colors: [Color(white: 0.25), Color(white: 0.12)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                }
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
                    LockTimeline(every: 1.0 / 20.0) { tl in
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
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                default: Color(white: 0.25)
                }
            }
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
        LockTimeline(every: 0.15) { _ in content }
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
                case 1, 5, 6, 8: bigWords
                case 2: lens
                case 3: terminal
                case 4: aura
                default: stars
                }
            }
        }
    }

    private func text(_ i: Int) -> String {
        guard i >= 0, i < lyrics.lines.count else { return "" }
        return lyrics.lines[i].s
    }

    private var currentColour: Color {
        lyricColour(colorMode, tint: tint, custom: custom, index: idx ?? 0)
    }

    private func colour(_ i: Int) -> Color {
        if let idx, i == idx { return currentColour }
        return .white.opacity(nextOn ? 0.36 : 0.12)
    }

    private var progress: Double {
        guard let _ = track, let i = idx, i < lyrics.lines.count else { return 0 }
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

// MARK: - white lyrics background helpers

extension View {
    /// Inverts the colours of whatever is drawn, only when `on` (white lyrics background).
    @ViewBuilder func invertIf(_ on: Bool) -> some View {
        if on { self.colorInvert() } else { self }
    }
}

/// The lyric stages are drawn inverted on a white background, so each colour is handed over as the inverse of what should
/// appear: white (the default) becomes black text; album colours are darkened first so they read on white.
func lightBackgroundInput(_ c: Color, mode: Int) -> Color {
    guard let ns = NSColor(c).usingColorSpace(.sRGB) else { return c }
    var r = ns.redComponent, g = ns.greenComponent, b = ns.blueComponent
    if mode == 0 { r = 0.06; g = 0.06; b = 0.06 }           // plain white text mode: near-black on white
    else if mode != 2 { r *= 0.62; g *= 0.62; b *= 0.62 }    // album / rainbow: the same hue, darker
    return Color(red: 1 - r, green: 1 - g, blue: 1 - b)
}
