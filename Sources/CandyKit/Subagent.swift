import Foundation

/// One subagent the agent delegated to (kiwi emits subagent.start /
/// subagent.end). Shown above the composer like the background-job panel.
public struct SubagentRun: Sendable, Equatable {
    public var id: String
    /// Role name: quick / worker / reviewer / oracle / subagent.
    public var agent: String
    /// Short preview of the delegated task.
    public var prompt: String
    /// running | done | failed
    public var state: String
    public var durationMs: Int?
    /// Failure reason from subagent.end (nil while running or on success).
    public var error: String?

    public init(id: String, agent: String, prompt: String, state: String, durationMs: Int? = nil, error: String? = nil) {
        self.id = id
        self.agent = agent
        self.prompt = prompt
        self.state = state
        self.durationMs = durationMs
        self.error = error
    }
}

/// Drops subagents that finished more than `grace` seconds ago, so the panel
/// closes itself once everything is done instead of listing finished runs
/// forever. `finishedAt` is stamped per id the first time a run is seen
/// finished and cleared while it is still running.
public enum SubagentReconciler {
    public static func step(runs: [SubagentRun], finishedAt: inout [String: Date], now: Date, grace: TimeInterval) -> [SubagentRun] {
        var out: [SubagentRun] = []
        for run in runs {
            if run.state == "running" {
                finishedAt.removeValue(forKey: run.id)
                out.append(run)
                continue
            }
            let t = finishedAt[run.id] ?? now
            if now.timeIntervalSince(t) >= grace {
                finishedAt.removeValue(forKey: run.id)
                continue
            }
            finishedAt[run.id] = t
            out.append(run)
        }
        return out
    }
}
