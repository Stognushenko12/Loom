import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class PortablePlanBoundsTests: XCTestCase {
    func testVectorGradientSpreadRejectsNonFiniteReach() {
        var grad = VectorGradient()
        grad.radial = false
        grad.spread = 1
        grad.coords = [0, 0, .nan, 10]
        grad.offsets = [0, 1]
        grad.colors = [0xFF0000FF, 0x00FF00FF]
        XCTAssertNil(VectorGradientSpread(grad, covering: CGRect(x: 0, y: 0, width: 100, height: 100)))

        grad.coords = [0, 0, 10, 0]
        XCTAssertNil(VectorGradientSpread(grad, covering: CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)))
        XCTAssertNotNil(VectorGradientSpread(grad, covering: CGRect(x: 0, y: 0, width: 100, height: 100)))
    }

    func testPieChartLabelPlanPixelSizeRejectsNonFiniteAndOverflow() {
        XCTAssertNil(LoomPieChartLabelPlan.pixelSize(pointSize: CGSize(width: CGFloat.nan, height: 20), scale: 2, sideLimit: 4096))
        XCTAssertNil(LoomPieChartLabelPlan.pixelSize(pointSize: CGSize(width: 1e30, height: 20), scale: 2, sideLimit: 4096))
        XCTAssertNil(LoomPieChartLabelPlan.pixelSize(pointSize: CGSize(width: 20, height: 20), scale: .infinity, sideLimit: 4096))
        XCTAssertNil(LoomPieChartLabelPlan.pixelSize(pointSize: CGSize(width: 20, height: 20), scale: 2, sideLimit: 0))
        let size = LoomPieChartLabelPlan.pixelSize(pointSize: CGSize(width: 40.2, height: 15.1), scale: 2, sideLimit: 4096)
        XCTAssertEqual(size?.width, 81)
        XCTAssertEqual(size?.height, 31)
    }

    func testMetalSegmentedLabelPlacementRejectsNonFiniteAndOverflow() {
        XCTAssertNil(LoomGlassLabelPlacement("A", advance: .nan, origin: .zero, scale: 2, light: true))
        XCTAssertNil(LoomGlassLabelPlacement("A", advance: 1e30, origin: .zero, scale: 2, light: true))
        XCTAssertNil(LoomGlassLabelPlacement("A", advance: 20, origin: CGPoint(x: Double.greatestFiniteMagnitude, y: 0), scale: 2, light: true))
        XCTAssertNil(LoomGlassLabelPlacement("A", advance: 20, origin: .zero, scale: 0, light: true))
        XCTAssertNil(LoomGlassLabelPlacement("A", advance: 20, origin: .zero, scale: .infinity, light: true))
        let ok = LoomGlassLabelPlacement("Tab", advance: 30, origin: CGPoint(x: 10, y: 20), scale: 2, light: false)
        XCTAssertNotNil(ok)
        XCTAssertEqual(ok?.width, 70)
        XCTAssertEqual(ok?.height, 40)
    }

    func testChartTooltipBoxRejectsNonFiniteAndOverflow() {
        XCTAssertNil(ChartTooltipBox(size: CGSize(width: CGFloat.nan, height: 20), scale: 2))
        XCTAssertNil(ChartTooltipBox(size: CGSize(width: 1e30, height: 20), scale: 2))
        XCTAssertNil(ChartTooltipBox(size: CGSize(width: 20, height: 20), scale: .infinity))
        XCTAssertNil(ChartTooltipBox(size: CGSize(width: 20, height: 20), scale: 0))
        let box = ChartTooltipBox(size: CGSize(width: 50, height: 30), scale: 2)
        XCTAssertEqual(box?.pixelWidth, 100)
        XCTAssertEqual(box?.pixelHeight, 60)
    }

    func testGlassWaveRasterRejectsNonFiniteAndOverflow() {
        XCTAssertNil(LoomGlassWaveRaster(size: CGSize(width: CGFloat.nan, height: 20), scale: 2, disc: false))
        XCTAssertNil(LoomGlassWaveRaster(size: CGSize(width: 1e30, height: 20), scale: 2, disc: false))
        XCTAssertNil(LoomGlassWaveRaster(size: CGSize(width: 20, height: 20), scale: .infinity, disc: true))
        XCTAssertNil(LoomGlassWaveRaster(size: CGSize(width: 20, height: 20), scale: 1e30, disc: false))
        let ok = LoomGlassWaveRaster(size: CGSize(width: 40, height: 20), scale: 2, disc: false)
        XCTAssertEqual(ok?.width, 80)
        XCTAssertEqual(ok?.height, 40)
        XCTAssertEqual(ok?.maskWidth, 40)
    }

    func testChartPreviewSizePlanBitmapDimensionsGuardsNonFiniteAndHuge() {
        let nanDims = LoomChartPreviewSizePlan.bitmapDimensions(width: .nan, height: .infinity)
        XCTAssertEqual(nanDims.width, 0)
        XCTAssertEqual(nanDims.height, 0)
        let hugeDims = LoomChartPreviewSizePlan.bitmapDimensions(width: 1e30, height: -5)
        XCTAssertEqual(hugeDims.width, Int(Int32.max))
        XCTAssertEqual(hugeDims.height, 0)
        let normal = LoomChartPreviewSizePlan.bitmapDimensions(width: 100.2, height: 40.9)
        XCTAssertEqual(normal.width, 101)
        XCTAssertEqual(normal.height, 41)
    }

    func testInkPixelSpanGuardsNonFiniteAndHugeBounds() {
        let nanSpan = InkPixelSpan(from: .nan, to: .infinity, pad: 2)
        XCTAssertEqual(nanSpan.start, -2)
        XCTAssertEqual(nanSpan.end, 2)
        let hugeSpan = InkPixelSpan(from: -1e30, to: 1e30, pad: 1)
        XCTAssertLessThan(hugeSpan.start, hugeSpan.end)
        let normal = InkPixelSpan(from: 10.7, to: 20.2, pad: 1)
        XCTAssertEqual(normal.start, 9)
        XCTAssertEqual(normal.end, 22)
    }

    func testGPUILayerTracksOutlineGuardsNonFiniteAndHugePlaces() throws {
        let a = GPUIOutline([GPUIPathCommand(verb: .move, first: CGPoint(x: 0, y: 0))])
        let b = GPUIOutline([GPUIPathCommand(verb: .move, first: CGPoint(x: 10, y: 10))])
        let timing = try XCTUnwrap(GPUILayerTracks.Timing(begin: 0, duration: 1, fillsAfter: true, ends: false))
        let track = GPUILayerTracks.Track(
            target: .outline,
            timing: timing,
            curve: .ease(.init(), from: .zero, to: SIMD4(1, 0, 0, 0)),
            isAdditive: false
        )
        let tracks = try XCTUnwrap(GPUILayerTracks([track], outlines: [a, b]))
        var look = GPUIAnimatedLook()
        look.outline = .nan
        XCTAssertEqual(tracks.outline(look)?.commands.first?.first, CGPoint(x: 0, y: 0))
        look.outline = .infinity
        XCTAssertEqual(tracks.outline(look)?.commands.first?.first, CGPoint(x: 10, y: 10))
        look.outline = -.infinity
        XCTAssertEqual(tracks.outline(look)?.commands.first?.first, CGPoint(x: 0, y: 0))
        look.outline = 1e30
        XCTAssertNotNil(tracks.outline(look))
        look.outline = 0.5
        XCTAssertEqual(tracks.outline(look)?.commands.first?.first, CGPoint(x: 5, y: 5))
    }
}
