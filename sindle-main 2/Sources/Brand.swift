import SwiftUI
import AppKit

// The Spindle brand: the logo mark and the wordmark, as in the brand sheet.
//
// The mark is a vector outline (traced from the sheet, 52 cubic curves), so it stays sharp at any size and needs no image
// file. Three uses: the menu bar (a template image, so macOS tints it for light and dark menu bars), in-app headers (the
// brand gradient), and anything else that wants the shape.

enum SpindleBrand {
    /// Width of the mark divided by its height.
    static let markRatio: CGFloat = 0.8501

    private static let start = CGPoint(x: 0.3775, y: 0.9990)

    /// Cubic segments, each: control 1 (x, y), control 2 (x, y), end (x, y). The mark's box is 1 tall, y down.
    private static let curves: [[CGFloat]] = [
        [0.3929, 0.9920, 0.4080, 0.9860, 0.4238, 0.9780],
        [0.4395, 0.9700, 0.4554, 0.9603, 0.4718, 0.9510],
        [0.4881, 0.9417, 0.5052, 0.9319, 0.5219, 0.9222],
        [0.5385, 0.9125, 0.5555, 0.9026, 0.5717, 0.8928],
        [0.5879, 0.8831, 0.6030, 0.8739, 0.6190, 0.8638],
        [0.6351, 0.8537, 0.6518, 0.8432, 0.6680, 0.8322],
        [0.6841, 0.8212, 0.7002, 0.8101, 0.7159, 0.7980],
        [0.7315, 0.7859, 0.7477, 0.7731, 0.7619, 0.7597],
        [0.7762, 0.7463, 0.7897, 0.7328, 0.8015, 0.7176],
        [0.8133, 0.7024, 0.8249, 0.6859, 0.8326, 0.6685],
        [0.8403, 0.6510, 0.8458, 0.6315, 0.8476, 0.6130],
        [0.8494, 0.5946, 0.8478, 0.5756, 0.8432, 0.5576],
        [0.8386, 0.5396, 0.8302, 0.5215, 0.8200, 0.5052],
        [0.8099, 0.4889, 0.7959, 0.4733, 0.7822, 0.4599],
        [0.7685, 0.4466, 0.7534, 0.4358, 0.7376, 0.4252],
        [0.7218, 0.4147, 0.7045, 0.4054, 0.6875, 0.3965],
        [0.6705, 0.3875, 0.6526, 0.3797, 0.6357, 0.3717],
        [0.6188, 0.3637, 0.6029, 0.3566, 0.5860, 0.3485],
        [0.5691, 0.3405, 0.5512, 0.3326, 0.5343, 0.3235],
        [0.5174, 0.3143, 0.5002, 0.3052, 0.4846, 0.2937],
        [0.4691, 0.2822, 0.4527, 0.2688, 0.4407, 0.2544],
        [0.4287, 0.2400, 0.4185, 0.2243, 0.4126, 0.2070],
        [0.4067, 0.1897, 0.4042, 0.1692, 0.4054, 0.1505],
        [0.4065, 0.1319, 0.4130, 0.1124, 0.4195, 0.0950],
        [0.4260, 0.0776, 0.4361, 0.0618, 0.4445, 0.0462],
        [0.4530, 0.0306, 0.4616, 0.0162, 0.4702, 0.0012],
        [0.4544, 0.0072, 0.4397, 0.0116, 0.4229, 0.0191],
        [0.4061, 0.0265, 0.3868, 0.0369, 0.3694, 0.0457],
        [0.3519, 0.0546, 0.3356, 0.0629, 0.3182, 0.0721],
        [0.3009, 0.0812, 0.2825, 0.0911, 0.2653, 0.1006],
        [0.2481, 0.1101, 0.2320, 0.1190, 0.2151, 0.1291],
        [0.1982, 0.1392, 0.1802, 0.1502, 0.1636, 0.1612],
        [0.1471, 0.1722, 0.1316, 0.1827, 0.1157, 0.1953],
        [0.0999, 0.2078, 0.0826, 0.2219, 0.0685, 0.2364],
        [0.0544, 0.2510, 0.0412, 0.2657, 0.0309, 0.2825],
        [0.0206, 0.2993, 0.0112, 0.3184, 0.0065, 0.3371],
        [0.0019, 0.3559, 0.0006, 0.3760, 0.0031, 0.3952],
        [0.0057, 0.4143, 0.0128, 0.4347, 0.0218, 0.4519],
        [0.0308, 0.4692, 0.0436, 0.4847, 0.0571, 0.4987],
        [0.0707, 0.5127, 0.0867, 0.5249, 0.1031, 0.5361],
        [0.1195, 0.5472, 0.1381, 0.5566, 0.1556, 0.5656],
        [0.1730, 0.5745, 0.1897, 0.5818, 0.2076, 0.5898],
        [0.2254, 0.5977, 0.2447, 0.6055, 0.2626, 0.6132],
        [0.2805, 0.6209, 0.2974, 0.6280, 0.3151, 0.6362],
        [0.3328, 0.6444, 0.3518, 0.6530, 0.3689, 0.6626],
        [0.3860, 0.6723, 0.4028, 0.6813, 0.4178, 0.6940],
        [0.4327, 0.7067, 0.4495, 0.7222, 0.4586, 0.7387],
        [0.4678, 0.7552, 0.4725, 0.7742, 0.4728, 0.7930],
        [0.4730, 0.8118, 0.4663, 0.8330, 0.4601, 0.8514],
        [0.4539, 0.8697, 0.4451, 0.8861, 0.4357, 0.9033],
        [0.4263, 0.9205, 0.4135, 0.9387, 0.4038, 0.9546],
        [0.3941, 0.9706, 0.3862, 0.9842, 0.3775, 0.9990]
    ]

    /// The mark as a path that fits `rect`, centred, keeping its proportions.
    static func markPath(in rect: CGRect) -> CGPath {
        let h: CGFloat = min(rect.height, rect.width / markRatio)
        let w: CGFloat = h * markRatio
        let ox: CGFloat = rect.midX - w / 2
        let oy: CGFloat = rect.midY - h / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * h, y: oy + y * h) }
        let path = CGMutablePath()
        path.move(to: pt(start.x, start.y))
        for c in curves {
            path.addCurve(to: pt(c[4], c[5]), control1: pt(c[0], c[1]), control2: pt(c[2], c[3]))
        }
        path.closeSubpath()
        return path
    }

    /// The menu bar icon. A template image: macOS draws it in the right colour for the menu bar.
    static func menuBarImage(height: CGFloat = 17) -> NSImage {
        let size = NSSize(width: (height * markRatio).rounded(), height: height)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.black.setFill()
            NSBezierPath(cgPath: SpindleBrand.markPath(in: rect)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    static let lavender = Color(red: 0.62, green: 0.55, blue: 0.86)
    static let mist = Color(red: 0.93, green: 0.91, blue: 0.97)
}

struct SpindleMarkShape: Shape {
    func path(in rect: CGRect) -> Path { Path(SpindleBrand.markPath(in: rect)) }
}

/// The mark in the brand colours: near-white lavender at the top left, deepening to violet at the lower right.
struct SpindleMark: View {
    var body: some View {
        SpindleMarkShape()
            .fill(LinearGradient(colors: [SpindleBrand.mist, SpindleBrand.lavender], startPoint: .topLeading, endPoint: .bottomTrailing))
            .aspectRatio(SpindleBrand.markRatio, contentMode: .fit)
    }
}

/// "spindle": lowercase, light, widely spaced.
struct SpindleWordmark: View {
    var size: CGFloat = 22
    var body: some View {
        Text("spindle")
            .font(.system(size: size, weight: .regular))
            .tracking(size * 0.16)
    }
}

/// The mark and the wordmark side by side, for headers.
struct SpindleLockup: View {
    var height: CGFloat = 28
    var body: some View {
        HStack(spacing: height * 0.45) {
            SpindleMark().frame(height: height)
            SpindleWordmark(size: height * 0.8)
        }
    }
}
