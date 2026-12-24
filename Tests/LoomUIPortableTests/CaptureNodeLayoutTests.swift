import XCTest
@testable import LoomUI

final class CaptureNodeLayoutTests: XCTestCase {
    func testCanvasLayerSpecDefaultsAndCornerCurve() {
        XCTAssertEqual(LoomCaptureCanvasLayerSpec.rootOpacity, 1)
        XCTAssertFalse(LoomCaptureCanvasLayerSpec.rootIsHidden)
        XCTAssertTrue(LoomCaptureCanvasLayerSpec.holderIsGeometryFlipped)
        let rgba = LoomCaptureCanvasLayerSpec.clearColorRGBA
        XCTAssertEqual(rgba.0, 0)
        XCTAssertEqual(rgba.1, 0)
        XCTAssertEqual(rgba.2, 0)
        XCTAssertEqual(rgba.3, 0)
        XCTAssertTrue(LoomCaptureCanvasLayerSpec.shouldIncludeCornerCurve(supportsCornerCurve: true))
        XCTAssertFalse(LoomCaptureCanvasLayerSpec.shouldIncludeCornerCurve(supportsCornerCurve: false))
    }
}
