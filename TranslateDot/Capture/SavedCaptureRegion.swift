import CoreGraphics

/// Relative display coordinates survive a display moving in the desktop arrangement.
struct SavedCaptureRegion: Equatable {
    let displayID: UInt32
    let localBounds: CGRect

    init(displayID: UInt32, selection: CGRect, screenFrame: CGRect) {
        self.displayID = displayID
        localBounds = selection.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }
    func bounds(in screenFrame: CGRect) -> CGRect? {
        guard localBounds.width >= 4, localBounds.height >= 4,
              CGRect(origin: .zero, size: screenFrame.size).contains(localBounds) else { return nil }
        return localBounds.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
    }
}
