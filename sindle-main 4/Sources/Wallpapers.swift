import SwiftUI
import AppKit
import ImageIO

struct Wall: Identifiable { let id: Int; let name: String; let file: String; var variant = 0 }

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

struct SeededRNG: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Wallpapers are not shipped inside the app. They are downloaded from Cloudinary on demand and
/// cached in Application Support, so the app stays small and the download is paid only once.
enum Walls {
    private static let files: [(file: String, name: String)] = [
        ("cartier_popsicle", "Cartier Popsicle"),
        ("dior_blue_floral", "Dior Blue Floral"),
        ("do_red_tape", "Do Red Tape"),
        ("flatlay_watches_perfume_sunglasses", "Watches Perfume Sunglasses"),
        ("fuck_9-5_cartier_santos_black_glove", "9-5 Cartier Santos Black Glove"),
        ("fuck_9-5_gold_cartier_santos", "9-5 Gold Cartier Santos"),
        ("fuck_off_persian_rug", "Persian Rug"),
        ("g_wagon_louis_vuitton_luggage", "G Wagon Louis Vuitton"),
        ("just_try", "Just Try"),
        ("man_at_window_blue_night", "Man At Window Blue Night"),
        ("millionare_dollar_sign", "Millionaire Dollar Sign"),
        ("money_talks_we_translate_newspaper", "Money Talks Newspaper"),
        ("need_money_for_porsche_wall_1", "Need Money For Porsche 1"),
        ("need_money_for_porsche_wall_2_duplicate", "Need Money For Porsche 2"),
        ("nissan_skyline_gtr_tokyo_night", "Nissan Skyline GTR Tokyo Night"),
        ("no_risk_no_story_kid_blue_spoon", "No Risk No Story"),
        ("offline_is_the_new_luxury", "Offline Is The New Luxury"),
        ("polo_bear_golf", "Polo Bear Golf"),
        ("polo_pony_cloud_sky", "Polo Pony Cloud Sky"),
        ("porsche_911_glowing_figure_blue", "Porsche 911 Blue"),
        ("porsche_gt3_rs_night_driveway", "Porsche GT3 RS Night Driveway"),
        ("porsche_gt3_rs_woman_walking", "Porsche GT3 RS Woman Walking"),
        ("rolex_who_cares_im_already_late", "Rolex Already Late"),
        ("torn_paper_hundred_dollar_bill", "Torn Paper Hundred Dollar"),
        ("who_cares_im_already_late_watch_collage", "Already Late Watch Collage"),
    ]

    static let all: [Wall] = files.enumerated().map {
        Wall(id: $0.offset + 1, name: $0.element.name, file: $0.element.file)
    }

    // MARK: Cloudinary manifest and local cache

    private static let manifest: [String: URL] = {
        let data: Data? = {
            if let u = Bundle.main.url(forResource: "wallpaper-urls", withExtension: "json"),
               let d = try? Data(contentsOf: u) { return d }
            // Development fallback when the app is run straight from the source tree.
            let dev = URL(fileURLWithPath: "Resources/wallpaper-urls.json")
            return try? Data(contentsOf: dev)
        }()
        guard let data, let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return raw.compactMapValues(URL.init(string:))
    }()

    private static let cacheDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Spindle/Wallpapers/Cloud", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static let thumbDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Spindle/Wallpapers/CloudThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Local full-size copy: the Cloudinary cache first, then an old bundled copy if one exists.
    static func localURL(_ w: Wall) -> URL? {
        let cached = cacheDir.appendingPathComponent(w.file + ".png")
        if FileManager.default.fileExists(atPath: cached.path) { return cached }
        return Bundle.main.url(forResource: w.file, withExtension: "png", subdirectory: "Wallpapers")
            ?? Bundle.main.url(forResource: w.file, withExtension: "png")
    }

    static func url(_ w: Wall) -> URL? { localURL(w) }

    private static func remoteURL(_ w: Wall, transform: String? = nil) -> URL? {
        guard let base = manifest[w.file + ".png"], base.scheme?.lowercased() == "https" else { return nil }
        guard let transform else { return base }
        let changed = base.absoluteString.replacingOccurrences(of: "/upload/f_png/", with: "/upload/f_png,\(transform)/")
        return URL(string: changed)
    }

    private static let fetchLock = NSLock()
    private static func fetch(_ remote: URL, to dest: URL) async -> URL? {
        fetchLock.lock()
        if FileManager.default.fileExists(atPath: dest.path) { fetchLock.unlock(); return dest }
        fetchLock.unlock()
        do {
            let (tmp, response) = try await URLSession.shared.download(from: remote)
            guard (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { return nil }
            fetchLock.lock(); defer { fetchLock.unlock() }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        } catch { return nil }
    }

    /// Downloads the full-size wallpaper from Cloudinary if it is not cached yet.
    static func downloadFull(_ w: Wall) async -> URL? {
        if let local = localURL(w) { return local }
        guard let remote = remoteURL(w) else { return nil }
        return await fetch(remote, to: cacheDir.appendingPathComponent(w.file + ".png"))
    }

    /// Downloads a small Cloudinary thumbnail, so the library grid does not pull full-size files.
    static func downloadThumb(_ w: Wall) async -> URL? {
        if let local = localURL(w) { return local }
        guard let remote = remoteURL(w, transform: "w_420,h_258,c_fill") else { return nil }
        return await fetch(remote, to: thumbDir.appendingPathComponent(w.file + ".png"))
    }

    private static func downloadSync(_ w: Wall) -> URL? {
        if let local = localURL(w) { return local }
        guard let remote = remoteURL(w) else { return nil }
        let dest = cacheDir.appendingPathComponent(w.file + ".png")
        guard let data = try? Data(contentsOf: remote) else { return nil }
        do { try data.write(to: dest, options: .atomic) } catch { return nil }
        return dest
    }

    // MARK: image caches

    // NSCache evicts under memory pressure, so browsing all 25 wallpapers can no longer pin
    // hundreds of megabytes of full-size pictures in RAM.
    private static let fullCache: NSCache<NSNumber, NSImage> = {
        let c = NSCache<NSNumber, NSImage>()
        c.totalCostLimit = 80 * 1024 * 1024     // ~80 MB of decoded pixels
        return c
    }()
    private static let thumbCache: NSCache<NSNumber, NSImage> = {
        let c = NSCache<NSNumber, NSImage>()
        c.totalCostLimit = 16 * 1024 * 1024     // thumbnails are small
        return c
    }()

    static func image(_ w: Wall) -> NSImage? {
        let key = NSNumber(value: w.id)
        if let cached = fullCache.object(forKey: key) { return cached }
        guard let u = localURL(w) ?? downloadSync(w), let img = NSImage(contentsOf: u) else { return nil }
        let cost = Int(img.size.width * img.size.height * 4)
        fullCache.setObject(img, forKey: key, cost: max(cost, 1))
        return img
    }

    /// Async thumbnail for SwiftUI views. Downloads only the small Cloudinary copy.
    static func thumbAsync(_ w: Wall) async -> NSImage? {
        let key = NSNumber(value: w.id)
        if let t = thumbCache.object(forKey: key) { return t }
        guard let u = await downloadThumb(w) else { return nil }
        let img = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 420]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let img {
            let cost = Int(img.size.width * img.size.height * 4)
            thumbCache.setObject(img, forKey: key, cost: max(cost, 1))
        }
        return img
    }

    /// Draws the picture at any size (used by the desktop render).
    static func render(_ w: Wall, size: CGSize) -> NSImage {
        let out = NSImage(size: size)
        guard let src = image(w) else { return out }
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        let s = src.size
        guard s.width > 0, s.height > 0 else { out.unlockFocus(); return out }
        let scale = max(size.width / s.width, size.height / s.height)
        let dw = s.width * scale, dh = s.height * scale
        src.draw(in: NSRect(x: (size.width - dw) / 2, y: (size.height - dh) / 2, width: dw, height: dh),
                 from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }

    static func apply(_ w: Wall) {
        Task {
            guard let src = await downloadFull(w) else { return }
            await MainActor.run {
                for screen in NSScreen.screens {
                    try? NSWorkspace.shared.setDesktopImageURL(src, for: screen, options: [:])
                }
            }
        }
    }
}

struct WallpapersPage: View {
    @State private var picked: Int?
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Walls.all) { w in
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { picked = w.id }
                        Walls.apply(w)
                    } label: {
                        VStack(spacing: 4) {
                            CloudWallThumb(w: w)
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .stroke(.white, lineWidth: picked == w.id ? 2 : 0))
                                .scaleEffect(picked == w.id ? 1.06 : 1)
                            Text(w.name).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 4)
        }.frame(maxHeight: .infinity)
    }
}

/// Loads its Cloudinary thumbnail in the background; shows a soft placeholder while it downloads.
private struct CloudWallThumb: View {
    let w: Wall
    @State private var img: NSImage?
    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let img { Image(nsImage: img).resizable().scaledToFill() }
        }
        .frame(width: 96, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: w.id) { img = await Walls.thumbAsync(w) }
    }
}
