import Foundation

/// Turns individual check results into "went down" / "came back" events.
struct ConnectionTracker {
    enum State { case unknown, up, down }
    enum Event: Equatable { case wentDown, cameBack(after: TimeInterval) }

    private(set) var state: State = .unknown
    private(set) var downSince: Date?
    private var failures = 0
    /// Failed checks in a row needed before an outage is reported.
    let failuresNeeded = 2

    mutating func record(online: Bool, at now: Date) -> Event? {
        if online {
            let since = downSince
            let wasDown = state == .down
            state = .up
            failures = 0
            downSince = nil
            return wasDown ? .cameBack(after: now.timeIntervalSince(since ?? now)) : nil
        }
        guard state != .down else { return nil }
        failures += 1
        if downSince == nil { downSince = now }
        guard failures >= failuresNeeded else { return nil }
        state = .down
        return .wentDown
    }

    /// Forget a half-counted outage, e.g. after the Mac wakes from sleep.
    mutating func resetPendingFailures() {
        guard state != .down else { return }
        failures = 0
        downSince = nil
    }
}

func describe(duration: TimeInterval) -> String {
    let s = max(0, Int(duration.rounded()))
    if s < 60 { return "\(s) sec" }
    if s < 3600 { return "\(s / 60) min \(s % 60) sec" }
    return "\(s / 3600) hr \(s % 3600 / 60) min"
}
