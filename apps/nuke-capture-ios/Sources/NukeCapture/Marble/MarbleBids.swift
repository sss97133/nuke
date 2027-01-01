// MarbleBids.swift: every new auction bid, once. Reads live_bid_tape (the public reader the website's marble uses) every
// 30 s while the app is in front, and hands each fresh bid to the marble at its own rhythm, one read behind.

import Foundation
import Observation
import Supabase

struct MarbleBid: Equatable, Sendable {
    let vehicleId: String, amount: Double, currency: String, at: Date
    /// Over the bid before it, as a share.
    let jump: Double
    /// Placed in the auction's last two minutes.
    let hot: Bool
}

/// What has been seen so far. A bid_snapshot is a look at a listing: without latest_bid_at its clock is ours, not the
/// bidder's, so it counts only when the price rose since the last look, and never as hot.
struct MarbleBidLedger {
    struct Row: Decodable, Sendable {
        let id: String?, vehicle_id: String?, amount: Double?, currency: String?, event_kind: String?, bid_at: String?, latest_bid_at: String?, end_at: String?
    }
    static let fresh: TimeInterval = 300, usual = 0.02
    private var seen = Set<String>(), last = [String: Double]()

    mutating func take(_ rows: [Row], now: Date) -> [MarbleBid] {
        let dated = rows.compactMap { r -> (Row, Date)? in
            guard r.event_kind != "price_snapshot", r.id != nil, r.vehicle_id != nil, (r.amount ?? 0) > 0, let d = ProfileClock.date(r.bid_at) else { return nil }
            return (r, d)
        }.sorted { $0.1 < $1.1 }
        var out = [MarbleBid]()
        for (r, read) in dated {
            guard let id = r.id, let car = r.vehicle_id, let amount = r.amount, seen.insert(id).inserted else { continue }
            let before = last[car]
            if let before, amount <= before { continue }
            last[car] = amount
            let placed = r.event_kind == "bid" ? read : ProfileClock.date(r.latest_bid_at)
            guard placed != nil || before != nil else { continue }
            let at = placed ?? read
            guard now.timeIntervalSince(at) <= Self.fresh, at.timeIntervalSince(now) <= 60 else { continue }
            let left = placed.flatMap { p in ProfileClock.date(r.end_at).map { $0.timeIntervalSince(p) } }
            out.append(MarbleBid(vehicleId: car, amount: amount, currency: r.currency ?? "USD", at: at,
                                 jump: before.map { amount / $0 - 1 } ?? Self.usual, hot: left.map { (0...120).contains($0) } ?? false))
        }
        return out
    }
}

@MainActor @Observable
final class MarbleBids {
    static let shared = MarbleBids()
    private static let every = 30.0
    private struct Tape: Decodable { let bids: [MarbleBidLedger.Row] }
    private(set) var newest: MarbleBid?
    @ObservationIgnored private var ledger = MarbleBidLedger()

    /// Runs until its task is cancelled (the app leaves the front).
    func follow() async {
        var first = true
        while !Task.isCancelled {
            let started = Date()
            if let res = try? await SupabaseService.client.rpc("live_bid_tape", params: ["p_minutes": first ? 10 : 2]).execute(),
               let tape = try? JSONDecoder().decode(Tape.self, from: res.data) {
                let bids = ledger.take(tape.bids, now: Date())
                if first { newest = bids.last ?? newest }
                else if let from = bids.first?.at, let to = bids.last?.at {
                    let span = max(1, to.timeIntervalSince(from))
                    for bid in bids {
                        let due = started.addingTimeInterval(bid.at.timeIntervalSince(from) / span * Self.every * 0.9)
                        do { try await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow))) } catch { return }
                        arrive(bid)
                    }
                }
                first = false
            }
            do { try await Task.sleep(for: .seconds(max(1, Self.every - Date().timeIntervalSince(started)))) } catch { return }
        }
    }

    func arrive(_ bid: MarbleBid) {
        newest = bid
        MarbleLight.shared.pluck(bid.jump, hot: bid.hot)
    }
}
