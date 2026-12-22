import AppKit
import CoreImage
import SceneKit

/// Raster overlays draped over the globe and the flat map with `spherePatch` / `flatPatch`.
/// Drawing into a texture gives anti-aliased outlines of any width and smooth heat fields,
/// which SceneKit's 1-pixel line and point primitives cannot.
enum GlobeOverlays {
    /// A latitude/longitude window. Texture row 0 is `latMax`, column 0 is `lonMin`.
    struct Region: Equatable {
        let latMin: Double, latMax: Double, lonMin: Double, lonMax: Double
        var latCenter: Double { (latMin + latMax) / 2 }
        var lonCenter: Double { (lonMin + lonMax) / 2 }
        var spanLat: Double { latMax - latMin }
        var spanLon: Double { lonMax - lonMin }

        /// Pixel size for a texture whose longer side is `maxSide`, keeping degrees square.
        func pixelSize(maxSide: Int) -> (w: Int, h: Int) {
            let ratio = spanLat / max(spanLon, 1e-6)
            if ratio >= 1 { return (max(64, Int(Double(maxSide) / ratio)), maxSide) }
            return (maxSide, max(64, Int(Double(maxSide) * ratio)))
        }

        func point(lat: Double, lon: Double, w: CGFloat, h: CGFloat) -> CGPoint {
            CGPoint(x: CGFloat((lon - lonMin) / spanLon) * w, y: CGFloat((lat - latMin) / spanLat) * h)
        }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private static func transparentContext(_ w: Int, _ h: Int) -> CGContext? {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .high
        ctx?.setAllowsAntialiasing(true)
        ctx?.setShouldAntialias(true)
        return ctx
    }

    // MARK: Selection

    /// Padded bounding box of a country, or nil when it wraps the antimeridian
    /// (those keep the vector outline instead).
    static func region(for shapes: [GeoIndex.Shape]) -> Region? {
        guard !shapes.isEmpty else { return nil }
        let minX = shapes.map(\.minX).min()!, maxX = shapes.map(\.maxX).max()!
        let minY = shapes.map(\.minY).min()!, maxY = shapes.map(\.maxY).max()!
        guard maxX - minX < 180 else { return nil }
        let pad = max(0.35, max(maxX - minX, maxY - minY) * 0.04)
        return Region(latMin: max(-85, minY - pad), latMax: min(85, maxY + pad),
                      lonMin: minX - pad, lonMax: maxX + pad)
    }

    /// Soft white fill with a crisp white outline and a faint glow.
    static func selection(shapes: [GeoIndex.Shape], region: Region, maxSide: Int = 2048,
                          isCancelled: () -> Bool = { false }) -> CGImage? {
        let (w, h) = region.pixelSize(maxSide: maxSide)
        guard !isCancelled(), let ctx = transparentContext(w, h) else { return nil }
        let fw = CGFloat(w), fh = CGFloat(h)
        let path = CGMutablePath()
        for shape in shapes {
            for ring in shape.rings where ring.count > 2 {
                path.addLines(between: ring.map { region.point(lat: $0.y, lon: $0.x, w: fw, h: fh) })
                path.closeSubpath()
            }
        }
        // Line weight scales with texture density so the outline reads the same on any country.
        let pxPerDegree = fw / CGFloat(region.spanLon)
        let line = max(2.0, min(6.0, pxPerDegree * 0.035))

        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
        ctx.fillPath(using: .evenOdd)

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: line * 4, color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55))
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
        ctx.setLineWidth(line)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
        return isCancelled() ? nil : ctx.makeImage()
    }

    // MARK: Materials

    static func material(_ image: CGImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        m.diffuse.mipFilter = .linear
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.diffuse.maxAnisotropy = 16
        m.blendMode = .alpha
        m.isDoubleSided = false
        m.readsFromDepthBuffer = true
        m.writesToDepthBuffer = false
        return m
    }
}
