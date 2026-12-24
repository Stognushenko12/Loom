import XCTest
import LoomGeometry
@testable import LoomUI

final class ElementInspectionFormattingTests: XCTestCase {
    func testConstantsFontLabelAndTextMetrics() {
        XCTAssertEqual(LoomElementInspectionPlan.defaultAgentProbeLimit, 400)
        XCTAssertEqual(LoomElementInspectionPlan.unboundedMeasureWidth, 1_000_000)
        XCTAssertEqual(LoomElementInspectionPlan.fontLabel(name: "SFPro", pointSize: 13), "SFPro 13.0")

        let missing = LoomElementInspectionPlan.textMetrics(fontName: "SFPro", pointSize: 14, fullWidth: nil, fittedLineCount: 3)
        XCTAssertEqual(missing, LoomInspectionTextMetrics(font: "SFPro 14.0", fullWidth: nil, lines: 0))

        let measured = LoomElementInspectionPlan.textMetrics(fontName: "SFPro", pointSize: 14, fullWidth: 82.5, fittedLineCount: nil)
        XCTAssertEqual(measured, LoomInspectionTextMetrics(font: "SFPro 14.0", fullWidth: 82.5, lines: 0))

        let wrapped = LoomElementInspectionPlan.textMetrics(fontName: "SFPro", pointSize: 14, fullWidth: 210, fittedLineCount: 4)
        XCTAssertEqual(wrapped, LoomInspectionTextMetrics(font: "SFPro 14.0", fullWidth: 210, lines: 4))
    }
}
