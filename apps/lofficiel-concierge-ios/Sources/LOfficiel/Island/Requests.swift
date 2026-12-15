// Requests.swift — the instant commit and its ladder.
//
// One tap writes one concierge_inquiries row through the concierge_request RPC
// (client-made id, so a retry never doubles). The id is remembered on the phone
// before the network call, so a request can never vanish: if the write fails it
// stays on the tray as "not sent — tap to retry". The ladder is read back
// through concierge_request_status (only this device's rows).
//
// Nothing is sent to any supplier and no payment is taken. The house is told by
// concierge-notify, which sweeps new rows every five minutes.

import SwiftUI
import Supabase

struct IslandRequest: Codable, Identifiable, Hashable {
    let id: UUID
    let kind: String           // villa | restaurant | event | harbour | product | piece …
    let subject: String        // what was asked for, in words
    var context: [String: String]
    let createdAt: Date
    var status: String         // local: "sending" | "unsent"; server: the ladder
    var updatedAt: Date?
    var houseReply: String?
    var houseReplyAt: Date?
    var pendingMessage: String?
    var guideMessage: String?
    var isGuide: Bool { kind == "island_event" || kind == "island_consult" }
    var placement: String? {
        guard isGuide, ["order_confirmed","delivery_in_process","delivered"].contains(status),
              let title = context["desk_title"], let venue = context["desk_place"],
              let day = context["desk_day"], IslandDay.date(day) != nil else { return nil }
        var timing = ""
        if let arrival = context["desk_arrival_day"], let at = context["desk_arrival_time"],
           IslandDay.date(arrival) != nil, IslandDay.clock(arrival,at) != nil {
            timing = "Arrive " + IslandDay.label(arrival,"d MMM yyyy") + " at " + at + " island time"
        } else if let start = context["desk_start"], IslandDay.clock(day,start) != nil {
            timing = "Programme from " + start + " island time"
        }
        return [title, venue, IslandDay.label(day,"d MMM yyyy"), timing]
            .filter { !$0.isEmpty }.joined(separator:" · ")
    }
}

/// The ladder, in plain words. Server states only (concierge_inquiries_status_chk).
enum RequestLadder {
    static let steps: [(key: String, label: String)] = [
        ("requested", "Received"),
        ("connecting", "Being arranged"),
        ("connected", "House in touch"),
        ("confirming", "Confirming"),
        ("order_confirmed", "Confirmed"),
        ("delivery_in_process", "Under way"),
        ("delivered", "Done"),
    ]
    static func label(_ status: String) -> String {
        switch status {
        case "sending": return "Sending…"
        case "unsent": return "Not sent — tap to retry"
        case "claimed": return "House in touch"
        case "closed": return "Closed"
        case "closed_no_stock": return "Closed — not available"
        default: return steps.first { $0.key == status }?.label ?? status.replacingOccurrences(of: "_", with: " ")
        }
    }
    /// Index on the ladder (claimed sits with connected).
    static func index(_ status: String) -> Int? {
        if status == "claimed" { return 2 }
        return steps.firstIndex { $0.key == status }
    }
    static func isClosed(_ status: String) -> Bool { status == "closed" || status == "closed_no_stock" }
}

@MainActor
@Observable
final class RequestStore {
    static let shared = RequestStore()

    private(set) var requests: [IslandRequest] = []
    private(set) var lastRefresh: Date?
    private(set) var refreshError: String?
    private let key = "island.requests.v1"

    /// The device identity the house already keys requests on.
    var clientId: UUID { UUID(uuidString: DeviceID.value) ?? UUID() }

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder.iso.decode([IslandRequest].self, from: data) {
            requests = saved.map { original in
                var restored = original
                if restored.status == "sending" { restored.status = "unsent" }
                return restored
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder.iso.encode(requests) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func request(for unitKey: String) -> IslandRequest? {
        requests.first { ($0.context["guide_key"] ?? $0.context["unit"]) == unitKey && !RequestLadder.isClosed($0.status) }
    }

    /// The instant commit. Remembered first, then sent.
    @discardableResult
    func commit(kind: String, subject: String, context: [String: String], message: String? = nil) async -> IslandRequest {
        var subject = subject
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_UITEST"] == "1" { subject = "TEST (app proof, ignore) — " + subject }
        #endif
        var r = IslandRequest(id: UUID(), kind: kind, subject: subject, context: context,
                              createdAt: .now, status: "sending")
        r.pendingMessage = message
        if r.isGuide { r.guideMessage = message }
        requests.insert(r, at: 0)
        persist()
        r = await send(r, message: message)
        return r
    }

    func retry(_ r: IslandRequest) async { _ = await send(r, message: r.pendingMessage) }

    private struct Row: Decodable { let id: UUID; let status: String }

    private func send(_ r: IslandRequest, message: String?) async -> IslandRequest {
        var r = r
        r.status = "sending"; replace(r)
        struct Params: Encodable {
            let p_id: UUID; let p_client_id: UUID; let p_subject_kind: String
            let p_subject: String; let p_context: [String: String]; let p_message: String?
        }
        do {
            let rows: [Row] = try await ConciergeService.client
                .rpc("concierge_request", params: Params(
                    p_id: r.id, p_client_id: clientId, p_subject_kind: r.kind,
                    p_subject: r.subject, p_context: r.context.merging(["surface": "ios_island"]) { a, _ in a },
                    p_message: message))
                .execute().value
            guard let receipt = rows.first(where: { $0.id == r.id }) else { throw URLError(.badServerResponse) }
            r.status = receipt.status
            r.pendingMessage = nil
            r.updatedAt = .now
            Haptics.commit()
        } catch {
            r.status = "unsent"
            Haptics.reject()
        }
        replace(r)
        return r
    }

    private func replace(_ r: IslandRequest) {
        if let i = requests.firstIndex(where: { $0.id == r.id }) { requests[i] = r } else { requests.insert(r, at: 0) }
        persist()
    }

    private struct StatusRow: Decodable {
        let id: UUID; let status: String?; let updated_at: Date?
        let house_reply: String?; let house_reply_at: Date?
        // Other surfaces may also have nested, non-string context fields.
        struct Placement: Decodable {
            let desk_event, desk_place, desk_title, desk_day, desk_start, desk_arrival_day, desk_arrival_time: String?
        }
        let context: Placement?
    }

    func refresh() async {
        let ids = requests.filter { $0.status != "unsent" && $0.status != "sending" }.map(\.id)
        guard !ids.isEmpty else { lastRefresh = .now; return }
        struct Params: Encodable { let p_client_id: UUID; let p_ids: [UUID] }
        do {
            // The status function caps its answer at 200 rows per read.
            for start in stride(from:0, to:ids.count, by:200) {
                let batch = Array(ids[start..<min(start + 200, ids.count)])
                let rows: [StatusRow] = try await ConciergeService.client
                    .rpc("concierge_request_status", params: Params(p_client_id:clientId,p_ids:batch))
                    .execute().value
                for row in rows {
                    guard var r = requests.first(where: { $0.id == row.id }) else { continue }
                    if let incoming = row.updated_at, let current = r.updatedAt, incoming < current, r.status != "requested" { continue }
                    r.status = row.status ?? r.status
                    r.updatedAt = row.updated_at
                    r.houseReply = row.house_reply
                    r.houseReplyAt = row.house_reply_at
                    if r.isGuide, let assignment = row.context {
                        r.context["desk_event"] = assignment.desk_event
                        r.context["desk_place"] = assignment.desk_place
                        r.context["desk_title"] = assignment.desk_title
                        r.context["desk_day"] = assignment.desk_day
                        r.context["desk_start"] = assignment.desk_start
                        r.context["desk_arrival_day"] = assignment.desk_arrival_day
                        r.context["desk_arrival_time"] = assignment.desk_arrival_time
                    }
                    replace(r)
                }
            }
            refreshError = nil
            lastRefresh = .now
        } catch {
            refreshError = "Couldn't reach the house. Your requests are kept on this phone."
        }
    }
}

extension JSONDecoder {
    static let iso: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

// ─── The control ────────────────────────────────────────────────────────────

/// One "Request" control. Shows the live ladder state once committed.
struct RequestControl: View {
    let kind: String
    let subject: String
    let unitKey: String
    var context: [String: String] = [:]
    @State private var store = RequestStore.shared
    @State private var confirming = false
    @State private var openTray = false

    var body: some View {
        let existing = store.request(for: unitKey)
        Group {
            if let r = existing {
                Button {
                    if r.status == "unsent" { Task { await store.retry(r) } } else { openTray = true }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: r.status == "unsent" ? "exclamationmark.arrow.circlepath"
                              : (r.status == "sending" ? "paperplane" : "checkmark.circle.fill"))
                        Text(RequestLadder.label(r.status))
                        Spacer(minLength: 0)
                        Text(AsOf.relative(r.createdAt)).font(.caption).foregroundStyle(.secondary)
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12).padding(.horizontal, 16)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("request.status")
            } else {
                Button { Haptics.press(); confirming = true } label: {
                    Label("Request", systemImage: "hand.tap")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.lofficielRed)
                .accessibilityIdentifier("request.commit")
            }
        }
        .confirmationDialog("Request \(subject)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Send request to the house") {
                Task { await store.commit(kind: kind, subject: subject, context: context.merging(["unit": unitKey]) { a, _ in a }) }
            }
            .accessibilityIdentifier("request.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The house gets it now and answers here. Nothing is booked or paid until you confirm with them.")
        }
        .sheet(isPresented: $openTray) { NavigationStack { RequestsTray() } }
    }
}

// ─── The tray ───────────────────────────────────────────────────────────────

struct RequestsTray: View {
    @State private var store = RequestStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var legacyCount = LocalBriefStore.shared.requestIds().count
    private let ticker = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            if store.requests.isEmpty {
                ContentUnavailableView("Nothing requested yet", systemImage: "hand.tap",
                                       description: Text("Tap Request on any villa, table, event or berth. It lands here with its status."))
            }
            ForEach(store.requests) { r in
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(r.subject).font(.headline)
                            Spacer()
                            Text(r.isGuide ? (r.kind == "island_consult" ? "Advice" : "Event") : r.kind.capitalizedFirst)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        LadderView(status: r.status)
                        if let placement = r.placement {
                            Label(placement, systemImage:"calendar.badge.checkmark").font(.callout)
                            if r.status == "delivered" { Text("Arrival reported by the desk.").font(.caption) }
                        }
                        if let reply = r.houseReply {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(reply).font(.callout)
                                Text("House · \(AsOf.relative(r.houseReplyAt))").font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassEffect(.regular, in: .rect(cornerRadius: 12))
                        }
                        HStack {
                            Text("Created \(AsOf.absolute(r.createdAt))")
                            Spacer()
                            if let u = r.updatedAt { Text("updated \(AsOf.relative(u))") }
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                        if r.status == "unsent" {
                            Button("Retry") { Task { await store.retry(r) } }.buttonStyle(.glass)
                        } else if r.isGuide && r.status != "sending" {
                            NavigationLink {
                                GuideConversation(request:r)
                            } label: { Label("Conversation",systemImage:"bubble.left.and.bubble.right") }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            if legacyCount > 0 {
                Section {
                    NavigationLink { RequestsView() } label: {
                        Label("Earlier trip quotes (\(legacyCount))", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            if let err = store.refreshError {
                Section { Text(err).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
            }
        }
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
        .onReceive(ticker) { _ in Task { await store.refresh() } }
    }
}

/// The status ladder: seven steps, the current one lit.
struct LadderView: View {
    let status: String
    var body: some View {
        let idx = RequestLadder.index(status)
        let closed = RequestLadder.isClosed(status)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Array(RequestLadder.steps.enumerated()), id: \.offset) { i, _ in
                    Capsule()
                        .fill(closed ? Color.secondary.opacity(0.4)
                              : (idx.map { i <= $0 } ?? false) ? Color.lofficielRed : Color.secondary.opacity(0.2))
                        .frame(height: 5)
                }
            }
            Text(RequestLadder.label(status)).font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("ladder.label")
        }
    }
}
