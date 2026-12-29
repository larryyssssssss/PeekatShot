import Foundation

/// Timeouts use the monotonic clock, independent of frame rate and stitching cost.
struct ScrollCapturePacing {
    enum Input { case joined, unchanged, unmatched, noFrame }
    enum Action: Equatable { case wait, scroll, ready, checkRegion, checkOverlap }

    static let tick: TimeInterval = 0.06
    static let streamFPS: Int32 = 16
    static let quietPeriod: TimeInterval = 0.085
    static let maxSettle: TimeInterval = 0.28
    private var requestedAt: TimeInterval?
    private var uncertainSince: TimeInterval?
    private var hasProgress = false
    private var fraction = 0.25
    private var maxPoints = 210.0

    func stepPoints(height: CGFloat) -> Int32 {
        Int32(max(1, min(maxPoints, height * fraction)))
    }

    mutating func observe(_ input: Input, automatic: Bool,
                          now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Action {
        if input == .joined {
            hasProgress = true
            uncertainSince = nil
            requestedAt = nil
            // Leave a tick for any trailing animation before issuing the next step.
            return .wait
        }
        if input == .unmatched || (input == .noFrame && uncertainSince != nil) {
            let start = uncertainSince ?? now
            uncertainSince = start
            fraction = 0.125
            maxPoints = 100
            return now - start >= 1 ? .checkOverlap : .wait
        }
        uncertainSince = nil
        guard automatic else { return .wait }
        if let requestedAt {
            guard now - requestedAt >= 1.05 else { return .wait }
            return hasProgress ? .ready : .checkRegion
        }
        requestedAt = now
        return .scroll
    }

    mutating func resume(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if uncertainSince != nil { uncertainSince = now }
        requestedAt = nil
    }

    mutating func adjustStep(addedPixels: Int, viewportHeight: Int) {
        // A target may amplify wheel events. Keep roughly two thirds of the page in common.
        let moved = Double(addedPixels) / Double(viewportHeight)
        if moved > 0.40 {
            fraction = max(0.10, fraction * 0.30 / moved)
            maxPoints = max(64, maxPoints * 0.30 / moved)
        } else if moved < 0.30 {
            fraction = min(0.33, fraction + 0.04)
            maxPoints = min(320, maxPoints + 40)
        }
    }
}
