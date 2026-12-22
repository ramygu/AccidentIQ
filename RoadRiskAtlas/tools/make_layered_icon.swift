#!/usr/bin/env swift
// Generates Resources/AppIcon.icon — an Icon Composer document whose layers let macOS 26+
// render the app icon in every appearance (Default, Dark, Clear and Tinted).
//
// The globe matches the app's "midnight marble" globe: a dark ocean with a faint 30°
// graticule and a soft coastline glow, countries in the app's danger ramp coloured by their
// real road-death rate, a cool cyan limb and atmosphere halo, and a few data pins. Colours
// are dimmed the same way the in-app globe is, so the icon never glows brighter than the app.
// usage: swift tools/make_layered_icon.swift <Resources dir>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Geometry (1024 pt canvas; the system applies the squircle mask itself)

let canvasSize = 1024
let canvas = CGFloat(canvasSize)
let center = CGPoint(x: canvas / 2, y: canvas / 2)
let globeRadius: CGFloat = 338
/// Africa, Europe and the Middle East face the viewer, slightly from the north.
let lon0 = 28.0 * .pi / 180
let lat0 = 18.0 * .pi / 180
/// Same multiply as `GlobeStyle.surfaceDim` in the app.
let surfaceDim: CGFloat = 0.8

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func col(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

/// Icon Composer colour literal, e.g. "srgb:0.07843,0.11765,0.27451,1.00000".
func iconColor(_ hex: UInt32, _ alpha: Double = 1) -> String {
    let parts = [(hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF].map { String(format: "%.5f", Double($0) / 255) }
    return "srgb:" + (parts + [String(format: "%.5f", alpha)]).joined(separator: ",")
}

func makeLayerContext() -> CGContext {
    let ctx = CGContext(data: nil, width: canvasSize, height: canvasSize, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    return ctx
}

func savePNG(_ ctx: CGContext, to url: URL) throws {
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "make_layered_icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot encode \(url.lastPathComponent)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make_layered_icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot write \(url.path)"])
    }
}

let globeRect = CGRect(x: center.x - globeRadius, y: center.y - globeRadius,
                       width: 2 * globeRadius, height: 2 * globeRadius)

func clipToGlobe(_ ctx: CGContext) {
    ctx.addEllipse(in: globeRect)
    ctx.clip()
}

// MARK: - Orthographic projection

/// Depth of a point toward the viewer: > 0 on the visible hemisphere, 1 at the disc centre.
func depth(_ lonDeg: Double, _ latDeg: Double) -> Double {
    let lo = lonDeg * .pi / 180, la = latDeg * .pi / 180
    return sin(lat0) * sin(la) + cos(lat0) * cos(la) * cos(lo - lon0)
}

func isVisible(_ lonDeg: Double, _ latDeg: Double) -> Bool { depth(lonDeg, latDeg) > 0 }

/// Points on the far hemisphere are pushed onto the limb, so every shape stays inside the disc.
/// `lift` raises the point off the surface along its normal (used for pin heads).
func project(_ lonDeg: Double, _ latDeg: Double, lift: Double = 0) -> CGPoint {
    let lo = lonDeg * .pi / 180, la = latDeg * .pi / 180
    var x = cos(la) * sin(lo - lon0)
    var y = cos(lat0) * sin(la) - sin(lat0) * cos(la) * cos(lo - lon0)
    if !isVisible(lonDeg, latDeg) {
        let n = max(hypot(x, y), 1e-6)
        x /= n
        y /= n
    }
    let r = globeRadius * CGFloat(1 + lift)
    return CGPoint(x: center.x + CGFloat(x) * r, y: center.y + CGFloat(y) * r)
}

// MARK: - Data

struct Country: Decodable { let iso: String; let polys: [[[Int]]] }
struct WorldStats: Decodable {
    struct Entry: Decodable { let iso: String; let lat: Double; let lon: Double; let rate: [Double?] }
    let countries: [Entry]
}

/// The app's danger ramp (`ColorRamp.danger` in Geo.swift): teal → seafoam → amber → coral → magenta.
let dangerStops: [(Double, (Double, Double, Double))] = [
    (0.00, rgb(0x1AA39A)), (0.24, rgb(0x58C3A4)), (0.46, rgb(0xEFD279)),
    (0.66, rgb(0xF59A4A)), (0.84, rgb(0xEC4D63)), (1.00, rgb(0xC02A8F)),
]

func rgb(_ hex: UInt32) -> (Double, Double, Double) {
    (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
}

func dangerColor(rate: Double, dim: CGFloat = surfaceDim, alpha: CGFloat = 1) -> CGColor {
    // Same normalisation as `MetricScale.normalized` for the rate metric.
    let t = pow(min(max(rate / 45.0, 0), 1), 0.7)
    var c = dangerStops.last!.1
    for i in 1..<dangerStops.count where t <= dangerStops[i].0 {
        let (t0, c0) = dangerStops[i - 1], (t1, c1) = dangerStops[i]
        let f = (t - t0) / max(1e-9, t1 - t0)
        c = (c0.0 + (c1.0 - c0.0) * f, c0.1 + (c1.1 - c0.1) * f, c0.2 + (c1.2 - c0.2) * f)
        break
    }
    return CGColor(srgbRed: CGFloat(c.0) * dim, green: CGFloat(c.1) * dim, blue: CGFloat(c.2) * dim, alpha: alpha)
}

func latestRate(_ series: [Double?]) -> Double? { series.reversed().compactMap { $0 }.first }

func ringPath(_ ring: [Int]) -> CGPath? {
    guard ring.count >= 6 else { return nil }
    let path = CGMutablePath()
    var isAnyPointVisible = false
    for i in stride(from: 0, to: ring.count - 1, by: 2) {
        let lon = Double(ring[i]) / 1000, lat = Double(ring[i + 1]) / 1000
        if isVisible(lon, lat) { isAnyPointVisible = true }
        let p = project(lon, lat)
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    guard isAnyPointVisible else { return nil }
    path.closeSubpath()
    return path
}

// MARK: - Layers

/// Soft cyan atmosphere just outside the limb, fading into space (the app's halo).
func drawHalo(_ ctx: CGContext) {
    let halo = CGGradient(colorsSpace: space, colors: [
        col(0x4CC9F0, 0.0), col(0x3BA7E8, 0.30), col(0x1E5FD0, 0.10), col(0x1E5FD0, 0.0),
    ] as CFArray, locations: [0.0, 0.06, 0.45, 1.0])!
    ctx.saveGState()
    // Only outside the disc: the limb itself is drawn by the rim layer.
    ctx.addRect(CGRect(x: 0, y: 0, width: canvas, height: canvas))
    ctx.addEllipse(in: globeRect.insetBy(dx: 2, dy: 2))
    ctx.clip(using: .evenOdd)
    ctx.drawRadialGradient(halo, startCenter: center, startRadius: globeRadius - 2,
                           endCenter: center, endRadius: globeRadius * 1.24, options: [])
    ctx.restoreGState()
}

/// Midnight ocean, faint 30° graticule and a soft glow along every visible coastline.
func drawOcean(_ ctx: CGContext, landPath: CGPath) {
    ctx.saveGState()
    clipToGlobe(ctx)
    let ocean = CGGradient(colorsSpace: space, colors: [col(0x0C2A4E), col(0x071A33), col(0x030A16)] as CFArray,
                           locations: [0, 0.55, 1])!
    let light = CGPoint(x: center.x - globeRadius * 0.32, y: center.y + globeRadius * 0.36)
    ctx.drawRadialGradient(ocean, startCenter: light, startRadius: 0, endCenter: center,
                           endRadius: globeRadius * 1.2, options: [.drawsAfterEndLocation])

    ctx.setStrokeColor(col(0x6BB8FF, 0.10))
    ctx.setLineWidth(2)
    for lon in stride(from: -180.0, to: 180.0, by: 30.0) {
        var isFirst = true
        for lat in stride(from: -90.0, through: 90.0, by: 2.0) {
            guard isVisible(lon, lat) else { isFirst = true; continue }
            let p = project(lon, lat)
            if isFirst { ctx.move(to: p); isFirst = false } else { ctx.addLine(to: p) }
        }
    }
    for lat in stride(from: -60.0, through: 60.0, by: 30.0) {
        var isFirst = true
        for lon in stride(from: -180.0, through: 180.0, by: 2.0) {
            guard isVisible(lon, lat) else { isFirst = true; continue }
            let p = project(lon, lat)
            if isFirst { ctx.move(to: p); isFirst = false } else { ctx.addLine(to: p) }
        }
    }
    ctx.strokePath()

    // Coast glow: the land silhouette's shadow; the land layer covers the inland half.
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setShadow(offset: .zero, blur: 26, color: col(0x52CCFF, 0.42))
    ctx.addPath(landPath)
    ctx.setFillColor(col(0x071A33))
    ctx.fillPath(using: .evenOdd)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

/// Countries in the danger ramp by their latest rate; light single borders like the globe.
func drawLand(_ ctx: CGContext, countries: [Country], rates: [String: Double]) {
    ctx.saveGState()
    clipToGlobe(ctx)
    for country in countries {
        let fill = rates[country.iso].map { dangerColor(rate: $0) } ?? col(0x2A3346)
        for poly in country.polys {
            for (ringIndex, ring) in poly.enumerated() {
                guard let path = ringPath(ring) else { continue }
                let isOuter = ringIndex == 0
                ctx.saveGState()
                ctx.setBlendMode(isOuter ? .normal : .clear)
                ctx.addPath(path)
                ctx.setFillColor(fill)
                ctx.fillPath()
                ctx.restoreGState()
                if isOuter {
                    ctx.addPath(path)
                    ctx.setStrokeColor(col(0xE6F4FF, 0.20))
                    ctx.setLineWidth(1.4)
                    ctx.strokePath()
                }
            }
        }
    }
    ctx.restoreGState()
}

/// Night side: the far lower edge falls into shadow, lit from the upper left.
func drawShade(_ ctx: CGContext) {
    ctx.saveGState()
    clipToGlobe(ctx)
    let shade = CGGradient(colorsSpace: space, colors: [
        col(0x000000, 0.0), col(0x000000, 0.18), col(0x000000, 0.62),
    ] as CFArray, locations: [0.0, 0.55, 1.0])!
    let light = CGPoint(x: center.x - globeRadius * 0.42, y: center.y + globeRadius * 0.46)
    ctx.drawRadialGradient(shade, startCenter: light, startRadius: 0, endCenter: light,
                           endRadius: globeRadius * 1.9, options: [.drawsAfterEndLocation])
    ctx.restoreGState()
}

/// Fresnel limb: a cool cyan sheen that rises toward the edge, plus a hairline rim.
func drawRim(_ ctx: CGContext) {
    ctx.saveGState()
    clipToGlobe(ctx)
    let sheen = CGGradient(colorsSpace: space, colors: [
        col(0x3399FF, 0.0), col(0x3399FF, 0.0), col(0x4CC9F0, 0.16), col(0x7FDBFF, 0.42),
    ] as CFArray, locations: [0.0, 0.72, 0.93, 1.0])!
    ctx.drawRadialGradient(sheen, startCenter: center, startRadius: 0, endCenter: center,
                           endRadius: globeRadius, options: [])
    ctx.restoreGState()
    ctx.setStrokeColor(col(0x8FE3FF, 0.55))
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: globeRect.insetBy(dx: 1.5, dy: 1.5))
}

/// Data pins like the app's: a slim stem along the surface normal and a glowing bead.
func drawPins(_ ctx: CGContext, stats: [WorldStats.Entry]) {
    let wanted = ["NGA", "EGY", "SAU", "KEN", "COD", "IRN", "ZAF", "DEU"]
    let byISO = Dictionary(uniqueKeysWithValues: stats.map { ($0.iso, $0) })
    let pins = wanted.compactMap { byISO[$0] }.filter { depth($0.lon, $0.lat) > 0.35 }
    // Far pins first so nearer beads overlap them.
    for entry in pins.sorted(by: { depth($0.lon, $0.lat) < depth($1.lon, $1.lat) }) {
        let rate = latestRate(entry.rate) ?? 15
        let lift = 0.05 + 0.13 * min(1, rate / 40)
        let foot = project(entry.lon, entry.lat)
        let head = project(entry.lon, entry.lat, lift: lift)
        let color = dangerColor(rate: rate, dim: 0.95)

        ctx.setLineCap(.round)
        ctx.setLineWidth(4)
        ctx.setStrokeColor(color.copy(alpha: 0.85)!)
        ctx.move(to: foot)
        ctx.addLine(to: head)
        ctx.strokePath()

        let r: CGFloat = 9.5
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 16, color: color.copy(alpha: 0.75)!)
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: head.x - r, y: head.y - r, width: 2 * r, height: 2 * r))
        ctx.restoreGState()
        ctx.setFillColor(col(0xFFFFFF, 0.55))
        ctx.fillEllipse(in: CGRect(x: head.x - r * 0.42 - 1.5, y: head.y + r * 0.05, width: r * 0.7, height: r * 0.7))
    }
}

// MARK: - Document

/// Background: deep midnight in light mode, near black in dark mode (the app's canvas).
func iconDocument() -> [String: Any] {
    let diagonal: [String: Any] = ["start": ["x": 0.0, "y": 0.0], "stop": ["x": 1.0, "y": 1.0]]
    let lightFill: [String: Any] = ["linear-gradient": [iconColor(0x13223F), iconColor(0x03070F)], "orientation": diagonal]
    let darkFill: [String: Any] = ["linear-gradient": [iconColor(0x12151C), iconColor(0x000000)], "orientation": diagonal]

    func layer(_ name: String, glass: Bool) -> [String: Any] {
        ["name": name, "image-name": "\(name).png", "glass": glass]
    }
    let pinsGroup: [String: Any] = [
        "name": "Pins",
        "layers": [layer("pins", glass: true)],
        "shadow": ["kind": "layer-color", "opacity": 0.45],
        "translucency": ["enabled": true, "value": 0.1],
        "specular": true,
    ]
    let globeGroup: [String: Any] = [
        "name": "Globe",
        "layers": [layer("rim", glass: true), layer("shade", glass: false), layer("land", glass: false),
                   layer("ocean", glass: false)],
        "shadow": ["kind": "neutral", "opacity": 0.5],
        "translucency": ["enabled": true, "value": 0.12],
        "specular": true,
    ]
    let haloGroup: [String: Any] = [
        "name": "Atmosphere",
        "layers": [layer("halo", glass: false)],
        "shadow": ["kind": "neutral", "opacity": 0],
        "translucency": ["enabled": false, "value": 0],
        "specular": false,
    ]
    return [
        "fill-specializations": [
            ["value": lightFill],
            ["appearance": "dark", "value": darkFill],
        ],
        "groups": [pinsGroup, globeGroup, haloGroup],
        "supported-platforms": ["squares": "shared"],
    ]
}

// MARK: - Main

let resources = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let countries: [Country]
let stats: [WorldStats.Entry]
do {
    countries = try JSONDecoder().decode([Country].self, from: Data(contentsOf: resources.appendingPathComponent("data/world_geo.json")))
    stats = try JSONDecoder().decode(WorldStats.self, from: Data(contentsOf: resources.appendingPathComponent("data/world_stats.json"))).countries
} catch {
    FileHandle.standardError.write("cannot read the bundled data: \(error)\n".data(using: .utf8)!)
    exit(1)
}
let rates = Dictionary(uniqueKeysWithValues: stats.compactMap { e in latestRate(e.rate).map { (e.iso, $0) } })

let landPath = CGMutablePath()
for country in countries {
    for poly in country.polys {
        if let ring = poly.first, let path = ringPath(ring) { landPath.addPath(path) }
    }
}

let document = resources.appendingPathComponent("AppIcon.icon")
let assets = document.appendingPathComponent("Assets")
try? FileManager.default.removeItem(at: document)
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

let layers: [(String, (CGContext) -> Void)] = [
    ("halo", drawHalo),
    ("ocean", { drawOcean($0, landPath: landPath) }),
    ("land", { drawLand($0, countries: countries, rates: rates) }),
    ("shade", drawShade),
    ("rim", drawRim),
    ("pins", { drawPins($0, stats: stats) }),
]
for (name, draw) in layers {
    let ctx = makeLayerContext()
    draw(ctx)
    try savePNG(ctx, to: assets.appendingPathComponent("\(name).png"))
}

let json = try JSONSerialization.data(withJSONObject: iconDocument(), options: [.prettyPrinted, .sortedKeys])
try json.write(to: document.appendingPathComponent("icon.json"))
print("icon: ok (\(document.path))")
