import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

public final class HostSessionBus: DesktopSessionBus {
    private static let lock = NSLock()
    private static var connected: HostSessionBus?

    private let lock = NSLock()
    private var lastID: UInt32 = 0
    private var handlers: [UInt32: (DesktopSessionSignal, @escaping () -> Void) -> Void] = [:]

    private init() {}

    public static func connect() -> HostSessionBus? {
        lock.withLock {
            if let connected { return connected }
            let bus = HostSessionBus()
            connected = bus
            guard loom_session_connect({ kind, id, code, _ in
                HostSessionBus.connected?.receive(kind, id: id, code: code)
            }) else {
                connected = nil
                return nil
            }
            return bus
        }
    }

    public func observe(_ handler: @escaping (DesktopSessionSignal, _ handled: @escaping () -> Void) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            handlers[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handlers[id] = nil } }
    }

    private func nextID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    static func signal(_ kind: UInt32, code: UInt32) -> DesktopSessionSignal? {
        let value = code != 0
        switch kind {
        case 1: return .sleeping(value)
        case 2: return .active(value)
        case 3: return .locked(value)
        case 4: return .screenSaver(value)
        case 5: return .displaysAsleep(value)
        case 6: return .loginServiceLost
        case 7: return .screenSaverServiceLost
        case 8: return .displayServiceLost
        default: return nil
        }
    }

    private func receive(_ kind: UInt32, id: UInt32, code: UInt32) {
        guard let signal = Self.signal(kind, code: code) else { return loom_session_handled(id) }
        let handlers = lock.withLock { Array(self.handlers.values) }
        guard !handlers.isEmpty else { return loom_session_handled(id) }
        let remaining = NSLock()
        var count = handlers.count
        let acknowledgement = Acknowledgement()
        for handler in handlers {
            let once = Acknowledgement()
            handler(signal) {
                guard once.claim() else { return }
                let finished = remaining.withLock {
                    count -= 1
                    return count == 0
                }
                if finished { acknowledgement.finish(id) }
            }
        }
    }
}

private final class Acknowledgement {
    private let lock = NSLock()
    private var finished = false

    func claim() -> Bool {
        lock.withLock {
            defer { finished = true }
            return !finished
        }
    }

    func finish(_ id: UInt32) {
        if claim() { loom_session_handled(id) }
    }
}
