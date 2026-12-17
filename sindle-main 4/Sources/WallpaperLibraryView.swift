import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings > Wallpapers: a library with categories, search, import and drag and drop, a live preview with display mode,
/// position, zoom and non-destructive adjustments, live (video) wallpapers and automatic rotation.
struct WallpaperLibraryView: View {
    @ObservedObject private var lib = WallLibrary.shared
    @ObservedObject private var live = LiveWallpaper.shared
    @State private var search = ""
    @State private var previewImage: NSImage?
    @State private var dropTargeted = false
    @State private var renameText: String?
    @State private var confirmRemove = false
    @State private var dragStart: (x: Double, y: Double)?

    private let modes = ["Fill Screen", "Fit", "Stretch", "Centre", "Crop"]
    private let intervals: [(String, Int)] = [("5 min", 5), ("15 min", 15), ("30 min", 30), ("1 hour", 60), ("6 hours", 360), ("Daily", 1440)]

    private var selected: WallItem? { lib.item(lib.prefs.selectedID) }
    private var screenPx: CGSize {
        let s = NSScreen.main
        return CGSize(width: (s?.frame.width ?? 1440) * (s?.backingScaleFactor ?? 2), height: (s?.frame.height ?? 900) * (s?.backingScaleFactor ?? 2))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !lib.messages.isEmpty { messageBanner }
            previewSection
            if let sel = selected {
                if sel.isVideo { liveSection } else { adjustSection }
            }
            rotationSection
            librarySection
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in handleDrop(providers) }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.accentColor.opacity(0.08)).allowsHitTesting(false)
            }
        }
        .task(id: lib.prefs.selectedID) { await loadPreview() }
        .confirmationDialog("Remove this wallpaper from the library?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove from Library", role: .destructive) { if let s = selected { lib.remove(s) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only Spindle's copy is deleted. The original file you imported is not touched.") }
    }

    // MARK: pieces

    private var messageBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lib.messages.enumerated()), id: \.offset) { _, m in
                Label(m, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
            }
            Button("Dismiss") { lib.messages = [] }.buttonStyle(.link).font(.system(size: 11))
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack {
                    Color.black
                    if let img = previewImage, let sel = selected, !sel.isVideo || true {
                        let rect = WallGeometry.placement(image: img.size, target: geo.size, mode: lib.prefs.mode, zoom: lib.prefs.zoom,
                                                          offX: lib.prefs.offX, offY: lib.prefs.offY, reference: screenPx.width)
                        Image(nsImage: img).resizable().frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    } else {
                        Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .brightness(lib.prefs.brightness)
                .contrast(lib.prefs.contrast)
                .blur(radius: lib.prefs.blur * geo.size.width / 1440)
                .overlay(Color.black.opacity(lib.prefs.dim))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        guard let img = previewImage else { return }
                        if dragStart == nil { dragStart = (lib.prefs.offX, lib.prefs.offY) }
                        let r = WallGeometry.range(image: img.size, target: geo.size, mode: lib.prefs.mode, zoom: lib.prefs.zoom, reference: screenPx.width)
                        lib.prefs.offX = min(1, max(-1, dragStart!.x + Double(v.translation.width / r.x)))
                        lib.prefs.offY = min(1, max(-1, dragStart!.y + Double(v.translation.height / r.y)))
                    }
                    .onEnded { _ in dragStart = nil })
                .help("Drag to move the picture")
            }
            .aspectRatio(screenPx.width / max(1, screenPx.height), contentMode: .fit)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)

            if let sel = selected {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(sel.name).font(.system(size: 13, weight: .semibold))
                        Text([sel.category, sel.resolution].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { lib.toggleFavourite(sel) } label: { Image(systemName: sel.favourite ? "heart.fill" : "heart") }
                        .help(sel.favourite ? "Remove from Favourites" : "Add to Favourites")
                    Button("Apply Wallpaper") { lib.apply(sel) }.buttonStyle(.borderedProminent)
                }
                if let _ = renameText {
                    HStack {
                        TextField("Name", text: Binding(get: { renameText ?? "" }, set: { renameText = $0 }))
                            .textFieldStyle(.roundedBorder).onSubmit { commitRename(sel) }
                        Button("Save") { commitRename(sel) }
                        Button("Cancel") { renameText = nil }
                    }
                }
                HStack(spacing: 14) {
                    Button("Rename") { renameText = sel.name }.buttonStyle(.link)
                    if sel.isImported { Button("Remove from Library", role: .destructive) { confirmRemove = true }.buttonStyle(.link) }
                    Text("Sets the desktop picture on every screen. The lock screen shows the same picture.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
            } else {
                Text("Pick a wallpaper below, or drop a picture or MP4 here.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private var adjustSection: some View {
        panel("Display and adjustments") {
            HStack {
                Text("Display").font(.system(size: 13))
                Spacer()
                Picker("", selection: Binding(get: { lib.prefs.mode }, set: { lib.prefs.mode = $0 })) {
                    ForEach(0..<modes.count, id: \.self) { Text(modes[$0]).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 150)
            }
            slider("Scale", Binding(get: { lib.prefs.zoom }, set: { lib.prefs.zoom = $0 }), 0.5...3, "%.2f×")
            slider("Horizontal", Binding(get: { lib.prefs.offX }, set: { lib.prefs.offX = $0 }), -1...1, "%.2f")
            slider("Vertical", Binding(get: { lib.prefs.offY }, set: { lib.prefs.offY = $0 }), -1...1, "%.2f")
            Divider().opacity(0.2)
            slider("Brightness", Binding(get: { lib.prefs.brightness }, set: { lib.prefs.brightness = $0 }), -0.5...0.5, "%.2f")
            slider("Contrast", Binding(get: { lib.prefs.contrast }, set: { lib.prefs.contrast = $0 }), 0.5...1.5, "%.2f")
            slider("Blur", Binding(get: { lib.prefs.blur }, set: { lib.prefs.blur = $0 }), 0...20, "%.0f")
            slider("Dim", Binding(get: { lib.prefs.dim }, set: { lib.prefs.dim = $0 }), 0...0.8, "%.2f")
            HStack {
                Text("Adjustments never change the original file. They are applied when you press Apply Wallpaper.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button("Reset") {
                    lib.prefs.zoom = 1; lib.prefs.offX = 0; lib.prefs.offY = 0
                    lib.prefs.brightness = 0; lib.prefs.contrast = 1; lib.prefs.blur = 0; lib.prefs.dim = 0; lib.prefs.mode = 0
                }
            }
        }
    }

    private var liveSection: some View {
        panel("Live wallpaper") {
            HStack(spacing: 10) {
                Button(live.isActive && live.isPlaying ? "Pause" : "Play") {
                    if !live.isActive, let s = selected { lib.apply(s) } else { live.setPaused(live.isPlaying) }
                }
                Button("Stop and restore picture") { live.stop() }.disabled(!live.isActive)
                Spacer()
            }
            Toggle("Loop", isOn: Binding(get: { lib.prefs.liveLoop }, set: { lib.prefs.liveLoop = $0 }))
            Toggle("Mute", isOn: Binding(get: { lib.prefs.liveMute }, set: { lib.prefs.liveMute = $0; live.setMuted($0) }))
            HStack {
                Text("Performance").font(.system(size: 13))
                Spacer()
                Picker("", selection: Binding(get: { lib.prefs.livePolicy }, set: { lib.prefs.livePolicy = $0; live.setPolicy($0) })) {
                    Text("Always play").tag(0)
                    Text("Play when the desktop is visible").tag(1)
                    Text("Pause in Low Power Mode").tag(2)
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 230)
            }
            Text("Video plays just above the desktop picture and under your icons. It pauses when the screens sleep.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private var rotationSection: some View {
        panel("Automatic rotation") {
            Toggle("Change the wallpaper automatically", isOn: Binding(get: { lib.prefs.rotationOn }, set: { lib.prefs.rotationOn = $0 }))
            if lib.prefs.rotationOn {
                HStack {
                    Text("Every").font(.system(size: 13)); Spacer()
                    Picker("", selection: Binding(get: { lib.prefs.rotationMinutes }, set: { lib.prefs.rotationMinutes = $0 })) {
                        ForEach(intervals, id: \.1) { Text($0.0).tag($0.1) }
                    }.labelsHidden().pickerStyle(.menu).frame(width: 110)
                }
                Toggle("Random order", isOn: Binding(get: { lib.prefs.rotationRandom }, set: { lib.prefs.rotationRandom = $0 }))
                HStack {
                    Text("From").font(.system(size: 13)); Spacer()
                    Picker("", selection: Binding(get: { lib.prefs.rotationCategory }, set: { lib.prefs.rotationCategory = $0 })) {
                        ForEach(WallCategory.allCases.filter { $0 != .live }) { Text($0.rawValue).tag($0.rawValue) }
                    }.labelsHidden().pickerStyle(.menu).frame(width: 170)
                }
                HStack(spacing: 10) {
                    Text("Next").font(.system(size: 13)); Spacer()
                    if let n = lib.nextUp { WallThumbView(item: n).frame(width: 72, height: 45).clipShape(RoundedRectangle(cornerRadius: 6)); Text(n.name).font(.system(size: 11)) }
                    else { Text("Nothing in this category").font(.system(size: 11)).foregroundStyle(.secondary) }
                    Button("Next now") { lib.rotateNow() }.disabled(lib.nextUp == nil)
                }
            }
        }
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(WallCategory.allCases) { c in
                        let on = lib.prefs.category == c.rawValue
                        Button { withAnimation(.easeOut(duration: 0.15)) { lib.prefs.category = c.rawValue } } label: {
                            Label(c.rawValue, systemImage: c.symbol).font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(on ? Color.accentColor : Color.white.opacity(0.09)))
                                .foregroundStyle(on ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.rawValue)
                    }
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search wallpapers", text: $search).textFieldStyle(.plain)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                Picker("", selection: Binding(get: { lib.prefs.sort }, set: { lib.prefs.sort = $0 })) {
                    Text("Date added").tag(0); Text("Name").tag(1); Text("Category").tag(2)
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 120)
                Button { chooseFiles() } label: { Label(lib.importing ? "Importing…" : "Add", systemImage: "plus") }
                    .disabled(lib.importing)
            }
            let list = lib.items(in: lib.prefs.category, search: search)
            if list.isEmpty {
                Text(lib.prefs.category == WallCategory.favourites.rawValue ? "No favourites yet. Tap the heart on a wallpaper." : "Nothing here yet.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)], spacing: 10) {
                    ForEach(list) { w in card(w) }
                }
            }
            Text("\(list.count) wallpaper\(list.count == 1 ? "" : "s")").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private func card(_ w: WallItem) -> some View {
        let isSel = lib.prefs.selectedID == w.id
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                WallThumbView(item: w).frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isSel ? Color.accentColor : Color.white.opacity(0.1), lineWidth: isSel ? 2.5 : 1))
                HStack(spacing: 4) {
                    if w.isVideo { Image(systemName: "play.fill").font(.system(size: 8)).padding(4).background(Circle().fill(.black.opacity(0.55))).foregroundStyle(.white) }
                    Button { lib.toggleFavourite(w) } label: {
                        Image(systemName: w.favourite ? "heart.fill" : "heart").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(w.favourite ? Color.pink : Color.white)
                            .padding(5).background(Circle().fill(.black.opacity(0.45)))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Favourite")
                }
                .padding(5)
            }
            Text(w.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
            Text([w.category, w.resolution].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        }
        .scaleEffect(isSel ? 1.0 : 0.985)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { lib.prefs.selectedID = w.id } }
        .onTapGesture(count: 2) { lib.apply(w) }
        .contextMenu {
            Button("Apply Wallpaper") { lib.apply(w) }
            Button(w.favourite ? "Remove from Favourites" : "Add to Favourites") { lib.toggleFavourite(w) }
            Button("Rename…") { lib.prefs.selectedID = w.id; renameText = w.name }
            if w.isImported { Button("Remove from Library", role: .destructive) { lib.prefs.selectedID = w.id; confirmRemove = true } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(w.name), \(w.category)")
        .accessibilityAddTraits(isSel ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: helpers

    private func panel<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
        .font(.system(size: 13))
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ fmt: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13)).frame(width: 90, alignment: .leading)
            Slider(value: value, in: range)
            Text(String(format: fmt, value.wrappedValue)).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
        }
    }

    private func commitRename(_ item: WallItem) {
        if let n = renameText { lib.rename(item, to: n) }
        renameText = nil
    }

    private func loadPreview() async {
        guard let sel = selected else { previewImage = nil; return }
        previewImage = await WallThumbs.preview(sel, url: lib.fileURL(sel))
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png, .heic, .webP, .mpeg4Movie]
        panel.message = "Choose pictures or MP4 videos to add to the library. Your originals are copied, never changed."
        if panel.runModal() == .OK {
            let urls = panel.urls
            Task { await lib.importFiles(urls) }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var urls: [URL] = []
        let group = DispatchGroup()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let d = item as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { urls.append(u) }
                else if let u = item as? URL { urls.append(u) }
                group.leave()
            }
        }
        group.notify(queue: .main) { let found = urls; Task { await lib.importFiles(found) } }
        return !providers.isEmpty
    }
}

/// A thumbnail that loads itself in the background and is cached.
struct WallThumbView: View {
    let item: WallItem
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .clipped()
        .task(id: item.id) { image = await WallThumbs.image(item, url: WallLibrary.shared.fileURL(item)) }
    }
}
