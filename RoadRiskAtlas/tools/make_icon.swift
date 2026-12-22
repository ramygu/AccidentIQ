#!/usr/bin/env swift
// Generates Resources/AppIcon.icns, Resources/AppIcon-1024.png, AND Resources/Assets.xcassets/AppIcon.appiconset
// for "AccidentIQ" so Xcode and macOS always display the app icon.
// usage: swift tools/make_icon.swift <Resources dir>
import Foundation
import CoreGraphics
import AppKit
import ImageIO
import UniformTypeIdentifiers

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let geoURL = outDir.appendingPathComponent("data/world_geo.json")
struct Geo: Decodable { let iso: String; let polys: [[[Int]]] }
let countries = (try? JSONDecoder().decode([Geo].self, from: Data(contentsOf: geoURL))) ?? []

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

let S = CGFloat(size)
func col(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: a)
}

// 1. macOS Big Sur / Sonoma standard squircle body
let inset: CGFloat = 68
let body = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 196, cornerHeight: 196, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: col(0x000000, 0.55))
ctx.addPath(bodyPath)
ctx.setFillColor(col(0x070C1E))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()

// Deep space & AI cyber-navy background gradient
let bg = CGGradient(colorsSpace: space, colors: [
    col(0x141E46),
    col(0x081028),
    col(0x040712)
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])

// Subtle stars
var seed: UInt64 = 42
func rnd() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((seed >> 33) % 10000) / 10000
}
for _ in 0..<95 {
    let r = 0.8 + rnd() * 2.0
    ctx.setFillColor(col(0xFFFFFF, 0.20 + rnd() * 0.55))
    ctx.fillEllipse(in: CGRect(x: inset + rnd() * (S - 2 * inset), y: inset + rnd() * (S - 2 * inset), width: r, height: r))
}

// 2. Central 3D Globe
let center = CGPoint(x: S / 2, y: S / 2)
let R: CGFloat = 316

// Subtle sapphire atmospheric aura
let glow = CGGradient(colorsSpace: space, colors: [col(0x38BDF8, 0.42), col(0x38BDF8, 0)] as CFArray, locations: [0.0, 1])!
ctx.drawRadialGradient(glow, startCenter: center, startRadius: R * 0.90, endCenter: center, endRadius: R * 1.32, options: [])

// Ocean sphere
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: center.x - R, y: center.y - R, width: 2 * R, height: 2 * R))
ctx.clip()
let ocean = CGGradient(colorsSpace: space, colors: [col(0x1659B8), col(0x092659), col(0x04122E)] as CFArray, locations: [0, 0.58, 1])!
ctx.drawRadialGradient(ocean, startCenter: CGPoint(x: center.x - R * 0.35, y: center.y + R * 0.4), startRadius: 0,
                       endCenter: center, endRadius: R * 1.25, options: [.drawsAfterEndLocation])

let lon0 = 36.0 * .pi / 180, lat0 = 24.0 * .pi / 180
func project(_ lonDeg: Double, _ latDeg: Double) -> CGPoint {
    let lo = lonDeg * .pi / 180, la = latDeg * .pi / 180
    let cosc = sin(lat0) * sin(la) + cos(lat0) * cos(la) * cos(lo - lon0)
    var x = cos(la) * sin(lo - lon0)
    var y = cos(lat0) * sin(la) - sin(lat0) * cos(la) * cos(lo - lon0)
    if cosc < 0 { let n = max(hypot(x, y), 1e-6); x /= n; y /= n }
    return CGPoint(x: center.x + CGFloat(x) * R, y: center.y + CGFloat(y) * R)
}

// Graticule
ctx.setStrokeColor(col(0x7DD3FC, 0.14))
ctx.setLineWidth(1.8)
for lon in stride(from: -180.0, to: 180.0, by: 20.0) {
    var first = true
    for lat in stride(from: -90.0, through: 90.0, by: 3.0) {
        let lo = lon * .pi / 180, la = lat * .pi / 180
        if sin(lat0) * sin(la) + cos(lat0) * cos(la) * cos(lo - lon0) < 0 { first = true; continue }
        let p = project(lon, lat)
        if first { ctx.move(to: p); first = false } else { ctx.addLine(to: p) }
    }
}
ctx.strokePath()

// Country polygons (using x1000 precision from world_geo.json)
let ramp: [UInt32] = [0x1FD6B0, 0x38BDF8, 0xF6D83B, 0xFF8A2B, 0xF0364F]
for c in countries {
    var h: UInt64 = 1469598103934665603
    for b in c.iso.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    let color = col(ramp[Int(h % UInt64(ramp.count))])
    for poly in c.polys {
        for (k, ring) in poly.enumerated() {
            guard ring.count >= 6 else { continue }
            let path = CGMutablePath()
            var visible = false
            for i in stride(from: 0, to: ring.count - 1, by: 2) {
                let lon = Double(ring[i]) / 1000.0, lat = Double(ring[i + 1]) / 1000.0
                let lo = lon * .pi / 180, la = lat * .pi / 180
                if sin(lat0) * sin(la) + cos(lat0) * cos(la) * cos(lo - lon0) > 0 { visible = true }
                let p = project(lon, lat)
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            guard visible else { continue }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(k == 0 ? color : col(0x092659))
            ctx.fillPath()
            if k == 0 {
                ctx.addPath(path)
                ctx.setStrokeColor(col(0xFFFFFF, 0.35))
                ctx.setLineWidth(1.4)
                ctx.strokePath()
            }
        }
    }
}

// Globe terminator shadow
let shade = CGGradient(colorsSpace: space, colors: [col(0x000000, 0), col(0x02060F, 0.65)] as CFArray, locations: [0.45, 1])!
ctx.drawRadialGradient(shade, startCenter: CGPoint(x: center.x - R * 0.4, y: center.y + R * 0.45), startRadius: 0,
                       endCenter: CGPoint(x: center.x - R * 0.4, y: center.y + R * 0.45), endRadius: R * 1.75, options: [])
ctx.restoreGState()

// Crisp cyan rim around the globe
ctx.setStrokeColor(col(0x5EEAD4, 0.85))
ctx.setLineWidth(4.5)
ctx.strokeEllipse(in: CGRect(x: center.x - R, y: center.y - R, width: 2 * R, height: 2 * R))

// 3. Telemetry / AI Radar Arcs around the globe
ctx.setLineCap(.round)
ctx.setStrokeColor(col(0xFF3B6B, 0.92))
ctx.setLineWidth(14)
ctx.addArc(center: center, radius: R + 42, startAngle: .pi * 0.10, endAngle: .pi * 0.44, clockwise: false)
ctx.strokePath()

ctx.setStrokeColor(col(0xFFB703, 0.92))
ctx.setLineWidth(14)
ctx.addArc(center: center, radius: R + 42, startAngle: .pi * 0.50, endAngle: .pi * 0.68, clockwise: false)
ctx.strokePath()

ctx.setStrokeColor(col(0x38BDF8, 0.92))
ctx.setLineWidth(14)
ctx.addArc(center: center, radius: R + 42, startAngle: -.pi * 0.38, endAngle: -.pi * 0.05, clockwise: false)
ctx.strokePath()

ctx.restoreGState()

// 5. Outer squircle glass highlight
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
let gloss = CGGradient(colorsSpace: space, colors: [col(0xFFFFFF, 0.14), col(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: S / 2, y: S - inset), end: CGPoint(x: S / 2, y: S / 2 + 120), options: [])
ctx.restoreGState()
ctx.addPath(bodyPath)
ctx.setStrokeColor(col(0xFFFFFF, 0.22))
ctx.setLineWidth(3)
ctx.strokePath()

let master = ctx.makeImage()!

func write(_ image: CGImage, px: Int, to url: URL) {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: px, height: px))
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, c.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}

// A. Generate AppIcon.icns and AppIcon-1024.png
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    write(master, px: base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    write(master, px: base * 2, to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
write(master, px: 1024, to: outDir.appendingPathComponent("AppIcon-1024.png"))
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try task.run(); task.waitUntilExit()

// B. Generate Assets.xcassets/AppIcon.appiconset so Xcode natively compiles Assets.car + AppIcon.icns
let xcassets = outDir.appendingPathComponent("Assets.xcassets")
let appiconset = xcassets.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: appiconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    write(master, px: base, to: appiconset.appendingPathComponent("icon_\(base)x\(base).png"))
    write(master, px: base * 2, to: appiconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let rootContents = """
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""
try rootContents.write(to: xcassets.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

let iconContents = """
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""
try iconContents.write(to: appiconset.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("icon:", task.terminationStatus == 0 ? "ok (icns + xcassets)" : "failed")
