@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class FlightTests: XCTestCase {
    override func setUp() {
        DesktopFlights.reset()
    }

    override func tearDown() {
        DesktopFlights.reset()
    }

    private let composer = """
    ZStack(alignment: .topLeading) {
        Rect().fill(.accent).cornerRadius(12).frame(width: 200, height: 40).margin(leading: 20, top: 10).flightSource("send").id("field")
    }.frame(width: 400, height: 60)
    """

    private let history = """
    state rows = [1]
    state got = []
    VStack(alignment: .leading, spacing: 10) {
        for k in rows key k {
            Rect().fill(.card).frame(width: 120 + k * 10, height: 30).margin(leading: 200)
                .flightTarget("send", hold: 0.2)
                .onFlight { got = got + [mergeRecord(landing, ["k": k])] }
                .id("row\\(k)")
        }
    }.frame(width: 400, height: 300, alignment: .topLeading)
    """

    private func screen(_ source: String, origin: CGPoint, size: CGSize, in window: DesktopFlightWindow) throws -> Screen {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let s = try Screen(document: doc, title: "", size: size, state: [:])
        s.ownFlightWindow = window
        s.windowOrigin = origin
        window.register(s)
        s.relayout()
        return s
    }

    private func landings(_ screen: Screen) -> [LoomRecord] {
        guard case let .list(items)? = screen.runtime.value(of: "got") else { return [] }
        return items.compactMap { if case let .record(r) = $0 { return r } else { return nil } }
    }

    func testNewTargetInAnotherDocumentCatchesTheFlightWithSourceGeometry() throws {
        let window = DesktopFlightWindow()
        let list = try screen(history, origin: CGPoint(x: 0, y: 100), size: CGSize(width: 400, height: 300), in: window)
        let input = try screen(composer, origin: CGPoint(x: 0, y: 0), size: CGSize(width: 400, height: 60), in: window)

        input.clock.advance(to: 1.0, resumingFrames: false)
        list.clock.advance(to: 1.0, resumingFrames: false)

        XCTAssertTrue(input.launchFlight("send", anchors: ["text": CGPoint(x: 30, y: 35)]))
        XCTAssertTrue(DesktopFlights.isPending("send", in: window))

        list.flushFlights(at: 1.0)
        XCTAssertTrue(landings(list).isEmpty)

        list.runtime.set("rows", .list([.int(1), .int(2)]))
        list.relayout()
        list.flushFlights(at: 1.05)

        let got = landings(list)
        XCTAssertEqual(got.count, 1)
        let landing = try XCTUnwrap(got.first)
        XCTAssertEqual(landing["k"]?.asInt, 2)
        let row = try XCTUnwrap(list.element(withId: "row2"))
        let rowFrame = list.absoluteFrame(row)
        let sourceInList = list.fromWindow(input.toWindow(CGRect(x: 20, y: 10, width: 200, height: 40)))
        XCTAssertEqual(landing["x"]?.asDouble ?? .nan, Double(sourceInList.minX - rowFrame.minX), accuracy: 0.01)
        XCTAssertEqual(landing["y"]?.asDouble ?? .nan, Double(sourceInList.minY - rowFrame.minY), accuracy: 0.01)
        XCTAssertEqual(landing["w"]?.asDouble, 200)
        XCTAssertEqual(landing["h"]?.asDouble, 40)
        XCTAssertEqual(landing["r"]?.asDouble, 12)
        XCTAssertEqual(landing["tw"]?.asDouble, Double(rowFrame.width))
        XCTAssertEqual(landing["th"]?.asDouble, Double(rowFrame.height))
        XCTAssertEqual(landing["count"]?.asInt, 1)
        XCTAssertEqual(landing["index"]?.asInt, 0)
        XCTAssertEqual(landing["id"]?.asString, "send")
        XCTAssertEqual(landing["since"]?.asDouble, 1.05)
        let ghost = try XCTUnwrap(landing["ghost"]?.asString)
        XCTAssertNotNil(DesktopFlights.ghost(named: ghost))
        if case let .record(anchors)? = landing["anchors"], case let .record(text)? = anchors["text"] {
            XCTAssertEqual(text["x"]?.asDouble ?? .nan, Double(30 + input.effectiveWindowOrigin.x - list.effectiveWindowOrigin.x) - Double(rowFrame.minX), accuracy: 0.01)
        } else {
            XCTFail("anchors missing")
        }

        XCTAssertFalse(DesktopFlights.isPending("send", in: window))
        XCTAssertTrue(DesktopFlights.isLanding("send", in: window))
        XCTAssertTrue(DesktopFlights.liftedElements(for: list).contains(ObjectIdentifier(row)))

        DesktopFlights.sweep(at: 1.3)
        XCTAssertFalse(DesktopFlights.isActive("send", in: window))
        XCTAssertTrue(DesktopFlights.liftedElements(for: list).isEmpty)
        XCTAssertNil(DesktopFlights.ghost(named: ghost))
    }

    func testAllNewTargetsOfOneUpdateShareTheFlight() throws {
        let window = DesktopFlightWindow()
        let list = try screen(history, origin: CGPoint(x: 0, y: 100), size: CGSize(width: 400, height: 300), in: window)
        let input = try screen(composer, origin: CGPoint(x: 0, y: 0), size: CGSize(width: 400, height: 60), in: window)

        XCTAssertTrue(input.launchFlight("send"))
        list.runtime.set("rows", .list([.int(1), .int(2), .int(3)]))
        list.relayout()
        list.flushFlights(at: 0.1)

        let got = landings(list)
        XCTAssertEqual(got.map { $0["k"]?.asInt }, [2, 3])
        XCTAssertEqual(got.map { $0["count"]?.asInt }, [2, 2])
        XCTAssertEqual(got.map { $0["index"]?.asInt }, [0, 1])
        let first = try XCTUnwrap(got.first)
        if case let .record(union)? = first["union"] {
            XCTAssertEqual(union["h"]?.asDouble, 70)
            XCTAssertEqual(union["y"]?.asDouble, 0)
        } else {
            XCTFail("union missing")
        }
    }

    func testContentRectAndStandInWorkAsDocumented() throws {
        let window = DesktopFlightWindow()
        let targetDoc = """
        state show = false
        state got = []
        ZStack(alignment: .topLeading) {
            if show {
                ZStack(alignment: .topLeading) {
                    Image("missing.png").frame(width: 80, height: 60).margin(leading: 10, top: 5).id("pic")
                }.frame(width: 120, height: 80)
                    .flightTarget("send", hold: 0.3, content: [10, 5, 80, 60], standIn: true)
                    .onFlight { got = got + [landing] }
                    .id("card")
            }
        }.frame(width: 400, height: 300)
        """
        let list = try screen(targetDoc, origin: CGPoint(x: 0, y: 100), size: CGSize(width: 400, height: 300), in: window)
        let input = try screen(composer, origin: CGPoint(x: 0, y: 0), size: CGSize(width: 400, height: 60), in: window)

        input.clock.advance(to: 2.0, resumingFrames: false)
        XCTAssertTrue(input.launchFlight("send", timeout: 1.0))
        list.runtime.set("show", .bool(true))
        list.relayout()
        list.flushFlights(at: 2.05)

        let landing = try XCTUnwrap(landings(list).first)
        if case let .record(content)? = landing["content"] {
            XCTAssertEqual(content["x"]?.asDouble, 10)
            XCTAssertEqual(content["y"]?.asDouble, 5)
            XCTAssertEqual(content["w"]?.asDouble, 80)
            XCTAssertEqual(content["h"]?.asDouble, 60)
        } else {
            XCTFail("content missing")
        }
        let pic = try XCTUnwrap(list.element(withId: "pic"))
        let standIn = try XCTUnwrap(DesktopFlights.standIn(for: pic, at: 2.1))
        XCTAssertEqual(standIn.crop, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertNil(DesktopFlights.standIn(for: pic, at: 3.5))
    }

    func testUncaughtFlightDropsAfterTimeoutAndLeavesNothingBehind() throws {
        let window = DesktopFlightWindow()
        let input = try screen(composer, origin: CGPoint(x: 0, y: 0), size: CGSize(width: 400, height: 60), in: window)
        input.clock.advance(to: 5.0, resumingFrames: false)

        XCTAssertTrue(input.launchFlight("send", parks: true, timeout: 0.1, conceals: true))
        let source = try XCTUnwrap(input.element(withId: "field"))
        XCTAssertTrue(DesktopFlights.isPending("send", in: window))
        XCTAssertTrue(DesktopFlights.isConcealed(source))
        XCTAssertNotNil(DesktopFlights.nextWake(in: window, at: 5.05))

        DesktopFlights.sweep(at: 5.15)
        XCTAssertFalse(DesktopFlights.isPending("send", in: window))
        XCTAssertFalse(DesktopFlights.isConcealed(source))

        DesktopFlights.sweep(at: 5.5)
        XCTAssertFalse(DesktopFlights.hasWork)
        XCTAssertNil(DesktopFlights.nextWake(in: window, at: 5.5))
    }

    func testCancelAndReduceMotionAndMissingSource() throws {
        let window = DesktopFlightWindow()
        let input = try screen(composer, origin: CGPoint(x: 0, y: 0), size: CGSize(width: 400, height: 60), in: window)
        XCTAssertTrue(input.launchFlight("send"))
        DesktopFlights.cancel("send", in: window, animated: false)
        XCTAssertFalse(DesktopFlights.isActive("send", in: window))
        DesktopFlights.reduceMotion = { true }
        XCTAssertFalse(input.launchFlight("send"))
        DesktopFlights.reduceMotion = { false }
        XCTAssertFalse(input.launchFlight("missing"))
        XCTAssertFalse(DesktopFlights.hasWork)
    }
}
