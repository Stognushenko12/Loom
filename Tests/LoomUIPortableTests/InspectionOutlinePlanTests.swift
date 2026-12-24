import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class InspectionOutlinePlanTests: XCTestCase {
    func testConstantsHostInstallAndDescendantLookup() throws {
        XCTAssertEqual(LoomInspectionOutlinePlan.hostLayerName, "loom.inspect")
        XCTAssertEqual(LoomInspectionOutlinePlan.hostZPosition, 2000)
        XCTAssertEqual(LoomInspectionOutlinePlan.outlineBorderWidth, 1)
        XCTAssertTrue(LoomInspectionOutlinePlan.shouldInstallHostLayer(hasSuperlayer: false))
        XCTAssertFalse(LoomInspectionOutlinePlan.shouldInstallHostLayer(hasSuperlayer: true))

        let document = try LoomCompiler.compile("""
        VStack {
            Rect().id("seg")
            Rect().id("other")
        }
        """)
        let runtime = LoomRuntime(document: document)
        let found = LoomInspectionOutlinePlan.findElement(in: runtime.root, id: "seg")
        XCTAssertNotNil(found)
        XCTAssertEqual(found?.style.id, "seg")
        XCTAssertNil(LoomInspectionOutlinePlan.findElement(in: runtime.root, id: "missing"))
    }
}
