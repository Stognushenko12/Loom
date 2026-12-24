import Foundation
import LoomGeometry

struct LoomInspectionTextMetrics: Equatable {
    let font: String
    let fullWidth: CGFloat?
    let lines: Int
}

enum LoomElementInspectionPlan {
    static let defaultAgentProbeLimit = 400
    static let unboundedMeasureWidth: CGFloat = 1_000_000

    static func fontLabel(name: String, pointSize: CGFloat) -> String {
        "\(name) \(pointSize)"
    }

    static func textMetrics(
        fontName: String,
        pointSize: CGFloat,
        fullWidth: CGFloat?,
        fittedLineCount: Int?
    ) -> LoomInspectionTextMetrics {
        let label = fontLabel(name: fontName, pointSize: pointSize)
        guard let fullWidth else {
            return LoomInspectionTextMetrics(font: label, fullWidth: nil, lines: 0)
        }
        return LoomInspectionTextMetrics(font: label, fullWidth: fullWidth, lines: fittedLineCount ?? 0)
    }
}
