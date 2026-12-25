import Foundation

/// One turn at the follow-up queue, taken in slices. iOS can end the charging job at any moment, so
/// each slice is stamped when it starts and leaves the queue when it ends: a cut-off turn loses one slice.
enum IdentityFollowupTurn {
    static let sliceSize = 30

    /// Returns how many follow-ups finished. `read` says what completed and whether to stop the turn.
    @MainActor
    static func run(limit: Int, mayContinue: () -> Bool, next: (Int) -> [IdentityFollowupSource],
                    read: ([IdentityFollowupSource]) async -> (completed: Set<String>, stopped: Bool),
                    finish: (Set<String>) -> Void) async -> Int {
        var seen = Set<String>(), finished = 0
        while seen.count < limit, mayContinue() {
            // A short queue hands back photos already tried this turn; they wait for the next one.
            let slice = next(min(sliceSize, limit - seen.count)).filter { seen.insert($0.key).inserted }
            guard !slice.isEmpty else { break }
            let result = await read(slice)
            finish(result.completed)
            finished += result.completed.count
            if result.stopped { break }
        }
        return finished
    }
}
