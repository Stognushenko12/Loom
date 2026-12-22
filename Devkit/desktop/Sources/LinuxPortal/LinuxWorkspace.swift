import CoreGraphics
import Foundation
import PlatformLinux
import PlatformServices

final class LinuxWorkspace: PlatformWorkspace {
    private let base: PlatformWorkspace
    private let events: DesktopSessionEvents?
    private let trash = DesktopTrash()

    init(base: PlatformWorkspace, events: DesktopSessionEvents?) {
        self.base = base
        self.events = events
    }

    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { base.runningApplication(processIdentifier: processIdentifier) }
    var frontmostApplication: PlatformRunningApplication? { base.frontmostApplication }
    @discardableResult func open(_ url: URL) -> Bool { base.open(url) }
    func open(_ urls: [URL], withApplicationAt application: URL) { base.open(urls, withApplicationAt: application) }
    @discardableResult func openFile(_ path: String) -> Bool { base.openFile(path) }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { base.setIcon(image, forFile: path) }
    func activateFileViewerSelecting(_ urls: [URL]) { base.activateFileViewerSelecting(urls) }
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { base.urlForApplication(withBundleIdentifier: bundleIdentifier) }
    func urlForApplication(toOpen url: URL) -> URL? { base.urlForApplication(toOpen: url) }
    func iconImage(forFile path: String, pixelSize: CGSize) -> CGImage? { base.iconImage(forFile: path, pixelSize: pixelSize) }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> CGImage? { base.iconImage(forFileExtension: fileExtension, pixelSize: pixelSize) }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { trash.recycle(urls, completion: completion) }
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {
        base.launchApplication(at: url, activates: activates, addsToRecentItems: addsToRecentItems)
    }

    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        events?.observe(event, handler) ?? base.observe(event, handler)
    }
}
