import Foundation
import LoomGeometry

public enum LoomPieChartLabelPlan {
    public static func alignedOriginX(lineWidth: CGFloat, centered: Bool) -> CGFloat {
        guard centered else { return 0 }
        return (ceil(lineWidth) - lineWidth) / 2
    }

    public static func baselineY(lineHeight: CGFloat, spacing: CGFloat) -> CGFloat {
        floor(lineHeight - spacing * 2)
    }

    public static func pixelSize(pointSize: CGSize, scale: CGFloat, sideLimit: Int) -> (width: Int, height: Int)? {
        guard pointSize.width.isFinite, pointSize.height.isFinite, scale.isFinite,
              pointSize.width > 0, pointSize.height > 0, scale > 0, sideLimit > 0 else { return nil }
        let rawWidth = ceil(pointSize.width * scale)
        let rawHeight = ceil(pointSize.height * scale)
        let limit = CGFloat(sideLimit)
        guard rawWidth.isFinite, rawHeight.isFinite, rawWidth > 0, rawHeight > 0,
              rawWidth <= limit, rawHeight <= limit else { return nil }
        return (Int(rawWidth), Int(rawHeight))
    }

    public static func shouldRebuildTotal(
        currentText: String?,
        currentLimit: CGFloat?,
        nextText: String,
        nextLimit: CGFloat,
        hasBox: Bool
    ) -> Bool {
        guard hasBox, let currentText, let currentLimit else { return true }
        return currentText != nextText || currentLimit != nextLimit
    }
}
