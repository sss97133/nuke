import SwiftUI
import Supabase

/// The owner's private notes describe what was written. Matching the date alone
/// cannot allocate an entry to a particular car, work session or payment.
struct DayWorkingNotes: Decodable {
    struct Filters: Decodable {
        let from, to: String?
    }
    struct Entry: Decodable {
        let r: Int
        let d: String?
        let t: String
    }
    struct Table: Decodable, Identifiable {
        let cell_id: UUID
        let workbook, sheet, table: String?
        let rows_matched: Int
        let rows: [Entry]
        var id: UUID { cell_id }

        // The RPC includes undated context. Never present it as a dated entry.
        func entries(on date: String) -> [Entry] {
            rows.filter { $0.d == date && !$0.t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }

    let trust_tier: String
    let filters: Filters
    let tables_matched: Int
    let tables: [Table]

    func covers(_ date: String) -> Bool {
        trust_tier == "owner_working_notes_contextual" && filters.from == date && filters.to == date
    }

    var limited: Bool {
        tables_matched > tables.count || tables.contains { $0.rows_matched > $0.rows.count }
    }
}

/// Only the owner day receipt offers this drill. No extra reads on opening a day.
struct DayWorkingNotesLink: View {
    let userId: String
    let date: String
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        if let account = UUID(uuidString: userId),
           session.viewerId == account.uuidString.lowercased(),
           session.viewerId == SupabaseService.currentUserId {
            NavigationLink {
                DayWorkingNotesView(account: account, date: date)
            } label: {
                Label("Check spreadsheet entries", systemImage: "tablecells")
            }
        }
    }
}

private struct DayWorkingNotesView: View {
    let account: UUID
    let date: String
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var phase
    @State private var requests = ReadRequestGuard()
    @State private var result: DayWorkingNotes?
    @State private var failed = false

    private var current: Bool {
        session.viewerId == account.uuidString.lowercased() && session.viewerId == SupabaseService.currentUserId
    }

    var body: some View {
        Group {
            if !current {
                ContentUnavailableView("Account changed", systemImage: "person.crop.circle")
            } else if let result {
                List {
                    Section {
                        Text("Entries dated \(date) across your imported workbooks. A shared date alone does not establish work on a particular vehicle or confirm a payment.")
                    } footer: {
                        if result.limited {
                            Text("Some tables or rows were outside the reader’s limit.")
                        }
                    }
                    if !result.tables.contains(where: { !$0.entries(on: date).isEmpty }) {
                        Text("No dated entries in the returned rows.").foregroundStyle(.secondary)
                    }
                    ForEach(result.tables) { source in
                        let rows = source.entries(on: date)
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows, id: \.r) { entry in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(entry.t).textSelection(.enabled)
                                        Text("Row \(entry.r)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }
                            } header: {
                                Text([source.workbook, source.sheet, source.table].compactMap { $0 }.joined(separator: " › "))
                                    .textCase(nil)
                            }
                        }
                    }
                }
                .refreshable { await load() }
            } else if failed {
                ContentUnavailableView {
                    Label("Couldn’t load entries", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Retry") { Task { await load() } }
                }
            } else {
                ProgressView("Opening working notes…")
            }
        }
        .navigationTitle("Working notes")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: current) { await load() }
        .onChange(of: phase) { _, next in
            if next == .active { Task { await load() } }
        }
    }

    private struct Parameters: Encodable {
        let p_owner_id: UUID
        let p_from, p_to: String
        let p_limit = 100
        let p_rows = 50
    }

    @MainActor private func load() async {
        let ticket = requests.begin()
        result = nil
        failed = false
        guard current else { return }
        do {
            let params = Parameters(p_owner_id: account, p_from: date, p_to: date)
            let notes: DayWorkingNotes = try await SupabaseService.client
                .rpc("owner_working_notes", params: params).execute().value
            guard current, requests.isCurrent(ticket), !Task.isCancelled else { return }
            if notes.covers(date) { result = notes } else { failed = true }
        } catch {
            guard current, requests.isCurrent(ticket), !Task.isCancelled else { return }
            failed = true
        }
    }
}
