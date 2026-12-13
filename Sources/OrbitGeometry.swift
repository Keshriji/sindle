// OrbitGeometry.swift — Orbit lyric style
// The real mathematical ellipse every word rides on. Angles are in radians in SCREEN space
// (y points down), so increasing angle runs clockwise: 0 = right, π/2 = bottom, π = left, 3π/2 = top.
import SwiftUI

enum OrbitMath {
    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    static func smoothstep(_ e0: CGFloat, _ e1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }
    static func rad(_ deg: CGFloat) -> CGFloat { deg * .pi / 180 }
}

struct OrbitGeometry: Equatable {
    let size: CGSize
    let center: CGPoint
    /// Horizontal / vertical radius of the path the words travel on.
    let rx: CGFloat
    let ry: CGFloat
    /// Where the word being sung sits (the middle of the oval, a touch low).
    let focal: CGPoint
    /// Angle where the *next* word enters the upper arc (top-left of the oval).
    let startAngle: CGFloat = OrbitMath.rad(228)
    /// Angle of the word that was just sung (lower right) and the one before it.
    let pastAngle: CGFloat = OrbitMath.rad(70)
    let pastAngle2: CGFloat = OrbitMath.rad(40)

    /// - Parameters:
    ///   - ratio: width : height of the word path (reference ≈ 2.9 : 1).
    ///   - widthFraction: path half-width as a fraction of the view width (reference ≈ 0.27).
    init(size: CGSize, ratio: CGFloat = 2.9, widthFraction: CGFloat = 0.30) {
        self.size = size
        let ryByWidth = size.width * widthFraction / ratio
        let ry = min(ryByWidth, size.height * 0.15)
        self.ry = ry
        self.rx = ry * ratio
        self.center = CGPoint(x: size.width / 2, y: size.height * 0.535)
        self.focal = CGPoint(x: size.width / 2, y: size.height * 0.54)
    }

    /// x = cx + rx·cosθ, y = cy + ry·sinθ
    func point(_ angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + rx * cos(angle), y: center.y + ry * sin(angle))
    }

    /// Direction of travel: atan2(dy/dθ, dx/dθ) with dx/dθ = −rx·sinθ, dy/dθ = ry·cosθ.
    /// Continuous (no wrapping) for angles from the upper-left round to the lower-right.
    func tangentAngle(_ angle: CGFloat) -> CGFloat {
        atan2(ry * cos(angle), -rx * sin(angle))
    }

    /// |d(point)/dθ| — pixels travelled per radian. Used to pack words by their real width.
    func arcSpeed(_ angle: CGFloat) -> CGFloat {
        max(1, hypot(rx * sin(angle), ry * cos(angle)))
    }

    /// The faint guide ovals drawn behind the words (reference shows two, larger than the word path).
    func ringRect(scaleX: CGFloat, scaleY: CGFloat) -> CGRect {
        CGRect(x: center.x - rx * scaleX, y: center.y - ry * scaleY + size.height * 0.006,
               width: rx * 2 * scaleX, height: ry * 2 * scaleY)
    }
}
