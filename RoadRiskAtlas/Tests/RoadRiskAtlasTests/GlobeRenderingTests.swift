import XCTest
import SceneKit
@testable import RoadRiskAtlas

final class GlobeRenderingTests: XCTestCase {
    private func index(centerLon: Int = 0) -> GeoIndex {
        let left = (centerLon - 10) * 1000
        let right = (centerLon + 10) * 1000
        return GeoIndex(countries: [
            GeoCountry(iso: "TST", iso2: "TS", name: "Test country", polys: [
                [[left, -10000, right, -10000, right, 10000, left, 10000, left, -10000]]
            ])
        ])
    }

    private func centerPixel(_ image: CGImage) throws -> [UInt8] {
        let crop = try XCTUnwrap(image.cropping(to: CGRect(
            x: image.width / 2, y: image.height / 2, width: 1, height: 1
        )))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { data in
            let context = try XCTUnwrap(CGContext(
                data: data.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Array(bytes.prefix(3))
    }

    func testCloseZoomTiersPreserveMetricFillColour() throws {
        let geo = index()
        for colour in [RGB(hex: 0xF6D83B), RGB(hex: 0xF0364F), RGB(hex: 0x1FD6B0)] {
            let fills = ["TST": colour]
            let globe = try XCTUnwrap(GlobeTextures.earth(geo: geo, fills: fills, width: 360))
            let expected = try centerPixel(globe)
            for span in [24.0, 16.0] {
                let patch = try XCTUnwrap(GlobeTextures.regionalPatch(
                    geo: geo, fills: fills, latCenter: 0, lonCenter: 0,
                    spanLat: span, spanLon: span, size: 256
                ))
                XCTAssertEqual(try centerPixel(patch), expected, "Zoom tier \(span) must keep metric colours unchanged")
            }
        }
    }

    func testTextureCacheDoesNotReuseAnotherGeography() throws {
        let fills = ["TST": RGB(hex: 0xF6D83B)]
        let original = try XCTUnwrap(GlobeTextures.earth(geo: index(), fills: fills, width: 360))
        let shifted = try XCTUnwrap(GlobeTextures.earth(geo: index(centerLon: 40), fills: fills, width: 360))
        XCTAssertNotEqual(try centerPixel(original), try centerPixel(shifted))
    }

    func testSupersededRasterWorkStopsBeforeAllocatingOutput() {
        let geo = index()
        XCTAssertNil(GlobeTextures.earth(geo: geo, fills: [:], isCancelled: { true }))
        XCTAssertNil(GlobeTextures.regionalPatch(
            geo: geo, fills: [:], latCenter: 0, lonCenter: 0,
            spanLat: 16, spanLon: 16, isCancelled: { true }
        ))
    }

    /// Overlays are rasterised off the main thread; pump the run loop until one lands.
    @MainActor
    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func testCountry(lat: Double = 0, lon: Double = 0) -> Country {
        Country(
            iso: "TST", iso2: "TS", name: "Test country", region: "Test",
            lat: lat, lon: lon, rate: [20], deaths: [100], low: nil, high: nil,
            male: nil, female: nil, population: nil
        )
    }

    @MainActor
    func testSelectionOverlayDrawsAboveDetailAndKeepsDepthOcclusion() throws {
        let controller = GlobeController(geo: index(), countries: [testCountry()])
        defer { controller.setActive(false) }
        let detail = try XCTUnwrap(controller.scene.rootNode.childNode(withName: "earth-detail", recursively: true))
        let overlay = try XCTUnwrap(controller.scene.rootNode.childNode(withName: "selection-overlay", recursively: true))

        controller.setSelected("TST", flyTo: false)
        waitUntil { !overlay.isHidden && overlay.geometry != nil }
        XCTAssertFalse(overlay.isHidden)
        XCTAssertGreaterThan(overlay.renderingOrder, detail.renderingOrder)
        let material = try XCTUnwrap(overlay.geometry?.firstMaterial)
        XCTAssertNotNil(material.diffuse.contents)
        XCTAssertTrue(material.readsFromDepthBuffer, "The far side of the globe must stay occluded")
        XCTAssertFalse(material.writesToDepthBuffer)
        XCTAssertEqual(material.blendMode, .alpha)
        XCTAssertNil(controller.scene.rootNode.childNode(withName: "selection-marker", recursively: true)?.childNodes.first,
                     "The outline replaces the old pulsing rings")

        controller.setSelected(nil, flyTo: false)
        XCTAssertTrue(overlay.isHidden)
    }

    @MainActor
    func testRapidReselectionKeepsOnlyTheLatestOverlay() throws {
        let controller = GlobeController(geo: index(), countries: [testCountry()])
        defer { controller.setActive(false) }
        let overlay = try XCTUnwrap(controller.scene.rootNode.childNode(withName: "selection-overlay", recursively: true))
        controller.setSelected("TST", flyTo: false)
        controller.setSelected(nil, flyTo: false)
        waitUntil({ false }, timeout: 0.6)
        XCTAssertTrue(overlay.isHidden, "A superseded overlay must never appear after deselection")
    }

    func testSelectionTextureHasSoftFillAndOpaqueOutline() throws {
        let shapes = index().shapes(for: "TST")
        let region = try XCTUnwrap(GlobeOverlays.region(for: shapes))
        XCTAssertLessThan(region.lonMin, -10)
        XCTAssertGreaterThan(region.lonMax, 10)
        let image = try XCTUnwrap(GlobeOverlays.selection(shapes: shapes, region: region, maxSide: 256))
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        func alpha(x: Int, y: Int) -> UInt8 { data[y * image.bytesPerRow + x * 4 + 3] }
        let centre = alpha(x: image.width / 2, y: image.height / 2)
        XCTAssertGreaterThan(centre, 20)
        XCTAssertLessThan(centre, 60, "Inside is a soft tint, not an opaque fill")
        let edgeX = Int((CGFloat(-10 - region.lonMin) / CGFloat(region.spanLon)) * CGFloat(image.width))
        XCTAssertGreaterThan(alpha(x: edgeX, y: image.height / 2), 200, "The border is a crisp opaque line")
        XCTAssertEqual(alpha(x: 1, y: 1), 0, "Outside the country stays transparent")
    }

    func testCountriesAcrossTheAntimeridianFallBackToVectorOutline() {
        let wide = GeoIndex(countries: [
            GeoCountry(iso: "WID", iso2: "WD", name: "Wide", polys: [
                [[-179000, 50000, 179000, 50000, 179000, 60000, -179000, 60000, -179000, 50000]]
            ])
        ])
        XCTAssertNil(GlobeOverlays.region(for: wide.shapes(for: "WID")))
    }

    @MainActor
    func testMapModeSwitchesBetween3DGlobeAnd2DFlatMap() throws {
        let controller = GlobeController(geo: index(), countries: [testCountry(lat: 24.7, lon: 46.7)])
        defer { controller.setActive(false) }

        let earth3D = try XCTUnwrap(controller.scene.rootNode.childNode(withName: "earth", recursively: true))
        let map2DRoot = try XCTUnwrap(controller.scene.rootNode.childNode(withName: "map-2d-root", recursively: true))
        XCTAssertEqual(controller.mapMode, .threeD)
        XCTAssertFalse(earth3D.parent!.isHidden)
        XCTAssertTrue(map2DRoot.isHidden)

        controller.setSelected("TST", flyTo: false)
        controller.setMapMode(.twoD)
        XCTAssertEqual(controller.mapMode, .twoD)
        XCTAssertTrue(earth3D.parent!.isHidden)
        XCTAssertFalse(map2DRoot.isHidden)

        let overlay2D = try XCTUnwrap(controller.scene.rootNode.childNode(withName: "selection-overlay-2d", recursively: true))
        waitUntil { !overlay2D.isHidden && !overlay2D.childNodes.isEmpty }
        XCTAssertEqual(overlay2D.childNodes.count, 3, "The outline repeats on every horizontal map tile")

        let flatCoord = Geo.flat(lat: 24.7, lon: 46.7, z: 0)
        let (roundtripLon, roundtripLat) = Geo.lonLatFromFlat(flatCoord)
        XCTAssertEqual(roundtripLon, 46.7, accuracy: 0.001)
        XCTAssertEqual(roundtripLat, 24.7, accuracy: 0.001)

        controller.setMapMode(.threeD)
        XCTAssertEqual(controller.mapMode, .threeD)
        XCTAssertFalse(earth3D.parent!.isHidden)
        XCTAssertTrue(map2DRoot.isHidden)
    }

    /// The globe stays uncoloured until its first texture is ready; wide CoreGraphics strokes
    /// over the real borders once made that 25 seconds. Keep the real-data build interactive.
    @MainActor
    func testRealEarthTextureAndCloseUpPatchBuildQuickly() throws {
        let url = try XCTUnwrap(AppState.dataURL("world_geo.json"))
        let geo = GeoIndex(countries: try JSONDecoder().decode([GeoCountry].self, from: Data(contentsOf: url)))
        let fills = Dictionary(uniqueKeysWithValues: geo.countries.map { ($0.iso, RGB(hex: 0xEFD279)) })
        let started = Date()
        let image = try XCTUnwrap(GlobeTextures.earth(geo: geo, fills: fills, width: 4096))
        XCTAssertEqual(image.width, 4096)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4, "first globe texture is too slow")
        let patchStarted = Date()
        XCTAssertNotNil(GlobeTextures.regionalPatch(geo: geo, fills: fills, latCenter: 48, lonCenter: 10,
                                                    spanLat: 30, spanLon: 40))
        XCTAssertLessThan(Date().timeIntervalSince(patchStarted), 2, "close-up patch is too slow")
    }

    /// Timeline playback re-sends every value each year; pins must follow without piling up.
    @MainActor
    func testPinsFollowValuesAcrossYearsAndDropStaleCountries() throws {
        let controller = GlobeController(geo: index(), countries: [testCountry()])
        defer { controller.setActive(false) }
        func pins(_ iso: String) -> [SCNNode] {
            controller.scene.rootNode.childNodes { node, _ in node.name == "bar:\(iso)" && node.geometry != nil }
        }
        for year in 0..<12 {
            let t = Double(year) / 11
            controller.setBars([
                BarItem(iso: "TST", lat: 0, lon: 0, t: t, color: RGB(hex: 0x1AA39A)),
                BarItem(iso: "AAA", lat: 10, lon: 20, t: 1 - t, color: RGB(hex: 0xEC4D63)),
            ], visible: true)
        }
        let tst = pins("TST")
        XCTAssertEqual(tst.count, 2, "one stem and one bead per country, never duplicated")
        let stem = try XCTUnwrap(tst.first { $0.geometry is SCNCylinder })
        let bead = try XCTUnwrap(tst.first { $0.geometry is SCNSphere })
        XCTAssertEqual(stem.simdScale.y, Float(0.014 + 1.0 * 0.19), accuracy: 1e-5, "stem height is the latest value")
        XCTAssertEqual(bead.simdPosition.y, stem.simdScale.y, accuracy: 1e-6, "bead sits on the stem's tip")

        controller.setBars([BarItem(iso: "TST", lat: 0, lon: 0, t: 0.5, color: RGB(hex: 0xEFD279))], visible: true)
        XCTAssertTrue(pins("AAA").isEmpty, "countries without data lose their pin")
        XCTAssertEqual(pins("TST").count, 2)
    }
}
