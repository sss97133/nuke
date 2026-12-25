import Foundation

/// One turn at the follow-up queue, taken in slices. iOS can end the charging job at any moment, so
/// each slice is stamped when it starts and leaves the queue when it ends: a cut-off turn loses one slice.
enum IdentityFollowupTurn {
    static let sliceSize = 30
    static let timedSliceSize = 10

    /// With a `timeLimit` slices are smaller and none starts after it; one already running finishes.
    /// Returns how many follow-ups finished. `read` says what completed, what the server refused and whether to stop the turn.
    @MainActor
    static func run(limit: Int, timeLimit: TimeInterval? = nil, clock: () -> Date = { Date() }, mayContinue: () -> Bool, next: (Int) -> [IdentityFollowupSource],
                    read: ([IdentityFollowupSource]) async -> (completed: Set<String>, held: [String: IdentityReadingPass.Hold], stopped: Bool),
                    finish: (_ completed: Set<String>, _ held: [String: IdentityReadingPass.Hold]) -> Void) async -> Int {
        let started = clock(), sliceSize = timeLimit == nil ? Self.sliceSize : timedSliceSize
        var seen = Set<String>(), finished = 0
        while seen.count < limit, mayContinue(), clock().timeIntervalSince(started) < timeLimit ?? .infinity {
            // A short queue hands back photos already tried this turn; they wait for the next one.
            let slice = next(min(sliceSize, limit - seen.count)).filter { seen.insert($0.key).inserted }
            guard !slice.isEmpty else { break }
            let result = await read(slice)
            finish(result.completed, result.held)
            finished += result.completed.count
            if result.stopped { break }
        }
        return finished
    }
}
