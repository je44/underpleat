import SwiftUI

/// Visual entrance timeline for the lock screen.
struct LockScreenMotion {
    enum Phase {
        case initial, entrance, settled

        var duration: TimeInterval {
            switch self {
            case .initial, .entrance: 0.96
            case .settled: 0
            }
        }
    }

    private static let iconCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.3, y: 0.02),
        endControlPoint: UnitPoint(x: 0.22, y: 1)
    )

    let iconScale: CGFloat
    let iconOffset: CGFloat
    let titleOpacity: Double
    let titleOffset: CGFloat
    let subtitleOpacity: Double
    let fieldOpacity: Double
    let ringOpacity: Double
    let buttonOpacity: Double
    let buttonOffset: CGFloat

    init(phase: Phase, progress: Double) {
        let entry = phase == .initial || phase == .entrance ? progress : 1
        func fade(_ time: Double, from start: Double, over duration: Double) -> Double {
            UnitCurve.easeOut.value(at: min(1, max(0, (time - start) / duration)))
        }

        let seat = Self.iconCurve.value(at: min(1, entry / 0.7))
        iconScale = 1 + 0.3 * (1 - seat)
        iconOffset = 90 * (1 - seat)
        titleOpacity = fade(entry, from: 0.34, over: 0.34)
        titleOffset = 8 * (1 - titleOpacity)
        subtitleOpacity = titleOpacity
        fieldOpacity = fade(entry, from: 0.46, over: 0.31)
        ringOpacity = fade(entry, from: 0.54, over: 0.33)
        buttonOpacity = fade(entry, from: 0.65, over: 0.35)
        buttonOffset = 10 * (1 - buttonOpacity)
    }
}
