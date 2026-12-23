@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class RowPinsTests: XCTestCase {
    private func pair(_ pins: String, rows: Int = 40, size: CGSize = CGSize(width: 200, height: 300)) throws -> (list: Screen, pins: Screen, scroll: Element) {
        let list = try Screen(document: try LoomCompiler.compile("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row { Rect().frame(height: 50).fillWidth() }.rowHeight(50)
            }
        }.fillWidth().fillHeight()
        """), title: "", size: size, state: ["rows": .list((0 ..< rows).map { .int($0) })])
        let overlay = try Screen(document: try LoomCompiler.compile(pins), title: "", size: size, state: [:])
        list.relayout()
        overlay.relayout()
        overlay.pinRows(to: list)
        return (list, overlay, try XCTUnwrap(list.firstScroll()))
    }

    private func y(_ id: String, in screen: Screen) throws -> CGFloat {
        let element = try XCTUnwrap(screen.element(withId: id))
        let shift = screen.rowPins?.shift(for: element, at: screen.clock.now) ?? 0
        return element.frame.minY + shift
    }

    private func scroll(_ screen: Screen, _ scroll: Element, to offset: CGFloat) {
        screen.scroll(scroll, by: offset - scroll.scrollOffset.y)
    }

    private let headers = """
    state held = []
    on rowPinHeld(id, value) { held = value ? held + [id] : filter(held, other => other != id) }
    ZStack(alignment: .topLeading) {
        for day in range(4) key day {
            Rect().frame(height: 20).fillWidth().onTap { emit("day", day) }.rowPin(id: "d\\(day)", from: day * 10, to: day * 10 + 9, line: 8).id("d\\(day)")
        }
    }.fillWidth().fillHeight()
    """

    func testTableOffsetsMatchLoomUI() throws {
        let (list, pins, scroll) = try pair(headers)
        let expected: [(offset: CGFloat, first: CGFloat, second: CGFloat)] = [
            (0, 8, 500),
            (430, 8, 70),
            (480, 0, 20),
            (700, -220, 8),
        ]
        for row in expected {
            self.scroll(list, scroll, to: row.offset)
            XCTAssertEqual(try y("d0", in: pins), row.first, "offset \(row.offset) first")
            XCTAssertEqual(try y("d1", in: pins), row.second, "offset \(row.offset) second")
        }
        XCTAssertEqual(pins.runtime.value(of: "held"), .list([.string("d1")]))
    }

    func testBottomEdgeTwoLevelsAndOpenRun() throws {
        let (list, pins, scroll) = try pair("""
        ZStack(alignment: .topLeading) {
            Rect().frame(height: 20).fillWidth().rowPin(id: "d0", from: 0, to: 9, line: 8, level: 0).id("d0")
            Rect().frame(height: 20).fillWidth().rowPin(id: "sub", from: 0, to: 9, line: 8, level: 1).id("sub")
            Rect().frame(height: 24).fillWidth().rowPin(id: "bot", from: 0, to: 9, line: 10, edge: .bottom).id("bot")
            Rect().frame(height: 20).fillWidth().rowPin(id: "tail", from: 30, until: null, line: 8).id("tail")
        }.fillWidth().fillHeight()
        """)
        self.scroll(list, scroll, to: 0)
        XCTAssertEqual(try y("d0", in: pins), 8)
        XCTAssertEqual(try y("sub", in: pins), 28)
        XCTAssertEqual(try y("bot", in: pins), 266)
        XCTAssertEqual(try y("tail", in: pins), 1500)

        self.scroll(list, scroll, to: 1600)
        XCTAssertEqual(try y("tail", in: pins), 8)
    }

    func testMissingRowsStayOutOfSight() throws {
        let (list, pins, scroll) = try pair("""
        ZStack(alignment: .topLeading) {
            Rect().frame(height: 20).fillWidth().rowPin(id: "missing", from: 999, line: 8).id("missing")
        }.fillWidth().fillHeight()
        """)
        self.scroll(list, scroll, to: 0)
        XCTAssertLessThan(try y("missing", in: pins), -50_000)
    }

    func testHandlersFireWithExpectedValuesAndOrder() throws {
        let (list, pins, scroll) = try pair("""
        state events = []
        on rowPinRows(first, last) { events = events + ["rows:" + str(first) + "-" + str(last)] }
        on rowPinHeld(id, held, away) { events = events + ["held:" + id + ":" + str(held) + ":" + str(away)] }
        on rowPinScroll(moving) { events = events + ["scroll:" + str(moving)] }
        ZStack(alignment: .topLeading) {
            for day in range(4) key day {
                Rect().frame(height: 20).fillWidth().rowPin(id: "d\\(day)", from: day * 10, to: day * 10 + 9, line: 8).id("d\\(day)")
            }
        }.fillWidth().fillHeight()
        """)
        pins.clock.advance(to: 1.0, resumingFrames: false)
        self.scroll(list, scroll, to: 0)
        self.scroll(list, scroll, to: 50)
        XCTAssertNotNil(pins.rowPins?.nextWake(at: 1.05))
        XCTAssertNil(pins.rowPins?.nextWake(at: 1.25))
        let events = pins.runtime.value(of: "events")?.asList?.compactMap(\.asString) ?? []
        XCTAssertTrue(events.contains { $0.hasPrefix("rows:0-") })
        XCTAssertTrue(events.contains("held:d0:true:true"))
        XCTAssertEqual(events.filter { $0.hasPrefix("scroll:") }, ["scroll:true", "scroll:false"])
    }

    func testHoldAndReleaseTravelsWithRowsAndHitTestsAtPinnedPosition() throws {
        let (list, pins, scroll) = try pair(headers)
        pins.clock.advance(to: 10.0, resumingFrames: false)
        self.scroll(list, scroll, to: 0)
        XCTAssertEqual(try y("d1", in: pins), 500)

        pins.holdRowPins()
        list.runtime.set("rows", .list((-2 ..< 40).map { .int($0) }))
        list.relayout()
        list.notePinnedRowsRendered()
        XCTAssertEqual(try y("d1", in: pins), 500)

        pins.releaseRowPins(duration: 0.2)
        XCTAssertNotNil(pins.rowPins?.nextWake(at: 10.05))
        let d1 = try XCTUnwrap(pins.element(withId: "d1"))
        let mid = d1.frame.minY + (pins.rowPins?.shift(for: d1, at: 10.1) ?? 0)
        XCTAssertGreaterThan(mid, 500)
        XCTAssertLessThan(mid, 600)

        XCTAssertNil(pins.rowPins?.nextWake(at: 10.25))
        pins.clock.advance(to: 10.25, resumingFrames: false)
        XCTAssertEqual(try y("d1", in: pins), 600)

        self.scroll(list, scroll, to: 700)
        pins.painter.time = pins.clock.now
        XCTAssertEqual(pins.hit(CGPoint(x: 50, y: 15), Screen.interactive)?.element.style.id, "d1")
        XCTAssertNil(pins.hit(CGPoint(x: 50, y: 60), Screen.interactive))
    }

    func testListWithoutPinsDoesNoExtraWork() throws {
        let list = try Screen(document: try LoomCompiler.compile("""
        ScrollView {
            List(spacing: 0) {
                for row in range(10) key row { Rect().frame(height: 50).fillWidth() }.rowHeight(50)
            }
        }.fillWidth().fillHeight()
        """), title: "", size: CGSize(width: 200, height: 300), state: [:])
        list.relayout()
        XCTAssertNil(list.rowPins)
        XCTAssertTrue(list.rowPinFollowers.isEmpty)
        XCTAssertNil(list.painter.rowPins)
    }
}
