// OKColor.swift — shared colour maths for the Orbit glow and the Tideline style.
// OKLab is a perceptual space, so a mix between two colours goes through grey in a natural way
// and two colours of the same lightness keep their lightness.
import Foundation
import CoreGraphics

enum OKColor {
    // MARK: sRGB <-> OKLab

    private static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func toSRGB(_ c: Double) -> Double {
        let x = min(1, max(0, c))
        return x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    static func lab(_ c: OrbitRGB) -> (L: Double, a: Double, b: Double) {
        let r = toLinear(c.r), g = toLinear(c.g), b = toLinear(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func rgb(L: Double, a: Double, b: Double) -> OrbitRGB {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return OrbitRGB(r: toSRGB(r), g: toSRGB(g), b: toSRGB(bb))
    }

    static func rgb(L: Double, C: Double, h: Double) -> OrbitRGB {
        rgb(L: min(1, max(0, L)), a: C * cos(h), b: C * sin(h))
    }

    static func lch(_ c: OrbitRGB) -> (L: Double, C: Double, h: Double) {
        let p = lab(c)
        return (L: p.L, C: (p.a * p.a + p.b * p.b).squareRoot(), h: atan2(p.b, p.a))
    }

    /// Mix two colours in OKLab. `t` is 0 (a) … 1 (b).
    static func mix(_ x: OrbitRGB, _ y: OrbitRGB, _ t: Double) -> OrbitRGB {
        let u = min(1, max(0, t))
        let a = lab(x), b = lab(y)
        return rgb(L: a.L + (b.L - a.L) * u,
                   a: a.a + (b.a - a.a) * u,
                   b: a.b + (b.b - a.b) * u)
    }
}
