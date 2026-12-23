import Foundation
import LoomCore

struct LoomGlassLabelPlacement: Equatable {
    static let limit = 8192

    let key: String
    let width: Int
    let height: Int
    let rect: CGRect
    let baseline: CGPoint

    init?(_ text: String, advance: Double, origin: CGPoint, scale s: Double, light: Bool) {
        guard advance.isFinite, origin.x.isFinite, origin.y.isFinite, s.isFinite, s > 0 else { return nil }
        let x = floor((origin.x - 2) * s), y = floor((origin.y - 14) * s)
        let rawWidth = ceil((advance + 4) * s)
        let rawHeight = ceil(19 * s)
        let maxRaw = Double(Self.limit - 3)
        guard x.isFinite, y.isFinite, rawWidth.isFinite, rawHeight.isFinite,
              rawWidth >= -1, rawHeight >= -1, rawWidth <= maxRaw, rawHeight <= maxRaw else { return nil }
        width = Int(rawWidth) + 2
        height = Int(rawHeight) + 2
        guard width > 0, height > 0, width < Self.limit, height < Self.limit else { return nil }
        let left = origin.x * s - x, top = origin.y * s - y
        guard let leftKey = Int(exactly: (left * 64).rounded()),
              let topKey = Int(exactly: (top * 64).rounded()) else { return nil }
        key = "\(light)|\(text)|\(width)x\(height)|\(leftKey)|\(topKey)|\(s)"
        rect = CGRect(x: x / s, y: y / s, width: Double(width) / s, height: Double(height) / s)
        baseline = CGPoint(x: left, y: Double(height) - top)
    }
}

enum LoomGlassSegmentedScenes {
    private static var cache: [String: MetalGlassScene] = [:]

    static func scene(_ name: String) -> MetalGlassScene? {
        if let s = cache[name] { return s }
        let s = MetalGlassControlScenes.scene(name)
        cache[name] = s
        return s
    }

    static func platter(_ size: MetalGlassSegmentSize, dark: Bool, key: Bool) -> MetalGlassScene? {
        scene("\(size.rawValue)_\(dark ? "dark" : "light")_\(key ? "key" : "nonkey")")
    }
}
