import Foundation

enum PowerSource { case plugged, battery, lowPower }

/// Decides how long to wait between checks, trading speed for battery life.
enum CheckSchedule {
    /// The longest wait `delay` returns. History treats longer gaps as time not checked.
    static let longest: TimeInterval = 60

    static func delay(state: ConnectionTracker.State, lastCheckFailed: Bool, hasNetwork: Bool,
                      downFor: TimeInterval, power: PowerSource) -> TimeInterval {
        if state == .down {
            // Without a network there is nothing to try. macOS reports when one returns, which triggers a check.
            if !hasNetwork { return longest }
            return downFor < 120 ? 5 : 15
        }
        if lastCheckFailed { return 3 } // confirm quickly
        switch power {
        case .plugged: return 10
        case .battery: return 20
        case .lowPower: return 30
        }
    }
}
