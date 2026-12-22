import CoreGraphics
import Foundation
@testable import LinuxPortal
import PlatformLinux
import PlatformServices
import XCTest

final class SessionEventsTests: XCTestCase {
    func testBusMessagesBecomeSessionSignals() {
        XCTAssertEqual(HostSessionBus.signal(1, code: 1), .sleeping(true))
        XCTAssertEqual(HostSessionBus.signal(1, code: 0), .sleeping(false))
        XCTAssertEqual(HostSessionBus.signal(2, code: 0), .active(false))
        XCTAssertEqual(HostSessionBus.signal(3, code: 1), .locked(true))
        XCTAssertEqual(HostSessionBus.signal(4, code: 1), .screenSaver(true))
        XCTAssertEqual(HostSessionBus.signal(5, code: 0), .displaysAsleep(false))
        XCTAssertEqual(HostSessionBus.signal(6, code: 0), .loginServiceLost)
        XCTAssertEqual(HostSessionBus.signal(7, code: 0), .screenSaverServiceLost)
        XCTAssertEqual(HostSessionBus.signal(8, code: 0), .displayServiceLost)
        XCTAssertNil(HostSessionBus.signal(0, code: 0))
        XCTAssertNil(HostSessionBus.signal(99, code: 1))
    }

    func testInstalledWorkspaceReportsSessionEvents() throws {
        let mode = ProcessInfo.processInfo.environment["LOOM_SESSION_SMOKE"]
        try XCTSkipUnless(mode == "present")
        XCTAssertTrue(LinuxPlatform.install())
        let workspace = Platform.current.workspace
        XCTAssertTrue(workspace is LinuxWorkspace)
        let expected: [PlatformWorkspaceEvent] = [
            .willSleep, .didWake, .sessionDidResignActive, .sessionDidBecomeActive, .screensDidSleep, .screensDidWake,
            .sessionDidResignActive, .sessionDidBecomeActive,
        ]
        let received = expectation(description: "session events")
        var events: [PlatformWorkspaceEvent] = []
        let lock = NSLock()
        let observations = PlatformWorkspaceEvent.allCases.map { event in
            workspace.observe(event) {
                let count = lock.withLock {
                    events.append(event)
                    return events.count
                }
                if count == expected.count { received.fulfill() }
            }
        }
        let finished = expectation(description: "driver")
        let output = Pipe()
        if let driver = ProcessInfo.processInfo.environment["LOOM_SESSION_DRIVER"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: driver)
            process.standardOutput = output
            process.terminationHandler = { _ in finished.fulfill() }
            try process.run()
        } else {
            finished.fulfill()
        }
        wait(for: [finished, received], timeout: 30)
        let inhibitor = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        print("session smoke: driver \(inhibitor)")
        XCTAssertTrue(inhibitor.contains("inhibitor closed"))
        let result = lock.withLock { events }
        print("session smoke: events \(result)")
        XCTAssertEqual(result, expected)
        withExtendedLifetime(observations) {}
    }

    func testWorkspaceKeepsOpeningThroughThePortalWorkspace() {
        let base = RecordingWorkspace()
        let bus = FakeSessionBus()
        let workspace = LinuxWorkspace(base: base, events: DesktopSessionEvents(bus: bus, deliver: { $0() }))
        let link = URL(string: "https://example.org")!
        XCTAssertTrue(workspace.open(link))
        XCTAssertEqual(base.opened, [link])
        var received: [PlatformWorkspaceEvent] = []
        let observation = workspace.observe(.willSleep) { received.append(.willSleep) }
        bus.emit(.sleeping(true))
        XCTAssertEqual(received, [.willSleep])
        XCTAssertTrue(bus.handled)
        observation.cancel()
        bus.emit(.sleeping(false))
        bus.emit(.sleeping(true))
        XCTAssertEqual(received, [.willSleep])
        XCTAssertEqual(base.observations, 0)
    }

    func testWorkspaceRecyclesThroughDesktopTrash() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("recycle.txt")
        try Data("recycle check".utf8).write(to: file)
        let base = RecordingWorkspace()
        let workspace = LinuxWorkspace(base: base, events: nil)
        var moved: [URL: URL] = [:]
        var failure: Error?
        workspace.recycle([file]) { moved, failure = ($0, $1) }
        XCTAssertNil(failure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let trashed = try XCTUnwrap(moved[file])
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
        XCTAssertEqual(try String(contentsOf: trashed, encoding: .utf8), "recycle check")
        try FileManager.default.removeItem(at: trashed)
    }
}

private final class FakeSessionBus: DesktopSessionBus {
    var handler: ((DesktopSessionSignal, @escaping () -> Void) -> Void)?
    var handled = false

    func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
        self.handler = handler
        return PlatformBlockObservation { [weak self] in self?.handler = nil }
    }

    func emit(_ signal: DesktopSessionSignal) {
        handler?(signal) { [weak self] in self?.handled = true }
    }
}

private final class RecordingWorkspace: PlatformWorkspace {
    var opened: [URL] = []
    var observations = 0

    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    var frontmostApplication: PlatformRunningApplication? { nil }
    @discardableResult func open(_ url: URL) -> Bool {
        opened.append(url)
        return true
    }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    @discardableResult func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> CGImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> CGImage? { nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], CocoaError(.featureUnsupported)) }
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        observations += 1
        return PlatformBlockObservation({})
    }
}
