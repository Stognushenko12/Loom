import XCTest
@testable import LoomUI

final class MediaScrollAttachmentPlanTests: XCTestCase {
    func testAttachmentAndCoordinateSpaceDecisions() {
        XCTAssertTrue(LoomMediaScrollAttachmentPlan.usesContainerCoordinateSpace(containerHasSuperlayer: true))
        XCTAssertFalse(LoomMediaScrollAttachmentPlan.usesContainerCoordinateSpace(containerHasSuperlayer: false))

        XCTAssertTrue(LoomMediaScrollAttachmentPlan.needsMirrorDocumentUpdate(sameDocument: false))
        XCTAssertFalse(LoomMediaScrollAttachmentPlan.needsMirrorDocumentUpdate(sameDocument: true))

        XCTAssertTrue(LoomMediaScrollAttachmentPlan.needsOverlayAttachment(overlayInDocument: false))
        XCTAssertFalse(LoomMediaScrollAttachmentPlan.needsOverlayAttachment(overlayInDocument: true))
    }
}
