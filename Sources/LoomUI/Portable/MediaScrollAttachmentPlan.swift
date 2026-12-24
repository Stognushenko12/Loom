import Foundation

enum LoomMediaScrollAttachmentPlan {
    static func usesContainerCoordinateSpace(containerHasSuperlayer: Bool) -> Bool {
        containerHasSuperlayer
    }

    static func needsMirrorDocumentUpdate(sameDocument: Bool) -> Bool {
        !sameDocument
    }

    static func needsOverlayAttachment(overlayInDocument: Bool) -> Bool {
        !overlayInDocument
    }
}
