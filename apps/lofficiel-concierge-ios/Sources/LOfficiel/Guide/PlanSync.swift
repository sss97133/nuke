import Foundation
import Supabase

/// What the account holds about one event: the newest row for it counts.
struct KeptPlan: Codable, Sendable {
    var app = "stbarth"
    let saved: Bool
    let title, venue, day, time: String
    let people: Int?
}

extension SavedDate {
    init(_ id: String, _ plan: KeptPlan) {
        self.id = id
        title = plan.title; venue = plan.venue
        day = plan.day; time = plan.time
        people = plan.people
    }
}

/// Keeps plans with the guest's account, so they come along to a new phone: one row for each
/// event saved or removed. Signed out, nothing is sent. A row that doesn't get through waits
/// here and goes later, in order.
@Observable @MainActor
final class PlanSync {
    static let shared = PlanSync()

    /// Everything planned on this phone has reached the account.
    var kept: Bool { notes.joined.map { !waits($0) } ?? false }

    private struct Row: Codable {
        var id = UUID()
        let user_id: String
        var interaction_type = "save"
        var target_type = "event"
        let target_id: String
        let context: KeptPlan
    }
    private struct Notes: Codable {
        /// The account this phone's plans were last brought together with.
        var joined: String?
        var waiting: [Row] = []
    }
    /// One row this app can't read must not hide the others.
    private struct Found: Decodable {
        let id: String
        let plan: KeptPlan?
        enum CodingKeys: String, CodingKey { case target_id, context }
        init(from decoder: Decoder) throws {
            let row = try decoder.container(keyedBy:CodingKeys.self)
            id = try row.decode(String.self,forKey:.target_id)
            plan = try? row.decode(KeptPlan.self,forKey:.context)
        }
    }

    private static let key = "sbh.guide.account.v1"
    private var notes = Notes()
    @ObservationIgnored private var last: Task<Void,Never>?

    private init() {
        guard GuideStore.live, let raw = UserDefaults.standard.data(forKey:Self.key),
              let earlier = try? JSONDecoder().decode(Notes.self,from:raw) else { return }
        notes = earlier
    }

    private func write() { UserDefaults.standard.set(try? JSONEncoder().encode(notes),forKey:Self.key) }
    private func waits(_ account: String) -> Bool { notes.waiting.contains { $0.user_id == account } }
    private var deleting: Bool { UserDefaults.standard.string(forKey:"account.deletion") != nil }
    /// Nothing more goes to an account that is being deleted.
    private var account: String? { GuideStore.live && !deleting ? ConciergeService.currentUserId : nil }

    /// One thing at a time, so rows arrive in the order they were made.
    @discardableResult
    private func inOrder(_ work: @escaping @MainActor () async -> Void) -> Task<Void,Never> {
        let next = Task { [last] in
            await last?.value
            await work()
        }
        last = next
        return next
    }

    /// An event was saved or removed on this phone.
    func note(_ plan: SavedDate, saved: Bool) {
        guard let account else { return }
        notes.waiting.append(Row(user_id:account,target_id:plan.id,context:KeptPlan(
            saved:saved,title:plan.title,venue:plan.venue,day:plan.day,time:plan.time,people:plan.people)))
        write()
        inOrder { _ = await self.send(account) }
    }

    /// Brings the phone and the account together. Right after signing in, plans from both are
    /// kept; from then on the newest save or removal counts, wherever it was made.
    func match(_ store: GuideStore) async {
        guard GuideStore.live else { return }
        await inOrder { await self.join(store) }.value
    }

    private func join(_ store: GuideStore) async {
        guard let account else {
            notes.joined = nil
            if deleting { notes.waiting = [] }
            return write()
        }
        var found: [Found] = []
        repeat {
            guard await send(account) else { return }
            do { found = try await rows(account,from:IslandDay.shift(store.today,-1)) }
            catch { return Diagnostics.degraded("plans",subject:"account",error) }
            // Something saved meanwhile is newer than what was just read.
        } while waits(account)
        guard self.account == account else { return }
        let newest = Dictionary(found.compactMap { row in row.plan.map { (row.id,$0) } },uniquingKeysWith:{ first, _ in first })
        let joining = notes.joined != account
        notes.joined = account
        write()
        store.take(newest,joining:joining)
    }

    private func rows(_ account: String, from day: String) async throws -> [Found] {
        try await ConciergeService.client.from("user_interactions").select("target_id,context")
            .eq("user_id",value:account).eq("interaction_type",value:"save")
            .eq("context->>app",value:"stbarth").gte("context->>day",value:day)
            .order("created_at",ascending:false).execute().value
    }

    /// False while something still waits.
    private func send(_ account: String) async -> Bool {
        while let row = notes.waiting.first(where:{ $0.user_id == account }) {
            guard self.account == account else { return false }
            do {
                try await ConciergeService.client.from("user_interactions").insert(row).execute()
            } catch let error as PostgrestError where error.code == "23505" {
                // It did arrive last time. Only the answer was lost.
            } catch let error as PostgrestError where ["22","23"].contains(error.code?.prefix(2)) {
                // Refused for what it says: sending it again changes nothing.
                Diagnostics.degraded("plans",subject:row.target_id,error)
            } catch {
                Diagnostics.degraded("plans",subject:row.target_id,error)
                return false
            }
            notes.waiting.removeAll { $0.id == row.id }
            write()
        }
        return true
    }
}
