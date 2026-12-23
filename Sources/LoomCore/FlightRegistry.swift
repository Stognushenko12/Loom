import Foundation

public final class LoomFlightRecord {
    public static let ghostPrefix = "loom.flight:"

    public let serial: Int
    public let launch: LoomFlightLaunch
    public weak var window: LoomHostWindow?
    public var known: [LoomFlightWeakElement]
    public var parked: LoomHostLayer?

    public init(serial: Int, launch: LoomFlightLaunch, window: LoomHostWindow, known: [LoomFlightWeakElement]) {
        self.serial = serial
        self.launch = launch
        self.window = window
        self.known = known
    }

    public var ghost: String { Self.ghostPrefix + String(serial) }

    public func isKnown(_ element: Element) -> Bool {
        known.contains { $0.element === element }
    }

    public func isFlight(_ id: String, in window: LoomHostWindow?) -> Bool {
        launch.id == id && self.window === window
    }
}

public struct LoomFlightWeakElement {
    public weak var element: Element?

    public init(element: Element?) { self.element = element }

    public static func targets(of id: String, in root: Element) -> [LoomFlightWeakElement] {
        var known: [LoomFlightWeakElement] = []
        root.forEachDescendant { e in
            if e.style.flightTargetId == id { known.append(LoomFlightWeakElement(element: e)) }
        }
        return known
    }
}

public protocol LoomFlightLandingEntry: AnyObject {
    var record: LoomFlightRecord { get }
}

public struct LoomFlightRegistry<Landing: LoomFlightLandingEntry> {
    public private(set) var pending: [LoomFlightRecord] = []
    public private(set) var landings: [Landing] = []

    public init() {}
    private var serial = 0

    public var isEmpty: Bool { pending.isEmpty && landings.isEmpty }

    public func isPending(_ id: String, in window: LoomHostWindow?) -> Bool {
        pending.contains { $0.isFlight(id, in: window) }
    }

    public func isLanding(_ id: String, in window: LoomHostWindow?) -> Bool {
        landings.contains { $0.record.isFlight(id, in: window) }
    }

    public func snapshot(named name: String) -> LoomPixelImage? {
        guard name.hasPrefix(LoomFlightRecord.ghostPrefix), let serial = Int(name.dropFirst(LoomFlightRecord.ghostPrefix.count)) else { return nil }
        return pending.first { $0.serial == serial }?.launch.snapshot ?? landings.first { $0.record.serial == serial }?.record.launch.snapshot
    }

    public func usesOverlay(of window: LoomHostWindow) -> Bool {
        pending.contains { $0.window === window && $0.parked != nil } || landings.contains { $0.record.window === window }
    }

    public func revealed(by record: LoomFlightRecord) -> LoomHostLayer? {
        guard let source = record.launch.conceals, !pending.contains(where: { $0.launch.conceals === source }),
              !landings.contains(where: { $0.record.launch.conceals === source }) else { return nil }
        return source
    }

    public mutating func launch(_ launch: LoomFlightLaunch, in window: LoomHostWindow, known: [LoomFlightWeakElement]) -> LoomFlightRecord {
        serial &+= 1
        let record = LoomFlightRecord(serial: serial, launch: launch, window: window, known: known)
        pending.append(record)
        return record
    }

    public mutating func take(_ record: LoomFlightRecord) {
        pending.removeAll { $0 === record }
    }

    public mutating func add(_ landing: Landing) {
        landings.append(landing)
    }

    public mutating func finish(_ landing: Landing) -> Bool {
        guard let index = landings.firstIndex(where: { $0 === landing }) else { return false }
        landings.remove(at: index)
        return true
    }
}
