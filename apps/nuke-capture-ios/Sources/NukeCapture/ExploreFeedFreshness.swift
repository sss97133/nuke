// ExploreFeedFreshness.swift — Browse's "new" rule, kept pure so the tests can lock it.
//
// "New" means a vehicle newly ingested into the ledger that this person has never been
// shown, judged by ingest timestamps and listing ids. It is not auction recency (ends_at)
// and not a reshuffle of cards already seen.
//
// Ingest stamps already on the existing reads (no new RPC on this PR):
//   • live:        market_pulse_live.listed_at     = vehicles.created_at
//   • classified:  classified_ask_board.first_seen_at = vehicle_events.created_at
// Classified listed_at is least(posted_at, first seen) and is not used here.
//
// Shown ids are kept on the phone, one file per signed-in user (or "signed-out").
// A server feed_impressions table is proposed in the PR, not applied.

import Foundation

/// One card the person has already been shown, with the ingest stamp it carried at the time.
struct ExploreFeedImpressionRecord: Codable, Equatable {
    var id: String
    var ingestedAt: Date?
    var shownAt: Date
}

/// The on-device set of shown Browse cards for one account, plus the ingest cursor
/// (the newest ingest stamp among cards this person has been shown).
struct ExploreFeedImpressions: Equatable {
    var userKey: String
    private(set) var records: [ExploreFeedImpressionRecord]

    static let cap = 20_000
    static let signedOutKey = "signed-out"
    static let filePrefix = "explore-feed-impressions-"

    var shownIds: Set<String> { Set(records.map(\.id)) }

    /// Revisit is a temporary view. Do not clear the first-show clock,
    /// preference file or unseen cursor to find something again.
    func excludedIDs(includingShown: Bool) -> Set<String> {
        includingShown ? [] : shownIds
    }

    /// The newest ledger ingest time of a card this person has already been shown; nil before any.
    var ingestCursor: Date? { records.compactMap(\.ingestedAt).max() }

    static func userKey(_ userId: String?) -> String {
        let trimmed = (userId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? signedOutKey : trimmed
    }

    static func fileName(userKey: String) -> String {
        let safe = userKey.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return filePrefix + safe + ".json"
    }

    static func fileURL(userKey: String, directory: URL) -> URL {
        directory.appendingPathComponent(fileName(userKey: userKey))
    }

    static func defaultDirectory() -> URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static let resetDefaultsKey = "explore.feedImpressions.v1"

    static func load(userId: String?, directory: URL? = nil,
                     fileManager: FileManager = .default,
                     defaults: UserDefaults = .standard) -> ExploreFeedImpressions {
        let key = userKey(userId)
        let empty = ExploreFeedImpressions(userKey: key, records: [])
        #if DEBUG
        if FixtureBackend.isActive, FixtureBackend.scenario == "social-browse",
           ProcessInfo.processInfo.environment["NUKE_FIXTURE_PREVIOUSLY_SHOWN"] == "1" {
            let item = ExploreFeedImpressionRecord(id: "live:" + FixtureBackend.navigationVehicleId,
                                                  ingestedAt: nil, shownAt: Date().addingTimeInterval(-3600))
            return Self(userKey: key, records: [item])
        }
        // Fixture UI tests relaunch the same simulator; a persisted shown set would hide
        // cards the tests still need to see. "-explore.feedImpressions.v1 reset" also clears.
        if FixtureBackend.isActive || defaults.string(forKey: resetDefaultsKey) == "reset" {
            if let dir = directory ?? defaultDirectory() {
                try? fileManager.removeItem(at: fileURL(userKey: key, directory: dir))
            }
            defaults.removeObject(forKey: resetDefaultsKey)
            return empty
        }
        #endif
        guard let dir = directory ?? defaultDirectory() else { return empty }
        let url = fileURL(userKey: key, directory: dir)
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let stored = try? decoder().decode(Stored.self, from: data) else { return empty }
        // Never apply another account's file, even if the name was spoofed.
        guard stored.userKey == key else { return empty }
        return ExploreFeedImpressions(userKey: key, records: Self.capped(stored.records))
    }

    func save(directory: URL? = nil, fileManager: FileManager = .default) {
        #if DEBUG
        if FixtureBackend.isActive { return }
        #endif
        guard let dir = directory ?? Self.defaultDirectory() else { return }
        let url = Self.fileURL(userKey: userKey, directory: dir)
        let stored = Stored(userKey: userKey, records: records)
        guard let data = try? Self.encoder().encode(stored) else { return }
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = url.appendingPathExtension("tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = try? fileManager.removeItem(at: url)
            try fileManager.moveItem(at: tmp, to: url)
        } catch {
            try? fileManager.removeItem(at: tmp)
        }
    }

    /// Records cards the person actually saw. Already-recorded ids stay as they were (first shown wins).
    @discardableResult
    mutating func record(_ items: [ExploreFeedItem], at now: Date = Date(), cap: Int = cap) -> Bool {
        var have = shownIds
        let first = records.count
        for item in items where have.insert(item.id).inserted {
            records.append(ExploreFeedImpressionRecord(id: item.id, ingestedAt: item.ingestedAt, shownAt: now))
        }
        guard records.count != first else { return false }
        records = Self.capped(records, cap: cap)
        return true
    }

    private static func capped(_ records: [ExploreFeedImpressionRecord], cap: Int = cap) -> [ExploreFeedImpressionRecord] {
        records.count > cap ? Array(records.suffix(cap)) : records
    }

    private struct Stored: Codable {
        var userKey: String
        var records: [ExploreFeedImpressionRecord]
    }
}

extension ExploreTuning {
    /// A named or bounded auction search can be answered from the complete live boards.
    /// No cabinet or page of classified ads can supply another matching auction.
    var targetedAuctions: Bool {
        !ebayPrivate && phases.contains(.live) && !phases.contains(.classified)
            && (hasMakes || !makeWords.isEmpty || hasPrice || hasEra || hasSources)
    }
}

/// Pure rules for assembling a Browse page: exclude shown ids, put newly ingested cards first,
/// then the unseen backlog, each source still interleaved so neither buries the other.
enum ExploreFeedFreshness {
    /// A deliberate way to return to a seen listing. Keep the normal card, filter and hide rules.
    static func earlierMatches(_ items: [ExploreFeedItem], shown: Set<String>, tune: ExploreTuning,
                               prefs: ExplorePreferences, now: Date) -> [ExploreFeedItem] {
        guard tune.targetedAuctions, !shown.isEmpty else { return [] }
        let matches = items.filter {
            $0.kind == .live && shown.contains($0.id) && $0.canShowInBrowse && !$0.liveStatusUnavailable
                && ($0.endsAt ?? .distantPast) > now && tune.matches($0)
        }
        return ExplorePreferences.apply(sortByIngest(matches), prefs)
    }

    /// First page on a pull-to-refresh (and a fresh load): bigger than the scroll page of 40.
    static let refreshLivePage = 80
    static let refreshAskPage = 80
    /// How many classified_ask_board pages to walk to fill an unseen refresh batch.
    static let refreshAskFillPages = 5

    /// The line a pull-to-refresh shows: the board's count of asks first seen after the newest card this person was
    /// shown (`ingestCursor`, sent as p_new_since). Nil when the board gave no count (first look, older board).
    static func newSinceLine(_ count: Int?) -> String? {
        guard let count, count >= 0 else { return nil }
        switch count {
        case 0: return "No new listings since your last look"
        case 1: return "1 new listing since your last look"
        default: return "\(count.formatted()) new listings since your last look"
        }
    }

    /// Newest ingest first; cards with no ingest stamp go last; id breaks ties so the order is stable.
    static func sortByIngest(_ items: [ExploreFeedItem]) -> [ExploreFeedItem] {
        items.sorted { a, b in
            switch (a.ingestedAt, b.ingestedAt) {
            case let (left?, right?) where left != right:
                return left > right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return a.id < b.id
            }
        }
    }

    static func unseen(_ items: [ExploreFeedItem], shown: Set<String>) -> [ExploreFeedItem] {
        items.filter { !shown.contains($0.id) }
    }

    /// Split unseen cards into those ingested after the cursor and the leftover backlog.
    /// A missing cursor, or a missing ingest stamp, never counts as "newly ingested".
    static func split(unseen items: [ExploreFeedItem], cursor: Date?) -> (fresh: [ExploreFeedItem], backlog: [ExploreFeedItem]) {
        var fresh: [ExploreFeedItem] = []
        var backlog: [ExploreFeedItem] = []
        fresh.reserveCapacity(items.count)
        backlog.reserveCapacity(items.count)
        for item in items {
            if let ingested = item.ingestedAt, let cursor, ingested > cursor {
                fresh.append(item)
            } else {
                backlog.append(item)
            }
        }
        return (sortByIngest(fresh), sortByIngest(backlog))
    }

    /// Unseen cards in freshness order for one source: newly ingested, then backlog.
    static func ordered(_ items: [ExploreFeedItem], shown: Set<String>, cursor: Date?) -> [ExploreFeedItem] {
        let split = split(unseen: unseen(items, shown: shown), cursor: cursor)
        return split.fresh + split.backlog
    }

    /// Merge a newly fetched source page into a list already being paged through, without
    /// reordering cards the person has already been shown in this load.
    static func appendPage(existing: [ExploreFeedItem], shownCount: Int,
                           incoming: [ExploreFeedItem], shown: Set<String>,
                           cursor: Date?) -> [ExploreFeedItem] {
        let head = Array(existing.prefix(max(shownCount, 0)))
        let headIds = Set(head.map(\.id))
        let rest = Array(existing.dropFirst(head.count)) + incoming
        return head + ordered(rest, shown: shown, cursor: cursor).filter { !headIds.contains($0.id) }
    }

    /// Newly ingested cards from both sources are sorted by ingest time (newest first) so a
    /// later ask cannot sit behind an earlier live card. Unseen backlog still interleaves so
    /// neither source buries the other once "new" is exhausted.
    static func assemble(live: [ExploreFeedItem], classified: [ExploreFeedItem],
                         shown: Set<String>, cursor: Date?) -> [ExploreFeedItem] {
        let liveSplit = split(unseen: unseen(live, shown: shown), cursor: cursor)
        let askSplit = split(unseen: unseen(classified, shown: shown), cursor: cursor)
        return sortByIngest((liveSplit.fresh + askSplit.fresh).filter(\.canShowInBrowse))
            + ExploreFeedItem.interleave(live: liveSplit.backlog, classified: askSplit.backlog)
    }

    static func firstPage(live: [ExploreFeedItem], classified: [ExploreFeedItem],
                          shown: Set<String>, cursor: Date?,
                          liveLimit: Int, askLimit: Int) -> (cards: [ExploreFeedItem], liveTaken: Int, askTaken: Int) {
        let liveOrdered = ordered(live, shown: shown, cursor: cursor)
        let askOrdered = ordered(classified, shown: shown, cursor: cursor)
        let livePage = Array(liveOrdered.prefix(max(liveLimit, 0)))
        let askPage = Array(askOrdered.prefix(max(askLimit, 0)))
        return (assemble(live: livePage, classified: askPage, shown: [], cursor: cursor),
                livePage.count, askPage.count)
    }
}
