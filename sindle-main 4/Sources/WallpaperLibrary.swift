import SwiftUI
import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - model

struct WallItem: Identifiable, Codable, Hashable {
    enum Source: Codable, Hashable { case painted(Int), imported(String), system(String) }
    var id: String
    var name: String
    var tags: [String]
    var source: Source
    var added: Date = .distantPast
    var width = 0
    var height = 0
    var isVideo = false
    var hash: String?
    // Filled in from the library's flags (they are not part of the stored item).
    var favourite = false
    var lastUsed: Date?

    var isImported: Bool { if case .imported = source { return true }; return false }
    var isPainted: Bool { if case .painted = source { return true }; return false }
    var category: String { tags.first ?? (isImported ? "My Wallpapers" : "Wallpaper") }
    var resolution: String { width > 0 ? "\(width)×\(height)" : (isPainted ? "Painted" : "") }
}

struct WallFlags: Codable {
    var favourite = false
    var lastUsed: Date?
    var name: String?
}

/// Everything the Wallpapers page remembers. Adjustments are non-destructive: they are applied when a wallpaper is
/// set, and the imported file is never touched.
struct WallPrefs: Codable {
    var mode = 0                 // 0 Fill, 1 Fit, 2 Stretch, 3 Centre, 4 Crop
    var zoom = 1.0
    var offX = 0.0
    var offY = 0.0
    var brightness = 0.0
    var contrast = 1.0
    var blur = 0.0
    var dim = 0.0
    var sort = 0                 // 0 Date added, 1 Name, 2 Category
    var category = WallCategory.all.rawValue
    var selectedID: String?
    var rotationOn = false
    var rotationMinutes = 30
    var rotationRandom = true
    var rotationCategory = WallCategory.all.rawValue
    var liveLoop = true
    var liveMute = true
    var livePolicy = 0           // 0 Always, 1 Only when the desktop is visible, 2 Pause in Low Power Mode

    var hasAdjustments: Bool { brightness != 0 || contrast != 1 || blur > 0 || dim > 0 }
    var needsRender: Bool { mode == 4 || zoom != 1 || offX != 0 || offY != 0 || hasAdjustments }
}

enum WallCategory: String, CaseIterable, Identifiable, Codable {
    case all = "All Wallpapers", macOS = "macOS Wallpapers", nature = "Nature", landscapes = "Landscapes",
         abstract = "Abstract", minimal = "Minimal", dark = "Dark", live = "Live Wallpapers",
         mine = "My Wallpapers", recent = "Recently Added", favourites = "Favourites"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"; case .macOS: return "apple.logo"; case .nature: return "leaf"
        case .landscapes: return "mountain.2"; case .abstract: return "scribble.variable"; case .minimal: return "circle.lefthalf.filled"
        case .dark: return "moon"; case .live: return "play.rectangle"; case .mine: return "person.crop.square"
        case .recent: return "clock"; case .favourites: return "heart"
        }
    }
}

private struct WallStoreFile: Codable {
    var imported: [WallItem] = []
    var flags: [String: WallFlags] = [:]
    var prefs = WallPrefs()
}

enum WallPaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Spindle/Wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var files: URL {
        let d = root.appendingPathComponent("Files", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var applied: URL {
        let d = root.appendingPathComponent("Applied", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var json: URL { root.appendingPathComponent("library.json") }

    /// True only for a plain file name made by the app (UUID.ext). It rejects slashes, `..`
    /// and other paths, so a hand-edited library.json cannot point outside the Wallpapers folder.
    static func isSafeStoredName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128, name != ".", name != ".." else { return false }
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return name.unicodeScalars.allSatisfy { ok.contains($0) }
    }
}

// MARK: - geometry shared by the preview and the real wallpaper

enum WallGeometry {
    /// Where the picture sits inside a target of the given size (top-left origin). The same function draws the live preview
    /// and the final wallpaper, so what you see is what gets set. Aspect ratio is kept unless the mode is Stretch.
    /// `reference` is the real screen width in pixels (Centre shows the picture at its own pixel size on that screen).
    static func placement(image: CGSize, target: CGSize, mode: Int, zoom: Double, offX: Double, offY: Double,
                          reference: CGFloat? = nil) -> CGRect {
        guard image.width > 0, image.height > 0, target.width > 0, target.height > 0 else {
            return CGRect(origin: .zero, size: target)
        }
        var w: CGFloat, h: CGFloat
        switch mode {
        case 1:
            let s = min(target.width / image.width, target.height / image.height)
            w = image.width * s; h = image.height * s
        case 2:
            w = target.width; h = target.height
        case 3:
            let k = target.width / (reference ?? target.width)
            w = image.width * k; h = image.height * k
        default:
            let s = max(target.width / image.width, target.height / image.height)
            w = image.width * s; h = image.height * s
        }
        let z = CGFloat(max(0.5, min(10, zoom)))
        w *= z; h *= z
        let rx = max(abs(w - target.width) / 2, target.width * 0.1)
        let ry = max(abs(h - target.height) / 2, target.height * 0.1)
        return CGRect(x: (target.width - w) / 2 + CGFloat(offX) * rx,
                      y: (target.height - h) / 2 + CGFloat(offY) * ry, width: w, height: h)
    }

    /// How far a drag of one point moves the picture, in offset units.
    static func range(image: CGSize, target: CGSize, mode: Int, zoom: Double, reference: CGFloat? = nil) -> (x: CGFloat, y: CGFloat) {
        let r = placement(image: image, target: target, mode: mode, zoom: zoom, offX: 0, offY: 0, reference: reference)
        return (max(abs(r.width - target.width) / 2, target.width * 0.1), max(abs(r.height - target.height) / 2, target.height * 0.1))
    }
}

// MARK: - the library

@MainActor
final class WallLibrary: ObservableObject {
    static let shared = WallLibrary()

    @Published private(set) var imported: [WallItem] = []
    @Published private(set) var system: [WallItem] = []
    @Published var flags: [String: WallFlags] = [:]
    @Published var prefs = WallPrefs() { didSet { scheduleSave(); rotationChanged(old: oldValue) } }
    /// Things worth telling the person: import problems, duplicates.
    @Published var messages: [String] = []
    @Published var importing = false

    private let painted: [WallItem]
    private var saveWork: DispatchWorkItem?
    private var rotationTimer: Timer?

    init() {
        let tagMap: [Int: String] = [1: "Abstract", 2: "Nature", 3: "Abstract", 4: "Nature", 5: "Abstract", 6: "Landscapes",
                                     7: "Minimal", 8: "Minimal", 9: "Nature", 10: "Landscapes", 11: "Nature", 12: "Dark"]
        let variantTag = [0: "Abstract", 1: "Abstract", 2: "Minimal", 3: "Dark"]
        painted = Walls.all.map { w in
            let baseID = w.id / 10
            var tags = [tagMap[baseID] ?? "Abstract"]
            if let v = variantTag[w.variant], !tags.contains(v) { tags.append(v) }
            return WallItem(id: "painted-\(w.id)", name: w.name, tags: tags, source: .painted(w.id))
        }
        load()
        scanSystem()
        rotationChanged(old: nil)
    }

    // MARK: items

    var items: [WallItem] {
        (painted + system + imported).map { i in
            var i = i
            if let f = flags[i.id] { i.favourite = f.favourite; i.lastUsed = f.lastUsed; if let n = f.name { i.name = n } }
            return i
        }
    }

    func item(_ id: String?) -> WallItem? { id.flatMap { id in items.first { $0.id == id } } }

    func items(in category: String, search: String = "", sort: Int? = nil) -> [WallItem] {
        let cat = WallCategory(rawValue: category) ?? .all
        let cutoff = Date().addingTimeInterval(-30 * 86_400)
        var list = items.filter { i in
            switch cat {
            case .all: return true
            case .macOS: return i.tags.contains("macOS")
            case .nature: return i.tags.contains("Nature")
            case .landscapes: return i.tags.contains("Landscapes")
            case .abstract: return i.tags.contains("Abstract")
            case .minimal: return i.tags.contains("Minimal")
            case .dark: return i.tags.contains("Dark")
            case .live: return i.isVideo
            case .mine: return i.isImported
            case .recent: return i.isImported && i.added > cutoff
            case .favourites: return i.favourite
            }
        }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { list = list.filter { $0.name.lowercased().contains(q) || $0.tags.contains { $0.lowercased().contains(q) } } }
        switch sort ?? prefs.sort {
        case 1: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case 2: list.sort { ($0.category, $0.name) < ($1.category, $1.name) }
        default: list.sort { $0.added > $1.added }
        }
        return list
    }

    func fileURL(_ item: WallItem) -> URL? {
        switch item.source {
        case .painted: return nil
        case .imported(let name):
            guard WallPaths.isSafeStoredName(name) else { return nil }
            return WallPaths.files.appendingPathComponent(name)
        case .system(let path): return URL(fileURLWithPath: path)
        }
    }

    // MARK: flags

    func toggleFavourite(_ item: WallItem) {
        flags[item.id, default: WallFlags()].favourite.toggle()
        scheduleSave()
    }

    func rename(_ item: WallItem, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if let i = imported.firstIndex(where: { $0.id == item.id }) { imported[i].name = n }
        flags[item.id, default: WallFlags()].name = n
        scheduleSave()
    }

    /// Takes a wallpaper out of the library. Only the library's own copy is deleted; the file the person imported is never touched.
    func remove(_ item: WallItem) {
        guard item.isImported, let url = fileURL(item) else { return }
        try? FileManager.default.removeItem(at: url)
        imported.removeAll { $0.id == item.id }
        flags[item.id] = nil
        if prefs.selectedID == item.id { prefs.selectedID = nil }
        WallThumbs.cache.removeObject(forKey: item.id as NSString)
        scheduleSave()
    }

    // MARK: persistence

    private func load() {
        guard let data = try? Data(contentsOf: WallPaths.json), let f = try? JSONDecoder().decode(WallStoreFile.self, from: data) else { return }
        // Drop entries whose copy has gone from disk.
        imported = f.imported.filter { i in
            if case .imported(let n) = i.source {
                guard WallPaths.isSafeStoredName(n) else { return false }
                return FileManager.default.fileExists(atPath: WallPaths.files.appendingPathComponent(n).path)
            }
            return false
        }
        flags = f.flags
        var p = f.prefs
        p.zoom = min(max(p.zoom, 0.5), 10)
        p.offX = min(max(p.offX, -1), 1)
        p.offY = min(max(p.offY, -1), 1)
        p.brightness = min(max(p.brightness, -1), 1)
        p.contrast = min(max(p.contrast, 0), 3)
        p.blur = min(max(p.blur, 0), 10)
        p.dim = min(max(p.dim, 0), 1)
        prefs = p
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)       // sliders do not write the disk 60 times a second
    }

    func saveNow() {
        let f = WallStoreFile(imported: imported, flags: flags, prefs: prefs)
        if let data = try? JSONEncoder().encode(f) { try? data.write(to: WallPaths.json, options: .atomic) }
    }

    // MARK: macOS wallpapers

    private func scanSystem() {
        let dirs = ["/System/Library/Desktop Pictures", "/Library/Desktop Pictures"]
        DispatchQueue.global(qos: .utility).async {
            var found: [WallItem] = []
            for d in dirs {
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
                for n in names.sorted() where ["heic", "jpg", "jpeg", "png"].contains((n as NSString).pathExtension.lowercased()) {
                    let path = d + "/" + n
                    var w = 0, h = 0
                    if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                       let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                        w = p[kCGImagePropertyPixelWidth] as? Int ?? 0; h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
                    }
                    let name = ((n as NSString).deletingPathExtension)
                    found.append(WallItem(id: "sys-" + path, name: name, tags: ["macOS"], source: .system(path), width: w, height: h))
                    if found.count >= 80 { break }
                }
                if found.count >= 80 { break }
            }
            let list = found
            Task { @MainActor in self.system = list }
        }
    }

    // MARK: import

    enum ImportError: LocalizedError {
        case unsupported(String), unreadable(String), tooLarge(String, Int), tooSmall(String, Int, Int)
        case badVideo(String, String), duplicate(String, String)
        var errorDescription: String? {
            switch self {
            case .unsupported(let n): return "\(n): not a supported type. Use JPG, PNG, HEIC, WebP or MP4."
            case .unreadable(let n): return "\(n): the file could not be read. It may be damaged or you may not have permission."
            case .tooLarge(let n, let mb): return "\(n): \(mb) MB is too large (images up to 80 MB, videos up to 500 MB)."
            case .tooSmall(let n, let w, let h): return "\(n): \(w)×\(h) is too small for a wallpaper (at least 640×400)."
            case .badVideo(let n, let why): return "\(n): \(why)"
            case .duplicate(let n, let existing): return "\(n) is already in the library as “\(existing)”."
            }
        }
    }

    func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        importing = true
        defer { importing = false }
        var errors: [String] = []
        var last: WallItem?
        for url in urls {
            do { last = try await importOne(url) }
            catch { errors.append(error.localizedDescription) }
        }
        messages = errors
        scheduleSave()
        if let last { prefs.selectedID = last.id }
    }

    private func importOne(_ url: URL) async throws -> WallItem {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp"]
        let videoExts: Set<String> = ["mp4", "m4v"]
        guard imageExts.contains(ext) || videoExts.contains(ext) else { throw ImportError.unsupported(name) }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw ImportError.unreadable(name) }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let isVideo = videoExts.contains(ext)
        let limit = isVideo ? 500 : 80
        if bytes > limit * 1_048_576 { throw ImportError.tooLarge(name, bytes / 1_048_576) }

        var w = 0, h = 0
        if isVideo {
            let asset = AVURLAsset(url: url)
            guard (try? await asset.load(.isPlayable)) == true else { throw ImportError.badVideo(name, "this video cannot be played on this Mac.") }
            let secs = (try? await asset.load(.duration).seconds) ?? 0
            guard secs >= 1 else { throw ImportError.badVideo(name, "the video is shorter than one second.") }
            guard secs <= 600 else { throw ImportError.badVideo(name, "the video is longer than 10 minutes. Use a short loop.") }
            guard let track = try? await asset.loadTracks(withMediaType: .video).first else { throw ImportError.badVideo(name, "it has no video track.") }
            let size = (try? await track.load(.naturalSize)) ?? .zero
            w = Int(abs(size.width)); h = Int(abs(size.height))
        } else {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
                  let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let pw = p[kCGImagePropertyPixelWidth] as? Int, let ph = p[kCGImagePropertyPixelHeight] as? Int else {
                throw ImportError.unreadable(name)
            }
            w = pw; h = ph
        }
        if w > 0, h > 0, w < 640 || h < 400, !isVideo { throw ImportError.tooSmall(name, w, h) }

        let hash = await Task.detached(priority: .utility) { WallLibrary.sha256(of: url) }.value
        if let hash, let dup = imported.first(where: { $0.hash == hash }) { throw ImportError.duplicate(name, dup.name) }

        let stored = UUID().uuidString + "." + ext
        do { try FileManager.default.copyItem(at: url, to: WallPaths.files.appendingPathComponent(stored)) }     // a copy: the original stays where it is
        catch { throw ImportError.unreadable(name) }

        let item = WallItem(id: "imp-" + UUID().uuidString, name: (name as NSString).deletingPathExtension,
                            tags: isVideo ? ["Live"] : ["My Wallpapers"], source: .imported(stored),
                            added: Date(), width: w, height: h, isVideo: isVideo, hash: hash)
        imported.append(item)
        return item
    }

    nonisolated static func sha256(of url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while let chunk = try? fh.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: apply

    func apply(_ item: WallItem) {
        flags[item.id, default: WallFlags()].lastUsed = Date()
        prefs.selectedID = item.id
        saveNow()

        if item.isVideo {
            if let url = fileURL(item) {
                LiveWallpaper.shared.start(url: url, loop: prefs.loopOn, mute: prefs.liveMute, policy: prefs.livePolicy)
            }
            return
        }
        LiveWallpaper.shared.stop()

        let p = prefs
        let src = fileURL(item)
        let painted: Wall? = { if case .painted(let n) = item.source { return Walls.all.first { $0.id == n } }; return nil }()
        let screens = NSScreen.screens.map { (screen: $0, px: CGSize(width: min($0.frame.width * $0.backingScaleFactor, 5120),
                                                                      height: min($0.frame.height * $0.backingScaleFactor, 3200))) }
        let id = item.id
        DispatchQueue(label: "spindle.wall.apply").async {
            var results: [(NSScreen, URL, Bool)] = []          // (screen, file, rendered)
            for (i, s) in screens.enumerated() {
                if let src, !p.needsRender, p.mode != 4 {
                    results.append((s.screen, src, false)); continue
                }
                guard let out = WallRender.render(file: src, painted: painted, target: s.px, prefs: p, tag: "\(id)-\(i)") else { continue }
                results.append((s.screen, out, true))
            }
            WallRender.pruneApplied(keep: 8)
            let done = results
            Task { @MainActor in
                for (screen, url, rendered) in done {
                    try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: WallRender.options(mode: rendered ? 0 : p.mode))
                }
            }
        }
    }

    // MARK: rotation

    var rotationPool: [WallItem] {
        items(in: prefs.rotationCategory).filter { !$0.isVideo }
    }

    /// The wallpaper that will be set next (shown as a preview on the page).
    @Published var nextUp: WallItem?

    func pickNext() {
        let pool = rotationPool
        guard !pool.isEmpty else { nextUp = nil; return }
        if prefs.rotationRandom {
            nextUp = pool.filter { $0.id != prefs.selectedID }.randomElement() ?? pool.first
        } else {
            let sorted = pool.sorted { $0.name < $1.name }
            let idx = sorted.firstIndex { $0.id == prefs.selectedID } ?? -1
            nextUp = sorted[(idx + 1) % sorted.count]
        }
    }

    func rotateNow() {
        if nextUp == nil { pickNext() }
        if let n = nextUp { apply(n) }
        pickNext()
    }

    private func rotationChanged(old: WallPrefs?) {
        if let old, old.rotationOn == prefs.rotationOn, old.rotationMinutes == prefs.rotationMinutes,
           old.rotationRandom == prefs.rotationRandom, old.rotationCategory == prefs.rotationCategory { return }
        rotationTimer?.invalidate(); rotationTimer = nil
        pickNext()
        guard prefs.rotationOn else { return }
        let t = Timer(timeInterval: Double(max(1, prefs.rotationMinutes)) * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rotateNow() }
        }
        t.tolerance = 30                    // lets macOS batch the wake-up
        RunLoop.main.add(t, forMode: .common)
        rotationTimer = t
    }
}

private extension WallPrefs { var loopOn: Bool { liveLoop } }

// MARK: - thumbnails and previews

enum WallThumbs {
    static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 300; return c }()

    @MainActor static func image(_ item: WallItem, url: URL?) async -> NSImage? {
        if let c = cache.object(forKey: item.id as NSString) { return c }
        var img: NSImage?
        if case .painted(let n) = item.source, let w = Walls.all.first(where: { $0.id == n }) {
            img = await Walls.thumbAsync(w)
        } else if let url {
            let isVideo = item.isVideo
            img = await Task.detached(priority: .utility) { WallThumbs.make(url: url, video: isVideo, maxPixel: 420) }.value
        }
        if let img { cache.setObject(img, forKey: item.id as NSString) }
        return img
    }

    @MainActor static func preview(_ item: WallItem, url: URL?) async -> NSImage? {
        if case .painted(let n) = item.source, let w = Walls.all.first(where: { $0.id == n }) {
            guard let u = await Walls.downloadFull(w) else { return nil }
            let loaded = await Task.detached(priority: .userInitiated) { WallThumbs.make(url: u, video: false, maxPixel: 1600) }.value
            return loaded.map { WallThumbs.bitmap($0) }
        }
        guard let url else { return nil }
        let isVideo = item.isVideo
        return await Task.detached(priority: .userInitiated) { WallThumbs.make(url: url, video: isVideo, maxPixel: 1600) }.value
    }

    nonisolated static func make(url: URL, video: Bool, maxPixel: Int) -> NSImage? {
        if video {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            guard let cg = try? gen.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// Paints a lazily drawn image once, so dragging the preview does not re-run the painter on every frame.
    nonisolated static func bitmap(_ img: NSImage) -> NSImage {
        let size = img.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return img }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        return out
    }
}

// MARK: - rendering the real wallpaper

enum WallRender {
    static func options(mode: Int) -> [NSWorkspace.DesktopImageOptionKey: Any] {
        switch mode {
        case 1: return [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: false]
        case 2: return [.imageScaling: NSImageScaling.scaleAxesIndependently.rawValue]
        case 3: return [.imageScaling: NSImageScaling.scaleNone.rawValue, .allowClipping: false]
        default: return [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true]
        }
    }

    /// Composes the wallpaper at the screen's pixel size: placement (zoom, position, mode), then brightness, contrast, blur and dim.
    /// The result is a new PNG in the app's folder; the source file is read only.
    static func render(file: URL?, painted: Wall?, target: CGSize, prefs p: WallPrefs, tag: String) -> URL? {
        var source: CGImage?
        if let painted {
            let ns = Walls.render(painted, size: target)
            source = ns.cgImage(forProposedRect: nil, context: nil, hints: nil)
        } else if let file, let src = CGImageSourceCreateWithURL(file as CFURL, nil) {
            let zoom = min(max(p.zoom, 0.5), 10)
            let maxPx = min(8000, Int(max(target.width, target.height) * CGFloat(max(1, zoom))) + 64)
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: maxPx]
            source = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        guard let image = source else { return nil }

        let rect = WallGeometry.placement(image: CGSize(width: image.width, height: image.height), target: target, mode: p.mode,
                                          zoom: p.zoom, offX: p.offX, offY: p.offY, reference: target.width)
        guard let ctx = CGContext(data: nil, width: Int(target.width), height: Int(target.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: target))
        ctx.interpolationQuality = .high
        // CGContext's origin is bottom-left; the placement is top-left.
        ctx.draw(image, in: CGRect(x: rect.minX, y: target.height - rect.minY - rect.height, width: rect.width, height: rect.height))
        guard var out = ctx.makeImage() else { return nil }

        if p.hasAdjustments {
            var ci = CIImage(cgImage: out)
            let extent = ci.extent
            if p.brightness != 0 || p.contrast != 1 {
                ci = ci.applyingFilter("CIColorControls", parameters: ["inputBrightness": p.brightness, "inputContrast": p.contrast, "inputSaturation": 1.0])
            }
            if p.blur > 0 {
                ci = ci.clampedToExtent().applyingGaussianBlur(sigma: p.blur * Double(target.width) / 1440).cropped(to: extent)
            }
            if p.dim > 0 {
                ci = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: p.dim)).cropped(to: extent).composited(over: ci)
            }
            if let done = CIContext().createCGImage(ci, from: extent) { out = done }
        }

        let rep = NSBitmapImageRep(cgImage: out)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = WallPaths.applied.appendingPathComponent("\(WallRender.safeTag(tag))-\(Int(Date().timeIntervalSince1970)).png")
        do { try png.write(to: url) } catch { return nil }
        return url
    }

    /// Keeps the tag a plain file-name part, so an edited library.json cannot write outside Applied.
    static func safeTag(_ tag: String) -> String {
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        let out = String(tag.unicodeScalars.filter { ok.contains($0) }.prefix(80))
        return out.isEmpty ? "wall" : out
    }

    /// Keeps only the newest rendered wallpapers so the folder does not grow forever.
    static func pruneApplied(keep: Int) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: WallPaths.applied, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = files.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
            ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for f in sorted.dropFirst(keep) { try? FileManager.default.removeItem(at: f) }
    }
}

// MARK: - live (video) wallpaper

/// A video playing in a window just above the desktop picture and below the icons. Pauses on its own when the policy says so.
@MainActor
final class LiveWallpaper: ObservableObject {
    static let shared = LiveWallpaper()
    @Published private(set) var isActive = false
    @Published private(set) var isPlaying = false

    private var windows: [NSWindow] = []
    private var players: [AVQueuePlayer] = []
    private var loopers: [AVPlayerLooper] = []
    private var policy = 0
    private var userPaused = false
    private var observers: [NSObjectProtocol] = []

    func start(url: URL, loop: Bool, mute: Bool, policy: Int) {
        stop()
        self.policy = policy
        userPaused = false
        for screen in NSScreen.screens {
            let win = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            win.isOpaque = true
            win.backgroundColor = .black
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.isReleasedWhenClosed = false
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer()
            if loop { loopers.append(AVPlayerLooper(player: player, templateItem: item)) } else { player.insert(item, after: nil) }
            player.isMuted = mute
            player.actionAtItemEnd = loop ? .advance : .pause
            let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            let layer = AVPlayerLayer(player: player)
            layer.frame = view.bounds
            layer.videoGravity = .resizeAspectFill
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            view.layer?.addSublayer(layer)
            win.contentView = view
            win.setFrame(screen.frame, display: true)
            win.orderFront(nil)
            windows.append(win); players.append(player)
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: win,
                                                                    queue: .main) { [weak self] _ in Task { @MainActor in self?.evaluate() } })
        }
        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.evaluate() } })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.evaluate(forcePause: true) } })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.evaluate() } })
        isActive = !players.isEmpty
        evaluate()
    }

    func stop() {
        players.forEach { $0.pause() }
        loopers.removeAll()
        players.removeAll()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        isActive = false; isPlaying = false
    }

    func setPaused(_ paused: Bool) { userPaused = paused; evaluate() }
    func setMuted(_ m: Bool) { players.forEach { $0.isMuted = m } }
    func setPolicy(_ p: Int) { policy = p; evaluate() }

    private func evaluate(forcePause: Bool = false) {
        var play = !userPaused && !forcePause
        if play, policy == 1 { play = windows.contains { $0.occlusionState.contains(.visible) } }       // only while the desktop can be seen
        if play, policy == 2 { play = !ProcessInfo.processInfo.isLowPowerModeEnabled }
        players.forEach { play ? $0.play() : $0.pause() }
        isPlaying = play && !players.isEmpty
    }
}
