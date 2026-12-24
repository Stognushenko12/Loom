import Foundation

enum LoomCaptureCanvasLayerSpec {
    static let rootOpacity: Float = 1
    static let rootIsHidden = false
    static let holderIsGeometryFlipped = true
    static let clearColorRGBA: (Double, Double, Double, Double) = (0, 0, 0, 0)

    static func shouldIncludeCornerCurve(supportsCornerCurve: Bool) -> Bool {
        supportsCornerCurve
    }
}
