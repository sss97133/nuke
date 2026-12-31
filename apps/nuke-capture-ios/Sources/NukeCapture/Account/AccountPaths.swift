// AccountPaths.swift: the ways into an account (a car, an auction name, photos, an assistant), what is there on each, and
// the one question to ask next. The server keeps the list, the order, the words and every state. The phone draws it and
// sends what the person answers.
//   my_account_paths()                                        the list and `next`
//   pass_account_path(p_path)                                 "skip"; answers with the new list
//   find_auction_name(p_text)                                 the stored names that match, and what stands under each
//   request_external_identity_claim(p_platform, p_handle)     a name is theirs: it waits until that is proven
//   withdraw_external_identity_claim(p_external_identity_id)  takes that back

import Foundation
import Supabase

struct AccountPaths: Decodable {
    private let paths: LossyList<AccountWay>
    let next: String?

    var ways: [AccountWay] { paths.items }
    func way(_ path: String) -> AccountWay? { ways.first { $0.path == path } }
    /// Their own cars, newest first.
    var cars: [AccountWay.Held] { way(AccountWay.Kind.car.rawValue)?.held ?? [] }
    /// The one to ask now. A way this version can't take an answer for is not asked about.
    var asked: AccountWay? { ways.first { $0.path == next && $0.kind != nil } }
}

struct AccountWay: Decodable, Identifiable {
    /// The ways this version can take an answer for.
    enum Kind: String { case car, auctionName = "auction_name", photos, assistant }

    /// One thing that came in by this way: a car, a name, an assistant, a shop.
    struct Held: Decodable, Identifiable, Hashable {
        let id: String
        let name: String?
        let detail: String?
        let state: String?

        /// Nil when it simply works: that needs no word.
        var word: String? {
            switch state {
            case "waiting": return "Waiting"
            case "ended": return "Ran out"
            case "refused": return "Not accepted"
            case "left": return "Left"
            default: return nil
            }
        }
    }

    let path: String
    let state: String
    let name: String?
    let asks: String?
    let gives: String?
    let count: Int?
    let counts: String?
    let open: Bool?
    private let has: LossyList<Held>?

    var id: String { path }
    var kind: Kind? { Kind(rawValue: path) }
    var held: [Held] { has?.items ?? [] }
    var title: String { NukeDisplay.text(name) ?? path }
    /// Nobody can answer a closed way yet: it is shown for what it has, and asks for nothing.
    var takesAnswers: Bool { kind != nil && open != false }

    /// "5 cars", "1 photo". The server names what it counts, in the plural.
    var amount: String? {
        guard let count, count > 0, let counts = NukeDisplay.text(counts) else { return nil }
        return NukeDisplay.count(count, counts.hasSuffix("s") ? String(counts.dropLast()) : counts, counts)
    }

    /// What its settings row says on the right.
    var status: String {
        switch state {
        case "on":
            let names = held.filter { $0.word == nil }.compactMap { NukeDisplay.text($0.name) }
            return (kind == .car || names.isEmpty ? amount : names.joined(separator: ", ")) ?? "On"
        case "waiting": return "Waiting"
        case "stopped": return "Ran out"
        case "passed": return "Skipped"
        default: return "None yet"
        }
    }
}

extension AccountWay {
    /// The assistants to connect here. When one's access ran out, that one.
    func offered(_ read: MyAgents?) -> [MyAgent] {
        let open = (read?.agents ?? []).filter { !$0.isConnected && $0.connect != nil }
        let lost = Set(held.filter { $0.state == "ended" }.compactMap(\.name))
        let again = open.filter { lost.contains($0.name) }
        return state == "stopped" && !again.isEmpty ? again : open
    }
}

struct AuctionNames: Decodable {
    private let names: LossyList<AuctionName>
    var found: [AuctionName] { names.items }
}

/// A name stored at an auction house, with what stands under it.
struct AuctionName: Decodable, Identifiable, Hashable {
    let id: String
    let house: String
    let house_name: String?
    let handle: String
    let listed: Int?
    let won: Int?
    let posts: Int?
    /// More posts than were counted.
    let more: Bool?
    /// claimed, proven or refused; nil when this account hasn't said it is theirs.
    let yours: String?
    /// Proven to be another account's.
    let taken: Bool?

    /// Nil when it can still be claimed.
    var word: String? {
        switch yours {
        case "claimed": return "Waiting"
        case "proven": return "Yours"
        case "refused": return "Not accepted"
        default: return taken == true ? "Taken" : nil
        }
    }

    /// "Bring a Trailer · 2 listed · 1 won · 4 bids and comments". A zero is left out.
    var record: String {
        func some(_ n: Int?, _ words: (Int) -> String) -> String? { n.flatMap { $0 > 0 ? words($0) : nil } }
        let parts = [NukeDisplay.text(house_name) ?? house,
                     some(listed) { "\($0.formatted()) listed" },
                     some(won) { "\($0.formatted()) won" },
                     some(posts) { more == true ? "\($0.formatted())+ bids and comments" : NukeDisplay.count($0, "bid or comment", "bids and comments") }]
        return NukeDisplay.joined(parts) ?? house
    }
}

// MARK: Reading and answering

enum AccountPathReaders {
    /// Every signed-in account may call these, so a refusal is never about permission: the session couldn't be renewed.
    private static func call<T: Decodable>(_ name: String, _ fetch: () async throws -> Data) async -> JobLoad<T> {
        let answer: JobLoad<T> = await JobReaders.call(name, fetch)
        if case .refused(let why) = answer { return .refused(MyAgentReaders.refused(why)) }
        return answer
    }

    static func paths() async -> JobLoad<AccountPaths> {
        await call("my_account_paths") { try await SupabaseService.client.rpc("my_account_paths").execute().data }
    }

    static func skip(_ way: AccountWay) async -> JobLoad<AccountPaths> {
        await call("pass_account_path") {
            try await SupabaseService.client.rpc("pass_account_path", params: ["p_path": way.path]).execute().data
        }
    }

    static func names(_ text: String) async -> JobLoad<AuctionNames> {
        await call("find_auction_name") {
            try await SupabaseService.client.rpc("find_auction_name", params: ["p_text": text]).execute().data
        }
    }

    /// Answers with the claim's id.
    static func claim(_ name: AuctionName) async -> JobLoad<String> {
        await call("request_external_identity_claim") {
            try await SupabaseService.client
                .rpc("request_external_identity_claim", params: ["p_platform": name.house, "p_handle": name.handle]).execute().data
        }
    }

    static func withdraw(_ id: String) async -> JobLoad<Bool> {
        await call("withdraw_external_identity_claim") {
            try await SupabaseService.client
                .rpc("withdraw_external_identity_claim", params: ["p_external_identity_id": id]).execute().data
        }
    }
}

/// The signed-in account's list, one copy for the profile and the account sheet, so an answer on one moves the other.
@MainActor final class AccountSetup: ObservableObject {
    static let shared = AccountSetup()

    @Published private var paths: AccountPaths?
    /// Why the last read didn't come. A list already on screen stays.
    @Published private(set) var refusal: JobRefusal?
    private var account: String?
    /// Requests are numbered: one that comes back after a later one was drawn is old and is dropped.
    private var sent = 0, drawn = 0
    private let currentUser: () -> String?

    init(currentUser: @escaping () -> String? = { SupabaseService.currentUserId }) { self.currentUser = currentUser }

    /// Something was asked and has not been drawn yet.
    var isWaiting: Bool { sent > drawn }

    /// Nil until the server answers and where it has no such reader (nothing is drawn then), and never another account's.
    func paths(for userId: String) -> AccountPaths? { account == userId.lowercased() ? paths : nil }

    func load() async { await take { await AccountPathReaders.paths() } }
    func skip(_ way: AccountWay) async { await take { await AccountPathReaders.skip(way) } }

    func take(_ ask: () async -> JobLoad<AccountPaths>) async {
        let me = currentUser()?.lowercased()
        if me != account { paths = nil; refusal = nil; account = me }
        guard me != nil else { return }
        sent += 1
        let mine = sent
        let answer = await ask()
        guard currentUser()?.lowercased() == me, mine > drawn else { return }
        drawn = mine
        switch answer {
        case .loaded(let now): paths = now; refusal = nil
        case .refused(let why) where why.kind == .readerPending: paths = nil; refusal = nil
        case .refused(let why): refusal = why
        case .loading: break
        }
    }
}
