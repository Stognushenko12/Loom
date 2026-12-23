import Foundation
@testable import LoomCore
import LoomGeometry
import XCTest

private enum StubChartPathBuilder: ChartPathBuilder {
    static func polyline(_ points: [CGPoint], closed: Bool) -> Int { points.count }
    static func outline(_ line: Int, step: Bool) -> Int { line }
    static func underlay(_ line: Int, end: CGPoint, start: CGPoint) -> Int? { line }
    static func rectangles(_ rects: [CGRect]) -> Int { rects.count }
    static func rectangle(_ rect: CGRect) -> Int { 1 }
}

final class ChartMenuSliderBoundsTests: XCTestCase {
    func testMenuRevealRejectsNonFiniteAndClampsHugeFrameCounts() {
        let reveal = LoomMenuReveal(nil)
        XCTAssertNil(reveal.plan(anchor: .zero, shape: CGRect(x: 0, y: 0, width: 100, height: 100), duration: .nan))
        XCTAssertNil(reveal.plan(anchor: .zero, shape: CGRect(x: 0, y: 0, width: 100, height: 100), duration: .infinity))
        XCTAssertNil(reveal.plan(anchor: .zero, shape: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100), duration: 0.25))
        XCTAssertNotNil(reveal.plan(anchor: .zero, shape: CGRect(x: 0, y: 0, width: 100, height: 100), duration: 0.25))
        XCTAssertEqual(reveal.frameCount(duration: .nan), 2)
        XCTAssertEqual(reveal.frameCount(duration: .infinity), 2)
        XCTAssertEqual(reveal.frameCount(duration: -5), 2)
        XCTAssertEqual(reveal.frameCount(duration: 1e30), Int(Int32.max))
        XCTAssertEqual(reveal.frameCount(duration: 0.25), 31)
    }

    func testSegmentsGeometryHandlesEmptySlotsAndNonFinitePositions() {
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: 0, slots: []), .zero)
        let slots = [
            CGRect(x: 0, y: 0, width: 40, height: 24),
            CGRect(x: 40, y: 0, width: 40, height: 24),
        ]
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: .nan, slots: slots), slots[0])
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: .infinity, slots: slots), slots[1])
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: -.infinity, slots: slots), slots[0])
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: 0.5, slots: slots), CGRect(x: 20, y: 0, width: 40, height: 24))
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: .nan, slots: slots), 0)
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: .infinity, slots: slots), 1)
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: -.infinity, slots: slots), 0)
        let duplicateSlots = [
            CGRect(x: 10, y: 0, width: 40, height: 24),
            CGRect(x: 10, y: 0, width: 40, height: 24),
        ]
        XCTAssertTrue(LoomSegmentsGeometry.position(forCenterX: 30, slots: duplicateSlots).isFinite)
    }

    func testStepSliderGeometryGuardsZeroStrideAndNaNPosition() {
        let zeroWidth = LoomStepSliderGeometry(size: CGSize(width: 0, height: 32), count: 5, insets: Insets(), titled: false, markerWidths: [], scale: 2)
        XCTAssertEqual(zeroWidth.titleStride, 5)
        XCTAssertEqual(zeroWidth.centerX(at: .nan), zeroWidth.minX)
        let normal = LoomStepSliderGeometry(size: CGSize(width: 200, height: 32), count: 5, insets: Insets(), titled: false, markerWidths: [], scale: 2)
        XCTAssertEqual(normal.titleStride, 1)
        XCTAssertEqual(normal.centerX(at: .nan), normal.minX)
        XCTAssertEqual(normal.centerX(at: .infinity), normal.centerX(at: 4))
    }

    func testChartSkeletonLayoutGuardsNonFiniteAndHugeSizes() {
        let nanLayout = ChartSkeletonLayout(size: CGSize(width: CGFloat.nan, height: CGFloat.infinity), seriesCount: 2, isDark: false, animated: false)
        XCTAssertEqual(nanLayout.width, 0)
        XCTAssertEqual(nanLayout.height, 0)
        let hugeLayout = ChartSkeletonLayout(size: CGSize(width: 1e30, height: -1e30), seriesCount: 2, isDark: true, animated: true)
        XCTAssertEqual(hugeLayout.width, Int(Int32.max))
        XCTAssertEqual(hugeLayout.height, Int(Int32.min))
        let normal = ChartSkeletonLayout(size: CGSize(width: 320.4, height: 180.6), seriesCount: 2, isDark: false, animated: true)
        XCTAssertEqual(normal.width, 320)
        XCTAssertEqual(normal.height, 181)
    }

    func testChartPlotGeometryGuardsNonFiniteScaleColumns() {
        let data = ChartData(x: [0, 1, 2, 3], series: [
            ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [1, 2, 3, 4]),
        ])
        let builder = ChartPlotLayout<StubChartPathBuilder>()
        let nanInput = ChartPlotInput(data: data, type: .line, size: CGSize(width: 200, height: 100), scale: .nan, range: 0...1, left: 0...5, right: nil, weights: [1])
        XCTAssertEqual(builder.makePaths(nanInput).count, 1)
        let hugeInput = ChartPlotInput(data: data, type: .line, size: CGSize(width: 200, height: 100), scale: 1e30, range: 0...1, left: 0...5, right: nil, weights: [1])
        XCTAssertEqual(builder.makePaths(hugeInput).count, 1)
    }

    func testChartPreviewChromeHandleBitmapSizeGuardsNonFiniteAndOverflow() {
        let invalid = ChartPreviewChrome.handleBitmapSize(handleSize: CGSize(width: CGFloat.nan, height: 20), padding: 4, scale: 2)
        XCTAssertEqual(invalid.pixelWidth, 0)
        XCTAssertEqual(invalid.pixelHeight, 0)
        let zeroScale = ChartPreviewChrome.handleBitmapSize(handleSize: CGSize(width: 10, height: 20), padding: 2, scale: 0)
        XCTAssertEqual(zeroScale.pixelWidth, 0)
        let huge = ChartPreviewChrome.handleBitmapSize(handleSize: CGSize(width: 1e30, height: 1e30), padding: 2, scale: 2)
        XCTAssertEqual(huge.pixelWidth, Int(Int32.max))
        XCTAssertEqual(huge.pixelHeight, Int(Int32.max))
        let normal = ChartPreviewChrome.handleBitmapSize(handleSize: CGSize(width: 10, height: 20), padding: 2, scale: 2)
        XCTAssertEqual(normal.pixelWidth, 28)
        XCTAssertEqual(normal.pixelHeight, 48)
    }

    func testMetalGlassForegroundContentOffscreenGuardsShortAndNonFiniteInputs() {
        XCTAssertEqual(MetalGlassForeground.contentOffscreen(glassPixels: []), [0, 0, 0, 0])
        XCTAssertEqual(MetalGlassForeground.contentOffscreen(glassPixels: [.nan, 10, 100, 100]), [0, 0, 0, 0])
        XCTAssertEqual(MetalGlassForeground.contentOffscreen(glassPixels: [0, 0, .infinity, 100]), [0, 0, 0, 0])
        let huge = MetalGlassForeground.contentOffscreen(glassPixels: [1e30, -1e30, 1e30, 1e30])
        XCTAssertEqual(huge.count, 4)
        XCTAssertEqual(MetalGlassForeground.contentOffscreen(glassPixels: [100, 50, 200, 80]), [77, 27, 256, 128])
    }
}
