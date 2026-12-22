import Foundation
import PlatformLinux
import PlatformServices

public final class LinuxPlatform: PlatformServicing {
    private let base: PlatformServicing
    public let filePanels: PlatformFilePanels
    public let notifications: PlatformNotifications
    public let workspace: PlatformWorkspace
    public let screens: PlatformScreens
    public var accessibility: PlatformAccessibility { base.accessibility }
    public var pasteboard: PlatformPasteboard { base.pasteboard }
    public var cursor: PlatformCursor { base.cursor }
    public var haptics: PlatformHaptics { base.haptics }
    public var sounds: PlatformSounds { base.sounds }
    public var sharing: PlatformSharing { base.sharing }
    public var application: PlatformApplication { base.application }
    public var input: PlatformInput { base.input }
    public var glass: PlatformGlassFactory { base.glass }

    private let session: DesktopSessionEvents?

    init(portal: (PortalBus & PortalWorkspaceBus)?, notifications: DesktopNotificationBus?, monitors: LinuxDisplaySource?, session: DesktopSessionBus? = nil) {
        base = Platform.current
        let workspace: PlatformWorkspace = portal.map { [base] in PortalWorkspace(bus: $0, base: base.workspace) } ?? base.workspace
        let events = session.map { DesktopSessionEvents(bus: $0) }
        self.session = events
        self.workspace = LinuxWorkspace(base: workspace, events: events)
        filePanels = portal.map { PortalFilePanels(bus: $0) } ?? base.filePanels
        self.notifications = notifications.map { DesktopNotificationCenter(bus: $0) } ?? base.notifications
        screens = monitors.map { LinuxScreens(source: $0) } ?? base.screens
    }

    public func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }

    @discardableResult public static func install() -> Bool {
        let portal = HostPortalBus.connect()
        let notifications = HostNotificationBus.connect()
        let monitors = HostMonitors.connect()
        let session = HostSessionBus.connect()
        guard portal != nil || notifications != nil || monitors != nil || session != nil else { return false }
        Platform.install(LinuxPlatform(portal: portal, notifications: notifications, monitors: monitors, session: session))
        return true
    }
}
