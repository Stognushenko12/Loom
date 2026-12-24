import Foundation

enum LoomHeadlessCapturePolicy {
    static func shouldReadMirror(surfaceShowsFrames: Bool) -> Bool {
        surfaceShowsFrames
    }

    static func shouldAbortForMissingMirror(gpuiEnabled: Bool, hasMirrored: Bool) -> Bool {
        gpuiEnabled && !hasMirrored
    }

    static func shouldRecordMirror(hasMirrored: Bool) -> Bool {
        hasMirrored
    }

    static func canCaptureLayers(supportsMetal: Bool, width: Int, height: Int) -> Bool {
        supportsMetal && width > 0 && height > 0
    }
}
