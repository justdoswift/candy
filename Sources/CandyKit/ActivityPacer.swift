import Foundation

/// Paces the running-status label: a step stays on screen for at least
/// `minDwell` seconds before it is replaced, so fast event bursts
/// (等待响应 → 思考 → 运行工具 → 思考下一步) do not flash by unseen.
/// Appearing (run start) and disappearing (run end) are immediate.
public struct ActivityPacer {
    public var minDwell: TimeInterval
    public private(set) var shown: String = ""
    public private(set) var shownSince: Date = .distantPast

    public init(minDwell: TimeInterval = 0.9) {
        self.minDwell = max(0, minDwell)
    }

    /// Feeds the latest activity label at `now`.
    /// Returns the remaining dwell time when the switch has to wait, or nil
    /// when `shown` already reflects the input (switched or unchanged).
    @discardableResult
    public mutating func update(_ target: String, now: Date = Date()) -> TimeInterval? {
        if target == shown { return nil }
        if shown.isEmpty || target.isEmpty {
            shown = target
            shownSince = now
            return nil
        }
        let elapsed = now.timeIntervalSince(shownSince)
        // Small tolerance so a deadline hit exactly is not re-scheduled for
        // a floating-point sliver of a second.
        if elapsed >= minDwell - 0.000_001 {
            shown = target
            shownSince = now
            return nil
        }
        return minDwell - elapsed
    }
}
