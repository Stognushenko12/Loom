import Foundation
import LoomCore
import LoomGeometry

enum ChartLegendSheenPlan {
    static let startPoint = CGPoint(x: 0.5, y: 0)
    static let endPoint = CGPoint(x: 0.5, y: 1)

    static var stopAlphas: [CGFloat] {
        ChartLegendChip.Sheen.stops.map { CGFloat($0.alpha) }
    }

    static var stopLocations: [Double] {
        ChartLegendChip.Sheen.stops.map { $0.at }
    }
}

enum ChartLegendResolvedInk: Equatable {
    case white(alpha: CGFloat)
    case seriesFull
    case seriesAlpha(CGFloat)
}

enum ChartLegendPoolPlan {
    static func chipsToCreate(existing: Int, needed: Int) -> Int {
        max(0, needed - existing)
    }

    static func hiddenRange(visibleCount: Int, totalCount: Int) -> Range<Int> {
        min(visibleCount, totalCount)..<totalCount
    }

    static func resolvedInk(for ink: ChartLegendChip.Ink) -> ChartLegendResolvedInk {
        switch ink {
        case let .white(alpha):
            return .white(alpha: CGFloat(alpha))
        case let .series(alpha):
            return alpha == 1 ? .seriesFull : .seriesAlpha(CGFloat(alpha))
        }
    }
}
