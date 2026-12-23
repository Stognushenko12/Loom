import CLoomHost
import Foundation
import LoomCore

struct RowPinFollower {
    weak var screen: Screen?
}

final class RowPins {
    private struct Placed {
        weak var element: Element?
        let id: String
        let shift: CGFloat
        let resting: LoomSpanPin
        let top: CGFloat
        let leader: String?
    }

    private struct KeyframeMove {
        let start: Double
        let duration: Double
        let progress: [CGFloat]
        let values: [CGFloat]
        let curve: LoomCurve

        func value(at time: Double) -> CGFloat? {
            let elapsed = time - start
            guard elapsed < duration else { return nil }
            let t = CGFloat(curve.progress(at: max(0, elapsed)))
            guard progress.count >= 2, progress.count == values.count else { return nil }
            if t <= progress[0] { return values[0] }
            for i in 1 ..< progress.count where t <= progress[i] {
                let span = progress[i] - progress[i - 1]
                let step = span > 0 ? (t - progress[i - 1]) / span : 1
                return values[i - 1] + (values[i] - values[i - 1]) * step
            }
            return values.last ?? 0
        }
    }

    private static let parked: CGFloat = -100_000
    private static let rest: TimeInterval = 0.2
    private static let hopDuration: TimeInterval = 0.22

    private weak var screen: Screen?
    private var elements: [(element: Element, spec: LoomRowPinSpec, top: CGFloat)] = []
    private var placed: [ObjectIdentifier: Placed] = [:]
    private var motions: [ObjectIdentifier: KeyframeMove] = [:]
    private var keys: (list: ObjectIdentifier, generation: Int, indices: [Value: Int])?
    private var keysGeneration = 0
    private var held = false
    private var before: (pins: [ObjectIdentifier: Placed], rows: LoomPinRows?, offset: CGFloat, viewport: CGFloat)?
    private var window = LoomRowPinWindow()
    private var announcing = false
    private var floating: [String: Bool] = [:]
    private var distance: CGFloat?
    private var movedAt: Double = 0
    private var moving = false

    init(screen: Screen) { self.screen = screen }

    var hasActiveMotion: Bool { !motions.isEmpty || moving }

    func shift(for element: Element, at time: Double) -> CGFloat? {
        guard element.style.rowPin != .null, screen?.rowPinSource != nil else { return nil }
        let id = ObjectIdentifier(element)
        guard let entry = placed[id] else { return Self.parked }
        if let move = motions[id] {
            if let offset = move.value(at: time) { return entry.shift + offset }
            motions.removeValue(forKey: id)
        }
        return entry.shift
    }

    func didRender(at time: Double) {
        guard let screen else { return }
        collectElements(in: screen.runtime.root)
        let live = Set(elements.map { ObjectIdentifier($0.element) })
        placed = placed.filter { live.contains($0.key) && $0.value.element != nil }
        motions = motions.filter { live.contains($0.key) }
        place(at: time)
    }

    func sourceChanged(at time: Double) {
        placed = [:]
        motions = [:]
        window = LoomRowPinWindow()
        distance = nil
        if moving, let screen {
            moving = false
            tell(screen, moving: false)
        }
        rowsChanged(at: time)
    }

    func rowsChanged(at time: Double) {
        keysGeneration &+= 1
        place(at: time)
    }

    func hold() {
        guard before == nil else { return }
        let source = screen?.rowPinSource, scroll = source?.firstScroll()
        before = (placed, source.flatMap { source in scroll.flatMap { rows(of: $0, in: source) } }, scroll?.scrollOffset.y ?? 0, scroll?.frame.height ?? 0)
        held = true
    }

    func release(duration: Double, at time: Double) {
        let old = before
        held = false
        place(at: time)
        before = nil
        guard let old, duration > 0 else { return }
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        for (element, spec, _) in elements {
            let id = ObjectIdentifier(element), known = old.pins[id]
            guard let end = placed[id],
                  let start = known?.resting ?? old.rows.flatMap({ spec.pin(in: $0, height: end.resting.height, viewport: old.viewport) })?.placed(at: old.offset) else { continue }
            guard let motion = end.resting.release(from: start, previousTop: known?.top, to: end.top) else { continue }
            motions[id] = KeyframeMove(start: time, duration: duration, progress: motion.progress, values: motion.values, curve: curve)
        }
    }

    func scrolled(at time: Double) {
        place(at: time)
        guard let screen, screen.runtime.hasHandler("rowPinScroll"), let scroll = screen.rowPinSource?.firstScroll() else { return }
        let now = scroll.maxScrollOffset - scroll.scrollOffset.y
        defer { distance = now }
        guard let distance, abs(distance - now) > 0.01 else { return }
        movedAt = time
        guard !moving else { return }
        moving = true
        tell(screen, moving: true)
    }

    func nextWake(at time: Double) -> Double? {
        var next: Double?
        if moving {
            let left = movedAt + Self.rest - time
            if left <= 0.001 {
                moving = false
                if let screen { tell(screen, moving: false) }
            } else {
                next = left
            }
        }
        if !motions.isEmpty {
            motions = motions.filter { $0.value.value(at: time) != nil }
            if !motions.isEmpty {
                let step = 1.0 / 60
                next = next.map { min($0, step) } ?? step
            }
        }
        return next
    }

    func place(at time: Double) {
        guard !held, let screen, let source = screen.rowPinSource, let scroll = source.firstScroll(), let rows = rows(of: scroll, in: source) else { return }
        let offset = scroll.scrollOffset.y
        if !announcing, screen.runtime.hasHandler("rowPinRows"),
           let near = window.moved(over: rows, at: offset, viewport: scroll.frame.height) {
            announcing = true
            screen.runtime.handle("rowPinRows", [.int(near.lowerBound), .int(near.upperBound)])
            screen.relayout()
            collectElements(in: screen.runtime.root)
            announcing = false
        }
        if elements.isEmpty {
            collectElements(in: screen.runtime.root)
        }
        let origin = Self.top(of: scroll) + scroll.frame.minY
        let plan = LoomRowPinPlan(elements.map { ($0.spec, $0.element.frame.height) }, rows: rows, viewport: scroll.frame.height)
        let scale = max(1, screen.painter.scale)
        var now: [String: Bool] = [:]
        for (index, item) in plan.items.enumerated() {
            let (element, spec, own) = elements[index]
            let id = ObjectIdentifier(element)
            guard let item else {
                placed.removeValue(forKey: id)
                motions.removeValue(forKey: id)
                continue
            }
            let placement = plan.placement(item, at: offset, scale: scale, glide: [])
            let top = placement.top
            let shift = placement.shift + origin - own - element.frame.minY
            if let away = placement.heldAway { now[spec.id] = away }
            let previous = placed[id]
            let leader = placement.leader.map { elements[$0].spec.id }
            placed[id] = Placed(element: element, id: spec.id, shift: shift, resting: item.pin.placed(at: offset), top: top - offset, leader: leader)
            if before == nil, let previous, let old = previous.leader, let leader, old != leader {
                let distance = previous.top - top + offset
                if abs(distance) > 0.25 {
                    let curve = LoomCurve(kind: .timing("easeOut"), duration: Self.hopDuration, delay: 0)
                    motions[id] = KeyframeMove(start: time, duration: Self.hopDuration, progress: [0, 1], values: [distance, 0], curve: curve)
                }
            }
        }
        report(now, to: screen)
    }

    private func collectElements(in root: Element) {
        elements.removeAll(keepingCapacity: true)
        func note(_ element: Element) {
            guard let spec = LoomRowPinSpec(element.style.rowPin) else { return }
            elements.append((element, spec, Self.top(of: element)))
        }
        note(root)
        root.forEachDescendant(note)
    }

    private func report(_ now: [String: Bool], to screen: Screen) {
        let old = floating
        guard old != now else { return }
        floating = now
        guard screen.runtime.hasHandler("rowPinHeld") else { return }
        for id in old.keys.sorted() where now[id] == nil {
            screen.runtime.handle("rowPinHeld", [.string(id), .bool(false), .bool(false)])
        }
        for (id, away) in now.sorted(by: { $0.key < $1.key }) where old[id] != away {
            screen.runtime.handle("rowPinHeld", [.string(id), .bool(true), .bool(away)])
        }
        if screen.runtime.hasPendingChanges { screen.relayout() }
    }

    private func tell(_ screen: Screen, moving: Bool) {
        screen.runtime.handle("rowPinScroll", [.bool(moving)])
        if screen.runtime.hasPendingChanges { screen.relayout() }
    }

    private func rows(of scroll: Element, in source: Screen) -> LoomPinRows? {
        for list in source.runtime.lazyForEaches {
            guard let (owner, origin) = list.verticalListPlace, owner === scroll, list.offsetsLaidOut else { continue }
            let offsets = list.rowOffsets, heights = list.rowHeightList
            guard offsets.count == list.rowCount, heights.count == list.rowCount else { return nil }
            let id = ObjectIdentifier(list)
            if keys?.list != id || keys?.generation != keysGeneration || keys?.indices.count != list.rowCount {
                let indices = Dictionary(source.runtime.rowKeys(list).enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                keys = (id, keysGeneration, indices)
            }
            return LoomPinRows(offsets: offsets, heights: heights, origin: origin, indices: keys?.indices ?? [:])
        }
        return nil
    }

    private static func top(of element: Element) -> CGFloat {
        var y: CGFloat = 0
        var parent = element.parent
        while let next = parent {
            if !next.kind.isTransparent { y += next.frame.minY }
            parent = next.parent
        }
        return y
    }
}

extension Screen {
    func firstScroll() -> Element? {
        func visit(_ element: Element) -> Element? {
            if element.kind == .scroll { return element }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let scroll = visit(child) { return scroll }
            }
            return nil
        }
        return visit(runtime.root)
    }

    func pinRows(to source: Screen?) {
        guard rowPinSource !== source else { return }
        if let old = rowPinSource {
            old.rowPinFollowers.removeAll { $0.screen == nil || $0.screen === self }
        }
        rowPinSource = source
        if let source {
            let pins = rowPins ?? RowPins(screen: self)
            rowPins = pins
            painter.rowPins = pins
            source.rowPinFollowers.append(RowPinFollower(screen: self))
            pins.sourceChanged(at: clock.now)
        } else {
            rowPins?.sourceChanged(at: clock.now)
            rowPins = nil
            painter.rowPins = nil
        }
    }

    func scroll(_ scroll: Element, by delta: CGFloat) {
        let next = min(max(0, scroll.scrollOffset.y + delta), scroll.maxScrollOffset)
        scroll.scrollOffset.y = next
        scroll.sticksToBottom = next >= scroll.maxScrollOffset - 0.5
        notePinnedRowsScrolled()
    }

    func holdRowPins() { rowPins?.hold() }

    func releaseRowPins(duration: Double = 0) { rowPins?.release(duration: duration, at: clock.now) }

    func notePinnedRowsRendered() {
        guard !rowPinFollowers.isEmpty else { return }
        rowPinFollowers.removeAll { $0.screen == nil }
        for follower in rowPinFollowers {
            guard let target = follower.screen else { continue }
            target.rowPins?.rowsChanged(at: target.clock.now)
        }
    }

    func notePinnedRowsScrolled() {
        guard !rowPinFollowers.isEmpty else { return }
        rowPinFollowers.removeAll { $0.screen == nil }
        for follower in rowPinFollowers {
            guard let target = follower.screen else { continue }
            target.rowPins?.scrolled(at: target.clock.now)
        }
    }
}
