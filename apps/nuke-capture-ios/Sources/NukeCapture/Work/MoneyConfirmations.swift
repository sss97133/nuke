// MoneyConfirmations.swift — Work → "Money to confirm" (work_money_pending_read / work_money_decide).
//
// The Gmail books reader stages what an email *claims* (a payment, deposit, payout) and which open jobs it
// might belong to. Nothing is recorded until the owner decides here. A row shows the amount, who and when,
// and the proposed job once; the email itself (sender, subject, excerpt, attachments) is behind a tap.
// Accept links the item to one proposed job; only with "The job is done" switched on does it also Sign
// completion (the server's attest_work_completion), which moves the job to Finished. Neither records a
// payment or changes the job's status. Reject records only the decision.
// Until the reader is deployed, or when nothing is waiting, the section is not shown at all.

import SwiftUI
import Supabase

struct MoneyProposal: Decodable, Identifiable, Equatable {
    let workOrderId: String
    let vehicleId: String?
    let title: String?
    let vehicleLabel: String?
    let status: String?
    let confidence: Double?
    let reasons: [String]

    var id: String { workOrderId }
    var headline: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? vehicleLabel ?? "Untitled job" }

    enum CodingKeys: String, CodingKey {
        case workOrderId = "work_order_id", vehicleId = "vehicle_id", title, vehicleLabel = "vehicle_label", status, confidence, reasons
    }

    init(workOrderId: String, vehicleId: String? = nil, title: String? = nil, vehicleLabel: String? = nil,
         status: String? = nil, confidence: Double? = nil, reasons: [String] = []) {
        self.workOrderId = workOrderId; self.vehicleId = vehicleId; self.title = title
        self.vehicleLabel = vehicleLabel; self.status = status; self.confidence = confidence; self.reasons = reasons
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(workOrderId: try c.decode(String.self, forKey: .workOrderId),
                  vehicleId: try? c.decode(String.self, forKey: .vehicleId),
                  title: try? c.decode(String.self, forKey: .title),
                  vehicleLabel: try? c.decode(String.self, forKey: .vehicleLabel),
                  status: try? c.decode(String.self, forKey: .status),
                  confidence: try? c.decode(Double.self, forKey: .confidence),
                  reasons: (try? c.decode([String].self, forKey: .reasons)) ?? [])
    }
}

struct MoneyEvidence: Decodable, Equatable {
    let sender: String?
    let subject: String?
    let excerpt: String?
    let attachments: [String]

    enum CodingKeys: String, CodingKey { case sender, subject, excerpt, attachments }

    init(sender: String? = nil, subject: String? = nil, excerpt: String? = nil, attachments: [String] = []) {
        self.sender = sender; self.subject = subject; self.excerpt = excerpt; self.attachments = attachments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sender: try? c.decode(String.self, forKey: .sender),
                  subject: try? c.decode(String.self, forKey: .subject),
                  excerpt: try? c.decode(String.self, forKey: .excerpt),
                  attachments: (try? c.decode([String].self, forKey: .attachments)) ?? [])
    }
}

struct MoneyItem: Decodable, Identifiable, Equatable {
    let id: String
    let source: String
    let kind: String
    let amountCents: Int64?
    let currency: String?
    let counterparty: String?
    let vehicleText: String?
    let receivedAt: String?
    let evidence: MoneyEvidence
    let proposals: [MoneyProposal]

    enum CodingKeys: String, CodingKey {
        case id, source, kind, amountCents = "amount_cents", currency, counterparty, vehicleText = "vehicle_text",
             receivedAt = "received_at", evidence, proposals
    }

    init(id: String, source: String = "gmail", kind: String, amountCents: Int64? = nil, currency: String? = nil,
         counterparty: String? = nil, vehicleText: String? = nil, receivedAt: String? = nil,
         evidence: MoneyEvidence = MoneyEvidence(), proposals: [MoneyProposal] = []) {
        self.id = id; self.source = source; self.kind = kind; self.amountCents = amountCents; self.currency = currency
        self.counterparty = counterparty; self.vehicleText = vehicleText; self.receivedAt = receivedAt
        self.evidence = evidence; self.proposals = proposals
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id),
                  source: (try? c.decode(String.self, forKey: .source)) ?? "gmail",
                  kind: (try? c.decode(String.self, forKey: .kind)) ?? "",
                  amountCents: try? c.decode(Int64.self, forKey: .amountCents),
                  currency: try? c.decode(String.self, forKey: .currency),
                  counterparty: try? c.decode(String.self, forKey: .counterparty),
                  vehicleText: try? c.decode(String.self, forKey: .vehicleText),
                  receivedAt: try? c.decode(String.self, forKey: .receivedAt),
                  evidence: (try? c.decode(MoneyEvidence.self, forKey: .evidence)) ?? MoneyEvidence(),
                  proposals: (try? c.decode([MoneyProposal].self, forKey: .proposals)) ?? [])
    }
}

struct MoneyPendingPage: Decodable, Equatable {
    let rows: [MoneyItem]
    let total: Int

    enum CodingKeys: String, CodingKey { case rows, total }

    init(rows: [MoneyItem], total: Int) { self.rows = rows; self.total = total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rows = try c.decode([MoneyItem].self, forKey: .rows)
        self.init(rows: rows, total: (try? c.decode(Int.self, forKey: .total)) ?? rows.count)
    }
}

enum WorkMoneyCopy {
    static func amount(_ item: MoneyItem) -> String {
        guard let cents = item.amountCents else { return "Amount not stated" }
        let code = (item.currency?.isEmpty == false ? item.currency! : "USD")
        return (Double(cents) / 100).formatted(.currency(code: code))
    }

    static func kind(_ kind: String) -> String {
        switch kind {
        case "payment_received": return "Payment received"
        case "deposit": return "Deposit"
        case "invoice": return "Invoice"
        case "bat_payout": return "BaT payout"
        case "bat_sale_notice": return "BaT sale notice"
        case "books_open_question": return "Books question"
        default: return "Money email"
        }
    }

    static func source(_ source: String) -> String {
        switch source {
        case "gmail": return "Email"
        case "imessage": return "iMessage"
        case "sms": return "Text"
        default: return source
        }
    }

    /// Who and when, one line: "Example Customer · Nov 3".
    static func subline(_ item: MoneyItem) -> String {
        var parts: [String] = []
        if let who = item.counterparty, !who.isEmpty { parts.append(who) }
        if let day = ProfileClock.date(item.receivedAt) {
            parts.append(day.formatted(date: .abbreviated, time: .omitted))
        }
        if parts.isEmpty { parts.append(kind(item.kind)) }
        return parts.joined(separator: " · ")
    }

    /// The proposed job, said once: the one job, or how many could fit.
    static func proposal(_ item: MoneyItem) -> String {
        switch item.proposals.count {
        case 0: return "No open job matches yet"
        case 1: return "For " + item.proposals[0].headline
        default: return "\(item.proposals.count) possible jobs"
        }
    }

    static func reason(_ code: String) -> String? {
        switch code {
        case "counterparty_text": return "Names the customer"
        case "vehicle_text": return "Names the vehicle"
        case "matches_estimate_not_balance": return "Same amount as the estimate"
        case "within_180_days_of_creation": return "Within 6 months of the job opening"
        default: return nil
        }
    }

    static func reasons(_ codes: [String]) -> String {
        codes.compactMap(reason).joined(separator: " · ")
    }
}

enum MoneyReaders {
    static let readName = "work_money_pending_read"
    static let decideName = "work_money_decide"

    static func load(limit: Int = 50) async -> JobLoad<MoneyPendingPage> {
        struct P: Encodable { let p_limit: Int }
        return await JobReaders.call(readName) {
            try await SupabaseService.client.rpc(readName, params: P(p_limit: limit)).execute().data
        }
    }

    /// The owner's explicit decision. Returns nil on success, or the reason in plain words.
    /// Called only from an Accept / Reject button.
    static func decide(_ item: MoneyItem, accept: Bool, workOrderId: String? = nil, markCompleted: Bool = false) async -> String? {
        struct P: Encodable {
            let p_staging_id: String
            let p_decision: String
            let p_work_order_id: String?
            let p_mark_completed: Bool
        }
        if accept && workOrderId == nil { return "Pick the job this belongs to." }
        let params = P(p_staging_id: item.id, p_decision: accept ? "accepted" : "rejected",
                       p_work_order_id: accept ? workOrderId : nil, p_mark_completed: accept && markCompleted)
        do {
            try await SupabaseService.client.rpc(decideName, params: params).execute()
            return nil
        } catch {
            NSLog("NukeCapture %@ failed: %@", decideName, String(describing: error))
            return ReadFailure.text(error)
        }
    }
}

struct MoneyConfirmationsSection: View {
    var onDecided: (() -> Void)? = nil

    @State private var load: JobLoad<MoneyPendingPage> = .loading
    @State private var failure: String?
    var limit = 5

    var body: some View {
        Group {
            switch load {
            case .loading:
                EmptyView()
            case .refused(let refusal) where refusal.kind == .readerPending:
                EmptyView()
            case .refused(let refusal):
                Section { JobRefusalRow(refusal: refusal) } header: { Text("Money to confirm") }
            case .loaded(let page) where page.rows.isEmpty:
                EmptyView()
            case .loaded(let page):
                Section {
                    ForEach(page.rows.prefix(limit)) { item in
                        NavigationLink {
                            MoneyConfirmView(item: item) { decided() }
                        } label: {
                            MoneyItemRow(item: item)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Reject", role: .destructive) {
                                Task { await quick(item, accept: false) }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if item.proposals.count == 1 {
                                Button("Accept") {
                                    Task { await quick(item, accept: true) }
                                }
                                .tint(.green)
                            }
                        }
                    }
                    if page.total > limit {
                        NavigationLink("All \(page.total)") {
                            List {
                                ForEach(page.rows) { item in
                                    NavigationLink {
                                        MoneyConfirmView(item: item) { decided() }
                                    } label: {
                                        MoneyItemRow(item: item)
                                    }
                                }
                            }
                            .navigationTitle("Money to confirm")
                            .navigationBarTitleDisplayMode(.inline)
                        }
                        .font(.subheadline)
                    }
                    if let failure {
                        Text(failure).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Money to confirm · \(page.total)")
                } footer: {
                    Text("From your email. Accepting links it to the job; it doesn't record a payment.")
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        load = await MoneyReaders.load()
    }

    private func decided() {
        Task { await reload() }
        onDecided?()
    }

    /// Swipe shortcuts: Reject, or Accept for the single proposed job without signing completion.
    private func quick(_ item: MoneyItem, accept: Bool) async {
        failure = nil
        if let reason = await MoneyReaders.decide(item, accept: accept, workOrderId: accept ? item.proposals.first?.workOrderId : nil) {
            failure = "Couldn't save. \(reason)"
        } else {
            decided()
        }
    }
}

/// One staged item: amount, who · when, and the proposed job.
struct MoneyItemRow: View {
    let item: MoneyItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(WorkMoneyCopy.amount(item))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(item.amountCents == nil ? .secondary : .primary)
                Spacer(minLength: 8)
                Text(WorkMoneyCopy.kind(item.kind)).font(.caption).foregroundStyle(.secondary)
            }
            Text(WorkMoneyCopy.subline(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(WorkMoneyCopy.proposal(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, NukeSpace.xs)
        .frame(minHeight: NukeSize.minTap)
        .accessibilityElement(children: .combine)
    }
}

/// The decision screen: pick the job, optionally sign it done, and the source email behind a disclosure.
struct MoneyConfirmView: View {
    let item: MoneyItem
    var onDecided: () -> Void = {}

    @State private var selected: String?
    @State private var markCompleted = false
    @State private var busy = false
    @State private var failure: String?
    @State private var done: String?

    var body: some View {
        List {
            Section {
                RootedValueView(label: "Amount", value: WorkMoneyCopy.amount(item), status: .pending, decay: "as the email states it")
                if let who = item.counterparty, !who.isEmpty {
                    RootedValueView(label: "From", value: who, status: .pending)
                }
                if let day = ProfileClock.date(item.receivedAt) {
                    RootedValueView(label: "Received", value: day.formatted(date: .abbreviated, time: .shortened), status: .attributed)
                }
            }

            Section {
                if item.proposals.isEmpty {
                    Text("No open job matches this yet. You can still reject it.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(item.proposals) { p in
                    Button {
                        selected = p.workOrderId
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: selected == p.workOrderId ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(selected == p.workOrderId ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.headline).font(.subheadline).foregroundStyle(.primary)
                                let why = WorkMoneyCopy.reasons(p.reasons)
                                if !why.isEmpty {
                                    Text(why).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .disabled(done != nil)
                }
                if let id = selected, let p = item.proposals.first(where: { $0.workOrderId == id }) {
                    NavigationLink("Open job") {
                        JobView(workOrderId: p.workOrderId, titleHint: p.title, vehicleHint: p.vehicleLabel)
                    }
                    .font(.subheadline)
                }
            } header: {
                Text("Which job")
            }

            Section {
                Toggle("The job is done", isOn: $markCompleted)
                    .disabled(selected == nil || done != nil)
            } footer: {
                Text(markCompleted
                     ? "Also signs completion for this job as you, so it moves to Finished. It doesn't record a payment or change the job's status."
                     : "Accepting links this item to the job. It doesn't record a payment or change the job's status.")
            }

            Section {
                DisclosureGroup("Source · \(WorkMoneyCopy.source(item.source))") {
                    if let sender = item.evidence.sender, !sender.isEmpty {
                        LabeledContent("From", value: sender).font(.footnote)
                    }
                    if let subject = item.evidence.subject, !subject.isEmpty {
                        LabeledContent("Subject", value: subject).font(.footnote)
                    }
                    if let excerpt = item.evidence.excerpt, !excerpt.isEmpty {
                        Text(excerpt).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    ForEach(item.evidence.attachments, id: \.self) { name in
                        Label(name, systemImage: "paperclip").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if let done {
                    Label(done, systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Button {
                        Task { await decide(accept: true) }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() } else { Text("Accept").bold() }
                            Spacer()
                        }
                    }
                    .disabled(busy || selected == nil)
                    Button(role: .destructive) {
                        Task { await decide(accept: false) }
                    } label: {
                        HStack {
                            Spacer()
                            Text("Reject")
                            Spacer()
                        }
                    }
                    .disabled(busy)
                }
                if let failure {
                    Text(failure).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(WorkMoneyCopy.kind(item.kind))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if selected == nil, item.proposals.count == 1 { selected = item.proposals[0].workOrderId } }
    }

    private func decide(accept: Bool) async {
        busy = true
        failure = nil
        defer { busy = false }
        if let reason = await MoneyReaders.decide(item, accept: accept, workOrderId: selected, markCompleted: markCompleted) {
            failure = "Couldn't save. \(reason)"
        } else {
            done = accept ? (markCompleted ? "Accepted · job signed done" : "Accepted") : "Rejected"
            onDecided()
        }
    }
}
