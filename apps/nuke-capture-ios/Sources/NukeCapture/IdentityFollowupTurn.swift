import Foundation

/// One turn at the follow-up queue, taken in slices. iOS can end the charging job at any moment, so
/// each slice is stamped when it starts and leaves the queue when it ends: a cut-off turn loses one slice.
enum IdentityFollowupTurn {
    static let sliceSize = 30
    static let timedSliceSize = 10

    enum End: String { case limit, time, queueEmpty = "queue_empty", notAllowed = "not_allowed", serverStopped = "server_stopped" }

    /// Counts only, for the turn's one log line.
    struct Outcome: Equatable {
        var taken = 0, finished = 0, heldDay = 0, heldSoon = 0
        var seconds: TimeInterval = 0
        var end = End.queueEmpty
    }

    /// With a `timeLimit` slices are smaller and none starts after it. `read` is given the same limit, to stop
    /// between groups inside a slice. A group already being sent always finishes.
    /// `read` says what completed, what the server refused and whether to stop the turn.
    @MainActor
    static func run(limit: Int, timeLimit: TimeInterval? = nil, clock: @escaping () -> Date = { Date() }, mayContinue: () -> Bool, next: (Int) -> [IdentityFollowupSource],
                    read: ([IdentityFollowupSource], _ mayStart: @escaping () -> Bool) async -> (completed: Set<String>, held: [String: IdentityReadingPass.Hold], stopped: Bool),
                    finish: (_ completed: Set<String>, _ held: [String: IdentityReadingPass.Hold]) -> Void) async -> Outcome {
        let started = clock(), sliceSize = timeLimit == nil ? Self.sliceSize : timedSliceSize
        let mayStart = { clock().timeIntervalSince(started) < timeLimit ?? .infinity }
        var seen = Set<String>(), outcome = Outcome()
        while true {
            if seen.count >= limit { outcome.end = .limit; break }
            if !mayContinue() { outcome.end = .notAllowed; break }
            if !mayStart() { outcome.end = .time; break }
            // A short queue hands back photos already tried this turn; they wait for the next one.
            let slice = next(min(sliceSize, limit - seen.count)).filter { seen.insert($0.key).inserted }
            guard !slice.isEmpty else { outcome.end = .queueEmpty; break }
            let result = await read(slice, mayStart)
            finish(result.completed, result.held)
            outcome.finished += result.completed.count
            outcome.heldDay += result.held.values.filter { $0 == .aboutPhoto }.count
            outcome.heldSoon += result.held.values.filter { $0 == .shortRetry }.count
            if result.stopped { outcome.end = mayContinue() ? .serverStopped : .notAllowed; break }
        }
        outcome.taken = seen.count
        outcome.seconds = clock().timeIntervalSince(started)
        return outcome
    }
}
