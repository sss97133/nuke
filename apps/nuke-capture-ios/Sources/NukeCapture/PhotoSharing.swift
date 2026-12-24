// PhotoSharing.swift: whether this phone may send anything from the photo library on its own.
//
// The server holds the choice per person (my_photo_sharing; photo_intake_ways lists the ways). No row = by hand: nothing
// leaves the phone unless the person picked it. Every path that reads the library in order to send (the capture sync, its
// backfill, album names, on-device tags, filing) asks `allowsLibrary()` first. It fails closed: no answer yet is a no.

import Foundation
import Supabase

@MainActor
final class PhotoSharing: ObservableObject {
    static let shared = PhotoSharing(announce: { account in LibraryPhotoGuard.sharingAccount.withLock { $0 = account } })

    struct Reply: Decodable, Equatable {
        let way: String
        let sends_unpicked: Bool
    }

    enum State: Equatable { case unknown, byHand, library }

    /// `unknown` until the server has answered once on this phone. Another account's answer reads as unknown, so a new
    /// person signing in on a shared phone is never routed or sent as the last one.
    var state: State { account != nil && account == currentUser() ? answer : .unknown }
    @Published private var answer: State = .unknown { didSet { announce(answer == .library ? account : nil) } }
    /// Told which account shares its library, or nil, at every change.
    private let announce: (String?) -> Void
    private var account: String?
    private let defaults: UserDefaults
    private let currentUser: () -> String?
    private let fetch: () async throws -> Reply

    init(announce: @escaping (String?) -> Void = { _ in },
         defaults: UserDefaults = .standard,
         currentUser: @escaping () -> String? = { SupabaseService.currentUserId },
         fetch: @escaping () async throws -> Reply = {
             try await SupabaseService.client.rpc("my_photo_sharing").execute().value
         }) {
        self.announce = announce
        self.defaults = defaults
        self.currentUser = currentUser
        self.fetch = fetch
        // The stored answer is known before the first screen is drawn, so the app opens on its own tabs at once. Read
        // later, it drew them under GuestRoot first, then built them again, and every read on open was sent twice.
        _ = adoptAccount()
    }

    private static func key(_ userId: String) -> String { "photoSharing.sendsUnpicked.\(userId)" }

    /// Load what this phone last heard for the signed-in account. Another account's answer never carries over.
    private func adoptAccount() -> String? {
        let user = currentUser()
        if user != account {
            account = user
            let stored = user.flatMap { defaults.object(forKey: Self.key($0)) as? Bool }
            answer = stored.map { $0 ? .library : .byHand } ?? .unknown
        }
        return user
    }

    private var asking: (user: String, task: Task<Void, Never>)?

    /// Ask the server. A failed ask keeps the last answer. Callers that arrive while this account's ask is on its way
    /// (the app opening and coming to the front, several senders at once) wait for that one.
    func refresh() async {
        guard let user = adoptAccount() else { return }
        if let asking, asking.user == user { return await asking.task.value }
        let task = Task { await ask(user) }
        asking = (user, task)
        await task.value
        if asking?.task == task { asking = nil }
    }

    private func ask(_ user: String) async {
        guard let reply = try? await fetch(), currentUser() == user, account == user else { return }
        defaults.set(reply.sends_unpicked, forKey: Self.key(user))
        answer = reply.sends_unpicked ? .library : .byHand
    }

    func allowsLibrary() async -> Bool {
        guard adoptAccount() != nil else { return false }
        if state == .unknown { await refresh() }
        return state == .library
    }
}
