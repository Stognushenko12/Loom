import XCTest
@testable import LoomUI

final class HeadlessCapturePolicyTests: XCTestCase {
    func testMirrorAndLayerCaptureGates() {
        XCTAssertTrue(LoomHeadlessCapturePolicy.shouldReadMirror(surfaceShowsFrames: true))
        XCTAssertFalse(LoomHeadlessCapturePolicy.shouldReadMirror(surfaceShowsFrames: false))

        XCTAssertTrue(LoomHeadlessCapturePolicy.shouldAbortForMissingMirror(gpuiEnabled: true, hasMirrored: false))
        XCTAssertFalse(LoomHeadlessCapturePolicy.shouldAbortForMissingMirror(gpuiEnabled: true, hasMirrored: true))
        XCTAssertFalse(LoomHeadlessCapturePolicy.shouldAbortForMissingMirror(gpuiEnabled: false, hasMirrored: false))

        XCTAssertTrue(LoomHeadlessCapturePolicy.shouldRecordMirror(hasMirrored: true))
        XCTAssertFalse(LoomHeadlessCapturePolicy.shouldRecordMirror(hasMirrored: false))

        XCTAssertTrue(LoomHeadlessCapturePolicy.canCaptureLayers(supportsMetal: true, width: 100, height: 80))
        XCTAssertFalse(LoomHeadlessCapturePolicy.canCaptureLayers(supportsMetal: false, width: 100, height: 80))
        XCTAssertFalse(LoomHeadlessCapturePolicy.canCaptureLayers(supportsMetal: true, width: 0, height: 80))
    }
}
