import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The icons down the right edge of the wide dashboard. Each one swaps what the right-hand column shows.
enum RailItem: CaseIterable, Identifiable {
    case weather, calendar, clock, tasks, notes, clipboard, status, diary, typing, wallpapers, mini
    var id: Self { self }
    var key: String { String(describing: self) }
    var title: String {
        switch self {
        case .weather: return "Weather"; case .calendar: return "Calendar"; case .clock: return "Timer"
        case .tasks: return "Tasks"; case .notes: return "Notes"; case .clipboard: return "Clipboard"; case .status: return "Headphones"
        case .diary: return "Listening diary"; case .typing: return "Typing speed"; case .wallpapers: return "Wallpapers"
        case .mini: return "Mini apps"
        }
    }
    var icon: String {
        switch self {
        case .weather: return "cloud.sun.fill"; case .calendar: return "calendar"; case .clock: return "timer"
        case .tasks: return "checklist"; case .notes: return "note.text"; case .clipboard: return "doc.on.clipboard"; case .status: return "headphones"
        case .diary: return "chart.bar.fill"; case .typing: return "keyboard"; case .wallpapers: return "photo.on.rectangle"
        case .mini: return "square.grid.2x2"
        }
    }
}

struct IslandView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var weather: WeatherStore
    @ObservedObject var lyrics: LyricsStore
    @ObservedObject var status: StatusStore
    let tools: Tools
    let audio: AudioLevel      // only the equalizer observes it, so audio ticks do not re-render the island
    @ObservedObject var settings = SettingsStore.shared
    @ObservedObject var face = FaceLock.shared
    @ObservedObject var license = Licensing.shared
    private var pinned: Bool { settings.keepOpen }
    @State private var dropping = false
    @State private var open = false
    @State private var spin = false
    @State private var coverBump = false
    @State private var expanded = false        // false: the compact card, true: the wide dashboard
    @State private var cardPage = 0            // compact card pages: 0 music, 1 weather, 2 mirror, 3 clipboard
    @State private var tab = 0                 // dashboard tabs: 0 Now, 1 Tray
    @State private var rail = RailItem.weather
    @State private var mirrorOn = false
    @State private var hoverIntent: DispatchWorkItem?
    @State private var lastClose = Date.distantPast
    @State private var dropIntent: DispatchWorkItem?
    @State private var scrollMonitor: Any?
    @State private var lastStep = Date.distantPast
    @State private var scrub: CGFloat?          // while the progress bar is being dragged: where it would land (0...1)
    @State private var showLicence = false      // the licence page is open inside the notch
    private var licenceOpen: Bool { open && showLicence }
    /// True while the licence code field has the keyboard: the pointer leaving must not close the card then.
    private var licenceTyping: Bool { licenceOpen && NSApp.isActive && IslandPanel.current?.isKeyWindow == true }

    /// The pixel cat takes the record's place while nothing is playing (no track, or paused).
    private var catShown: Bool { settings.catOn && !(player.track?.isPlaying ?? false) }

    private var w: CGFloat {
        if open {
            if licenceOpen { return Self.licenceWidth }
            return expanded ? Self.dashWidth : compactWidth
        }
        let n = IslandPanel.notchWidth                    // wings sit either side of the camera housing
        if license.state == .expired { return n }          // just the camera housing, nothing wider
        // Pop-ups (volume, brightness, charging) stretch the closed island into both wings of the notch.
        if let t = status.toast { return n + (t.trial ? Self.trialWing * 2 : (Self.isCompactToast(t) ? Self.wing * 2 : 230)) }   // volume, brightness, charging: exactly the size of the record + bars island
        if catShown { return n + Self.wing * 2 }
        return player.track == nil ? n : n + Self.wing * 2   // closed wings: the record on the left, the bars on the right
    }
    /// Closed, the island sits inside the notch's own band, so it has to be exactly as tall as the camera housing.
    /// Anything more hangs under the menu bar as a black strip. The housing's height is the screen's top safe-area inset.
    static var closedHeight: CGFloat { max(24, NSScreen.main?.safeAreaInsets.top ?? 32) }
    /// The open card is only a little wider than the notch, so it covers as little of the menu bar as it can.
    private var compactWidth: CGFloat { Self.compactWidth }
    static var compactWidth: CGFloat { min(max(IslandPanel.notchWidth + 120, 310), 360) }
    static let compactHeight: CGFloat = 130
    /// The wide dashboard. It is laid out at about 570 x 220 and then drawn at `dashScale`, so everything in it
    /// shrinks together: 0.6 means 40% smaller. 0.6 was 40% smaller; 0.72 is 20% bigger than that. Raise or lower it to taste.
    static let dashScale: CGFloat = 0.72
    static let dashWidth: CGFloat = 600 * IslandView.dashScale
    static let dashHeight: CGFloat = 220 * IslandView.dashScale
    /// Room either side of the camera housing when closed. The record and the bars sit fully inside it.
    static let wing: CGFloat = 28
    /// Narrow wings for the trial note, so the notch stays close to the camera housing.
    static let trialWing: CGFloat = 76
    /// The licence card inside the notch. It is laid out wider (508) than the welcome card and then drawn
    /// at one uniform 60% scale (305 x 372), so the text keeps its shape instead of stretching sideways.
    static let licenceScale: CGFloat = 0.6
    static let licenceWidth: CGFloat = 305
    static let licenceHeight: CGFloat = 620 * licenceScale
    static var licenceLayoutWidth: CGFloat { licenceWidth / licenceScale }
    // Hovering never makes the island taller: it only stretches sideways, so nothing hangs below the menu bar.
    private var h: CGFloat {
        if open { return licenceOpen ? Self.licenceHeight : (expanded ? Self.dashHeight : Self.compactHeight) }
        return Self.closedHeight
    }
    /// How far the floating island sits below the notch, in points. Typed as CGFloat so adding it to
    /// other lengths never leaves the compiler guessing whether the literal is an Int.
    private var lift: CGFloat { settings.floatingIsland ? 10 : 0 }
    private var radius: CGFloat { licenceOpen ? 18 : (open ? 24 : 14) }
    /// How far the top corners flare out into the notch (see `NotchShape`). Gives the island a small flare
    /// even when closed so it looks attached to the camera housing corners rather than a box underneath.
    private var ear: CGFloat { !settings.floatingIsland ? (open ? 10 : 4) : 0 }
    private var outline: NotchShape { NotchShape(ear: ear, top: !settings.floatingIsland ? radius : 0, bottom: radius) }
    private var shape: UnevenRoundedRectangle {
        let topRadius = settings.floatingIsland ? radius : (!open ? radius : 0)
        return UnevenRoundedRectangle(topLeadingRadius: topRadius, bottomLeadingRadius: radius,
                                       bottomTrailingRadius: radius, topTrailingRadius: topRadius)
    }
    private var spring: Animation { .spring(response: 0.42 / max(settings.animSpeed, 0.1), dampingFraction: 0.74) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Group {
                    if open && settings.glassStyle {
                        // Settings > Island > Look > Glass: liquid glass, using the frost and darkness chosen there. It sits
                        // inside the flares at the top corners, which are black (the notch reaching out).
                        IslandGlass(shape: shape, frost: settings.glassMaterial, darkness: settings.glassTint,
                                    notchFade: settings.glassFade && !settings.floatingIsland,
                                    topRadius: settings.floatingIsland ? radius : 0, bottomRadius: radius)
                            .padding(.horizontal, ear)
                    } else if open {
                        Rectangle().fill(.black)
                    } else if settings.glassStyle && settings.floatingIsland {
                        // Attached to the notch the closed island has to be pure black, or it shows as a grey box
                        // beside the camera housing. Floating, it can be glass too.
                        IslandGlass(shape: shape, frost: settings.glassMaterial, darkness: settings.glassTint,
                                    notchFade: false, topRadius: radius, bottomRadius: radius)
                    } else { Rectangle().fill(.black) }
                }
                if open && settings.glassStyle && ear > 0 {
                    HStack(spacing: 0) {
                        // one point wider than the flare so it overlaps the glass: no hairline seam between them
                        Rectangle().fill(.black).frame(width: ear + 1, height: ear + 1, alignment: .leading)
                        Spacer(minLength: 0)
                        Rectangle().fill(.black).frame(width: ear + 1, height: ear + 1, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                content.padding(.horizontal, licenceOpen ? 0 : (open ? ear : ((player.track != nil || catShown) && status.toast == nil || status.toast.map(Self.isCompactToast) == true ? 0 : 12)))
            }
            .frame(width: w, height: h)
            .clipShape(outline)
            .overlay {
                if open && !settings.glassStyle {
                    outline
                        .stroke(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.08), .white.opacity(0.3)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if catPeekOn {
                    if settings.petChoice == 5 { GokuAttack() }
                    else { PixelCatPeek(cell: 1.5, floating: settings.floatingIsland, pet: settings.petChoice) }
                }
            }
            .offset(y: lift)
            .scaleEffect(settings.islandScale, anchor: .top)
            .opacity(settings.hideWhenIdle && player.track == nil && !catShown && status.toast == nil && !open && license.state != .expired ? 0.0 : 1.0)
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: NSURL.self) { obj, _ in
                        if let n = obj as? NSURL { DispatchQueue.main.async { tools.tray.add([n as URL]) } }
                    }
                }
                return true
            }
            .onChange(of: dropping) { _, over in
                dropIntent?.cancel()
                guard over else { return }
                // A file has to stay over the island a moment before the tray opens.
                let work = DispatchWorkItem {
                    if dropping { withAnimation(spring) { open = true; expanded = true; tab = 1 } }
                }
                dropIntent = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
            .onHover { hoverChanged($0) }
            // The window ignores the mouse while the pointer is away, so SwiftUI cannot see it arrive: the panel says so.
            .onReceive(NotificationCenter.default.publisher(for: .spindlePointer)) { n in
                if (n.object as? Bool) == true { hoverChanged(true) }
            }
            .onTapGesture {
                // Expired: a click opens the licence page even when the island is set to open on hover.
                if (settings.openOnClick || license.state == .expired) && !open { openIsland() }
            }
            .gesture(DragGesture(minimumDistance: 24).onEnded { v in
                guard open else { return }
                step(v.translation.width < 0 ? 1 : -1)
            })
            Spacer(minLength: 0)
        }
        // The spring belongs to the island itself (its width and height) and must stop here. It used to sit after the
        // frame below, so it also animated the island's placement inside the window. The window is resized and
        // re-centred at once, so that placement jumped by half the size change and then sprang back: the island
        // swung left and right whenever it was touched, hovered, or a pop-up appeared.
        .animation(spring)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transaction { $0.animation = nil }
        .onChange(of: open) { _, o in
            status.islandBusy = o          // the trial note waits while the island is in use
            if o {
                if settings.hapticsOn { Haptics.open() }
                expanded = settings.bigIsland; tab = 0; cardPage = 0
                watchOpenIsland()
            } else {
                mirrorOn = false                 // the camera goes off as soon as the island closes
                showLicence = false
                face.lock()
                stopWatching()
            }
        }
        .onChange(of: panelSize) { _, size in
            IslandPanel.current?.fit(width: size.width, height: size.height)
            if let delegate = NSApp.delegate as? AppDelegate {
                delegate.edges.forEach { $0.reposition() }
            }
        }
        // "Keep it open" in Settings takes effect straight away instead of waiting for the next hover.
        .onChange(of: settings.keepOpen) { _, on in withAnimation(spring) { open = on } }
        .onChange(of: license.state) { _, state in
            if state == .expired { withAnimation(spring) { open = false } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openLicencePage)) { _ in
            showLicence = true
            openIsland()
            DispatchQueue.main.async { IslandPanel.current?.makeKeyAndOrderFront(nil) }
        }
        .onDisappear { stopWatching(); stopScroll() }
        .onAppear {
            IslandPanel.current?.fit(width: panelSize.width, height: panelSize.height)
            if let delegate = NSApp.delegate as? AppDelegate {
                delegate.edges.forEach { $0.reposition() }
            }
            if settings.keepOpen { open = true }
            withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { spin = true }
            startScroll()
        }
        .onChange(of: player.track?.title) { _, _ in
            coverBump = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { coverBump = false }
            if let t = player.track { lyrics.load(title: t.title, artist: t.artist, duration: t.duration) }
        }
    }

    private func hoverChanged(_ hovering: Bool) {
        hoverIntent?.cancel()
        if !hovering {
            if pinned || settings.keepOpen || licenceTyping { return }
            if open { lastClose = Date() }
            withAnimation(spring) { open = false }
            return
        }
        // Hover mode only. Dragging a window or a file across the top of the screen must not open the island,
        // and it must not pop straight back up the instant it has closed.
        // Expired: hover always opens the licence page, even if "open on click" is on.
        guard !settings.openOnClick || license.state == .expired, !open, NSEvent.pressedMouseButtons == 0 else { return }
        guard Date().timeIntervalSince(lastClose) > 0.35 else { return }
        scheduleHoverOpen()
    }

    /// How big the island is on screen right now (the window no longer resizes; it only learns this for hit-testing).
    private var panelSize: CGSize {
        CGSize(width: w * settings.islandScale, height: (h + lift) * settings.islandScale)
    }

    // MARK: keep the island from hanging open

    @State private var hoverWatch: Timer?

    /// Where the island currently is on screen, in the bottom-left coordinates NSEvent reports.
    private var islandOnScreen: CGRect? {
        guard let f = NSScreen.main?.frame else { return nil }
        let width = w * settings.islandScale
        let height = h * settings.islandScale
        let top = f.maxY - lift
        return CGRect(x: f.midX - width / 2, y: top - height, width: width, height: height)
    }

    /// macOS only delivers the hover exit while this app is active, so a missed exit used to leave
    /// the island open over everything. While it is open, look at the pointer itself.
    private func watchOpenIsland() {
        guard hoverWatch == nil else { return }
        hoverWatch = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            DispatchQueue.main.async { closeIfPointerLeft() }
        }
    }

    private func closeIfPointerLeft() {
        guard open, !pinned, !settings.keepOpen, !dropping else { return }
        if licenceTyping { return }
        guard let box = islandOnScreen else { return }
        guard !box.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) else { return }
        lastClose = Date()
        withAnimation(spring) { open = false }
    }

    private func stopWatching() { hoverWatch?.invalidate(); hoverWatch = nil }

    /// Opens after the pointer has stayed on the island for a moment. Small wiggles do not matter: all that is checked is
    /// that the pointer is still on the island when the moment is up, so passing by never opens it but resting on it does.
    private func scheduleHoverOpen() {
        let work = DispatchWorkItem {
            guard NSEvent.pressedMouseButtons == 0, let box = islandOnScreen,
                  box.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) else { return }
            openIsland()
        }
        hoverIntent = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    /// The window is grown to the open size first and the animation starts one frame later. Before, the animation
    /// began in a window that was still the size of the closed island, so the card appeared cut off and then jumped.
    private func openIsland() {
        // Free days over: opening the island always shows the licence card, and it stays until closed
        // by hand so the "Thank You" note can show after the code is accepted.
        if license.state == .expired { showLicence = true }
        let k = settings.islandScale
        let big = settings.bigIsland && !showLicence
        let width = showLicence ? Self.licenceWidth : (big ? Self.dashWidth : Self.compactWidth)
        let height = showLicence ? Self.licenceHeight : (big ? Self.dashHeight : Self.compactHeight)
        IslandPanel.current?.fit(width: width * k, height: (height + lift) * k)
        DispatchQueue.main.async { withAnimation(spring) { open = true } }
    }

    // MARK: two-finger swipe between pages

    /// A sideways two-finger swipe steps to the next page, the way Needle moves between them. A
    /// local monitor is enough here: the island is this app's own window, so its events come to us.
    private func startScroll() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            handleScroll(e)
            return e
        }
    }

    private func stopScroll() {
        if let m = scrollMonitor { NSEvent.removeMonitor(m) }
        scrollMonitor = nil
    }

    /// One page per gesture: a swipe arrives as a stream of small deltas, so only the first one
    /// after a short pause is allowed to move.
    private func handleScroll(_ e: NSEvent) {
        guard open, abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), abs(e.scrollingDeltaX) > 2 else { return }
        let now = Date()
        guard now.timeIntervalSince(lastStep) > 0.35 else { return }
        lastStep = now
        step(e.scrollingDeltaX < 0 ? 1 : -1)
    }

    @ViewBuilder private func gate<V: View>(_ v: V) -> some View {
        if settings.faceLockOn && !face.unlocked { LockedPage(face: face) } else { v }
    }

    /// A swipe moves between the compact card's pages, or down the dashboard's icon rail.
    private func step(_ d: Int) {
        if expanded {
            let all = railItems
            guard let i = all.firstIndex(of: rail) else { return }
            let n = max(0, min(all.count - 1, i + d))
            withAnimation(spring) { rail = all[n] }
        } else {
            withAnimation(spring) { cardPage = max(0, min(3, cardPage + d)) }
        }
    }

    @ViewBuilder private var content: some View {
        if open {
            if licenceOpen {
                LicenceEntryView(width: Self.licenceLayoutWidth, close: { withAnimation(spring) { open = false } })
                    .scaleEffect(Self.licenceScale, anchor: .top)
                    .frame(width: Self.licenceWidth, height: Self.licenceHeight, alignment: .top)
                    .clipped()
            } else {
                let t = player.track ?? Track(title: "Nothing playing")
                if expanded { dashboard(t) } else { compactCard(t) }
            }
        } else if license.state == .expired {
            Color.clear                                   // nothing shown: the notch stays the size of the camera housing
        } else if let toast = status.toast {
            toastView(toast)
        } else if catShown {
            catIsland
        } else if let t = player.track {
            compact(t)
        }
    }

    // MARK: the compact card (open, not expanded)

    private func iconButton(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                .frame(width: 26, height: 26).background(Circle().fill(.white.opacity(0.14)))
        }
        .buttonStyle(PressScale())
    }

    private func cover(_ t: Track, _ size: CGFloat) -> some View {
        Group {
            if settings.turntable {
                TurntableView(url: t.artworkURL, size: size, playing: t.isPlaying)
            } else {
                AsyncImage(url: t.artworkURL) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default: Color.gray.opacity(0.3).overlay(reel(size * 0.5))
                    }
                }
                    .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.18))
            }
        }
        .scaleEffect(coverBump ? 1.08 : 1).animation(.spring(response: 0.3, dampingFraction: 0.5), value: coverBump)
    }

    private func pauseButton(_ t: Track) -> some View {
        Button { player.send("playpause") } label: {
            Image(systemName: t.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                .frame(width: 30, height: 26)
        }
        .buttonStyle(PressScale())
    }

    private func notchTime(_ s: Double) -> String {
        let v = Int(max(0, s))
        return String(format: "%d:%02d", v / 60, v % 60)
    }

    /// Elapsed time, a bar, and the length. The bar glides (redrawn four times a second from the last reading) and can be
    /// tapped or dragged to jump to another point in the song.
    private func progressRow(_ t: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { tl in
            let since: Double = t.isPlaying ? tl.date.timeIntervalSince(t.polledAt) : 0
            let pos: Double = min(t.duration, t.position + since)
            let live: CGFloat = CGFloat(min(1.0, pos / max(t.duration, 1)))
            let frac: CGFloat = scrub ?? live
            let shown: Double = Double(frac) * t.duration
            let real: Bool = !t.source.isEmpty          // "Nothing playing" is a placeholder with no length
            HStack(spacing: 8) {
                Text(real ? notchTime(shown) : "–:––").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(.white.opacity(0.92)).frame(width: max(0, g.size.width * frac))
                    }
                    .frame(height: scrub == nil ? 4 : 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard real else { return }
                            scrub = min(max(v.location.x / max(g.size.width, 1), 0), 1)
                        }
                        .onEnded { v in
                            guard real else { scrub = nil; return }
                            let f = min(max(v.location.x / max(g.size.width, 1), 0), 1)
                            player.seek(to: Double(f) * t.duration)
                            scrub = nil
                        })
                }
                .frame(height: 16)
                Text(real ? notchTime(t.duration) : "–:––").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
            }
            .animation(.easeOut(duration: 0.12), value: scrub == nil)
        }
    }

    private func eqView(_ t: Track) -> some View {
        Group {
            if settings.eqOn {
                EqualizerBars(audio: audio, playing: t.isPlaying, count: settings.eqBars, rainbow: settings.eqColorMode == 1, gain: settings.eqSensitivity, pixel: settings.eqStyle == 1)
            }
        }
    }

    private func controls(_ t: Track, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ctl("backward.fill", "previous track")
            pauseButton(t)
            ctl("forward.fill", "next track")
        }
    }

    private func compactCard(_ t: Track) -> some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 5) {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule().fill(.white.opacity(cardPage == i ? 0.95 : 0.35))
                            .frame(width: cardPage == i ? 18 : 6, height: 6)
                            .onTapGesture { withAnimation(spring) { cardPage = i } }
                    }
                }
                Spacer()
                iconButton("arrow.up.left.and.arrow.down.right") { withAnimation(spring) { expanded = true } }
            }
            .padding(.horizontal, 12).padding(.top, 6).frame(height: 26)

            Group {
                switch cardPage {
                case 1:  weatherMini
                case 2:  MirrorPage()
                case 3:  ClipboardPage(clip: tools.clip, compact: true)
                default: musicMini(t)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 8)
            .frame(maxHeight: .infinity)
        }
    }

    private func musicMini(_ t: Track) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                cover(t, 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    Text(t.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer()
                eqView(t)
            }
            progressRow(t)
            ZStack {
                controls(t, spacing: 30)
                HStack {
                    if settings.islandHeartOn { LikeButton(diary: tools.diary, player: player, track: t) }
                    Spacer()
                    Button { withAnimation(spring) { expanded = true } } label: {
                        Image(systemName: "laptopcomputer").font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                    }.buttonStyle(PressScale())
                }
            }
        }
    }

    private var weatherMini: some View {
        HStack(spacing: 14) {
            Image(systemName: weather.symbol).symbolRenderingMode(.multicolor).font(.system(size: 42))
            VStack(alignment: .leading, spacing: 2) {
                Text(weather.now.map { "\(settings.temp($0))°" } ?? "–").font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                Text(weather.now == nil ? (weather.error ?? "Loading…") : weather.rainNote)
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let hi = weather.high, let lo = weather.low {
                    Text("↑\(settings.temp(hi))°  ↓\(settings.temp(lo))°").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                }
                if let place = weather.place { Text(place).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)) }
            }
        }
    }

    // MARK: the wide dashboard (open and expanded)

    private func tabPill(_ label: String, _ icon: String, _ index: Int) -> some View {
        Button { withAnimation(spring) { tab = index } } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12))
                Text(label).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(tab == index ? 1 : 0.6))
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(tab == index ? 0.22 : 0)))
        }
        .buttonStyle(.plain)
    }

    private var columnDivider: some View {
        Rectangle().fill(.white.opacity(0.12)).frame(width: 1).padding(.vertical, 8)
    }

    private func dashboard(_ t: Track) -> some View {
        let avail: CGFloat = Self.dashWidth - ear * 2
        return dashboardBody(t)
            .frame(width: avail / Self.dashScale, height: Self.dashHeight / Self.dashScale)
            .scaleEffect(Self.dashScale, anchor: .topLeading)
            .frame(width: avail, height: Self.dashHeight, alignment: .topLeading)
    }

    private func dashboardBody(_ t: Track) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                tabPill("Now", "house.fill", 0)
                tabPill("Tray", "tray.fill", 1)
                Spacer()
                iconButton(pinned ? "pin.fill" : "pin") { settings.keepOpen.toggle() }
                iconButton("arrow.down.right.and.arrow.up.left") { withAnimation(spring) { expanded = false } }
            }
            .padding(.horizontal, 14).padding(.top, 8).frame(height: 32)

            if tab == 0 {
                HStack(spacing: 0) {
                    // The music player and the mirror live on the first page only. Every other page gets the whole width.
                    if activeRail == railItems[0] {
                        musicColumn(t).frame(width: 218)
                        columnDivider
                        mirrorColumn.frame(width: 96)
                        columnDivider
                    }
                    railContent
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 11).padding(.bottom, 8)

                // Rail buttons moved to the bottom, larger and easier to tap.
                railBarBottom
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            } else {
                gate(TrayPage(tray: tools.tray)).padding(.horizontal, 18).padding(.bottom, 12)
            }
        }
    }

    /// Rail icons laid out horizontally at the bottom of the dashboard so they are easy to tap.
    private var railBarBottom: some View {
        let items = railItems
        return HStack(spacing: 6) {
            ForEach(items) { item in
                Button { withAnimation(spring) { rail = item } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 14, weight: .semibold))
                        Text(item.title).font(.system(size: 8, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(.white.opacity(activeRail == item ? 1 : 0.6))
                    .frame(width: 46, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(activeRail == item ? 0.25 : 0.08)))
                }
                .buttonStyle(PressScale())
                .help(item.title)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func musicColumn(_ t: Track) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                cover(t, 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    Text(t.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                eqView(t)
            }
            HStack(spacing: 22) {
                controls(t, spacing: 24)
                if settings.islandHeartOn { LikeButton(diary: tools.diary, player: player, track: t) }
            }
            .padding(.leading, 66)
            progressRow(t)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
    }

    /// The round Mirror button: tap it and the camera appears inside the circle; tap again to switch it off.
    private var mirrorColumn: some View {
        Button { withAnimation(spring) { mirrorOn.toggle() } } label: {
            ZStack {
                Circle().fill(.white.opacity(0.10))
                if mirrorOn {
                    MirrorCircle().clipShape(Circle()).padding(3)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "web.camera").font(.system(size: 24))
                        Text("Mirror").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
                Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1)
            }
            .frame(width: 80, height: 80)
        }
        .buttonStyle(PressScale())
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var railContent: some View {
        switch activeRail {
        case .weather:    weatherCard
        case .calendar:   CalendarPage()
        case .clock:      ClockPage(clock: tools.clock)
        case .tasks:      gate(TasksPage(tasks: tools.tasks))
        case .notes:      gate(NotesPage(notes: tools.notes))
        case .clipboard:  ClipboardPage(clip: tools.clip)
        case .status:     statusPage
        case .diary:      gate(DiaryPage(diary: tools.diary))
        case .typing:     TypingPage(typing: tools.typing)
        case .wallpapers: WallpapersPage()
        case .mini:       MiniAppsPage(mini: tools.mini)
        }
    }

    /// The dashboard icons that are switched on in Settings (never none, so there is always something to show).
    private var railItems: [RailItem] {
        let on = RailItem.allCases.filter { settings.railOn($0.key) }
        return on.isEmpty ? [.weather] : on
    }
    private var activeRail: RailItem { railItems.contains(rail) ? rail : railItems[0] }

    private var placeSuffix: String {
        guard let place = weather.place else { return "" }
        return "  ·  " + place
    }

    /// Current weather, high and low, whether rain is coming, and the next six days.
    private var weatherCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: weather.symbol).symbolRenderingMode(.multicolor).font(.system(size: 34))
                Text(weather.now.map { "\(settings.temp($0))°" } ?? "–").font(.system(size: 30, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(weather.now == nil ? (weather.error ?? "Loading…") : weather.rainNote)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    if let hi = weather.high, let lo = weather.low {
                        Text("↑\(settings.temp(hi))°  ↓\(settings.temp(lo))°\(placeSuffix)")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            HStack(spacing: 0) {
                ForEach(weather.daily) { d in
                    VStack(spacing: 4) {
                        Text("\(d.id)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                        Image(systemName: d.symbol).symbolRenderingMode(.multicolor).font(.system(size: 17))
                        Text("\(settings.temp(d.high))°").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Text("Weather: MET Norway").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    // MARK: pages
    private func reel(_ size: CGFloat) -> some View {
        Image(systemName: "opticaldisc.fill").resizable().frame(width: size, height: size)
            .foregroundStyle(.white.opacity(0.9)).rotationEffect(.degrees(spin ? 360 : 0))
    }

    /// Album cover cut like a little record, so the left of the notch turns while the music plays.
    private func disc(_ t: Track, _ size: CGFloat) -> some View {
        ZStack {
            AsyncImage(url: t.artworkURL) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                default: Color.gray.opacity(0.3)
                }
            }
                .frame(width: size, height: size).clipShape(Circle())
            Circle().fill(.black).frame(width: size * 0.18)      // spindle hole
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 0.5))
        .clipShape(Circle())
        .rotationEffect(.degrees(spin ? 360 : 0))
    }

    static func isCompactToast(_ t: Toast) -> Bool { t.battery != nil || t.level != nil }

    /// Pop-ups live on the two sides of the notch. Volume, brightness and charging use exactly the frame of the
    /// closed music island: the icon sits where the record sits, the level bar (or percentage) where the equaliser sits.
    @ViewBuilder private func toastView(_ toast: Toast) -> some View {
        if toast.trial {
            // "◷  2 DAYS TRIAL LEFT": the hourglass in the left wing, the words in the right wing, the camera between them.
            // Kept narrow so the notch stays close to the camera housing.
            let inner: CGFloat = Self.closedHeight - 12
            HStack(spacing: 0) {
                Image(systemName: toast.icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    .frame(width: Self.trialWing, height: inner, alignment: .center)
                Spacer(minLength: 0)
                Text(toast.text).font(.system(size: 9, weight: .semibold)).tracking(0.4).foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .padding(.horizontal, 4)
                    .frame(width: Self.trialWing, height: inner, alignment: .center)
            }
            .padding(.horizontal, 5)
            .frame(height: Self.closedHeight)
            .contentShape(Rectangle())
            .onTapGesture { TrialPanelController.show() }       // an active trial: click for its details
            .accessibilityLabel(toast.text)
        } else if Self.isCompactToast(toast) {
            let inner: CGFloat = Self.closedHeight - 12
            HStack(spacing: 0) {
                Group {
                    if let b = toast.battery {
                        BatteryView(percent: b, charging: toast.charging).scaleEffect(0.62)
                    } else {
                        Image(systemName: toast.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .symbolEffect(.bounce, value: toast.level ?? 0)
                    }
                }
                .frame(width: Self.wing, height: inner, alignment: .center)
                Spacer(minLength: 0)
                Group {
                    if let b = toast.battery {
                        Text("\(b)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                            .minimumScaleFactor(0.7).lineLimit(1).contentTransition(.numericText())
                    } else if let lv = toast.level {
                        HUDBar(level: lv, width: Self.wing - 10)
                    }
                }
                .frame(width: Self.wing, height: inner, alignment: .center)
                .clipped()
            }
            .padding(.horizontal, 5)          // pulls both toast icons 5 pt in from the island's edges
            .frame(height: Self.closedHeight)
        } else {
            HStack(spacing: 0) {
                if toast.icon == "alarm.fill" { ShakeIcon(name: toast.icon) } else { PopIcon(name: toast.icon) }
                Spacer(minLength: 8)
                Text(toast.text).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.closedHeight)
        }
    }

    /// Closed island while no music is playing. No player at all: the cat sleeps. A player that is paused or stopped:
    /// the cat walks about. (While music plays the cat only peeks round the island's edge, see `catPeek`.)
    private var catIsland: some View {
        let inner: CGFloat = Self.closedHeight - 12
        let sleepy = player.track == nil
        return HStack(spacing: 0) {
            PetView(choice: settings.petChoice, mode: sleepy ? .sleep : .walk, travel: sleepy ? 0 : 5)
                .frame(width: Self.wing, height: settings.petChoice == 5 ? Self.closedHeight : inner,
                       alignment: settings.petChoice == 5 ? .bottom : .bottomLeading)
                .padding(.leading, settings.petChoice == 5 ? 0 : (sleepy ? 8 : 3))            // asleep it sits 3 pt nearer the camera; walking it needs the room to roam
            Spacer(minLength: 0)
            Group { if sleepy { PixelZZ(cell: 1.2) } }
                .frame(width: Self.wing, height: inner, alignment: .center)
                .padding(.trailing, 10)
                .clipped()
        }
        .frame(height: Self.closedHeight)
    }

    /// Music is playing: every 10 seconds the cat's head slides out from behind an edge of the island, paws on the edge, looks about, and goes back.
    private var catPeekOn: Bool { settings.catOn && !open && status.toast == nil && license.state != .expired && (player.track?.isPlaying ?? false) }

    private func compact(_ t: Track) -> some View {
        // Closed notch: the record turns on the left and the bars on the right, both vertically centred
        // and aligned with where the music controls sit in the open card. Both sit fully outside the
        // camera housing. The heart now lives on the open card, under the progress bar.
        let inner: CGFloat = Self.closedHeight - 12                 // never taller than the notch band
        return HStack(spacing: 0) {
            MiniVinyl(url: t.artworkURL, size: min(18, inner), playing: t.isPlaying)
                .frame(width: Self.wing, alignment: .leading)
                .padding(.leading, 10)
            Spacer(minLength: 0)
            Group {
                if settings.eqOn {
                    EqualizerBars(audio: audio, playing: t.isPlaying, count: min(settings.eqBars, 4), rainbow: settings.eqColorMode == 1,
                                  gain: settings.eqSensitivity, maxHeight: min(16, inner), barWidth: 2.5, gap: 2, pixel: settings.eqStyle == 1)
                } else {
                    Image(systemName: "waveform").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: Self.wing, height: inner, alignment: .center)
            .padding(.trailing, 10)
            .clipped()
        }
        .frame(height: Self.closedHeight)
    }

    private var statusPage: some View {
        VStack(spacing: 10) {
            if let h = status.headphones {
                HStack(spacing: 6) {
                    TurningAirPods(level: h.left ?? h.main)
                    Text(h.name).lineLimit(1)
                    Spacer()
                }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                HStack(spacing: 14) {
                    level("L", h.left ?? h.main)
                    level("R", h.right)
                    level("Case", h.caseLevel)
                }
            } else {
                Text("No headphones connected").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    BatteryView(percent: status.batteryPercent ?? 0, charging: status.charging)
                    Text(status.batteryPercent.map { "\($0)%" } ?? "–").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                }
                .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(.white.opacity(0.14)))
                if let f = status.focus { chip("moon.fill", f) }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func level(_ label: String, _ v: Int?) -> some View {
        if let v {
            VStack(spacing: 3) {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(v < 20 ? Color.red : Color.white).frame(width: 64 * CGFloat(v) / 100)
                }.frame(width: 64, height: 6).animation(spring, value: v)
                Text("\(label) \(v)%").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func chip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(.white.opacity(0.14)))
    }

    // MARK: controls
    private func ctl(_ icon: String, _ cmd: String) -> some View {
        Button { player.send(cmd) } label: { Image(systemName: icon).foregroundStyle(.white) }.buttonStyle(PressScale())
    }
}
