import Foundation
import CoreGraphics
import CoreImage
import AppKit

/// One visual language for the base texture and the close-up patches, so zooming never
/// reveals a seam: midnight ocean, a faint 30° graticule, a soft cyan coastline glow and
/// light single borders over the data colours.
enum GlobeStyle {
    static let graticuleStep = 30.0
    static let graticule = CGColor(srgbRed: 0.42, green: 0.72, blue: 1.0, alpha: 0.045)
    /// Coast glow blur radius in degrees, so every zoom tier draws the same band.
    static let coastGlowDegrees: CGFloat = 0.45
    static let coastGlowAlpha: CGFloat = 0.30
    static let coastColor = (r: CGFloat(0.32), g: CGFloat(0.80), b: CGFloat(1.0))
    static let border = CGColor(srgbRed: 0.90, green: 0.96, blue: 1.0, alpha: 0.20)
    static let noData = RGB(hex: 0x2A3346)
    static let antarctica = RGB(hex: 0x1C2436)

    // Brightness: the globe sits under Liquid Glass on black, so it is lit like a dim marble
    // rather than a lamp. Lower self-illumination, a faint cyan limb and halo (halved on
    // 2026-12-11 at the user's request), and a darker exposure keep the data colours
    // readable without glowing through the panels.
    static let emission: CGFloat = 0.24
    static let rimStrength = "0.11"
    static let atmosphereStrength = "0.14"
    static let exposure: CGFloat = -0.25
    /// Multiplies the map surface (globe and flat map) only, so pins and stars keep their glow.
    static let surfaceDim: CGFloat = 0.8
    static var surfaceDimColor: NSColor { NSColor(white: surfaceDim, alpha: 1) }
}

/// Procedural textures for the globe, all drawn with CoreGraphics from the bundled high-precision borders.
/// Equirectangular layout: x = (lon + 180) / 360, row 0 (top) = +90° latitude.
enum GlobeTextures {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let cacheLock = NSLock()
    private static var cachedBaseImage: CGImage?
    private static var cachedBaseWidth: Int = 0
    private static var cachedGeo: GeoIndex?
    private static var cachedPaths: [String: CGPath] = [:]

    private static func context(_ w: Int, _ h: Int, opaque: Bool = true) -> CGContext? {
        let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
        ctx?.interpolationQuality = .high
        ctx?.setAllowsAntialiasing(true)
        ctx?.setShouldAntialias(true)
        return ctx
    }

    @inline(__always)
    private static func point(_ p: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGPoint {
        CGPoint(x: (p.x + 180) / 360 * w, y: (p.y + 90) / 180 * h)
    }

    private static func path(for shapes: [GeoIndex.Shape], _ w: CGFloat, _ h: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for s in shapes {
            for ring in s.rings where ring.count > 2 {
                path.move(to: point(ring[0], w, h))
                for p in ring.dropFirst() { path.addLine(to: point(p, w, h)) }
                path.closeSubpath()
            }
        }
        return path
    }

    /// Midnight ocean: near-black at the poles, a slightly brighter deep blue at the equator.
    private static func oceanGradient() -> CGGradient {
        CGGradient(colorsSpace: space, colors: [
            CGColor(srgbRed: 0.016, green: 0.031, blue: 0.060, alpha: 1),
            CGColor(srgbRed: 0.027, green: 0.066, blue: 0.130, alpha: 1),
            CGColor(srgbRed: 0.040, green: 0.098, blue: 0.188, alpha: 1),
            CGColor(srgbRed: 0.027, green: 0.066, blue: 0.130, alpha: 1),
            CGColor(srgbRed: 0.016, green: 0.031, blue: 0.060, alpha: 1),
        ] as CFArray, locations: [0.0, 0.28, 0.50, 0.72, 1.0])!
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Soft cyan halo along every coastline. Wide strokes over the detailed borders take tens
    /// of seconds, so the land is filled into a quarter-resolution grey mask, blurred once and
    /// used to tint the ocean. Land fills drawn afterwards cover the inland half.
    private static func drawCoastGlow(_ ctx: CGContext, paths: [CGPath], width: Int, height: Int,
                                      pixelsPerDegree: CGFloat) {
        let factor: CGFloat = 0.25
        let mw = max(64, Int(CGFloat(width) * factor)), mh = max(32, Int(CGFloat(height) * factor))
        let gray = CGColorSpaceCreateDeviceGray()
        guard let mask = CGContext(data: nil, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        mask.setFillColor(gray: 0, alpha: 1)
        mask.fill(CGRect(x: 0, y: 0, width: mw, height: mh))
        mask.scaleBy(x: CGFloat(mw) / CGFloat(width), y: CGFloat(mh) / CGFloat(height))
        mask.setFillColor(gray: 1, alpha: 1)
        for path in paths {
            mask.addPath(path)
            mask.fillPath(using: .evenOdd)
        }
        guard let landMask = mask.makeImage() else { return }
        let radius = Double(max(1.5, GlobeStyle.coastGlowDegrees * pixelsPerDegree * factor))
        let input = CIImage(cgImage: landMask)
        let blurred = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: input.extent)
        guard let glow = ciContext.createCGImage(blurred, from: input.extent, format: .L8, colorSpace: gray) else { return }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let c = GlobeStyle.coastColor
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.clip(to: rect, mask: glow)
        ctx.setFillColor(CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: GlobeStyle.coastGlowAlpha))
        ctx.fill(rect)
        ctx.restoreGState()
    }

    private static func ensureBaseAndPaths(geo: GeoIndex, width: Int) -> (CGImage?, [String: CGPath]) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cachedGeo === geo, cachedBaseWidth == width, let base = cachedBaseImage, !cachedPaths.isEmpty {
            return (base, cachedPaths)
        }
        let w = width, h = width / 2
        let fw = CGFloat(w), fh = CGFloat(h), scale = fw / 4096
        var paths: [String: CGPath] = [:]
        paths.reserveCapacity(geo.countries.count)
        for c in geo.countries {
            let shapes = geo.shapes(for: c.iso)
            guard !shapes.isEmpty else { continue }
            paths[c.iso] = path(for: shapes, fw, fh)
        }

        guard let ctx = context(w, h) else { return (nil, paths) }
        // 1. Deep multi-stop ocean gradient
        ctx.drawLinearGradient(oceanGradient(), start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: fh), options: [])

        // 2. Faint 30° graticule (fine grids shimmer while the globe turns)
        ctx.setStrokeColor(GlobeStyle.graticule)
        ctx.setLineWidth(max(0.8, 0.9 * scale))
        for lon in stride(from: -180.0, through: 180.0, by: GlobeStyle.graticuleStep) {
            let x = (lon + 180) / 360 * fw
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: fh))
        }
        for lat in stride(from: -60.0, through: 60.0, by: GlobeStyle.graticuleStep) {
            let y = (lat + 90) / 180 * fh
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: fw, y: y))
        }
        ctx.strokePath()

        // 3. Coastline glow baked into the static base
        drawCoastGlow(ctx, paths: geo.countries.compactMap { paths[$0.iso] }, width: w, height: h,
                      pixelsPerDegree: fw / 360)

        let base = ctx.makeImage()
        cachedBaseImage = base
        cachedBaseWidth = width
        cachedGeo = geo
        cachedPaths = paths
        return (base, paths)
    }

    // MARK: Earth colour map (fast cached base + country paths)

    static func earth(
        geo: GeoIndex, fills: [String: RGB], width: Int = 4096,
        isCancelled: () -> Bool = { false }
    ) -> CGImage? {
        guard !isCancelled() else { return nil }
        let w = width, h = width / 2
        let (baseImage, paths) = ensureBaseAndPaths(geo: geo, width: width)
        guard !isCancelled(), let ctx = context(w, h) else { return nil }
        let fw = CGFloat(w), fh = CGFloat(h), scale = fw / 4096

        if let baseImage {
            ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: fw, height: fh))
        }

        let noData = GlobeStyle.noData
        var markers: [(CGPoint, RGB)] = []
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        for c in geo.countries {
            guard !isCancelled() else { return nil }
            guard let p = paths[c.iso] else { continue }
            let color = fills[c.iso] ?? (c.iso == "ATA" ? GlobeStyle.antarctica : noData)

            ctx.addPath(p)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath(using: .evenOdd)

            ctx.addPath(p)
            ctx.setStrokeColor(GlobeStyle.border)
            ctx.setLineWidth(max(0.6, 0.7 * scale))
            ctx.strokePath()

            if fills[c.iso] != nil {
                let shapes = geo.shapes(for: c.iso)
                if let big = shapes.max(by: { $0.area < $1.area }), big.area < 0.8 {
                    markers.append((point(CGPoint(x: (big.minX + big.maxX) / 2, y: (big.minY + big.maxY) / 2), fw, fh), color))
                }
            }
        }
        for (pt, color) in markers {
            let r = 3.2 * scale
            let rect = CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55))
            ctx.setLineWidth(0.9 * scale)
            ctx.strokeEllipse(in: rect)
        }
        return isCancelled() ? nil : ctx.makeImage()
    }

    // MARK: High-DPI Regional Detail Patch (equivalent to 25K-45K global texture when zoomed in)

    static func regionalPatch(
        geo: GeoIndex,
        fills: [String: RGB],
        latCenter: Double,
        lonCenter: Double,
        spanLat: Double,
        spanLon: Double,
        size: Int = 2048,
        isCancelled: () -> Bool = { false }
    ) -> CGImage? {
        guard !isCancelled(), let ctx = context(size, size) else { return nil }
        let fw = CGFloat(size), fh = CGFloat(size)
        let latMin = latCenter - spanLat / 2, latMax = latCenter + spanLat / 2
        let lonMin = lonCenter - spanLon / 2
        let pxPerDegLon = fw / CGFloat(spanLon)
        let pxPerDegLat = fh / CGFloat(spanLat)

        @inline(__always)
        func localPoint(_ lon0: Double, _ lat: Double) -> CGPoint {
            var lon = lon0
            if lon - lonCenter > 180 { lon -= 360 }
            else if lon - lonCenter < -180 { lon += 360 }
            let x = CGFloat(lon - lonMin) * pxPerDegLon
            let y = CGFloat(lat - latMin) * pxPerDegLat
            return CGPoint(x: x, y: y)
        }

        // 1. Exact matching ocean gradient mapped to the patch's latitude window
        let ySouthPole = CGFloat(-90.0 - latMin) * pxPerDegLat
        let yNorthPole = CGFloat(90.0 - latMin) * pxPerDegLat
        ctx.drawLinearGradient(
            oceanGradient(),
            start: CGPoint(x: 0, y: ySouthPole),
            end: CGPoint(x: 0, y: yNorthPole),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )

        // 2. The same faint 30° graticule as the base texture
        ctx.setStrokeColor(GlobeStyle.graticule)
        ctx.setLineWidth(1.2)
        let step = GlobeStyle.graticuleStep
        let startLon = floor(lonMin / step) * step, endLon = ceil((lonMin + spanLon) / step) * step
        for lon in stride(from: startLon, through: endLon, by: step) {
            let x = CGFloat(lon - lonMin) * pxPerDegLon
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: fh))
        }
        let startLat = max(-60.0, floor(latMin / step) * step), endLat = min(60.0, ceil(latMax / step) * step)
        for lat in stride(from: startLat, through: endLat, by: step) {
            let y = CGFloat(lat - latMin) * pxPerDegLat
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: fw, y: y))
        }
        ctx.strokePath()

        // 3. Filter and draw visible countries at ultra-high resolution
        let noData = GlobeStyle.noData
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        func localPath(for shapes: [GeoIndex.Shape]) -> CGPath? {
            let path = CGMutablePath()
            var hasAny = false
            for s in shapes {
                guard s.maxY >= latMin - 2 && s.minY <= latMax + 2 else { continue }
                let midLon = (s.minX + s.maxX) * 0.5
                var dLon = midLon - lonCenter
                if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
                let halfW = (s.maxX - s.minX) * 0.5
                guard abs(dLon) - halfW <= spanLon * 0.5 + 2 else { continue }

                for ring in s.rings where ring.count > 2 {
                    hasAny = true
                    path.move(to: localPoint(ring[0].x, ring[0].y))
                    for p in ring.dropFirst() { path.addLine(to: localPoint(p.x, p.y)) }
                    path.closeSubpath()
                }
            }
            return hasAny ? path : nil
        }

        var visible: [(iso: String, path: CGPath)] = []
        for c in geo.countries {
            guard !isCancelled() else { return nil }
            let shapes = geo.shapes(for: c.iso)
            guard !shapes.isEmpty, let p = localPath(for: shapes) else { continue }
            visible.append((c.iso, p))
        }
        drawCoastGlow(ctx, paths: visible.map(\.path), width: size, height: size, pixelsPerDegree: pxPerDegLon)

        for (iso, p) in visible {
            guard !isCancelled() else { return nil }
            // Selection lives in vector outlines and animated rings. Baking it
            // into just this zoom tier changes the underlying metric colour.
            let color = fills[iso] ?? (iso == "ATA" ? GlobeStyle.antarctica : noData)

            ctx.addPath(p)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath(using: .evenOdd)

            ctx.addPath(p)
            ctx.setStrokeColor(GlobeStyle.border)
            ctx.setLineWidth(0.9)
            ctx.strokePath()
        }

        return isCancelled() ? nil : ctx.makeImage()
    }

    // MARK: Specular map

    static func specular(geo: GeoIndex, width: Int = 2048) -> CGImage? {
        let w = width, h = width / 2
        guard let ctx = context(w, h) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.32, green: 0.36, blue: 0.42, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.03, blue: 0.03, alpha: 1))
        for c in geo.countries {
            ctx.addPath(path(for: geo.shapes(for: c.iso), CGFloat(w), CGFloat(h)))
            ctx.fillPath(using: .evenOdd)
        }
        return ctx.makeImage()
    }



    /// Deep dark-navy & soft-cyan space backdrop that refracts subtly through Liquid Glass panels.
    static func nebula(width: Int = 2048) -> CGImage? {
        let w = width, h = width / 2
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let fw = CGFloat(w), fh = CGFloat(h)
        ctx.setFillColor(CGColor(srgbRed: 0.010, green: 0.018, blue: 0.040, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let clouds: [(CGFloat, CGFloat, CGFloat, [CGFloat])] = [
            (0.20, 0.60, 440, [0.06, 0.24, 0.48, 0.09]),
            (0.74, 0.32, 480, [0.08, 0.30, 0.56, 0.08]),
            (0.48, 0.76, 380, [0.20, 0.14, 0.46, 0.07]),
            (0.86, 0.70, 340, [0.06, 0.28, 0.46, 0.07]),
        ]
        for (cx, cy, r, c) in clouds {
            let g = CGGradient(colorsSpace: space, colors: [
                CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3]),
                CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 0),
            ] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: cx * fw, y: cy * fh), startRadius: 0,
                                   endCenter: CGPoint(x: cx * fw, y: cy * fh), endRadius: r, options: [])
        }
        return ctx.makeImage()
    }
}
