import SceneKit
import AppKit
import simd
import QuartzCore

struct BarItem {
    let iso: String
    let lat: Double
    let lon: Double
    let t: Double          // 0...1 height
    let color: RGB
}

/// Shared by the main thread and texture queues; superseded raster work exits early.
private final class TextureRenderRequest {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// SCNView with custom orbit controls: drag to spin, pinch / wheel to zoom, click to pick, hover to preview.
final class GlobeSCNView: SCNView {
    weak var controller: GlobeController?
    private var downPoint: NSPoint = .zero
    private var movedDistance: CGFloat = 0
    private var lastHover = CACurrentMediaTime()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = convert(event.locationInWindow, from: nil)
        movedDistance = 0
        controller?.beginDrag()
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        movedDistance += abs(event.deltaX) + abs(event.deltaY)
        controller?.drag(dx: Double(event.deltaX), dy: Double(event.deltaY))
    }

    override func mouseUp(with event: NSEvent) {
        controller?.endDrag()
        NSCursor.arrow.set()
        if movedDistance < 5 {
            controller?.click(at: convert(event.locationInWindow, from: nil))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let now = CACurrentMediaTime()
        guard now - lastHover > 0.065 else { return }
        lastHover = now
        controller?.hover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        controller?.hoverEnded()
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                controller?.zoom(by: exp(-Double(event.scrollingDeltaY) * 0.015))
            } else {
                controller?.beginDrag()
                controller?.drag(dx: Double(event.scrollingDeltaX) * 0.6, dy: Double(event.scrollingDeltaY) * 0.6)
                controller?.endDrag()
            }
        } else {
            controller?.zoom(by: exp(-Double(event.scrollingDeltaY) * 0.06))
        }
    }

    override func magnify(with event: NSEvent) {
        controller?.zoom(by: 1 - Double(event.magnification) * 1.2)
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "+", "=": controller?.zoom(by: 0.82)
        case "-": controller?.zoom(by: 1.22)
        default: super.keyDown(with: event)
        }
    }
}

final class GlobeController: NSObject, SCNSceneRendererDelegate {
    let view = GlobeSCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
    let scene = SCNScene()

    var onSelect: ((String?) -> Void)?
    var onHover: ((String?, CGPoint?) -> Void)?

    private let geo: GeoIndex
    private let countries: [String: Country]
    private(set) var mapMode: MapMode = .threeD
    static let map2DScale: Float = 1.0
    static let defaultDistance2D: Double = 2.15
    static let minDistance2D: Double = 0.65
    static let maxDistance2D: Double = 3.10

    // Scene graph (3D Globe)
    private let pivot = SCNNode()
    private let cameraNode = SCNNode()
    private let earthNode = SCNNode()
    private let detailNode = SCNNode()
    private let vectorBordersNode = SCNNode()
    private let selectedVectorNode = SCNNode()
    private let atmoNode = SCNNode()
    private let barsNode = SCNNode()
    private let markerNode = SCNNode()
    private let starsNode = SCNNode()
    private var barNodes: [String: (holder: SCNNode, height: Float)] = [:]
    private let earthMaterial = SCNMaterial()
    private let detailMaterial = SCNMaterial()

    // Scene graph (2D Flat Map)
    private let map2DRoot = SCNNode()
    private let earth2DNode = SCNNode()
    private let detail2DNode = SCNNode()
    private let vectorBorders2DNode = SCNNode()
    private let mapFrame2DNode = SCNNode()
    private let selectedVector2DNode = SCNNode()
    private let hoveredBorder2DChild = SCNNode()
    private let selectedBorder2DChild = SCNNode()
    private let bars2DNode = SCNNode()
    private let marker2DNode = SCNNode()
    private let selectionOverlayNode = SCNNode()
    private let selectionOverlay2DNode = SCNNode()
    private var selectionRequest: TextureRenderRequest?
    private var selectionGeneration = 0
    private var selectionOverlayActive = false
    private var cachedCountryVectors2D: [String: SCNGeometry] = [:]
    private let earth2DMaterial = SCNMaterial()
    private let detail2DMaterial = SCNMaterial()

    // Orbit and scene graph changes belong to the main thread. The render callback
    // only coalesces frame requests; never hold this lock while calling SceneKit.
    private let frameLock = NSLock()
    private var frameUpdatePending = false
    private var yaw = 0.0, pitch = 0.35, distance = 6.2, targetDistance = 6.2
    private var velYaw = 0.0, velPitch = 0.0
    private var dragging = false
    private var autoRotate = true
    private var fly: (fromYaw: Double, fromPitch: Double, fromDist: Double, toYaw: Double, toPitch: Double, toDist: Double, start: TimeInterval, duration: TimeInterval)?
    private var lastTime: TimeInterval = 0
    private var hasSelection = false
    private var isActive = true

    private var currentFills: [String: RGB] = [:]
    private var displayedFills: [String: RGB] = [:]
    private var cachedCountryVectors: [String: SCNGeometry] = [:]
    private let selectedBorderChild = SCNNode()
    private let hoveredBorderChild = SCNNode()
    private var textureGeneration = 0
    private var detailGeneration = 0
    private var hoveredISO: String?
    private var selectedISO: String?
    private let queue = DispatchQueue(label: "globe.textures", qos: .userInitiated)
    private let detailQueue = DispatchQueue(label: "globe.detail", qos: .userInitiated)
    private var textureRequest: TextureRenderRequest?
    private var detailRequest: TextureRenderRequest?
    private var specularImage: CGImage?
    private var barsVisible = true
    private var firstTexture = true

    // Close-up regional patch tracking
    private var lastPatchLat: Double = .nan
    private var lastPatchLon: Double = .nan
    private var lastPatchSpan: Double = .nan
    private var detailInFlight = false
    private var lastDetailCheckTime: TimeInterval = 0
    private var lastDetailCheckWasClose = false
    private var lastScaledDistance: Double = .nan

    init(geo: GeoIndex, countries: [Country]) {
        self.geo = geo
        self.countries = Dictionary(uniqueKeysWithValues: countries.map { ($0.iso, $0) })
        super.init()
        buildScene()
        configureView()
    }

    // MARK: Scene construction

    static func sphere(radius: Float, segments: Int = 220) -> SCNGeometry {
        let rings = segments / 2
        var vertices = [SIMD3<Float>](), normals = [SIMD3<Float>](), uvs = [SIMD2<Float>](), indices = [UInt32]()
        vertices.reserveCapacity((segments + 1) * (rings + 1))
        for i in 0...rings {
            let lat = 90.0 - 180.0 * Double(i) / Double(rings)
            for j in 0...segments {
                let lon = -180.0 + 360.0 * Double(j) / Double(segments)
                let u = Geo.unit(lat: lat, lon: lon)
                vertices.append(u * radius)
                normals.append(u)
                uvs.append(SIMD2(Float(j) / Float(segments), Float(i) / Float(rings)))
            }
        }
        let stride = UInt32(segments + 1)
        for i in 0..<UInt32(rings) {
            for j in 0..<UInt32(segments) {
                let a = i * stride + j, b = a + 1, c = a + stride, d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        let vSource = SCNGeometrySource(vertices: vertices.map { SCNVector3($0.x, $0.y, $0.z) })
        let nSource = SCNGeometrySource(normals: normals.map { SCNVector3($0.x, $0.y, $0.z) })
        let tSource = SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSource, nSource, tSource], elements: [element])
    }

    /// Curved spherical patch mesh for ultra-high-resolution close-up rendering when zoomed in.
    static func spherePatch(
        latCenter: Double,
        lonCenter: Double,
        spanLat: Double,
        spanLon: Double,
        radius: Float = 1.0004,
        segments: Int = 72
    ) -> SCNGeometry {
        var vertices = [SIMD3<Float>](), normals = [SIMD3<Float>](), uvs = [SIMD2<Float>](), indices = [UInt32]()
        vertices.reserveCapacity((segments + 1) * (segments + 1))
        let latMax = latCenter + spanLat / 2
        let lonMin = lonCenter - spanLon / 2
        for i in 0...segments {
            let lat = max(-89.5, min(89.5, latMax - spanLat * Double(i) / Double(segments)))
            for j in 0...segments {
                let lon = lonMin + spanLon * Double(j) / Double(segments)
                let u = Geo.unit(lat: lat, lon: lon)
                vertices.append(u * radius)
                normals.append(u)
                uvs.append(SIMD2(Float(j) / Float(segments), Float(i) / Float(segments)))
            }
        }
        let stride = UInt32(segments + 1)
        for i in 0..<UInt32(segments) {
            for j in 0..<UInt32(segments) {
                let a = i * stride + j, b = a + 1, c = a + stride, d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        let vSource = SCNGeometrySource(vertices: vertices.map { SCNVector3($0.x, $0.y, $0.z) })
        let nSource = SCNGeometrySource(normals: normals.map { SCNVector3($0.x, $0.y, $0.z) })
        let tSource = SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSource, nSource, tSource], elements: [element])
    }

    /// Equirectangular 2D plane mesh matching the exact UV orientation of `sphere`.
    /// Supports horizontal tiling (`tileRepeatsX = 3` spans -540°...+540° longitude) for seamless East-West panning.
    static func flatPlane(width: Float = 12.0, height: Float = 2.0, tileRepeatsX: CGFloat = 3.0) -> SCNGeometry {
        let hw = width * 0.5, hh = height * 0.5
        let uMin = (1.0 - tileRepeatsX) * 0.5
        let uMax = 1.0 + (tileRepeatsX - 1.0) * 0.5
        let vertices: [SCNVector3] = [
            SCNVector3(-hw,  hh, 0),
            SCNVector3( hw,  hh, 0),
            SCNVector3(-hw, -hh, 0),
            SCNVector3( hw, -hh, 0),
        ]
        let normals: [SCNVector3] = Array(repeating: SCNVector3(0, 0, 1), count: 4)
        let uvs: [CGPoint] = [
            CGPoint(x: uMin, y: 0),
            CGPoint(x: uMax, y: 0),
            CGPoint(x: uMin, y: 1),
            CGPoint(x: uMax, y: 1),
        ]
        let indices: [UInt32] = [0, 2, 1, 1, 2, 3]
        let vSource = SCNGeometrySource(vertices: vertices)
        let nSource = SCNGeometrySource(normals: normals)
        let tSource = SCNGeometrySource(textureCoordinates: uvs)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSource, nSource, tSource], elements: [element])
    }

    /// Flat 2D regional patch mesh for ultra-high-resolution close-ups on the 2D map.
    static func flatPatch(
        latCenter: Double,
        lonCenter: Double,
        spanLat: Double,
        spanLon: Double,
        z: Float = 0.0004
    ) -> SCNGeometry {
        let latMax = Float(max(-89.5, min(89.5, latCenter + spanLat / 2)) / 90.0)
        let latMin = Float(max(-89.5, min(89.5, latCenter - spanLat / 2)) / 90.0)
        let lonMin = Float((lonCenter - spanLon / 2) / 90.0)
        let lonMax = Float((lonCenter + spanLon / 2) / 90.0)
        let vertices: [SCNVector3] = [
            SCNVector3(lonMin, latMax, z),
            SCNVector3(lonMax, latMax, z),
            SCNVector3(lonMin, latMin, z),
            SCNVector3(lonMax, latMin, z),
        ]
        let normals: [SCNVector3] = Array(repeating: SCNVector3(0, 0, 1), count: 4)
        let uvs: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1, y: 0),
            CGPoint(x: 0, y: 1),
            CGPoint(x: 1, y: 1),
        ]
        let indices: [UInt32] = [0, 2, 1, 1, 2, 3]
        let vSource = SCNGeometrySource(vertices: vertices)
        let nSource = SCNGeometrySource(normals: normals)
        let tSource = SCNGeometrySource(textureCoordinates: uvs)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSource, nSource, tSource], elements: [element])
    }

    /// Resolution-independent 2D vector border mesh on the flat map plane.
    static func flatVectorBorderGeometry(for shapes: [GeoIndex.Shape], z: Float, color: NSColor) -> SCNGeometry? {
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(shapes.count * 32)
        indices.reserveCapacity(shapes.count * 64)

        for shape in shapes {
            for ring in shape.rings where ring.count > 2 {
                for i in 0..<ring.count {
                    let a = ring[i], b = ring[(i + 1) % ring.count]
                    guard abs(Double(b.x - a.x)) < 90 else { continue }
                    let idx = UInt32(vertices.count)
                    let pA = Geo.flat(lat: Double(a.y), lon: Double(a.x), z: z)
                    let pB = Geo.flat(lat: Double(b.y), lon: Double(b.x), z: z)
                    vertices.append(SCNVector3(pA.x, pA.y, pA.z))
                    vertices.append(SCNVector3(pB.x, pB.y, pB.z))
                    indices.append(idx)
                    indices.append(idx + 1)
                }
            }
        }
        guard !indices.isEmpty else { return nil }
        let vSource = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geom = SCNGeometry(sources: [vSource], elements: [element])
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = color
        mat.blendMode = .alpha
        mat.writesToDepthBuffer = false
        geom.materials = [mat]
        return geom
    }

    /// Crisp cartographic frame outline around the 2D world map (-180..180, -90..90).
    static func flatMapFrameGeometry(z: Float, color: NSColor) -> SCNGeometry {
        let vertices: [SCNVector3] = [
            SCNVector3(-2.0,  1.0, z),
            SCNVector3( 2.0,  1.0, z),
            SCNVector3( 2.0, -1.0, z),
            SCNVector3(-2.0, -1.0, z),
        ]
        let indices: [UInt32] = [0, 1, 1, 2, 2, 3, 3, 0]
        let vSource = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geom = SCNGeometry(sources: [vSource], elements: [element])
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = color
        mat.blendMode = .alpha
        mat.writesToDepthBuffer = false
        geom.materials = [mat]
        return geom
    }

    /// Resolution-independent 3D vector border mesh on the sphere surface so borders never blur at any zoom level.
    static func vectorBorderGeometry(for shapes: [GeoIndex.Shape], radius: Float, color: NSColor) -> SCNGeometry? {
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(shapes.count * 64)
        indices.reserveCapacity(shapes.count * 128)

        @inline(__always)
        func addSegment(_ a: CGPoint, _ b: CGPoint) {
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
            // Skip antimeridian wrap jumps
            guard abs(dx) < 90 else { return }
            let dist = hypot(dx, dy)
            let steps = max(1, Int(ceil(dist / 0.65)))
            var prevIdx: UInt32?
            for s in 0...steps {
                let t = Double(s) / Double(steps)
                let lon = Double(a.x) + dx * t
                let lat = Double(a.y) + dy * t
                let u = Geo.unit(lat: lat, lon: lon) * radius
                let idx = UInt32(vertices.count)
                vertices.append(SCNVector3(u.x, u.y, u.z))
                if let p = prevIdx {
                    indices.append(p)
                    indices.append(idx)
                }
                prevIdx = idx
            }
        }

        for shape in shapes {
            for ring in shape.rings where ring.count > 2 {
                for i in 0..<ring.count {
                    addSegment(ring[i], ring[(i + 1) % ring.count])
                }
            }
        }
        guard !indices.isEmpty else { return nil }
        let vSource = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geom = SCNGeometry(sources: [vSource], elements: [element])
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = color
        mat.blendMode = .alpha
        mat.writesToDepthBuffer = false
        geom.materials = [mat]
        return geom
    }

    /// Crisp, resolution-independent stars as GPU points on a distant sphere.
    static func starPoints(count: Int = 5200) -> SCNNode {
        var state: UInt64 = 0xC0FFEE
        func rnd() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        var buckets: [[SCNVector3]] = [[], [], []], colors: [[Float]] = [[], [], []]
        for _ in 0..<count {
            let z = rnd() * 2 - 1, a = rnd() * 2 * .pi, r = sqrt(1 - z * z)
            let b = rnd() < 0.82 ? 0 : (rnd() < 0.8 ? 1 : 2)
            buckets[b].append(SCNVector3(r * cos(a) * 55, z * 55, r * sin(a) * 55))
            let tint = rnd()
            let (cr, cg, cb): (Float, Float, Float) = tint < 0.6 ? (1, 1, 1) : (tint < 0.8 ? (0.75, 0.86, 1) : (1, 0.9, 0.75))
            let alpha = Float(0.35 + 0.65 * rnd())
            colors[b] += [cr, cg, cb, alpha]
        }
        let node = SCNNode()
        let radii: [(CGFloat, CGFloat)] = [(0.55, 0.9), (0.9, 1.4), (1.3, 2.0)]
        for i in 0..<3 where !buckets[i].isEmpty {
            let v = SCNGeometrySource(vertices: buckets[i])
            let data = Data(bytes: colors[i], count: colors[i].count * 4)
            let c = SCNGeometrySource(data: data, semantic: .color, vectorCount: buckets[i].count, usesFloatComponents: true,
                                      componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
            let el = SCNGeometryElement(indices: (0..<UInt32(buckets[i].count)).map { $0 }, primitiveType: .point)
            el.pointSize = 1
            el.minimumPointScreenSpaceRadius = radii[i].0
            el.maximumPointScreenSpaceRadius = radii[i].1
            let g = SCNGeometry(sources: [v, c], elements: [el])
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = NSColor.white
            m.writesToDepthBuffer = false
            g.materials = [m]
            let n = SCNNode(geometry: g)
            n.categoryBitMask = 2
            n.renderingOrder = -90
            node.addChildNode(n)
        }
        return node
    }

    private func buildScene() {
        // 1. Stars backdrop
        let starMat = SCNMaterial()
        starMat.lightingModel = .constant
        starMat.diffuse.contents = GlobeTextures.nebula()
        starMat.cullMode = .front
        starMat.writesToDepthBuffer = false
        starMat.diffuse.mipFilter = .linear
        let starGeo = Self.sphere(radius: 60, segments: 64)
        starGeo.materials = [starMat]
        starsNode.geometry = starGeo
        starsNode.categoryBitMask = 2
        starsNode.renderingOrder = -100
        scene.rootNode.addChildNode(starsNode)
        starsNode.addChildNode(Self.starPoints())

        // 2. Earth base sphere. Regional patches provide detail for close-ups,
        // keeping the global raster and its GPU mipmaps within a modest budget.
        specularImage = GlobeTextures.specular(geo: geo)
        earthMaterial.lightingModel = .blinn
        earthMaterial.diffuse.contents = NSColor(srgbRed: 0.027, green: 0.066, blue: 0.130, alpha: 1)
        earthMaterial.emission.intensity = GlobeStyle.emission
        earthMaterial.multiply.contents = GlobeStyle.surfaceDimColor
        earthMaterial.specular.contents = specularImage
        earthMaterial.shininess = 38
        earthMaterial.locksAmbientWithDiffuse = true
        // Fresnel rim: a cool cyan sheen toward the limb, like a glass marble (no white glare)
        earthMaterial.shaderModifiers = [.fragment: """
        float ndotv = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
        float rim = pow(1.0 - ndotv, 4.0);
        _output.color.rgb = mix(_output.color.rgb, float3(0.20, 0.62, 1.0), rim * \(GlobeStyle.rimStrength));
        """]
        let earthGeo = Self.sphere(radius: 1.0, segments: 128)
        earthGeo.materials = [earthMaterial]
        earthNode.geometry = earthGeo
        earthNode.name = "earth"
        earthNode.categoryBitMask = 1
        pivot.addChildNode(earthNode)

        // 3. Dynamic High-DPI Close-Up Detail Patch (renders at 25K-45K effective resolution when zoomed in)
        detailMaterial.lightingModel = .blinn
        detailMaterial.diffuse.contents = NSColor.clear
        detailMaterial.emission.intensity = GlobeStyle.emission
        detailMaterial.multiply.contents = GlobeStyle.surfaceDimColor
        detailMaterial.specular.contents = specularImage
        detailMaterial.specular.wrapS = .repeat
        detailMaterial.specular.wrapT = .clamp
        detailMaterial.shininess = 38
        detailMaterial.locksAmbientWithDiffuse = true
        detailMaterial.blendMode = .alpha
        detailMaterial.writesToDepthBuffer = false
        detailMaterial.shaderModifiers = [.fragment: """
        float2 d = (_surface.diffuseTexcoord - float2(0.5)) * 2.0;
        float edge = 1.0 - smoothstep(0.70, 0.98, length(d));
        float ndotv = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
        float rim = pow(1.0 - ndotv, 4.0);
        _output.color.rgb = mix(_output.color.rgb, float3(0.20, 0.62, 1.0), rim * \(GlobeStyle.rimStrength));
        _output.color.a *= edge;
        """]
        detailNode.categoryBitMask = 2
        detailNode.name = "earth-detail"
        detailNode.renderingOrder = 2
        detailNode.isHidden = true
        pivot.addChildNode(detailNode)

        // 4. 3D GPU Vector Country Borders (infinitely sharp at any zoom level)
        if let borderGeo = Self.vectorBorderGeometry(
            for: geo.shapes,
            radius: 1.0007,
            color: NSColor(srgbRed: 0.88, green: 0.95, blue: 1.0, alpha: 0.18)
        ) {
            vectorBordersNode.geometry = borderGeo
            vectorBordersNode.categoryBitMask = 2
            vectorBordersNode.renderingOrder = 4
            pivot.addChildNode(vectorBordersNode)
        }

        // 5. 3D Vector Selected/Hovered Country Border (crisp cyan vector outline on close-ups)
        selectedVectorNode.categoryBitMask = 2
        selectedVectorNode.renderingOrder = 6
        hoveredBorderChild.categoryBitMask = 2
        hoveredBorderChild.renderingOrder = 6
        selectedBorderChild.categoryBitMask = 2
        selectedBorderChild.renderingOrder = 7
        selectedVectorNode.addChildNode(hoveredBorderChild)
        selectedVectorNode.addChildNode(selectedBorderChild)
        pivot.addChildNode(selectedVectorNode)

        // 6. Atmosphere: a soft cyan-to-blue halo that fades smoothly into space
        let atmo = SCNMaterial()
        atmo.lightingModel = .constant
        atmo.cullMode = .front
        atmo.blendMode = .add
        atmo.writesToDepthBuffer = false
        atmo.diffuse.contents = NSColor.black
        atmo.shaderModifiers = [.fragment: """
        float ndotv = abs(dot(normalize(_surface.normal), normalize(_surface.view)));
        float t = clamp(ndotv / 0.32, 0.0, 1.0);
        float halo = pow(t, 2.6) * smoothstep(0.0, 0.22, t);
        float3 tint = mix(float3(0.10, 0.36, 0.95), float3(0.30, 0.82, 1.0), t);
        _output.color = float4(tint * halo * \(GlobeStyle.atmosphereStrength), 1.0);
        """]
        let atmoGeo = Self.sphere(radius: 1.05, segments: 96)
        atmoGeo.materials = [atmo]
        atmoNode.geometry = atmoGeo
        atmoNode.categoryBitMask = 2
        atmoNode.renderingOrder = 10
        scene.rootNode.addChildNode(atmoNode)

        // 8. Bars and selection marker (3D)
        pivot.addChildNode(barsNode)
        selectionOverlayNode.name = "selection-overlay"
        selectionOverlayNode.categoryBitMask = 2
        selectionOverlayNode.renderingOrder = 5
        pivot.addChildNode(selectionOverlayNode)
        pivot.addChildNode(markerNode)
        scene.rootNode.addChildNode(pivot)

        // 8b. 2D Full-Screen Flat Map hierarchy (seamless 3x-wide tiled equirectangular plane + vector borders + close-up patch)
        map2DRoot.name = "map-2d-root"
        map2DRoot.simdScale = SIMD3(repeating: Self.map2DScale)
        map2DRoot.isHidden = true

        earth2DMaterial.lightingModel = .constant
        earth2DMaterial.multiply.contents = GlobeStyle.surfaceDimColor
        earth2DMaterial.diffuse.contents = NSColor(srgbRed: 0.027, green: 0.066, blue: 0.130, alpha: 1)
        earth2DMaterial.diffuse.wrapS = .repeat
        earth2DMaterial.diffuse.wrapT = .clamp
        earth2DMaterial.writesToDepthBuffer = true
        let earth2DGeo = Self.flatPlane(width: 12.0, height: 2.0, tileRepeatsX: 3.0)
        earth2DGeo.materials = [earth2DMaterial]
        earth2DNode.geometry = earth2DGeo
        earth2DNode.name = "earth-2d"
        earth2DNode.categoryBitMask = 1
        map2DRoot.addChildNode(earth2DNode)

        detail2DMaterial.lightingModel = .constant
        detail2DMaterial.multiply.contents = GlobeStyle.surfaceDimColor
        detail2DMaterial.diffuse.contents = NSColor.clear
        detail2DMaterial.blendMode = .alpha
        detail2DMaterial.writesToDepthBuffer = false
        detail2DMaterial.shaderModifiers = [.fragment: """
        float2 d = (_surface.diffuseTexcoord - float2(0.5)) * 2.0;
        float edge = 1.0 - smoothstep(0.70, 0.98, length(d));
        _output.color.a *= edge;
        """]
        detail2DNode.categoryBitMask = 2
        detail2DNode.name = "earth-detail-2d"
        detail2DNode.renderingOrder = 2
        detail2DNode.isHidden = true
        map2DRoot.addChildNode(detail2DNode)

        if let border2DGeo = Self.flatVectorBorderGeometry(
            for: geo.shapes,
            z: 0.0007,
            color: NSColor(srgbRed: 0.88, green: 0.95, blue: 1.0, alpha: 0.18)
        ) {
            Self.populateTiled2DNode(vectorBorders2DNode, geometry: border2DGeo, renderingOrder: 4)
            map2DRoot.addChildNode(vectorBorders2DNode)
        }

        selectedVector2DNode.categoryBitMask = 2
        selectedVector2DNode.renderingOrder = 6
        hoveredBorder2DChild.categoryBitMask = 2
        hoveredBorder2DChild.renderingOrder = 6
        selectedBorder2DChild.categoryBitMask = 2
        selectedBorder2DChild.renderingOrder = 7
        selectedVector2DNode.addChildNode(hoveredBorder2DChild)
        selectedVector2DNode.addChildNode(selectedBorder2DChild)
        map2DRoot.addChildNode(selectedVector2DNode)

        map2DRoot.addChildNode(bars2DNode)
        selectionOverlay2DNode.name = "selection-overlay-2d"
        selectionOverlay2DNode.categoryBitMask = 2
        map2DRoot.addChildNode(selectionOverlay2DNode)
        map2DRoot.addChildNode(marker2DNode)
        scene.rootNode.addChildNode(map2DRoot)

        // 9. Camera (clean contrast, minimal bloom so there is no milky haze)
        let camera = SCNCamera()
        camera.fieldOfView = 28
        camera.zNear = 0.02
        camera.zFar = 200
        camera.wantsHDR = true
        camera.bloomIntensity = 0.14
        camera.bloomThreshold = 0.9
        camera.bloomBlurRadius = 6.0
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = GlobeStyle.exposure
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        // 10. Balanced lighting
        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 720
        sun.color = NSColor(srgbRed: 1, green: 0.97, blue: 0.92, alpha: 1)
        let sunNode = SCNNode()
        sunNode.light = sun
        sunNode.eulerAngles = SCNVector3(-0.45, -0.7, 0)
        scene.rootNode.addChildNode(sunNode)
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 340
        ambient.color = NSColor(srgbRed: 0.58, green: 0.72, blue: 1, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        applyOrbit()
    }

    private func configureView() {
        view.controller = self
        view.scene = scene
        view.pointOfView = cameraNode
        view.delegate = self
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = true
        view.isPlaying = true
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
    }

    func setActive(_ active: Bool) {
        isActive = active
        lastTime = 0
        view.rendersContinuously = active
        view.isPlaying = active
        if !active {
            hoverEnded()
            invalidateDetailPatch()
        }
    }

    // MARK: Data layers

    /// Re-colour the globe. Safe to call repeatedly; only the newest request is applied.
    func setFills(_ fills: [String: RGB]) {
        guard fills != currentFills || textureRequest == nil else { return }
        currentFills = fills
        invalidateDetailPatch()
        textureRequest?.cancel()
        let request = TextureRenderRequest()
        textureRequest = request
        textureGeneration += 1
        let generation = textureGeneration
        let geo = geo
        queue.async { [weak self] in
            guard let image = GlobeTextures.earth(
                geo: geo, fills: fills, width: 4096,
                isCancelled: { request.isCancelled }
            ), !request.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, generation == self.textureGeneration else { return }
                self.earthMaterial.diffuse.contents = image
                self.earthMaterial.emission.contents = image
                self.earth2DMaterial.diffuse.contents = image
                self.displayedFills = fills
                for prop in [self.earthMaterial.diffuse, self.earthMaterial.emission] {
                    prop.mipFilter = .linear
                    prop.minificationFilter = .linear
                    prop.magnificationFilter = .linear
                    prop.maxAnisotropy = 16
                    prop.wrapS = .repeat
                    prop.wrapT = .clamp
                }
                self.earth2DMaterial.diffuse.mipFilter = .linear
                self.earth2DMaterial.diffuse.minificationFilter = .linear
                self.earth2DMaterial.diffuse.magnificationFilter = .linear
                self.earth2DMaterial.diffuse.maxAnisotropy = 16
                self.earth2DMaterial.diffuse.wrapS = .repeat
                self.earth2DMaterial.diffuse.wrapT = .clamp
                self.invalidateDetailPatch()
            }
        }
    }

    private static func populateTiled2DNode(_ parent: SCNNode, geometry: SCNGeometry?, renderingOrder: Int) {
        parent.childNodes.forEach { $0.removeFromParentNode() }
        parent.geometry = nil
        guard let geometry else { return }
        for offsetX: Float in [-4.0, 0.0, 4.0] {
            let child = SCNNode(geometry: geometry)
            child.simdPosition = SIMD3(offsetX, 0, 0)
            child.categoryBitMask = 2
            child.renderingOrder = renderingOrder
            parent.addChildNode(child)
        }
    }

    private static func maxPitch2D(for dist: Double) -> Double {
        let halfVisY = dist * tan(14.0 * .pi / 180.0)
        let maxOffsetY = max(0.02, Double(map2DScale) * 0.96 - halfVisY)
        return maxOffsetY * (.pi / (2.0 * Double(map2DScale)))
    }

    func setMapMode(_ mode: MapMode) {
        guard mapMode != mode else { return }
        mapMode = mode
        pivot.isHidden = (mode != .threeD)
        atmoNode.isHidden = (mode != .threeD)
        starsNode.isHidden = (mode != .threeD)
        map2DRoot.isHidden = (mode != .twoD)
        view.backgroundColor = (mode == .twoD)
            ? NSColor(srgbRed: 0.016, green: 0.031, blue: 0.060, alpha: 1)
            : .black
        velYaw = 0
        velPitch = 0
        fly = nil
        yaw = yaw.truncatingRemainder(dividingBy: 2 * .pi)
        if yaw > .pi { yaw -= 2 * .pi }
        if yaw < -.pi { yaw += 2 * .pi }
        if mode == .twoD {
            if distance > Self.maxDistance2D {
                distance = Self.defaultDistance2D
                targetDistance = Self.defaultDistance2D
            } else {
                distance = max(Self.minDistance2D, min(Self.maxDistance2D, distance))
                targetDistance = distance
            }
            let maxP = Self.maxPitch2D(for: distance)
            pitch = max(-maxP, min(maxP, pitch))
        } else if !hasSelection && distance <= Self.maxDistance2D {
            distance = 6.2
            targetDistance = 6.2
        }
        lastScaledDistance = .nan
        invalidateDetailPatch()
        applyOrbit()
    }

    func setBarsVisible(_ visible: Bool) {
        barsVisible = visible
        // Rescale at the current camera distance when showing previously hidden bars.
        lastScaledDistance = .nan
        barsNode.isHidden = !visible
        bars2DNode.isHidden = true
    }

    /// Each pin: a holder on the surface (uniform scale for zoom), a stem whose y-scale is the
    /// value, and a bead riding on top. Stem and bead share the country name for hit testing.
    private static let stemRadius: CGFloat = 0.0042
    private static let beadRadius: CGFloat = 0.0105

    private static func makePin(iso: String, color: RGB) -> (stem: SCNNode, bead: SCNNode) {
        let cylinder = SCNCylinder(radius: stemRadius, height: 1)
        cylinder.radialSegmentCount = 12
        let stemMaterial = SCNMaterial()
        stemMaterial.lightingModel = .constant
        stemMaterial.transparency = 0.82
        cylinder.materials = [stemMaterial]
        let stem = SCNNode(geometry: cylinder)
        // Base at the holder origin, so scaling y grows the stem outward from the surface.
        stem.pivot = SCNMatrix4MakeTranslation(0, -0.5, 0)
        stem.simdScale = SIMD3(1, 0.001, 1)

        let sphere = SCNSphere(radius: beadRadius)
        sphere.segmentCount = 20
        let beadMaterial = SCNMaterial()
        beadMaterial.lightingModel = .constant
        sphere.materials = [beadMaterial]
        let bead = SCNNode(geometry: sphere)
        bead.simdPosition = SIMD3(0, 0.001, 0)

        for node in [stem, bead] {
            node.name = "bar:\(iso)"
            node.categoryBitMask = 1
        }
        paintPin(stem: stem, bead: bead, color: color)
        return (stem, bead)
    }

    private static func paintPin(stem: SCNNode, bead: SCNNode, color: RGB) {
        let base = color.nsColor
        stem.geometry?.firstMaterial?.diffuse.contents = base
        // The bead is a touch lighter and emissive, so the gentle bloom gives it a glow.
        let light = RGB.mix(color, RGB(1, 1, 1), 0.28).nsColor
        bead.geometry?.firstMaterial?.diffuse.contents = light
        bead.geometry?.firstMaterial?.emission.contents = base
    }

    func setBars(_ items: [BarItem], visible: Bool) {
        barsNode.isHidden = !visible
        bars2DNode.isHidden = true
        barsVisible = visible
        lastScaledDistance = .nan
        let seen = Set(items.map(\.iso))
        for (iso, entry) in barNodes where !seen.contains(iso) {
            entry.holder.removeFromParentNode()
            barNodes[iso] = nil
        }
        let radiusScale = Self.pinScale(for: distance)

        SCNTransaction.begin()
        SCNTransaction.animationDuration = firstTexture ? 0 : 0.6
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        firstTexture = false
        for item in items {
            let height = Float(0.014 + item.t * 0.19)
            let holder: SCNNode
            if let existing = barNodes[item.iso] {
                holder = existing.holder
                if existing.holder.childNodes.count == 2 {
                    Self.paintPin(stem: holder.childNodes[0], bead: holder.childNodes[1], color: item.color)
                }
            } else {
                holder = SCNNode()
                holder.name = "bar:\(item.iso)"
                holder.categoryBitMask = 1
                let dir = Geo.unit(lat: item.lat, lon: item.lon)
                holder.simdPosition = dir * 1.0
                holder.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: dir)
                holder.simdScale = SIMD3(repeating: radiusScale)
                let pin = Self.makePin(iso: item.iso, color: item.color)
                holder.addChildNode(pin.stem)
                holder.addChildNode(pin.bead)
                barsNode.addChildNode(holder)
            }
            barNodes[item.iso] = (holder, height)
            if holder.childNodes.count == 2 {
                holder.childNodes[0].simdScale = SIMD3(1, height, 1)
                holder.childNodes[1].simdPosition = SIMD3(0, height, 0)
            }
        }
        SCNTransaction.commit()
    }

    /// Pins slim down as the camera closes in, so close-ups stay clean.
    private static func pinScale(for distance: Double) -> Float {
        Float(max(0.30, min(1.0, (distance - 1.05) / 2.6)))
    }

    func setAutoRotate(_ on: Bool) {
        autoRotate = on
    }

    // MARK: Selection / hover

    func setSelected(_ iso: String?, flyTo: Bool) {
        if selectedISO != iso {
            selectedISO = iso
            hasSelection = iso != nil
            updateSelectionOverlay()
            updateSelectedVector()
            updateMarker()
        }
        if flyTo, let iso, let c = countries[iso] {
            let shapes = geo.shapes(for: iso)
            let totalArea = shapes.reduce(0.0) { $0 + $1.area }
            let targetDist: Double
            if totalArea < 8 {
                targetDist = 1.85
            } else if totalArea < 60 {
                targetDist = 2.30
            } else if totalArea < 350 {
                targetDist = 2.75
            } else {
                targetDist = 3.25
            }
            focus(lat: c.lat, lon: c.lon, distance: targetDist)
        }
    }

    /// Drapes a soft fill and crisp outline over the selected country, built off the main thread.
    private func updateSelectionOverlay() {
        selectionRequest?.cancel()
        selectionGeneration += 1
        selectionOverlayActive = false
        selectionOverlayNode.isHidden = true
        selectionOverlay2DNode.isHidden = true
        guard let iso = selectedISO else { return }
        let shapes = geo.shapes(for: iso)
        guard let region = GlobeOverlays.region(for: shapes) else { return }
        let request = TextureRenderRequest()
        selectionRequest = request
        let generation = selectionGeneration
        let segments = max(24, min(96, Int(max(region.spanLat, region.spanLon) * 2)))
        queue.async { [weak self] in
            guard let image = GlobeOverlays.selection(shapes: shapes, region: region,
                                                      isCancelled: { request.isCancelled }),
                  !request.isCancelled else { return }
            let sphere = Self.spherePatch(latCenter: region.latCenter, lonCenter: region.lonCenter,
                                          spanLat: region.spanLat, spanLon: region.spanLon,
                                          radius: 1.0012, segments: segments)
            let flat = Self.flatPatch(latCenter: region.latCenter, lonCenter: region.lonCenter,
                                      spanLat: region.spanLat, spanLon: region.spanLon, z: 0.0012)
            DispatchQueue.main.async {
                guard let self, generation == self.selectionGeneration else { return }
                let material = GlobeOverlays.material(image)
                sphere.materials = [material]
                flat.materials = [material]
                self.selectionOverlayNode.geometry = sphere
                self.selectionOverlayNode.isHidden = false
                Self.populateTiled2DNode(self.selectionOverlay2DNode, geometry: flat, renderingOrder: 5)
                self.selectionOverlay2DNode.isHidden = false
                self.selectionOverlayActive = true
                self.updateSelectedVector()
            }
        }
    }

    private func vectorGeometry(for iso: String, radius: Float, color: NSColor) -> SCNGeometry? {
        let key = "\(iso)_\(radius)"
        if let cached = cachedCountryVectors[key] { return cached }
        let shapes = geo.shapes(for: iso)
        guard let g = Self.vectorBorderGeometry(for: shapes, radius: radius, color: color) else { return nil }
        cachedCountryVectors[key] = g
        return g
    }

    private func flatVectorGeometry(for iso: String, z: Float, color: NSColor) -> SCNGeometry? {
        let key = "\(iso)_\(z)"
        if let cached = cachedCountryVectors2D[key] { return cached }
        let shapes = geo.shapes(for: iso)
        guard let g = Self.flatVectorBorderGeometry(for: shapes, z: z, color: color) else { return nil }
        cachedCountryVectors2D[key] = g
        return g
    }

    private func updateSelectedVector() {
        let hovColor = NSColor(white: 1.0, alpha: 0.55)
        let selColor = NSColor(white: 1.0, alpha: 0.95)
        if let hov = hoveredISO, hov != selectedISO {
            hoveredBorderChild.geometry = vectorGeometry(for: hov, radius: 1.0014, color: hovColor)
            hoveredBorderChild.isHidden = false
            Self.populateTiled2DNode(
                hoveredBorder2DChild,
                geometry: flatVectorGeometry(for: hov, z: 0.0014, color: hovColor),
                renderingOrder: 6
            )
            hoveredBorder2DChild.isHidden = false
        } else {
            hoveredBorderChild.isHidden = true
            hoveredBorder2DChild.isHidden = true
        }
        if let sel = selectedISO, !selectionOverlayActive {
            selectedBorderChild.geometry = vectorGeometry(for: sel, radius: 1.0016, color: selColor)
            selectedBorderChild.isHidden = false
            Self.populateTiled2DNode(
                selectedBorder2DChild,
                geometry: flatVectorGeometry(for: sel, z: 0.0016, color: selColor),
                renderingOrder: 7
            )
            selectedBorder2DChild.isHidden = false
        } else {
            selectedBorderChild.isHidden = true
            selectedBorder2DChild.isHidden = true
        }
    }

    private func updateMarker() {
        markerNode.childNodes.forEach { $0.removeFromParentNode() }
        marker2DNode.childNodes.forEach { $0.removeFromParentNode() }
    }

    func hoverEnded() {
        if hoveredISO != nil {
            hoveredISO = nil
            updateSelectedVector()
        }
        onHover?(nil, nil)
    }

    func hover(at point: CGPoint) {
        guard isActive, !dragging, fly == nil else { return }
        let iso = pick(at: point)
        if iso != hoveredISO {
            hoveredISO = iso
            updateSelectedVector()
        }
        onHover?(iso, iso == nil ? nil : CGPoint(x: point.x, y: view.bounds.height - point.y))
    }

    func click(at point: CGPoint) {
        let iso = pick(at: point)
        onSelect?(iso)
    }

    private func pick(at point: CGPoint) -> String? {
        let options: [SCNHitTestOption: Any] = [
            .categoryBitMask: 1,
            .searchMode: SCNHitTestSearchMode.closest.rawValue,
            .ignoreHiddenNodes: true,
        ]
        for hit in view.hitTest(point, options: options) {
            if let name = hit.node.name, name.hasPrefix("bar:") { return String(name.dropFirst(4)) }
            if hit.node === earthNode {
                let p = hit.localCoordinates
                let (lon, lat) = Geo.lonLat(from: SIMD3(Float(p.x), Float(p.y), Float(p.z)))
                return geo.country(atLon: lon, lat: lat)
            }
            if hit.node === earth2DNode {
                let p = hit.localCoordinates
                let (rawLon, lat) = Geo.lonLatFromFlat(SIMD3(Float(p.x), Float(p.y), Float(p.z)))
                guard abs(lat) <= 90 else { continue }
                var lon = (rawLon + 180.0).truncatingRemainder(dividingBy: 360.0)
                if lon < 0 { lon += 360.0 }
                lon -= 180.0
                return geo.country(atLon: lon, lat: lat)
            }
        }
        return nil
    }

    // MARK: Dynamic High-DPI Close-Up Patch Management

    private func invalidateDetailPatch() {
        detailRequest?.cancel()
        detailRequest = nil
        detailGeneration += 1
        detailInFlight = false
        lastPatchLat = .nan
        lastPatchLon = .nan
        lastPatchSpan = .nan
        detailNode.isHidden = true
        detail2DNode.isHidden = true
    }

    private func updateDetailPatchIfNeeded(yaw: Double, pitch: Double, dist: Double) {
        let closeThreshold = (mapMode == .twoD) ? 1.25 : 2.55
        guard dist < closeThreshold else {
            if detailInFlight {
                detailRequest?.cancel()
                detailRequest = nil
                detailGeneration += 1
                detailInFlight = false
            }
            if !detailNode.isHidden {
                detailNode.isHidden = true
            }
            if !detail2DNode.isHidden {
                detail2DNode.isHidden = true
            }
            return
        }
        let isMoving = dragging || fly != nil || abs(velYaw) > 0.02 || abs(velPitch) > 0.02
            || abs(targetDistance - distance) > 0.01
        guard !isMoving, !detailInFlight, !displayedFills.isEmpty,
              displayedFills == currentFills else { return }

        let centerLat = max(-72.0, min(72.0, pitch * 180.0 / .pi))
        var centerLon = (-yaw * 180.0 / .pi).truncatingRemainder(dividingBy: 360.0)
        if centerLon > 180 { centerLon -= 360 }
        if centerLon < -180 { centerLon += 360 }

        // Quantize span into discrete zoom tiers (16°, 24°) so zooming feels smooth
        let span: Double = dist < 1.85 ? 16.0 : 24.0

        let dLat = abs(centerLat - lastPatchLat)
        var dLon = abs(centerLon - lastPatchLon)
        if dLon > 180 { dLon = 360 - dLon }

        let needsUpdate = lastPatchLat.isNaN
            || span != lastPatchSpan
            || hypot(dLat, dLon) > span * 0.22

        guard needsUpdate else {
            // A zoom-out hides the retained patch. Reusing the same zoom tier
            // must reveal it again instead of leaving detail permanently hidden.
            detailNode.isHidden = (mapMode != .threeD)
            detail2DNode.isHidden = (mapMode != .twoD)
            return
        }
        detailRequest?.cancel()
        let request = TextureRenderRequest()
        detailRequest = request
        detailInFlight = true
        detailGeneration += 1
        let gen = detailGeneration
        let geo = self.geo
        let fills = self.displayedFills

        detailQueue.async { [weak self] in
            let img = GlobeTextures.regionalPatch(
                geo: geo,
                fills: fills,
                latCenter: centerLat,
                lonCenter: centerLon,
                spanLat: span,
                spanLon: span,
                size: 2048,
                isCancelled: { request.isCancelled }
            )
            guard !request.isCancelled else { return }
            let patchGeo = Self.spherePatch(
                latCenter: centerLat,
                lonCenter: centerLon,
                spanLat: span,
                spanLon: span,
                radius: 1.0004,
                segments: 72
            )
            let patch2DGeo = Self.flatPatch(
                latCenter: centerLat,
                lonCenter: centerLon,
                spanLat: span,
                spanLon: span,
                z: 0.0004
            )
            DispatchQueue.main.async {
                guard let self, gen == self.detailGeneration else { return }
                self.detailInFlight = false
                let closeLimit = (self.mapMode == .twoD) ? 1.25 : 2.55
                guard let img, self.isActive, self.distance < closeLimit else { return }
                self.lastPatchLat = centerLat
                self.lastPatchLon = centerLon
                self.lastPatchSpan = span
                self.detailMaterial.diffuse.contents = img
                self.detailMaterial.emission.contents = img
                self.detail2DMaterial.diffuse.contents = img
                // Sample the same global land/ocean specular map as the base
                // sphere, with regional UVs transformed into global UVs.
                var specularTransform = SCNMatrix4MakeScale(CGFloat(span / 360), CGFloat(span / 180), 1)
                specularTransform.m41 = CGFloat((centerLon - span / 2 + 180) / 360)
                specularTransform.m42 = CGFloat((90 - centerLat - span / 2) / 180)
                self.detailMaterial.specular.contentsTransform = specularTransform
                for prop in [self.detailMaterial.diffuse, self.detailMaterial.emission, self.detail2DMaterial.diffuse] {
                    prop.mipFilter = .linear
                    prop.minificationFilter = .linear
                    prop.magnificationFilter = .linear
                    prop.maxAnisotropy = 16
                    prop.wrapS = .clamp
                    prop.wrapT = .clamp
                }
                patchGeo.materials = [self.detailMaterial]
                self.detailNode.geometry = patchGeo
                self.detailNode.isHidden = (self.mapMode != .threeD)

                patch2DGeo.materials = [self.detail2DMaterial]
                Self.populateTiled2DNode(self.detail2DNode, geometry: patch2DGeo, renderingOrder: 2)
                self.detail2DNode.isHidden = (self.mapMode != .twoD)
            }
        }
    }

    // MARK: Camera control

    func beginDrag() {
        dragging = true
        velYaw = 0
        velPitch = 0
        fly = nil
    }

    func endDrag() {
        dragging = false
    }

    func drag(dx: Double, dy: Double) {
        if mapMode == .twoD {
            let viewHeightUnits = 2.0 * distance * tan(14.0 * .pi / 180.0)
            let unitsPerPt = viewHeightUnits / Double(max(view.bounds.height, 300))
            let radPerUnit = .pi / (2.0 * Double(Self.map2DScale))
            let k = unitsPerPt * radPerUnit
            var nextYaw = (yaw + dx * k).truncatingRemainder(dividingBy: 2 * .pi)
            if nextYaw > .pi { nextYaw -= 2 * .pi }
            if nextYaw < -.pi { nextYaw += 2 * .pi }
            yaw = nextYaw
            let maxP = Self.maxPitch2D(for: distance)
            pitch = max(-maxP, min(maxP, pitch + dy * k))
            velYaw = dx * k * 60
            velPitch = dy * k * 60
        } else {
            let screenRadius = max(view.bounds.height, 300) / 2 * tan(asin(min(0.99, 1 / distance))) / tan(14.0 * .pi / 180)
            let k = 1 / max(screenRadius, 120)
            yaw += dx * k
            pitch = max(-1.35, min(1.35, pitch + dy * k))
            velYaw = dx * k * 60
            velPitch = dy * k * 60
        }
    }

    func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        fly = nil
        if mapMode == .twoD {
            targetDistance = max(Self.minDistance2D, min(Self.maxDistance2D, targetDistance * factor))
        } else {
            targetDistance = max(1.18, min(12, targetDistance * factor))
        }
    }

    func focus(lat: Double, lon: Double, distance target: Double? = nil) {
        guard lat.isFinite, lon.isFinite, target?.isFinite != false else { return }
        let toYaw0 = -lon * .pi / 180
        var delta = (toYaw0 - yaw).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        if mapMode == .twoD {
            let rawDest = target.map { min($0, Self.defaultDistance2D) } ?? targetDistance
            let destDist = max(Self.minDistance2D, min(Self.maxDistance2D, rawDest))
            targetDistance = destDist
            let maxP = Self.maxPitch2D(for: destDist)
            let clampedToPitch = max(-maxP, min(maxP, lat * .pi / 180))
            fly = (yaw, pitch, distance, yaw + delta, clampedToPitch, destDist,
                   CACurrentMediaTime(), 0.85)
        } else {
            let destDist = max(1.18, min(12, target ?? targetDistance))
            targetDistance = destDist
            fly = (yaw, pitch, distance, yaw + delta, max(-1.25, min(1.25, lat * .pi / 180)), destDist,
                   CACurrentMediaTime(), 1.05)
        }
        velYaw = 0; velPitch = 0
    }

    func resetCamera() {
        if mapMode == .twoD {
            focus(lat: 16, lon: 18, distance: Self.defaultDistance2D)
        } else {
            focus(lat: 20, lon: 15, distance: 6.2)
        }
    }

    func zoomIn() { zoom(by: 0.80) }
    func zoomOut() { zoom(by: 1.25) }

    private func applyOrbit() {
        let qPitch = simd_quatf(angle: Float(pitch), axis: SIMD3(1, 0, 0))
        let qYaw = simd_quatf(angle: Float(yaw), axis: SIMD3(0, 1, 0))
        pivot.simdOrientation = qPitch * qYaw
        starsNode.simdOrientation = simd_quatf(angle: Float(yaw * 0.12), axis: SIMD3(0, 1, 0))
        cameraNode.simdPosition = SIMD3(0, 0, Float(distance))

        // Position 2D map plane so (centerLon, centerLat) sits at the viewport center
        var centerLon = (-yaw * 180.0 / .pi).truncatingRemainder(dividingBy: 360.0)
        if centerLon > 180 { centerLon -= 360 }
        if centerLon < -180 { centerLon += 360 }
        let maxP = Self.maxPitch2D(for: distance)
        let clampedPitch = mapMode == .twoD ? max(-maxP, min(maxP, pitch)) : pitch
        let centerLat = max(-82.0, min(82.0, clampedPitch * 180.0 / .pi))
        let offsetX = -Float(centerLon / 90.0) * Self.map2DScale
        let offsetY = -Float(centerLat / 90.0) * Self.map2DScale
        map2DRoot.simdPosition = SIMD3(offsetX, offsetY, 0)

        // Smoothly attenuate atmosphere limb when zoomed very close so it stays subtle
        let atmoAlpha = max(0.35, min(1.0, (distance - 1.15) / 1.8))
        atmoNode.opacity = CGFloat(atmoAlpha)

        // Scale 3D/2D bars and selection markers proportionally on close-ups so they stay sleek
        if lastScaledDistance.isNaN || abs(distance - lastScaledDistance) > 0.02 {
            lastScaledDistance = distance
            let radiusScale = Self.pinScale(for: distance)
            barsNode.opacity = CGFloat(max(0, min(1, (distance - 1.95) / 0.6)))
            if barsVisible {
                // Uniform holder scale: the stem's own y-scale carries the value.
                for (_, entry) in barNodes {
                    entry.holder.simdScale = SIMD3(repeating: radiusScale)
                }
            }
            let mScale = Float(max(0.38, min(1.0, (distance - 1.05) / 2.4)))
            if let markerHolder = markerNode.childNodes.first {
                markerHolder.simdScale = SIMD3(mScale, mScale, mScale)
            }
            if let marker2DHolder = marker2DNode.childNodes.first {
                marker2DHolder.simdScale = SIMD3(mScale, mScale, mScale)
            }
        }
    }

    // MARK: SCNSceneRendererDelegate

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        frameLock.lock()
        guard !frameUpdatePending else {
            frameLock.unlock()
            return
        }
        frameUpdatePending = true
        frameLock.unlock()

        // SceneKit can invoke this callback while holding its own scene lock.
        // Never wait for the main thread or touch nodes under a custom lock here:
        // hit testing, snapshots and UI updates may be waiting for SceneKit.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.frameLock.lock()
            self.frameUpdatePending = false
            self.frameLock.unlock()
            self.updateFrame(at: time)
        }
    }

    private func updateFrame(at time: TimeInterval) {
        guard isActive else { return }
        let dt = lastTime == 0 ? 1.0 / 60 : min(time - lastTime, 0.1)
        lastTime = time
        var moved = dragging
        if let f = fly {
            let t = min(1, (CACurrentMediaTime() - f.start) / f.duration)
            // Quintic C2-continuous smootherstep for zero-jerk start and arrival
            let e = t * t * t * (t * (t * 6 - 15) + 10)
            yaw = f.fromYaw + (f.toYaw - f.fromYaw) * e
            pitch = f.fromPitch + (f.toPitch - f.fromPitch) * e
            distance = f.fromDist + (f.toDist - f.fromDist) * e
            targetDistance = distance
            if t >= 1 { fly = nil }
            moved = true
        } else {
            // Smooth exponential zoom interpolation
            if abs(targetDistance - distance) > 1e-4 {
                distance += (targetDistance - distance) * (1 - exp(-15.0 * dt))
                moved = true
            } else if distance != targetDistance {
                distance = targetDistance
                moved = true
            }
            if !dragging {
                if abs(velYaw) > 1e-4 || abs(velPitch) > 1e-4 {
                    if mapMode == .twoD {
                        var nextYaw = (yaw + velYaw * dt).truncatingRemainder(dividingBy: 2 * .pi)
                        if nextYaw > .pi { nextYaw -= 2 * .pi }
                        if nextYaw < -.pi { nextYaw += 2 * .pi }
                        yaw = nextYaw
                        let maxP = Self.maxPitch2D(for: distance)
                        pitch = max(-maxP, min(maxP, pitch + velPitch * dt))
                    } else {
                        yaw += velYaw * dt
                        pitch = max(-1.35, min(1.35, pitch + velPitch * dt))
                    }
                    let damping = exp(-4.0 * dt)
                    velYaw *= damping
                    velPitch *= damping
                    moved = true
                } else if autoRotate && !hasSelection && mapMode == .threeD {
                    yaw += 0.045 * dt
                    moved = true
                }
            }
            if mapMode == .twoD {
                let maxP = Self.maxPitch2D(for: distance)
                let clampedP = max(-maxP, min(maxP, pitch))
                if clampedP != pitch {
                    pitch = clampedP
                    moved = true
                }
            }
        }
        if moved {
            applyOrbit()
        }
        // All detail bookkeeping is now main-thread confined too. A paused or
        // busy UI can have at most one frame queued, rather than an unbounded
        // backlog of render and detail updates.
        if time - lastDetailCheckTime > 0.08,
           distance < 2.55 || lastDetailCheckWasClose {
            lastDetailCheckTime = time
            lastDetailCheckWasClose = distance < 2.55
            updateDetailPatchIfNeeded(yaw: yaw, pitch: pitch, dist: distance)
        }
    }
}
