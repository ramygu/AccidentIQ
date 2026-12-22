import Foundation
import SceneKit
import SwiftUI
import AppKit

// MARK: - Coordinates

enum MapMode: String, CaseIterable, Identifiable, Sendable {
    case threeD = "3d"
    case twoD = "2d"
    var id: String { rawValue }
}

enum Geo {
    static let earthRadius: Float = 1.0

    /// Unit vector for lon/lat (degrees). lon = 0 faces +Z, lon = 90 faces +X, north is +Y.
    static func unit(lat: Double, lon: Double) -> SIMD3<Float> {
        let la = lat * .pi / 180, lo = lon * .pi / 180
        return SIMD3(Float(cos(la) * sin(lo)), Float(sin(la)), Float(cos(la) * cos(lo)))
    }

    static func lonLat(from p: SIMD3<Float>) -> (lon: Double, lat: Double) {
        let n = simd_normalize(p)
        let lat = asin(Double(max(-1, min(1, n.y)))) * 180 / .pi
        let lon = atan2(Double(n.x), Double(n.z)) * 180 / .pi
        return (lon, lat)
    }

    /// 2D equirectangular plane coordinates: lon in [-180, 180] -> x in [-2, 2], lat in [-90, 90] -> y in [-1, 1].
    static func flat(lat: Double, lon: Double, z: Float = 0) -> SIMD3<Float> {
        SIMD3(Float(lon / 90.0), Float(lat / 90.0), z)
    }

    static func lonLatFromFlat(_ p: SIMD3<Float>) -> (lon: Double, lat: Double) {
        (Double(p.x) * 90.0, Double(p.y) * 90.0)
    }
}

// MARK: - Spatial index for click / hover picking

final class GeoIndex {
    struct Shape {
        let iso: String
        let rings: [[CGPoint]]      // degrees
        let minX: Double, maxX: Double, minY: Double, maxY: Double
        let area: Double
    }

    let countries: [GeoCountry]
    private(set) var shapes: [Shape] = []
    private var shapesByISO: [String: [Shape]] = [:]

    init(countries: [GeoCountry]) {
        self.countries = countries
        for c in countries {
            for poly in c.polys {
                let rings: [[CGPoint]] = poly.map { flat in
                    stride(from: 0, to: flat.count - 1, by: 2).map {
                        CGPoint(x: Double(flat[$0]) / 1000.0, y: Double(flat[$0 + 1]) / 1000.0)
                    }
                }
                guard let outer = rings.first, !outer.isEmpty else { continue }
                let xs = outer.map(\.x), ys = outer.map(\.y)
                let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
                let shape = Shape(iso: c.iso, rings: rings, minX: minX, maxX: maxX, minY: minY, maxY: maxY,
                                  area: (maxX - minX) * (maxY - minY))
                shapes.append(shape)
                shapesByISO[c.iso, default: []].append(shape)
            }
        }
        // Small shapes first so micro-states win over their neighbours when clicked.
        shapes.sort { $0.area < $1.area }
    }

    func shapes(for iso: String) -> [Shape] { shapesByISO[iso] ?? [] }

    func country(atLon lon: Double, lat: Double) -> String? {
        for s in shapes where lon >= s.minX && lon <= s.maxX && lat >= s.minY && lat <= s.maxY {
            if Self.contains(rings: s.rings, x: lon, y: lat) { return s.iso }
        }
        // Tolerance for tiny states: nearest small shape within ~1.2 degrees.
        var best: (String, Double)?
        for s in shapes where s.area < 4 {
            let cx = (s.minX + s.maxX) / 2, cy = (s.minY + s.maxY) / 2
            let d = hypot((cx - lon) * cos(lat * .pi / 180), cy - lat)
            if d < 1.2, d < (best?.1 ?? .infinity) { best = (s.iso, d) }
        }
        return best?.0
    }

    /// Even-odd test across all rings, so holes (enclaves) work.
    static func contains(rings: [[CGPoint]], x: Double, y: Double) -> Bool {
        var inside = false
        for ring in rings {
            var j = ring.count - 1
            for i in 0..<ring.count {
                let a = ring[i], b = ring[j]
                if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
                j = i
            }
        }
        return inside
    }
}

// MARK: - Metrics and colour scales

enum Metric: String, CaseIterable, Identifiable {
    case rate, deaths, change
    var id: String { rawValue }

    var titleKey: String { "metric.\(rawValue)" }
    var unitKey: String { "metric.\(rawValue).unit" }
}

struct RGB: Equatable {
    var r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        RGB(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }
}

struct ColorRamp {
    let stops: [(Double, RGB)]

    func color(at t: Double) -> RGB {
        let t = max(0, min(1, t))
        for i in 1..<stops.count where t <= stops[i].0 {
            let (t0, c0) = stops[i - 1], (t1, c1) = stops[i]
            return RGB.mix(c0, c1, (t - t0) / max(1e-9, t1 - t0))
        }
        return stops.last!.1
    }

    /// Low to high risk on a dark background: calm teal, soft amber, coral, magenta.
    /// Tuned to stay legible on the midnight ocean without the neon of a traffic-light ramp.
    static let danger = ColorRamp(stops: [
        (0.00, RGB(hex: 0x1AA39A)), (0.24, RGB(hex: 0x58C3A4)), (0.46, RGB(hex: 0xEFD279)),
        (0.66, RGB(hex: 0xF59A4A)), (0.84, RGB(hex: 0xEC4D63)), (1.00, RGB(hex: 0xC02A8F)),
    ])
    /// Falling rates in teal, no change in slate, rising rates in coral.
    static let diverging = ColorRamp(stops: [
        (0.00, RGB(hex: 0x1AA39A)), (0.30, RGB(hex: 0x4E9A97)), (0.50, RGB(hex: 0x5A6B86)),
        (0.70, RGB(hex: 0xEE8A52)), (1.00, RGB(hex: 0xEC4D63)),
    ])
}

/// Maps a raw metric value onto 0...1 and a colour. Shared by the globe, the legend and the lists.
struct MetricScale {
    let metric: Metric

    func normalized(_ v: Double) -> Double {
        switch metric {
        case .rate: return pow(min(max(v / 45.0, 0), 1), 0.7)
        case .deaths: return min(max((log10(max(v, 1)) - 1.7) / (5.3 - 1.7), 0), 1)
        case .change: return min(max((v + 60) / 120, 0), 1)       // -60 % ... +60 %
        }
    }

    func rgb(_ v: Double) -> RGB {
        (metric == .change ? ColorRamp.diverging : ColorRamp.danger).color(at: normalized(v))
    }

    var ramp: ColorRamp { metric == .change ? .diverging : .danger }

    func legendLabels() -> [String] {
        switch metric {
        case .rate: return ["0", "10", "20", "30", "45+"]
        case .deaths: return ["50", "500", "5K", "50K", "200K+"]
        case .change: return ["−60%", "−30%", "0", "+30%", "+60%"]
        }
    }

    /// The legend's labels with the values they stand for, so they can sit at the same
    /// (non-linear) positions as the colours and markers on the ramp.
    func legendTicks() -> [(label: String, position: Double)] {
        let values: [Double]
        switch metric {
        case .rate: values = [0, 10, 20, 30, 45]
        case .deaths: values = [50, 500, 5_000, 50_000, 200_000]
        case .change: values = [-60, -30, 0, 30, 60]
        }
        return zip(legendLabels(), values).map { ($0, normalized($1)) }
    }
}

// MARK: - Number formatting (always Western digits so charts and text agree)

enum Fmt {
    private static let formatterLock = NSLock()
    private static var formatters: [Int: NumberFormatter] = [:]

    // Called while holding formatterLock. Reuse ICU formatters across ranking/chart
    // updates instead of rebuilding them for every visible number during animation.
    private static func formatter(_ digits: Int) -> NumberFormatter {
        if let cached = formatters[digits] { return cached }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.usesGroupingSeparator = true
        formatters[digits] = f
        return f
    }

    static func number(_ v: Double, digits: Int = 0) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return formatter(digits).string(from: NSNumber(value: v)) ?? "\(v)"
    }

    static func compact(_ v: Double) -> String {
        let a = abs(v)
        if a >= 1_000_000_000 { return number(v / 1_000_000_000, digits: 2) + "B" }
        if a >= 1_000_000 { return number(v / 1_000_000, digits: 2) + "M" }
        if a >= 10_000 { return number(v / 1_000, digits: 1) + "K" }
        return number(v)
    }

    static func percent(_ v: Double, digits: Int = 1) -> String {
        number(v * 100, digits: digits) + "%"
    }

    static func signedPercent(_ v: Double, digits: Int = 0) -> String {
        (v > 0 ? "+" : v < 0 ? "−" : "") + number(abs(v), digits: digits) + "%"
    }
}
