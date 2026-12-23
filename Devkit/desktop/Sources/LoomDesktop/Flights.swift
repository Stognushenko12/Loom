import CLoomHost
import Foundation
import LoomCore

final class DesktopFlightWindow: LoomHostWindow {
    private struct Entry { weak var screen: Screen? }

    var frame = CGRect.zero
    let windowNumber: Int
    var backingScaleFactor: CGFloat = 1
    var isKeyWindow = true
    var focusTarget: LoomFocusTarget? { nil }

    private static var nextNumber = 1
    private var entries: [Entry] = []

    init() {
        windowNumber = Self.nextNumber
        Self.nextNumber &+= 1
    }

    func register(_ screen: Screen) {
        entries.removeAll { $0.screen == nil }
        if !entries.contains(where: { $0.screen === screen }) {
            entries.append(Entry(screen: screen))
        }
    }

    var screens: [Screen] {
        entries.removeAll { $0.screen == nil }
        return entries.compactMap(\.screen)
    }

    func convertPoint(toScreen point: CGPoint) -> CGPoint { point }
    func convertPoint(fromScreen point: CGPoint) -> CGPoint { point }
    func makeKeyAndOrderFront(_ sender: Any?) {}
}

final class DesktopFlightLanding: LoomFlightLandingEntry {
    let record: LoomFlightRecord
    weak var screen: Screen?
    weak var element: Element?
    let expiresAt: Double

    init(record: LoomFlightRecord, screen: Screen, element: Element, expiresAt: Double) {
        self.record = record
        self.screen = screen
        self.element = element
        self.expiresAt = expiresAt
    }
}

struct DesktopFlightStandIn {
    weak var element: Element?
    let ghost: String
    let crop: CGRect
    let until: Double
}

enum DesktopFlights {
    private struct PendingMeta {
        let expiresAt: Double
        weak var concealed: Element?
    }

    private struct DroppingPark {
        weak var window: DesktopFlightWindow?
        let image: LoomPixelImage
        let handle: UInt32
        let frame: CGRect
        let cornerRadius: CGFloat
        let drop: LoomFlightDrop
        let start: Double
    }

    static var registry = LoomFlightRegistry<DesktopFlightLanding>()
    static var reduceMotion: () -> Bool = { false }
    private static var pendingMeta: [Int: PendingMeta] = [:]
    private static var ghostHandles: [Int: UInt32] = [:]
    private static var concealedElements: [ObjectIdentifier: Int] = [:]
    private static var droppingParks: [DroppingPark] = []
    private static var standIns: [ObjectIdentifier: DesktopFlightStandIn] = [:]

    static var pending: [LoomFlightRecord] { registry.pending }
    static var landings: [DesktopFlightLanding] { registry.landings }
    static var hasWork: Bool { !registry.isEmpty || !droppingParks.isEmpty || !standIns.isEmpty }

    static func isActive(_ id: String, in window: DesktopFlightWindow?) -> Bool {
        registry.isPending(id, in: window) || registry.isLanding(id, in: window)
    }

    static func isPending(_ id: String, in window: DesktopFlightWindow?) -> Bool {
        registry.isPending(id, in: window)
    }

    static func isLanding(_ id: String, in window: DesktopFlightWindow?) -> Bool {
        registry.isLanding(id, in: window)
    }

    static func isConcealed(_ element: Element) -> Bool {
        (concealedElements[ObjectIdentifier(element)] ?? 0) > 0
    }

    static func ghost(named name: String) -> LoomPixelImage? {
        registry.snapshot(named: name)
    }

    static func ghostHandle(named name: String) -> UInt32? {
        guard name.hasPrefix(LoomFlightRecord.ghostPrefix),
              let serial = Int(name.dropFirst(LoomFlightRecord.ghostPrefix.count)),
              let image = registry.snapshot(named: name) else { return nil }
        if let existing = ghostHandles[serial] { return existing }
        let handle = loom_image_create()
        guard handle != 0 else { return nil }
        if loom_image_show(handle, UInt32(image.width), UInt32(image.height), image.pixels, image.pixels.count) {
            ghostHandles[serial] = handle
            return handle
        }
        loom_image_close(handle)
        return nil
    }

    static func standIn(for element: Element, at time: Double) -> DesktopFlightStandIn? {
        let id = ObjectIdentifier(element)
        guard let item = standIns[id] else { return nil }
        if item.element == nil || time >= item.until {
            standIns.removeValue(forKey: id)
            return nil
        }
        return item
    }

    @discardableResult
    static func launch(_ launch: LoomFlightLaunch, in window: DesktopFlightWindow, at time: Double, concealed: Element? = nil) -> Bool {
        cancel(launch.id, in: window, animated: false, at: time)
        guard !reduceMotion(), launch.frame.width > 0, launch.frame.height > 0 else { return false }
        var known: [LoomFlightWeakElement] = []
        for screen in window.screens where screen.runtime.document.hasFlightTargets {
            known += LoomFlightWeakElement.targets(of: launch.id, in: screen.runtime.root)
        }
        let record = registry.launch(launch, in: window, known: known)
        pendingMeta[record.serial] = PendingMeta(expiresAt: time + max(0.05, launch.timeout), concealed: concealed)
        if let concealed {
            concealedElements[ObjectIdentifier(concealed), default: 0] += 1
        }
        return true
    }

    static func cancel(_ id: String, in window: DesktopFlightWindow?, animated: Bool, at time: Double = 0) {
        for record in pending where record.isFlight(id, in: window) {
            drop(record, animated: animated, at: time)
        }
        for landing in landings where landing.record.isFlight(id, in: window) {
            land(landing)
        }
    }

    static func drop(_ record: LoomFlightRecord, animated: Bool, at time: Double) {
        let meta = pendingMeta.removeValue(forKey: record.serial)
        registry.take(record)
        releaseConceal(meta?.concealed)
        if animated, record.launch.parks, let image = record.launch.snapshot {
            let handle = ghostHandles.removeValue(forKey: record.serial) ?? {
                let h = loom_image_create()
                if h != 0, loom_image_show(h, UInt32(image.width), UInt32(image.height), image.pixels, image.pixels.count) { return h }
                if h != 0 { loom_image_close(h) }
                return 0
            }()
            if handle != 0 {
                droppingParks.append(DroppingPark(window: record.window as? DesktopFlightWindow, image: image, handle: handle,
                                                  frame: record.launch.snapshotFrame ?? record.launch.frame,
                                                  cornerRadius: record.launch.cornerRadius, drop: record.launch.drop, start: time))
                return
            }
        }
        closeGhostIfUnused(record.serial)
    }

    static func land(_ landing: DesktopFlightLanding) {
        guard registry.finish(landing) else { return }
        let serial = landing.record.serial
        if !landings.contains(where: { $0.record.serial == serial }) {
            let meta = pendingMeta.removeValue(forKey: serial)
            releaseConceal(meta?.concealed)
            closeGhostIfUnused(serial)
        }
    }

    static func sweep(at time: Double) {
        let expiredPending = pending.filter { (pendingMeta[$0.serial]?.expiresAt ?? .infinity) <= time }
        for record in expiredPending { drop(record, animated: true, at: time) }
        let expiredLandings = landings.filter { $0.expiresAt <= time || $0.element == nil || $0.screen == nil }
        for landing in expiredLandings { land(landing) }
        droppingParks.removeAll { park in
            if time - park.start >= park.drop.span {
                loom_image_close(park.handle)
                return true
            }
            return false
        }
        standIns = standIns.filter { $0.value.element != nil && time < $0.value.until }
    }

    static func nextWake(in window: DesktopFlightWindow, at time: Double) -> Double? {
        var next: Double?
        func note(_ delay: Double) {
            let clamped = max(1.0 / 60, delay)
            next = next.map { min($0, clamped) } ?? clamped
        }
        for record in pending where record.window === window {
            if let exp = pendingMeta[record.serial]?.expiresAt { note(exp - time) }
        }
        for landing in landings where landing.record.window === window {
            note(landing.expiresAt - time)
        }
        if droppingParks.contains(where: { $0.window === window }) { note(1.0 / 60) }
        return next
    }

    static func liftedElements(for screen: Screen) -> Set<ObjectIdentifier> {
        var ids = Set<ObjectIdentifier>()
        for landing in landings where landing.screen === screen {
            if let element = landing.element { ids.insert(ObjectIdentifier(element)) }
        }
        return ids
    }

    static func recordStandIns(for target: Element, record: LoomFlightRecord, arrival: LoomFlightArrival, in screen: Screen, until: Double) {
        target.forEachDescendant { child in
            guard child.kind == .image, !child.style.image.isEmpty else { return }
            let frame = screen.absoluteFrame(child)
            guard let crop = arrival.crop(frame) else { return }
            standIns[ObjectIdentifier(child)] = DesktopFlightStandIn(element: child, ghost: record.ghost, crop: crop, until: until)
        }
    }

    static func paintOverlay(in window: DesktopFlightWindow, at time: Double, on canvas: Canvas, visible: Area) {
        for record in pending where record.window === window && record.launch.parks {
            guard let handle = ghostHandle(named: record.ghost) else { continue }
            let rect = record.launch.snapshotFrame ?? record.launch.frame
            let r = Float(record.launch.cornerRadius)
            let p = canvas.t.apply(rect.origin)
            _ = loom_image_paint(handle, time, Float(p.x), Float(p.y), Float(rect.width), Float(rect.height),
                                 0, 0, 1, 1, r, r, r, r, 0, Float(canvas.alpha))
        }
        for park in droppingParks where park.window === window {
            let elapsed = max(0, time - park.start)
            let opacity = max(0, 1 - elapsed / park.drop.fadeDuration)
            let scale = park.drop.scale == 1 ? 1.0 : 1.0 + (Double(park.drop.scale) - 1.0) * min(1, elapsed / park.drop.duration)
            let w = park.frame.width * CGFloat(scale), h = park.frame.height * CGFloat(scale)
            let x = park.frame.midX - w / 2, y = park.frame.midY - h / 2
            let r = Float(park.cornerRadius * CGFloat(scale))
            let p = canvas.t.apply(CGPoint(x: x, y: y))
            _ = loom_image_paint(park.handle, time, Float(p.x), Float(p.y), Float(w), Float(h),
                                 0, 0, 1, 1, r, r, r, r, 0, Float(canvas.alpha * opacity))
        }
        for landing in landings where landing.record.window === window {
            guard let screen = landing.screen, let element = landing.element,
                  let captured = screen.painter.liftedCaptures[ObjectIdentifier(element)] else { continue }
            let look = screen.painter.look(element)
            screen.painter.draw(element, look, captured.canvas, visible, raised: true)
        }
    }

    static func reset() {
        for record in pending { drop(record, animated: false, at: 0) }
        for landing in landings { land(landing) }
        for park in droppingParks { loom_image_close(park.handle) }
        droppingParks.removeAll()
        for handle in ghostHandles.values { loom_image_close(handle) }
        ghostHandles.removeAll()
        pendingMeta.removeAll()
        concealedElements.removeAll()
        standIns.removeAll()
        reduceMotion = { false }
    }

    private static func releaseConceal(_ element: Element?) {
        guard let element else { return }
        let id = ObjectIdentifier(element)
        if let count = concealedElements[id] {
            if count <= 1 { concealedElements.removeValue(forKey: id) } else { concealedElements[id] = count - 1 }
        }
    }

    private static func closeGhostIfUnused(_ serial: Int) {
        guard !pending.contains(where: { $0.serial == serial }),
              !landings.contains(where: { $0.record.serial == serial }),
              let handle = ghostHandles.removeValue(forKey: serial) else { return }
        loom_image_close(handle)
    }
}

extension Screen {
    var effectiveFlightWindow: DesktopFlightWindow {
        if let parent { return parent.effectiveFlightWindow }
        if let existing = ownFlightWindow { return existing }
        let made = DesktopFlightWindow()
        ownFlightWindow = made
        made.register(self)
        return made
    }

    var effectiveWindowOrigin: CGPoint {
        windowOrigin ?? placement.apply(.zero)
    }

    func toWindow(_ rect: CGRect) -> CGRect {
        let origin = effectiveWindowOrigin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    func toWindow(_ point: CGPoint) -> CGPoint {
        let origin = effectiveWindowOrigin
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    func fromWindow(_ rect: CGRect) -> CGRect {
        let origin = effectiveWindowOrigin
        return rect.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    func fromWindow(_ point: CGPoint) -> CGPoint {
        let origin = effectiveWindowOrigin
        return CGPoint(x: point.x - origin.x, y: point.y - origin.y)
    }

    @discardableResult
    func launchFlight(_ id: String, snapshot: LoomPixelImage? = nil, snapshotFrame: CGRect? = nil,
                      anchors: [String: CGPoint] = [:], parks: Bool = false, timeout: Double = 1,
                      drop: LoomFlightDrop = .fade, conceals: Bool = false) -> Bool {
        guard !reducesMotion, let source = LoomFlightLaunch.source(of: id, in: runtime.root, requiresRendered: false) else { return false }
        let local = absoluteFrame(source)
        guard local.width > 0, local.height > 0 else { return false }
        let scale = max(1, painter.scale)
        let image = snapshot ?? Self.fallbackSnapshot(for: source, size: local.size, scale: scale, palette: painter.palette)
        let win = effectiveFlightWindow
        win.register(self)
        let launch = LoomFlightLaunch(
            id: id,
            frame: toWindow(local),
            cornerRadius: source.style.cornerRadius,
            snapshot: image,
            snapshotFrame: snapshotFrame.map { toWindow($0) },
            anchors: anchors.mapValues { toWindow($0) },
            parks: parks,
            timeout: timeout,
            drop: drop,
            conceals: nil
        )
        return DesktopFlights.launch(launch, in: win, at: clock.now, concealed: conceals ? source : nil)
    }

    func flushFlights(at time: Double) {
        guard DesktopFlights.hasWork else { return }
        DesktopFlights.sweep(at: time)
        guard runtime.document.hasFlightTargets else { return }
        let win = effectiveFlightWindow
        win.register(self)
        let records = DesktopFlights.pending.filter { $0.window === win }
        guard !records.isEmpty else { return }
        let visible = CGRect(origin: .zero, size: size)
        var caught = false
        for record in records {
            let spots = LoomFlightArrival.spots(for: record, in: runtime.root, visible: visible, requiresRenderObject: false) {
                self.absoluteFrame($0)
            }
            guard !spots.isEmpty else { continue }
            catchFlight(record, at: spots, at: time)
            caught = true
        }
        if caught, runtime.hasPendingChanges { relayout() }
    }

    private func catchFlight(_ record: LoomFlightRecord, at spots: [LoomFlightArrival.Spot], at time: Double) {
        DesktopFlights.registry.take(record)
        let launch = record.launch
        let arrival = LoomFlightArrival(
            spots: spots,
            source: fromWindow(launch.frame),
            snapshot: fromWindow(launch.snapshotFrame ?? launch.frame),
            anchors: launch.anchors.mapValues { fromWindow($0) },
            since: time
        )
        for (index, spot) in spots.enumerated() {
            let landing = DesktopFlightLanding(record: record, screen: self, element: spot.element, expiresAt: time + spot.target.hold)
            DesktopFlights.registry.add(landing)
            if let handler = spot.element.flightHandler {
                runtime.perform(action: handler.action, on: handler.element, arguments: [.record(arrival.landing(at: index, of: record))])
            }
            if spot.target.standsIn, launch.snapshot != nil {
                DesktopFlights.recordStandIns(for: spot.element, record: record, arrival: arrival, in: self, until: time + spot.target.hold + launch.timeout)
            }
        }
    }

    private static func fallbackSnapshot(for element: Element, size: CGSize, scale: CGFloat, palette: Palette) -> LoomPixelImage? {
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        let ink = palette.ink(element.style.background, "card")
        let r = UInt8(min(255, max(0, Int((ink.r * 255).rounded()))))
        let g = UInt8(min(255, max(0, Int((ink.g * 255).rounded()))))
        let b = UInt8(min(255, max(0, Int((ink.b * 255).rounded()))))
        let a = UInt8(min(255, max(0, Int((ink.a * 255).rounded()))))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        var i = 0
        while i < pixels.count {
            pixels[i] = r
            pixels[i + 1] = g
            pixels[i + 2] = b
            pixels[i + 3] = a
            i += 4
        }
        return LoomPixelImage(width: w, height: h, bytesPerRow: w * 4, pixels: pixels)
    }
}
