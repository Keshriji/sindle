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

/// The heart from the island: one tap keeps the song in the Diary, newest first.
struct LikeButton: View {
    @ObservedObject var diary: DiaryStore
    let track: Track
    var player: NowPlaying? = nil

    private var liked: Bool { (track.source == "Music" && track.loved == true) || diary.isLiked(track) }

    var body: some View {
        Button {
            diary.toggleLike(track)
            if track.source == "Music" { player?.toggleLoved() }
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 12))
                .foregroundStyle(liked ? Color.pink : Color.white.opacity(0.45))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .help(liked ? "Remove from Liked" : "Like this song")
    }
}

// MARK: Beat Glow (a pulsing light around the screen edge, tinted by the album cover)
final class GlowPanel: NSPanel, ScreenMatchingPanel {
    let screenID: CGDirectDisplayID

    init(screen: NSScreen, player: NowPlaying, audio: AudioLevel) {
        let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        self.screenID = CGDirectDisplayID(num)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true
        // Above the lock art: the light keeps going while the Mac is locked.
        level = NSWindow.Level(rawValue: Int(NSWindow.Level.screenSaver.rawValue) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        contentView = NSHostingView(rootView: GlowView(player: player, audio: audio, screen: screen))
        setFrame(screen.frame, display: true)
    }

    func match(_ screen: NSScreen) -> Bool {
        let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return CGDirectDisplayID(num) == screenID
    }
}

struct GlowView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var audio: AudioLevel
    let screen: NSScreen?
    @ObservedObject var s = SettingsStore.shared
    @State private var albumColor = Color.white

    private var visible: Bool { s.glowOnlyWhilePlaying ? player.track?.isPlaying == true : true }
    private var notchW: CGFloat {
        guard let screen, ScreenResolver.hasNotch(screen) else { return 0 }
        return ScreenResolver.notchWidth(on: screen)
    }
    private var notchD: CGFloat { screen?.safeAreaInsets.top ?? 0 }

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
        .ignoresSafeArea()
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
        default:
            ZStack {
                GlowRim(colour: colour(t), power: (0.3 + 0.7 * k) * s.glowIntensity, t: t,
                        thick: CGFloat(0.6 + s.glowThickness / 10.0), notchWidth: notchW, notchDepth: notchD)
                if s.glowAroundIsland && s.islandOn && screen == IslandPanel.targetScreen {
                    islandHalo(power: (0.35 + 0.65 * k) * s.glowIntensity, t: t)
                }
            }
        }
    }

    /// A thin line of light hugging the island (or the bare notch when no song is playing), like Needle 1.4's Rim.
    private func islandHalo(power: Double, t: Double) -> some View {
        let k = s.islandScale
        let hasTrack = player.track != nil
        let w = (s.islandOn ? IslandPanel.notchWidth + (hasTrack ? 112 : 2) : max(notchW, 190)) * k
        let h: CGFloat = 35 * k
        let r: CGFloat = 15 * k
        let shape = UnevenRoundedRectangle(topLeadingRadius: s.floatingIsland ? r : 0,
                                           bottomLeadingRadius: r, bottomTrailingRadius: r,
                                           topTrailingRadius: s.floatingIsland ? r : 0)
        let drop: CGFloat = s.floatingIsland ? CGFloat(s.floatingHeight) * k : 0
        return VStack(spacing: 0) {
            shape
                .stroke(colour(t).opacity(power * 0.75), lineWidth: 2.2)
                .shadow(color: colour(t).opacity(power), radius: 5)
                .frame(width: w, height: h)
                .padding(.top, drop)
            Spacer(minLength: 0)
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
    }

    private func colour(_ t: Double) -> Color {
        switch s.glowColorMode {
        case 1:  return Color(red: s.glowR, green: s.glowG, blue: s.glowB)
        case 2:  return Color(hue: (t * 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 1)
        default: return albumColor
        }
    }

    private func tint(_ url: URL?) async {
        let p = await CoverLoader.palette(for: url)
        await MainActor.run { albumColor = p.tint }
    }
}

/// The glow: a soft fade from each chosen screen edge. Four plain gradients, so there is no blur to re-render
/// 30 times a second (the old version blurred a full-screen stroke every frame, which made everything hitch).
struct GlowEdges: View {
    let color: Color
    let depth: CGFloat
    let opacity: Double
    let edges: Int            // 0 all, 1 top, 2 bottom, 3 sides

    private var fade: [Color] { [color.opacity(opacity), color.opacity(opacity * 0.4), color.opacity(0)] }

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
}
