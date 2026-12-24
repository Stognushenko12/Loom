import Foundation
import LoomCore
import LoomGeometry

enum LoomInspectionOutlinePlan {
    static let hostLayerName = "loom.inspect"
    static let hostZPosition: CGFloat = 2000
    static let outlineBorderWidth: CGFloat = 1

    static func shouldInstallHostLayer(hasSuperlayer: Bool) -> Bool {
        !hasSuperlayer
    }

    static func findElement(in root: Element, id: String) -> Element? {
        var found: Element?
        root.forEachDescendant {
            if found == nil, $0.style.id == id {
                found = $0
            }
        }
        return found
    }
}
