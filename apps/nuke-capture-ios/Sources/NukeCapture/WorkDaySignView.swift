// Days are proposed from photographs. A skip stays local to the account on this
// device. Confirmation always uses the existing accountable session writers.
import SwiftUI
import Observation

/// An Inbox request, the work-day list and a vehicle's recorded labor can
/// describe the same session. Persist only its ID, scoped to this account.
/// A request missing from a partial response may still be pending.
@MainActor @Observable
final class WorkDaySkips {
    static let shared = WorkDaySkips()
    private var revision: UInt = 0

    /// Why a person says a day is wrong. refuse_work_sessions spells these the same.
    enum Reason: String, Codable, CaseIterable {
        case car, work, date
        var words: String {
            switch self {
            case .car: "Another car"
            case .work: "Not a work day"
            case .date: "Another date"
            }
        }
    }
    /// What was said about a day, and when. Without a reason it takes an earlier answer back. A plain skip says nothing
    /// about the day, so it has no note and is never sent.
    struct Note: Codable, Hashable { let reason: Reason?; let at: Date }

    private func key(_ owner: String) -> String {
        "workDays.skipped.v1." + owner.lowercased()
    }
    private func notesKey(_ owner: String) -> String {
        "workDays.notRight.v1." + owner.lowercased()
    }

    /// What the server hasn't answered yet, by session id.
    func notes(for owner: String?, in defaults: UserDefaults = .standard) -> [String: Note] {
        _ = revision
        guard let owner, !owner.isEmpty, let data = defaults.data(forKey: notesKey(owner)) else { return [:] }
        return (try? JSONDecoder().decode([String: Note].self, from: data)) ?? [:]
    }

    func ids(for owner: String?, in defaults: UserDefaults = .standard) -> Set<String> {
        _ = revision
        guard let owner, !owner.isEmpty else { return [] }
        return Set(defaults.stringArray(forKey: key(owner)) ?? [])
    }

    func set(_ skipped: Bool, id: String, for owner: String, in defaults: UserDefaults = .standard) {
        change([id], for: owner, in: defaults) { id, ids, notes in
            if skipped { ids.insert(id) } else {
                ids.remove(id)
                if notes[id]?.reason != nil { notes[id] = Note(reason: nil, at: Date()) }
            }
        }
    }

    /// The person has said such a day is right after all, so no list passes over it any more.
    func unskip(_ said: [String], for owner: String, in defaults: UserDefaults = .standard) {
        change(said, for: owner, in: defaults) { id, ids, _ in ids.remove(id) }
    }

    /// A day said to be wrong leaves the lists that ask about it. No reason takes that back.
    func say(_ reason: Reason?, _ said: [String], for owner: String, in defaults: UserDefaults = .standard, now: Date = Date()) {
        change(said, for: owner, in: defaults) { id, ids, notes in
            if reason == nil { ids.remove(id) } else { ids.insert(id) }
            notes[id] = Note(reason: reason, at: now)
        }
    }

    /// The server has answered for these days, so the phone stops keeping them.
    func settle(_ answered: [String], for owner: String, in defaults: UserDefaults = .standard) {
        change(answered, for: owner, in: defaults) { id, ids, notes in
            if notes.removeValue(forKey: id)?.reason != nil { ids.remove(id) }
        }
    }

    /// What is still to be sent, oldest first: a call takes one reason, one time and at most 1,000 days.
    func unsent(for owner: String?, in defaults: UserDefaults = .standard) -> [(note: Note, ids: [String])] {
        Dictionary(grouping: notes(for: owner, in: defaults), by: \.value).sorted { $0.key.at < $1.key.at }.flatMap { note, rows in
            let ids = rows.map(\.key).sorted()
            return stride(from: 0, to: ids.count, by: 1000).map { (note, Array(ids[$0..<min($0 + 1000, ids.count)])) }
        }
    }

    private func change(_ changed: [String], for owner: String, in defaults: UserDefaults,
                        _ edit: (String, inout Set<String>, inout [String: Note]) -> Void) {
        let changed = Set(changed.map { $0.lowercased() }).subtracting([""])
        guard !owner.isEmpty, !changed.isEmpty else { return }
        let before = notes(for: owner, in: defaults)
        var skipped = ids(for: owner, in: defaults), after = before
        for id in changed { edit(id, &skipped, &after) }
        defaults.set(skipped.sorted(), forKey: key(owner))
        if after != before { defaults.set(try? JSONEncoder().encode(after), forKey: notesKey(owner)) }
        revision &+= 1
    }
}

@MainActor
final class WorkDaySignEngine: ObservableObject {
    struct WorkDay: Identifiable, Sendable, Equatable {
        let id: String                 // work_sessions.id
        let vehicleId: String?
        let sessionDate: String        // yyyy-MM-dd
        let durationMinutes: Int
        let vehicleLabel: String
        var vehicleMake: String? = nil
        var vehicleModel: String? = nil
    }

    struct Batch: Identifiable {
        let id = UUID()
        let owner: String
        let vehicleId: String?
        let rows: [WorkDay]
    }

    typealias ReadDays = (String) async throws -> [WorkDay]
    typealias ConfirmOne = (String) async throws -> Bool
    typealias ConfirmBatch = ([String]) async throws -> Int

    private let defaults: UserDefaults
    private let account: () -> String?
    private let read: ReadDays
    private let confirmOne: ConfirmOne
    private let confirmBatch: ConfirmBatch
    private var owner: String?
    @Published private(set) var days: [WorkDay] = []
    @Published private(set) var loaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSigning = false
    @Published private(set) var loadError: String?
    @Published private(set) var note: String?

    init(defaults: UserDefaults = .standard, account: @escaping () -> String? = { SupabaseService.currentUserId },
         read: ReadDays? = nil, confirmOne: ConfirmOne? = nil, confirmBatch: ConfirmBatch? = nil) {
        self.defaults = defaults
        self.account = account
        self.read = read ?? Self.readDays
        self.confirmOne = confirmOne ?? { try await JobReaders.confirmDay(id: $0) }
        self.confirmBatch = confirmBatch ?? { ids in
            try await SupabaseService.client
                .rpc("confirm_work_sessions_bulk", params: BulkSignParams(p_session_ids: ids, p_confirm: true))
                .execute().value
        }
    }

    private func rows(skipped: Bool) -> [WorkDay] {
        let ids = WorkDaySkips.shared.ids(for: owner, in: defaults)
        return days.filter { ids.contains($0.id.lowercased()) == skipped }
    }

    var pending: [WorkDay] { rows(skipped: false) }
    var skipped: [WorkDay] { rows(skipped: true) }

    func skip(_ day: WorkDay) { setSkipped(true, day) }
    func restore(_ day: WorkDay) { setSkipped(false, day) }
    private func setSkipped(_ value: Bool, _ day: WorkDay) {
        guard let owner, owner == account(), days.contains(day), !isSigning, !isLoading else { return }
        WorkDaySkips.shared.set(value, id: day.id, for: owner, in: defaults)
        note = nil
    }

    @discardableResult private func stillCurrent(_ expected: String) -> Bool {
        guard account() == expected, owner == expected else {
            owner = nil
            days = []
            loaded = false
            note = nil
            loadError = "Account changed. Reopen work days."
            return false
        }
        return true
    }

    func load() async {
        guard !isLoading, !isSigning else { return }
        guard let account = account() else {
            owner = nil
            note = nil
            days = []
            loaded = false
            loadError = "Sign in to load your work days."
            return
        }
        if owner != account {
            days = []
            loaded = false
        }
        owner = account
        note = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await read(account)
            guard stillCurrent(account), !Task.isCancelled else { return }
            days = fresh
            loaded = true
            loadError = nil
        } catch {
            if stillCurrent(account) { loadError = "Couldn’t load your work days. Retry." }
        }
    }

    /// Take the days another screen already shows. Signing still rechecks them against the record first.
    func show(_ rows: [WorkDay]) {
        owner = account()
        days = rows
        loaded = owner != nil
        loadError = nil
        note = nil
    }

    func batch(vehicleId: String? = nil) -> Batch? {
        guard let owner, owner == account(), loaded, loadError == nil, !isLoading, !isSigning else { return nil }
        let rows = pending.filter { vehicleId == nil || $0.vehicleId == vehicleId }
        guard !rows.isEmpty else { return nil }
        return Batch(owner: owner, vehicleId: vehicleId, rows: rows)
    }

    /// Recheck the exact selected records and the scope shown before submitting.
    /// A change in the actor, car, date, minutes or membership cancels this attempt.
    private func recheck(_ rows: [WorkDay], vehicleId: String?, single: Bool, account: String) async throws -> Bool {
        let fresh = try await read(account)
        guard stillCurrent(account), !Task.isCancelled else { return false }
        days = fresh
        let actual = pending.filter { vehicleId == nil || $0.vehicleId == vehicleId }
        guard single ? (rows.count == 1 && rows.allSatisfy(actual.contains)) : rows == actual else {
            note = "These days changed. Review the current list before confirming."
            return false
        }
        return true
    }

    @discardableResult func sign(_ day: WorkDay) async -> Bool {
        guard let owner, stillCurrent(owner), !isLoading, !isSigning, loadError == nil, pending.contains(day) else { return false }
        isSigning = true
        note = nil
        defer { isSigning = false }
        do {
            guard try await recheck([day], vehicleId: day.vehicleId, single: true, account: owner) else { return false }
            let accepted = try await confirmOne(day.id)
            guard stillCurrent(owner) else { return false }
            guard accepted else {
                note = "No confirmation for this day. Check the record before trying again."
                return false
            }
            days.removeAll { $0.id == day.id }
            note = "Day confirmed."
            return true
        } catch {
            if stillCurrent(owner) { note = "Couldn’t verify confirmation. Pull down to refresh." }
            return false
        }
    }

    /// The writer returns only a count. A partial reply cannot identify any
    /// individual success, so refresh the pending list before allowing a retry.
    /// True only when every selected day was confirmed.
    @discardableResult func signBatch(_ batch: Batch, selected: Set<String>) async -> Bool {
        guard !isSigning, !isLoading, loadError == nil, stillCurrent(batch.owner), !selected.isEmpty else { return false }
        let ids = batch.rows.map(\.id).filter { selected.contains($0) }
        guard ids.count == selected.count, Set(ids) == selected else {
            note = "Selection changed. Choose the days again."
            return false
        }
        isSigning = true
        note = nil
        defer { isSigning = false }
        do {
            guard try await recheck(batch.rows, vehicleId: batch.vehicleId, single: false, account: batch.owner) else { return false }
            let count = try await confirmBatch(ids)
            guard stillCurrent(batch.owner) else { return false }
            if count == ids.count {
                days.removeAll { selected.contains($0.id) }
                note = count == 1 ? "Day confirmed." : "\(count) days confirmed."
                return true
            } else {
                note = (0..<ids.count).contains(count)
                    ? "\(count) of \(ids.count) confirmed. Check the remaining days."
                    : "Unexpected reply. Check the remaining days."
                do {
                    let fresh = try await read(batch.owner)
                    guard stillCurrent(batch.owner) else { return false }
                    days = fresh
                } catch {
                    if stillCurrent(batch.owner) { loadError = "Couldn’t verify remaining days. Retry." }
                }
            }
        } catch {
            if stillCurrent(batch.owner) { note = "Couldn’t verify confirmation. Pull down to refresh." }
        }
        return false
    }

    // ─── DB shapes ───────────────────────────────────────────────────────────
    private struct VehicleRow: Decodable {
        let id: String; let year: Int?; let make: String?; let model: String?
        var label: String {
            let s = [year.map(String.init), make, model].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: " ").uppercased()
            return s.isEmpty ? "UNKNOWN VEHICLE" : s
        }
    }
    private struct SessionRow: Decodable {
        let id: String; let vehicle_id: String?; let session_date: String; let duration_minutes: Int?
    }
    private struct ImageRow: Decodable { let image_url: String?; let vision_analyzed_at: String?; let hint: PhotoVehicleCheck.Hint? }
    private struct BulkSignParams: Encodable { let p_session_ids: [String]; let p_confirm: Bool }

    private static func readDays(_ userId: String) async throws -> [WorkDay] {
        let vehicles: [VehicleRow] = try await SupabaseService.client.from("vehicles")
            .select("id, year, make, model")
            .or("user_id.eq.\(userId),owner_id.eq.\(userId)")
            .neq("make", value: "UNRESOLVED")
            .execute().value
        guard !vehicles.isEmpty else { return [] }
        let byId = Dictionary(uniqueKeysWithValues: vehicles.map { ($0.id, $0) })

        let rows: [SessionRow] = try await SupabaseService.client.from("work_sessions")
            .select("id, vehicle_id, session_date, duration_minutes")
            .in("vehicle_id", values: vehicles.map(\.id))
            .is("owner_confirmed_at", value: nil)
            .gt("duration_minutes", value: 0)
            .order("session_date", ascending: false)
            .order("id", ascending: true)
            .limit(250)
            .execute().value

        return rows.map { r in
            WorkDay(id: r.id, vehicleId: r.vehicle_id, sessionDate: r.session_date,
                    durationMinutes: r.duration_minutes ?? 0,
                    vehicleLabel: r.vehicle_id.flatMap { byId[$0]?.label } ?? "UNKNOWN VEHICLE",
                    vehicleMake: r.vehicle_id.flatMap { byId[$0]?.make },
                    vehicleModel: r.vehicle_id.flatMap { byId[$0]?.model })
        }
    }

    /// Up to twelve photos from the vehicle and day and how many of
    /// them a vision pass has read. A day filed by date and place alone has no visual evidence that
    /// the photos show this car (2026-10-19: Mustang photos proposed for a '79 truck).
    func photoReads(for day: WorkDay) async -> (urls: [String], checked: Int, verdict: PhotoVehicleCheck.Verdict) {
        guard let vid = day.vehicleId else { return ([], 0, .noReads) }
        let rows: [ImageRow] = (try? await SupabaseService.client.from("vehicle_images")
            .select("image_url,vision_analyzed_at,hint:ai_scan_metadata->classification->vehicle_hints")
            .eq("vehicle_id", value: vid)
            .gte("taken_at", value: "\(day.sessionDate)T00:00:00")
            .lte("taken_at", value: "\(day.sessionDate)T23:59:59.999")
            .eq("is_external", value: false)
            .order("taken_at", ascending: true)
            .limit(12)
            .execute().value) ?? []
        let shown = rows.filter { !($0.image_url ?? "").isEmpty }
        return (shown.compactMap { $0.image_url },
                shown.filter { $0.vision_analyzed_at != nil || $0.hint != nil }.count,
                PhotoVehicleCheck.verdict(hints: shown.compactMap(\.hint), make: day.vehicleMake, model: day.vehicleModel))
    }

    static func minutesLabel(_ m: Int) -> String {
        m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m) min"
    }
    /// "2021-05-20" → "MAY 20 2021"
    static func prettyDate(_ ymd: String) -> String {
        let p = ymd.split(separator: "-")
        guard p.count == 3, let mo = Int(p[1]), let dy = Int(p[2]) else { return ymd }
        let names = ["", "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        let mn = (1...12).contains(mo) ? names[mo] : String(p[1]).uppercased()
        return "\(mn) \(dy) \(p[0])"
    }
}

struct WorkDaySignView: View {
    @StateObject private var engine = WorkDaySignEngine()
    @State private var review: WorkDaySignEngine.Batch?
    @State private var skipped = false
    @State private var opened: String?

    var body: some View {
        List {
            if let error = engine.loadError {
                Section {
                    Text(error)
                    Button("Retry") { Task { await engine.load() } }
                }
            } else if !engine.loaded {
                ProgressView("Reading days…")
            } else {
                if let note = engine.note {
                    Text(note).font(.subheadline).accessibilityIdentifier("days.result")
                }
                if !engine.skipped.isEmpty {
                    Button { skipped = true } label: {
                        Label("Skipped on this device · \(engine.skipped.count)", systemImage: "tray")
                    }
                    .accessibilityIdentifier("days.skipped")
                }
                Section {
                    if engine.pending.isEmpty {
                        Text(engine.skipped.isEmpty ? "No pending days in this read." : "All remaining days in this read are skipped.")
                            .foregroundStyle(.secondary)
                        Button("Check for more days") { Task { await engine.load() } }
                    }
                    ForEach(engine.pending) { day in
                        Button { opened = day.id } label: {
                            HStack {
                                WorkDayRow(day: day)
                                Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption.bold())
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("days.open." + day.id)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Skip") { engine.skip(day) }
                        }
                    }
                } header: {
                    if !engine.pending.isEmpty { Text("To review · \(engine.pending.count)") }
                } footer: {
                    Text("Times are estimated from photos. Review the car and date before you confirm. Up to 250 days are loaded at a time.")
                }
            }
        }
        .navigationTitle("Work days")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if engine.loaded, !engine.pending.isEmpty, engine.loadError == nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Select") { review = engine.batch() }
                        .accessibilityIdentifier("days.select")
                        .disabled(engine.isSigning || engine.isLoading)
                }
            }
        }
        .refreshable { await engine.load() }
        .task { if !engine.loaded { await engine.load() } }
        .navigationDestination(item: $opened) { id in
            WorkDayJournal(engine: engine, start: id)
        }
        .sheet(item: $review) { batch in WorkDayBatchView(engine: engine, batch: batch) }
        .sheet(isPresented: $skipped) { SkippedDaysView(engine: engine) }
    }
}

private struct WorkDayRow: View {
    let day: WorkDaySignEngine.WorkDay

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(day.vehicleLabel).font(.subheadline.weight(.semibold))
            Text("\(WorkDaySignEngine.prettyDate(day.sessionDate)) · \(WorkDaySignEngine.minutesLabel(day.durationMinutes)) estimated")
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct SkippedDaysView: View {
    @ObservedObject var engine: WorkDaySignEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(engine.skipped) { day in
                    VStack(alignment: .leading) {
                        WorkDayRow(day: day)
                        Button("Restore to review") {
                            engine.restore(day)
                            if engine.skipped.isEmpty { dismiss() }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("days.restore." + day.id)
                    }
                }
            }
            .navigationTitle("Skipped on this device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// A batch is an explicit selection. Scrolling, looking at photos, dismissing
/// the sheet and restoring a day never submit a confirmation.
private struct WorkDayBatchView: View {
    @ObservedObject var engine: WorkDaySignEngine
    let batch: WorkDaySignEngine.Batch
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var reviewing = false

    var body: some View {
        let chosen = batch.rows.filter { selected.contains($0.id) }
        NavigationStack {
            List {
                if !reviewing {
                    Button(selected.count == batch.rows.count ? "Clear selection" : "Select all \(batch.rows.count)") {
                        selected = selected.count == batch.rows.count ? [] : Set(batch.rows.map(\.id))
                    }.accessibilityIdentifier("days.all")
                }
                Section {
                    ForEach(reviewing ? chosen : batch.rows) { day in
                        if reviewing {
                            WorkDayRow(day: day)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("days.confirming." + day.id)
                        } else {
                            Button {
                                if !selected.insert(day.id).inserted { selected.remove(day.id) }
                            } label: {
                                HStack {
                                    Image(systemName: selected.contains(day.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(Color.accentColor)
                                    WorkDayRow(day: day)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("days.choose." + day.id)
                            .accessibilityAddTraits(selected.contains(day.id) ? .isSelected : [])
                        }
                    }
                } header: {
                    Text(reviewing ? "To confirm · \(chosen.count)" : "Available · \(batch.rows.count)")
                } footer: {
                    Text(reviewing ? "Confirming records these days as work you have verified."
                                   : "Choose only days you’ve checked. Skipped days stay out of this selection.")
                }
            }
            .navigationTitle(reviewing ? "Check selection" : "Select days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(reviewing ? "Edit" : "Cancel") {
                        if reviewing { reviewing = false } else { dismiss() }
                    }
                    .accessibilityIdentifier("days.cancel")
                }
                // Confirmation lives in a different place from Review.
                // A second tap at the same spot cannot send the selection.
                if reviewing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Confirm \(chosen.count)") {
                            let ids = selected
                            Task {
                                await engine.signBatch(batch, selected: ids)
                                dismiss()
                            }
                        }
                        .disabled(chosen.isEmpty)
                        .accessibilityIdentifier("days.commit")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !reviewing {
                    Button { reviewing = true } label: {
                        Text("Review \(chosen.count)").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).padding()
                    .accessibilityIdentifier("days.review")
                    .disabled(chosen.isEmpty)
                }
            }
            .disabled(engine.isSigning)
            .interactiveDismissDisabled(engine.isSigning)
        }
    }
}

private struct WorkDayJournal: View {
    @ObservedObject var engine: WorkDaySignEngine
    @State private var current: String
    @State private var review: WorkDaySignEngine.Batch?
    @Environment(\.dismiss) private var dismiss

    init(engine: WorkDaySignEngine, start: String) {
        self.engine = engine
        _current = State(initialValue: start)
    }

    var body: some View {
        TabView(selection: $current) {
            ForEach(engine.pending) { day in
                WorkDayEvidence(day: day, engine: engine, review: { review = $0 }, close: { dismiss() })
                    .tag(day.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .navigationTitle("Check day")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $review, onDismiss: {
            if !engine.pending.contains(where: { $0.id == current }) || engine.loadError != nil { dismiss() }
        }) { batch in
            WorkDayBatchView(engine: engine, batch: batch)
        }
    }
}

private struct WorkDayEvidence: View {
    let day: WorkDaySignEngine.WorkDay
    @ObservedObject var engine: WorkDaySignEngine
    let review: (WorkDaySignEngine.Batch) -> Void
    let close: () -> Void
    @State private var photos: [String] = []
    @State private var checked = 0
    @State private var verdict: PhotoVehicleCheck.Verdict = .noReads
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WorkDayRow(day: day)
                if !loaded {
                    ProgressView("Checking photos…")
                } else if photos.isEmpty {
                    Label("No photos available to check here.", systemImage: "photo")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    if case .conflicts(let readAs, let n, let of) = verdict {
                        Label("\(n) of \(of) readings suggest \(readAs). Check the vehicle or skip this day.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                    if checked < photos.count {
                        Text("\(checked) of \(photos.count) pictures have a visual check. The others were grouped by date and place.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if photos.count == 12 {
                        Text("First 12 photos").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(photos.indices, id: \.self) { i in
                        CachedAsyncImage(url: NukeImage.thumb(photos[i], width: 1000)) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Color(.secondarySystemFill).aspectRatio(4 / 3, contentMode: .fit).overlay { ProgressView() }
                        }
                    }
                }
                if let id = day.vehicleId, let batch = engine.batch(vehicleId: id), batch.rows.count > 1 {
                    Button("Select days for this car · \(batch.rows.count)") { review(batch) }
                        .accessibilityIdentifier("days.vehicle." + day.id)
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Skip") { engine.skip(day); close() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("days.skip." + day.id)
                Button {
                    Task { _ = await engine.sign(day); close() }
                } label: {
                    Text("Confirm this day").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("days.single." + day.id)
                .disabled(!loaded)
            }
            .controlSize(.large)
            .padding()
            .background(.bar)
        }
        .disabled(engine.isSigning)
        .task(id: day.id) {
            let read = await engine.photoReads(for: day)
            guard !Task.isCancelled else { return }
            photos = read.urls
            checked = read.checked
            verdict = read.verdict
            loaded = true
        }
    }
}
