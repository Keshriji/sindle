import SwiftUI
import AppKit

// MARK: Typing speed ("Keycap")
/// Counts keystrokes system-wide. Needs Accessibility permission (System Settings > Privacy & Security).
/// Only counts keys; it never records which keys.
final class TypingStore: ObservableObject {
    @Published var wpm = 0
    @Published var best = 0
    @Published var trusted = false
    private var stamps: [Date] = []
    private var monitor: Any?
    private var timer: Timer?

    func start() {
        // Never ask here. AXIsProcessTrustedWithOptions(prompt:) blocks the calling thread while the
        // system consent sheet is up, and this runs during launch: that is what hangs the app.
        trusted = AXIsProcessTrusted()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, !e.isARepeat else { return }
            self.stamps.append(Date())
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
        timer?.tolerance = 0.5            // lets macOS batch this wake-up with others (energy)
    }

    /// Asked for from the Typing page. The prompt itself runs off the main thread, so a slow TCC
    /// lookup can never freeze the app.
    func requestTrust() {
        DispatchQueue.global(qos: .userInitiated).async {
            let granted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            DispatchQueue.main.async {
                self.trusted = granted
                if !granted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private func update() {
        stamps.removeAll { $0 < Date().addingTimeInterval(-10) }
        let w = Int(Double(stamps.count) / 5.0 * 6.0)       // 5 keys = 1 word, scaled from 10 s to 60 s
        if w != wpm { wpm = w }
        best = max(best, w)
        if !trusted { trusted = AXIsProcessTrusted() }
    }
}

struct TypingPage: View {
    @ObservedObject var typing: TypingStore
    @ObservedObject var s = SettingsStore.shared
    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [.white, Color(white: 0.78)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.5), radius: 0, y: 5)
                Text("\(typing.wpm)").font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.black).contentTransition(.numericText())
            }
            .frame(width: 74, height: 64)
            .offset(y: typing.wpm > 0 ? 3 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: typing.wpm)
            VStack(alignment: .leading, spacing: 6) {
                Text("words per minute").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                Text("Best this session: \(typing.best)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                Button { s.keySoundsOn.toggle() } label: {
                    Label(s.keySoundsOn ? "Key sounds on" : "Key sounds off",
                          systemImage: s.keySoundsOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 11)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(.white.opacity(0.14)))
                }.buttonStyle(.plain)
                if !typing.trusted {
                    Button("Allow under Accessibility") { typing.requestTrust() }
                        .font(.system(size: 9)).foregroundStyle(.orange).buttonStyle(.plain)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Listening diary (stays on this Mac)
struct DayBar { let label: String; let seconds: Double; let key: String }
struct DayLog: Codable { var seconds = 0.0; var top: [String: Double] = [:] }

/// A song you gave a heart to, kept in the Diary, newest first.
struct LikedSong: Codable, Identifiable, Equatable {
    var id: String { "\(title)·\(artist)" }
    let title: String, artist: String
    let art: String?
    let at: Date
}

final class DiaryStore: ObservableObject {
    @Published var days: [String: DayLog]
    @Published var liked: [LikedSong]
    private var last: Date?
    private var ticks = 0
    static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    init() {
        days = UserDefaults.standard.data(forKey: "spindle.diary")
            .flatMap { try? JSONDecoder().decode([String: DayLog].self, from: $0) } ?? [:]
        liked = UserDefaults.standard.data(forKey: "spindle.liked")
            .flatMap { try? JSONDecoder().decode([LikedSong].self, from: $0) } ?? []
    }

    func isLiked(_ t: Track) -> Bool { liked.contains { $0.title == t.title && $0.artist == t.artist } }

    func toggleLike(_ t: Track) {
        if let i = liked.firstIndex(where: { $0.title == t.title && $0.artist == t.artist }) {
            liked.remove(at: i)
        } else {
            liked.insert(LikedSong(title: t.title, artist: t.artist,
                                   art: t.artworkURL?.absoluteString, at: Date()), at: 0)
            if liked.count > 60 { liked = Array(liked.prefix(60)) }
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(liked), forKey: "spindle.liked")
    }

    func record(_ t: Track?) {
        guard let t, t.isPlaying else { last = nil; return }
        let now = Date()
        let dt = min(now.timeIntervalSince(last ?? now), 2)
        last = now
        guard dt > 0 else { return }
        let k = Self.fmt.string(from: now)
        var d = days[k] ?? DayLog()
        d.seconds += dt
        d.top["\(t.title) · \(t.artist)", default: 0] += dt
        days[k] = d
        ticks += 1
        if ticks % 15 == 0 { UserDefaults.standard.set(try? JSONEncoder().encode(days), forKey: "spindle.diary") }
    }

    var week: [DayBar] {
        (0..<7).reversed().map { i in
            let day = Calendar.current.date(byAdding: .day, value: -i, to: Date())!
            let k = Self.fmt.string(from: day)
            return DayBar(label: day.formatted(.dateTime.weekday(.narrow)), seconds: days[k]?.seconds ?? 0, key: k)
        }
    }
    var topTrack: String? {
        var sum: [String: Double] = [:]
        for d in week { for (k, v) in days[d.key]?.top ?? [:] { sum[k, default: 0] += v } }
        return sum.max { $0.value < $1.value }?.key
    }
}

struct DiaryPage: View {
    @ObservedObject var diary: DiaryStore
    private func fmt(_ s: Double) -> String { let m = Int(s / 60); return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }
    var body: some View {
        let week = diary.week
        let peak = max(week.map(\.seconds).max() ?? 1, 1)
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(week, id: \.key) { d in
                    VStack(spacing: 3) {
                        Capsule().fill(.white.opacity(d.seconds > 0 ? 0.9 : 0.15))
                            .frame(width: 18, height: max(4, 50 * CGFloat(d.seconds / peak)))
                        Text(d.label).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                    }
                }
            }.animation(.spring(response: 0.5), value: peak)
            Text("\(fmt(week.map(\.seconds).reduce(0, +))) this week").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            if let t = diary.topTrack {
                Text("Most played: \(t)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            if let newest = diary.liked.first {
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill").font(.system(size: 9)).foregroundStyle(Color.pink)
                    Text("\(diary.liked.count) liked · \(newest.title)")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            } else {
                Text("No liked songs yet").font(.system(size: 10)).foregroundStyle(.white.opacity(0.35))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The heart from the island: one tap keeps the song in the Diary, newest first,
/// and also loves/unloves it in Spotify or Apple Music.
struct LikeButton: View {
    @ObservedObject var diary: DiaryStore
    @ObservedObject var player: NowPlaying
    let track: Track
    var body: some View {
        let alreadyLiked = diary.isLiked(track)
        Button {
            diary.toggleLike(track)
            player.likeCurrentTrack(!alreadyLiked)
        } label: {
            Image(systemName: alreadyLiked ? "heart.fill" : "heart")
                .font(.system(size: 12))
                .foregroundStyle(alreadyLiked ? Color.pink : Color.white.opacity(0.45))
        }
        .buttonStyle(.plain)
        .help(alreadyLiked ? "Remove from Liked Songs" : "Add to Liked Songs")
    }
}

// MARK: Beat Glow (a pulsing light around the screen edge, tinted by the album cover)
final class GlowPanel: NSPanel {
    init(player: NowPlaying, audio: AudioLevel) {
        super.init(contentRect: NSScreen.main?.frame ?? .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true
        // Above the lock art, which sits at layer 1000: the light keeps going while the Mac is locked.
        level = NSWindow.Level(rawValue: Int(NSWindow.Level.screenSaver.rawValue) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: GlowView(player: player, audio: audio))
    }
}

struct GlowView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var audio: AudioLevel
    @ObservedObject var s = SettingsStore.shared
    @State private var albumColor = Color.white
    /// The settings preview: always draws, whatever is playing and whether or not the screen is locked.
    var preview = false

    @State private var locked = Fly2Lock.isLocked

    /// While the Mac is locked and the lock art is on, the lock screen draws its own glow (LockBeatGlow, which follows "Glow on
    /// lock screen" and the white background). This desktop panel sits above it and used to draw a second, always-on outline
    /// there: the thin line along the screen edge and round the notch. It now stays out of the way when locked.
    private var allowedWhenLocked: Bool { s.glowOnLock && !s.lockLyricsOn }
    private var visible: Bool {
        if preview { return true }
        if locked && !allowedWhenLocked { return false }
        return s.glowOnlyWhilePlaying ? player.track?.isPlaying == true : true
    }

    var body: some View {
        Group {
            if visible {
                // 30 fps rather than the display's refresh rate: this is a full-screen blurred
                // stroke, and re-rendering it 60-120 times a second was a large part of the load.
                TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { tl in
                    let t: Double = tl.date.timeIntervalSinceReferenceDate
                    let p: Double = (t * s.glowBPM / 60).truncatingRemainder(dividingBy: 1)
                    let live: Bool = s.glowMotion == 0 && tl.date.timeIntervalSince(audio.lastSample) < 1.5   // real audio if allowed
                    let k: Double = live ? audio.level : exp(-4 * p)
                    glow(t, k)
                }
            } else {
                Color.clear
            }
        }
        .animation(.easeOut(duration: 0.4), value: visible)
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsLocked"))) { _ in locked = true }
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsUnlocked"))) { _ in locked = false }
        .ignoresSafeArea()
        // .task(id:) also runs for the song that is already playing; onChange alone left the glow white until the next track.
        .task(id: player.track?.artworkURL) { await tint(player.track?.artworkURL) }
    }

    /// The chosen glow style: a neon rim round the screen, soft edges, corners, or the sides only.
    @ViewBuilder private func glow(_ t: Double, _ k: Double) -> some View {
        let depth: CGFloat = CGFloat((s.glowThickness + s.glowBlur) * (1.0 + 1.3 * k) * 2.2)
        let soft: Double = (0.25 + 0.6 * k) * s.glowIntensity
        switch s.glowStyle {
        case 1:  GlowEdges(color: colour(t), depth: depth, opacity: soft, edges: 0)
        case 2:  GlowCorners(color: colour(t), depth: depth, opacity: soft)
        case 3:  GlowEdges(color: colour(t), depth: depth, opacity: soft, edges: 3)
        case 4:  GlowSweep(colour: colour(t), k: k, t: t, thick: CGFloat(0.6 + s.glowThickness / 10.0),
                           spread: CGFloat(0.5 + s.glowBlur / 24), intensity: s.glowIntensity)
        default: GlowRim(colour: colour(t), power: (0.3 + 0.7 * k) * s.glowIntensity, t: t, thick: CGFloat(0.6 + s.glowThickness / 10.0),
                          spread: CGFloat(0.5 + s.glowBlur / 24))
        }
    }

    private func colour(_ t: Double) -> Color {
        switch s.glowColorMode {
        case 1:  return Color(red: s.glowR, green: s.glowG, blue: s.glowB)
        case 2:  return Color(hue: (t * 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 1)
        default: return albumColor
        }
    }

    private func tint(_ url: URL?) async {
        guard let url, let (d, _) = try? await URLSession.shared.data(from: url),
              let img = NSImage(data: d), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        var px = [UInt8](repeating: 0, count: 4)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let r = Double(px[0]) / 255, g = Double(px[1]) / 255, b = Double(px[2]) / 255
        let m = max(r, g, b, 1.0 / 255)                       // brighten dark covers so the glow stays visible
        await MainActor.run { albumColor = Color(red: r / m, green: g / m, blue: b / m) }
    }
}

/// The glow: a soft fade from each chosen screen edge. Four plain gradients, so there is no blur to re-render
/// 30 times a second (the old version blurred a full-screen stroke every frame, which made everything hitch).
struct GlowEdges: View {
    let color: Color
    let depth: CGFloat
    let opacity: Double
    let edges: Int            // 0 all, 1 top, 2 bottom, 3 sides

    private var fade: [Color] {      // an eased falloff: three straight segments left a visible band where they met
        [color.opacity(opacity), color.opacity(opacity * 0.62), color.opacity(opacity * 0.3), color.opacity(opacity * 0.1), color.opacity(0)]
    }

    var body: some View {
        ZStack {
            if edges == 0 || edges == 1 {
                LinearGradient(colors: fade, startPoint: .top, endPoint: .bottom)
                    .frame(height: depth).frame(maxHeight: .infinity, alignment: .top)
            }
            if edges == 0 || edges == 2 {
                LinearGradient(colors: fade, startPoint: .bottom, endPoint: .top)
                    .frame(height: depth).frame(maxHeight: .infinity, alignment: .bottom)
            }
            if edges == 0 || edges == 3 {
                LinearGradient(colors: fade, startPoint: .leading, endPoint: .trailing)
                    .frame(width: depth).frame(maxWidth: .infinity, alignment: .leading)
                LinearGradient(colors: fade, startPoint: .trailing, endPoint: .leading)
                    .frame(width: depth).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Trackpad haptics. They are felt only while a finger rests on the trackpad (a Force Touch trackpad is needed).
enum Haptics {
    /// The tap when the island opens: a firm click followed by a light one a moment later, which feels
    /// like the island settling into place.
    static func open() {
        let p = NSHapticFeedbackManager.defaultPerformer
        p.perform(.levelChange, performanceTime: .now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { p.perform(.alignment, performanceTime: .now) }
    }

    /// A light tick while a slider is being dragged. Throttled so it does not fire on every pixel.
    private static var lastSliderTick: Date = .distantPast
    static func slider() {
        let now = Date()
        guard now.timeIntervalSince(lastSliderTick) >= 0.08 else { return }
        lastSliderTick = now
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
