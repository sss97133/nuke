import Foundation
import SwiftUI
import Supabase

/// A bounded projection of the existing source-keyed order book. A point is a
/// retained bid, not an assertion that all bids or a sale were captured.
struct ListingBidPath: Decodable {
    struct AmountContext: Decodable {
        let basis: String
        let currency_state: String
        let currency_code: String?
        let currency_source: String?
    }
    struct State: Decodable {
        let seq: Int
        let bid_comment_id: UUID
        let native_comment_id: String?
        let source_url: String
        let posted_at: String
        let db_recorded_at: String
        let amount: String
    }
    struct Summary: Decodable { let bid_count: Int }
    struct Coverage: Decodable { let eligible_bid_states: Int }
    let state: String
    let reason: String?
    let contract_version: Int?
    let method_id: String?
    let method_version: Int?
    let vehicle_id: UUID?
    let auction_event_id: UUID?
    let source_url: String?
    let measured_at: String?
    let event_cutoff: String?
    let recorded_cutoff: String?
    let close_at_as_currently_recorded: String?
    let window_from: String?
    let window_basis: String?
    let snapshot_hash: String?
    let knowledge_mode: String?
    let complete_external_capture: Bool?
    let historical_forecast_receipt: Bool?
    let final_sale_price_used_as_input: Bool?
    let truncated: Bool?
    let amount_context: AmountContext?
    let summary: Summary?
    let coverage: Coverage?
    let states: [State]?

    struct Point: Identifiable, Equatable {
        let id: UUID
        let amount: Decimal
        let date: Date
        let source: URL
    }
    struct Display: Equatable {
        let points: [Point]
        let retainedCount: Int
        let measuredAt: Date
        let currency: String?
    }

    /// Reject a receipt for another vehicle, episode or listing and every
    /// malformed point. A point without a native anchor is omitted, so every
    /// point shown can open the exact source bid.
    func display(scope: ListingDiscussionScope, event: UUID) -> Display? {
        guard state == "partial", reason == "retained_keyed_known_inputs_only",
              contract_version == 1, method_id == "captured_bid_path", method_version == 1,
              vehicle_id == scope.vehicleId, auction_event_id == event,
              knowledge_mode == "current_recorded_state", complete_external_capture == false,
              historical_forecast_receipt == false, final_sale_price_used_as_input == false,
              truncated != true, let base = source_url,
              base.range(of: #"^https://bringatrailer\.com/listing/[a-z0-9-]+/$"#, options: .regularExpression) != nil,
              AuctionLocationClock.sourceKey(base) == scope.key,
              let measured = ProfileClock.date(measured_at), let hash = snapshot_hash,
              hash.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil,
              let eventCutoff = ProfileClock.date(event_cutoff), let recordedCutoff = ProfileClock.date(recorded_cutoff),
              let close = ProfileClock.date(close_at_as_currently_recorded), let start = ProfileClock.date(window_from),
              window_basis == "recorded_close_minus_14_days_not_observed_opening",
              recordedCutoff <= measured, eventCutoff <= recordedCutoff, eventCutoff <= close,
              eventCutoff >= start, abs(close.timeIntervalSince(start) - 14 * 86_400) < 0.001,
              let context = amount_context, context.basis == "current_lot_fields_not_historical_qualification",
              let states, states.count <= 500,
              summary?.bid_count == states.count, coverage?.eligible_bid_states == states.count else { return nil }

        let currency: String?
        switch context.currency_state {
        case "unknown":
            if let code = context.currency_code, code.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
               let source = context.currency_source, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            currency = nil
        case "recorded_claim":
            guard let code = context.currency_code,
                  code.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                  let source = context.currency_source, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            currency = code
        default: return nil
        }

        var points: [Point] = []
        var seen = Set<UUID>()
        var previous: Date?
        let limit = Decimal(string: "1000000000000000000", locale: Locale(identifier: "en_US_POSIX"))!
        for (index, row) in states.enumerated() {
            guard row.seq == index + 1, seen.insert(row.bid_comment_id).inserted,
                  row.amount.range(of: #"^\d{1,19}(\.\d{1,6})?$"#, options: .regularExpression) != nil,
                  let amount = Decimal(string: row.amount, locale: Locale(identifier: "en_US_POSIX")),
                  amount >= 0, amount <= limit, let date = ProfileClock.date(row.posted_at),
                  let recorded = ProfileClock.date(row.db_recorded_at), recorded <= recordedCutoff,
                  date >= start, date <= eventCutoff,
                  previous.map({ date >= $0 }) ?? true else { return nil }
            previous = date
            guard let native = row.native_comment_id, let id = Int64(native), id > 0, String(id) == native else {
                guard row.native_comment_id == nil || (Int64(row.native_comment_id ?? "") ?? 1) <= 0,
                      row.source_url == base else { return nil }
                continue
            }
            guard row.source_url == base + "#comment-\(native)", let url = URL(string: row.source_url) else { return nil }
            points.append(Point(id: row.bid_comment_id, amount: amount, date: date, source: url))
        }
        return Display(points: points, retainedCount: states.count, measuredAt: measured, currency: currency)
    }
}

private struct ListingBidPathRequest: Encodable {
    let p_auction_event_id: String
    let p_request: [String: String] = [:]
}

struct ListingBidTimeline: View {
    let scope: ListingDiscussionScope
    let event: UUID
    let viewer: String

    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: SessionStore
    @State private var path: ListingBidPath.Display?
    @State private var selected: UUID?
    @State private var loading = false
    @State private var failed = false
    @State private var generation = UUID()

    private var currentViewer: Bool {
        scenePhase == .active && session.viewerId == SupabaseService.currentUserId
            && (session.viewerId ?? "visitor") == viewer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Retained bids").font(.subheadline.weight(.semibold))
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                else { Button("Refresh") { Task { await load() } }.font(.caption) }
            }
            if let path {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(path.points.count) linked of \(path.retainedCount) · partial capture")
                    Spacer(minLength: 4)
                    if let currency = path.currency { Text("\(currency) · current listing claim") }
                    else { Text("Currency unknown") }
                }.font(.caption2).foregroundStyle(.secondary)
                if path.points.isEmpty {
                    Text("No source-linked bids were returned.").font(.caption).foregroundStyle(.secondary)
                } else {
                    bidTape(path)
                    if let point = path.points.first(where: { $0.id == selected }) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(amountLabel(point.amount, currency: path.currency)).font(.subheadline.weight(.semibold))
                                Text(point.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Link("Open source bid", destination: point.source)
                                .font(.caption.weight(.semibold)).accessibilityIdentifier("listing-bid-source")
                        }
                    }
                }
                Text("14-day window before the recorded end · read \(path.measuredAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if failed {
                Text("Couldn't load this listing's retained bids.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .task(id: "\(viewer)|\(scope.key)|\(event.uuidString)") { await load() }
    }

    /// Equally spaced in recorded order; height starts at zero. No line or area
    /// invents values between the retained observations.
    private func bidTape(_ path: ListingBidPath.Display) -> some View {
        let values = path.points.map { NSDecimalNumber(decimal: $0.amount).doubleValue }
        let high = values.max() ?? 0
        return VStack(alignment: .leading, spacing: 2) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array(path.points.enumerated()), id: \.element.id) { index, point in
                            let height = high == 0 ? 0.0 : 36.0 * values[index] / high
                            Button { selected = point.id } label: {
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    Circle().fill(selected == point.id ? Color.accentColor : Color.primary.opacity(0.65))
                                        .frame(width: 9, height: 9)
                                    Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: height)
                                }.frame(width: 44, height: 52)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Bid \(amountLabel(point.amount, currency: path.currency)), \(point.date.formatted(date: .abbreviated, time: .shortened))")
                            .accessibilityIdentifier("listing-bid-\(point.id.uuidString.lowercased())")
                            .id(point.id)
                        }
                    }
                }
                .onAppear { if let last = path.points.last { proxy.scrollTo(last.id, anchor: .trailing) } }
            }
            Text("Recorded order · height starts at zero").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func amountLabel(_ amount: Decimal, currency: String?) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 6
        let value = formatter.string(from: NSDecimalNumber(decimal: amount)) ?? NSDecimalNumber(decimal: amount).stringValue
        return currency.map { "\($0) \(value)" } ?? value
    }

    @MainActor private func load() async {
        guard currentViewer else { return }
        let request = UUID(); generation = request; loading = true; failed = false
        do {
            let result: ListingBidPath = try await SupabaseService.client
                .rpc("lot_order_book_read", params: ListingBidPathRequest(p_auction_event_id: event.uuidString.lowercased()))
                .execute().value
            guard !Task.isCancelled, currentViewer, generation == request else { return }
            guard let display = result.display(scope: scope, event: event) else {
                path = nil; selected = nil; failed = true; loading = false; return
            }
            path = display
            if !display.points.contains(where: { $0.id == selected }) { selected = display.points.last?.id }
            loading = false
        } catch {
            guard !Task.isCancelled, currentViewer, generation == request else { return }
            path = nil; selected = nil; failed = true; loading = false
        }
    }
}
