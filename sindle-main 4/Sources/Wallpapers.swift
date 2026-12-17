import SwiftUI
import AppKit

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

/// Wallpapers are the bundled pictures in Resources/Wallpapers.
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

    static func url(_ w: Wall) -> URL? {
        Bundle.main.url(forResource: w.file, withExtension: "png", subdirectory: "Wallpapers")
            ?? Bundle.main.url(forResource: w.file, withExtension: "png")
    }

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

    private static func downscale(_ img: NSImage, to size: CGSize) -> NSImage {
        let out = NSImage(size: size)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }

    static func image(_ w: Wall) -> NSImage? {
        let key = NSNumber(value: w.id)
        if let cached = fullCache.object(forKey: key) { return cached }
        guard let u = url(w), let img = NSImage(contentsOf: u) else { return nil }
        let cost = Int(img.size.width * img.size.height * 4)
        fullCache.setObject(img, forKey: key, cost: max(cost, 1))
        return img
    }

    static func thumb(_ w: Wall) -> NSImage {
        let key = NSNumber(value: w.id)
        if let t = thumbCache.object(forKey: key) { return t }
        let t = image(w).map { downscale($0, to: CGSize(width: 208, height: 128)) }
            ?? NSImage(size: CGSize(width: 208, height: 128))
        let cost = Int(t.size.width * t.size.height * 4)
        thumbCache.setObject(t, forKey: key, cost: max(cost, 1))
        return t
    }

    /// Draws the bundled picture at any size (used by the wallpaper library preview and the desktop render).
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
        guard let src = url(w) else { return }
        DispatchQueue.main.async {
            for screen in NSScreen.screens {
                try? NSWorkspace.shared.setDesktopImageURL(src, for: screen, options: [:])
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
                            Image(nsImage: Walls.thumb(w)).resizable().scaledToFill()
                                .frame(width: 96, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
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

