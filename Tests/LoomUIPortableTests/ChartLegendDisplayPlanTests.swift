import XCTest
import LoomCore
import LoomGeometry
@testable import LoomUI

final class ChartLegendDisplayPlanTests: XCTestCase {
    func testSheenPlanPoolSizingAndInkResolution() {
        XCTAssertEqual(ChartLegendSheenPlan.startPoint, CGPoint(x: 0.5, y: 0))
        XCTAssertEqual(ChartLegendSheenPlan.endPoint, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(ChartLegendSheenPlan.stopAlphas.count, ChartLegendChip.Sheen.stops.count)
        XCTAssertEqual(ChartLegendSheenPlan.stopLocations.count, ChartLegendChip.Sheen.stops.count)

        XCTAssertEqual(ChartLegendPoolPlan.chipsToCreate(existing: 2, needed: 5), 3)
        XCTAssertEqual(ChartLegendPoolPlan.chipsToCreate(existing: 5, needed: 3), 0)
        XCTAssertEqual(ChartLegendPoolPlan.hiddenRange(visibleCount: 3, totalCount: 5), 3..<5)
        XCTAssertEqual(ChartLegendPoolPlan.hiddenRange(visibleCount: 6, totalCount: 5), 5..<5)

        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .white(0.75)), .white(alpha: 0.75))
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .series(1)), .seriesFull)
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .series(0.4)), .seriesAlpha(0.4))
    }
}
