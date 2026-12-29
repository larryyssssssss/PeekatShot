import Foundation

/// A decision is made once per capture tick (220 ms), after processing any available frame.
/// Never issue another wheel event while a previous step or an uncertain seam is pending.
struct ScrollCapturePacing {
    enum Input { case joined, unchanged, unmatched, noFrame }
    enum Action: Equatable { case wait, scroll, checkEnd, checkOverlap }

    private var awaitingMotion = false
    private var idleTicks = 0
    private var uncertainTicks = 0
    private(set) var stepDivisor = 5

    mutating func observe(_ input: Input, automatic: Bool) -> Action {
        if input == .joined {
            uncertainTicks = 0
            awaitingMotion = false
            idleTicks = 0
            // Allow one more tick for the tail of a smooth scroll.
            return .wait
        }
        if input == .unmatched || (input == .noFrame && uncertainTicks > 0) {
            uncertainTicks += 1
            stepDivisor = 8
            return uncertainTicks >= 5 ? .checkOverlap : .wait
        }
        uncertainTicks = 0
        guard automatic else { return .wait }
        if awaitingMotion {
            idleTicks += 1
            return idleTicks >= 8 ? .checkEnd : .wait
        }
        awaitingMotion = true
        return .scroll
    }

    mutating func resume() {
        // A failed seam must be resolved before advancing, including after a pause.
        if uncertainTicks > 0 {
            uncertainTicks = 1
        } else {
            awaitingMotion = false
        }
        idleTicks = 0
    }

    mutating func adjustStep(addedPixels: Int, viewportHeight: Int) {
        if addedPixels * 3 > viewportHeight { stepDivisor = 8 }
    }
}
