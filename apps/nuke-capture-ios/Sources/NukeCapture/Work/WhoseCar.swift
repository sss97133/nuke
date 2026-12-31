// WhoseCar.swift: "Whose car was it?", asked one car at a time at the top of Review.
//
// The server finds the work days that nothing on record gives an owner and sends the car with most of them first
// (my_signature_queue's "questions"). An answer is the person's own word about the days they worked on it:
// answer_whose_car files it, settles those days and replies with the next car. Nothing is worked out on the phone.

import SwiftUI
import Supabase

struct WhoseCarQuestion: Decodable, Equatable, Identifiable {
    struct Shop: Decodable, Equatable {
        let name: String?
        let role: String?

        enum CodingKeys: String, CodingKey {
            case name
            case role = "as"
        }
    }

    let vehicleId: String
    let vehicle: JobVehicleLabel?
    /// Their first and last day of work on it that nothing settles.
    let from: String
    let until: String
    let sessions: Int
    /// What is on record around those days: "arrival" (theirs, from a later day on), "departure" (theirs, up to an
    /// earlier one) or "owner" (nothing).
    let missing: String?
    let photo: String?
    let onFile: [Shop]

    var id: String { "\(vehicleId) \(from) \(until)" }
    var name: String { vehicle?.text ?? "This car" }

    enum CodingKeys: String, CodingKey {
        case kind, from, until, sessions, missing, photo
        case vehicleId = "ref_id"
        case vehicle = "vehicle_label"
        case onFile = "on_file"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(String.self, forKey: .kind) == "whose_car" else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "a question this version has no answers for")
        }
        vehicleId = try c.decode(String.self, forKey: .vehicleId)
        vehicle = try? c.decode(JobVehicleLabel.self, forKey: .vehicle)
        from = try c.decode(String.self, forKey: .from)
        until = try c.decode(String.self, forKey: .until)
        sessions = try c.decode(Int.self, forKey: .sessions)
        missing = try? c.decode(String.self, forKey: .missing)
        photo = try? c.decode(String.self, forKey: .photo)
        onFile = (try? c.decode([Shop].self, forKey: .onFile)) ?? []
    }

    /// "137 sessions, Apr 2016 to Oct 2026"; "1 session in May 2025".
    var work: String {
        let n = sessions == 1 ? "1 session" : "\(sessions.formatted()) sessions"
        let first = Self.month(from), last = Self.month(until)
        return first == last ? "\(n) in \(first)" : "\(n), \(first) to \(last)"
    }

    /// What the record already says, so the answer can start from it.
    var hint: String? {
        switch missing {
        case "arrival": return "On record as yours later."
        case "departure": return "On record as yours before."
        default:
            let shops = onFile.compactMap { shop in
                shop.name.map { name in
                    switch shop.role {
                    case "owner": "\(name) as owner"
                    case "consigner": "\(name) as consigner"
                    default: "\(name) as seller"
                    }
                }
            }
            return shops.isEmpty ? nil : "On file: " + shops.joined(separator: ", ") + "."
        }
    }

    static func month(_ ymd: String) -> String {
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.timeZone = TimeZone(identifier: "UTC")
        read.dateFormat = "yyyy-MM-dd"
        guard let day = read.date(from: String(ymd.prefix(10))) else { return ymd }
        read.dateFormat = "MMM yyyy"
        return read.string(from: day)
    }
}

/// What the queue holds beside its signatures. A question of another kind is left out, not shown as a row nobody can answer.
struct WhoseCarQuestions: Decodable, Equatable {
    let items: [WhoseCarQuestion]
    /// How many cars are open in all; the queue carries the first few.
    let cars: Int

    private struct Slot: Decodable {
        let item: WhoseCarQuestion?
        init(from decoder: Decoder) throws { item = try? WhoseCarQuestion(from: decoder) }
    }

    enum CodingKeys: String, CodingKey { case items, cars }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = ((try? c.decode([Slot].self, forKey: .items)) ?? []).compactMap(\.item)
        cars = (try? c.decode(Int.self, forKey: .cars)) ?? items.count
    }
}

enum WhoseCarAnswer: Equatable {
    case mine, notMine, unknown, takenBack
    /// About when it changed hands, yyyy-MM-dd. The server keeps the last day of work before it and the first after.
    case becameMine(String), stoppedBeingMine(String)

    var whose: String {
        switch self {
        case .mine, .becameMine: "own"
        case .notMine, .stoppedBeingMine: "other"
        case .unknown: "unknown"
        case .takenBack: "take_back"
        }
    }

    var changedOn: String? {
        switch self {
        case .becameMine(let day), .stoppedBeingMine(let day): day
        default: nil
        }
    }

    var words: String {
        switch self {
        case .mine: "yours"
        case .notMine: "not yours"
        case .unknown: "you don't know"
        case .takenBack: "taken back"
        case .becameMine(let day): "yours from about \(WhoseCarQuestion.month(day))"
        case .stoppedBeingMine(let day): "yours until about \(WhoseCarQuestion.month(day))"
        }
    }
}

struct WhoseCarReply: Decodable, Equatable {
    /// How many of the days asked about are settled now; nil when the half-hourly job is at them and will do it.
    let settled: Int?
    let carsLeft: Int
    let next: WhoseCarQuestion?

    enum CodingKeys: String, CodingKey {
        case settled, next
        case carsLeft = "cars_left"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settled = try? c.decode(Int.self, forKey: .settled)
        carsLeft = try c.decode(Int.self, forKey: .carsLeft)
        next = try? c.decode(WhoseCarQuestion.self, forKey: .next)
    }

    static func file(_ question: WhoseCarQuestion, _ answer: WhoseCarAnswer, _ request: UUID) async -> JobLoad<WhoseCarReply> {
        struct P: Encodable {
            let p_vehicle_id: String, p_from: String, p_until: String, p_whose: String
            let p_changed_on: String?
            let p_request_id: String
        }
        return await JobReaders.call("answer_whose_car") {
            try await SupabaseService.client.rpc("answer_whose_car", params: P(
                p_vehicle_id: question.vehicleId, p_from: question.from, p_until: question.until, p_whose: answer.whose,
                p_changed_on: answer.changedOn, p_request_id: request.uuidString.lowercased())).execute().data
        }
    }
}

/// The question on screen and the last answer. One copy, so the Inbox row and Review agree.
@MainActor final class WhoseCarAsking: ObservableObject {
    static let shared = WhoseCarAsking()

    struct Saved: Equatable {
        let question: WhoseCarQuestion
        let answer: WhoseCarAnswer
        let settled: Int?

        var text: String {
            let said = "\(question.name): \(answer.words)."
            guard let settled else { return said + " Your record follows within the hour." }
            return settled == 0 ? said : said + (settled == 1 ? " 1 session settled." : " \(settled.formatted()) sessions settled.")
        }
    }

    @Published private(set) var question: WhoseCarQuestion?
    @Published private(set) var carsLeft = 0
    @Published private(set) var saved: Saved?
    @Published private(set) var busy = false
    @Published private(set) var refusal: JobRefusal?

    private var account: String?
    /// Answered since the app started: a queue read before the answer can't bring the question back.
    private var answered: Set<String> = []
    /// The same tap sent again after a failure keeps its id, so it is filed once.
    private var attempt: (question: String, answer: WhoseCarAnswer, id: UUID)?
    private let file: (WhoseCarQuestion, WhoseCarAnswer, UUID) async -> JobLoad<WhoseCarReply>

    init(file: @escaping (WhoseCarQuestion, WhoseCarAnswer, UUID) async -> JobLoad<WhoseCarReply> = WhoseCarReply.file) { self.file = file }

    /// What the server has open for this account.
    func take(_ open: WhoseCarQuestions?, for user: String?) {
        if user != account {
            question = nil; carsLeft = 0; saved = nil; busy = false; refusal = nil; answered = []; attempt = nil
            account = user
        }
        guard !busy, user != nil else { return }
        let items = open?.items ?? []
        question = items.first { !answered.contains($0.id) }
        carsLeft = question == nil ? 0 : (open?.cars ?? 0) - items.filter { answered.contains($0.id) }.count
    }

    func answer(_ answer: WhoseCarAnswer) async {
        guard let question else { return }
        await send(question, answer)
    }

    func takeBack() async {
        guard let saved else { return }
        await send(saved.question, .takenBack)
    }

    private func send(_ asked: WhoseCarQuestion, _ answer: WhoseCarAnswer) async {
        guard !busy else { return }
        let me = account
        if attempt?.question != asked.id || attempt?.answer != answer { attempt = (asked.id, answer, UUID()) }
        guard let request = attempt?.id else { return }
        busy = true; refusal = nil
        let result = await file(asked, answer, request)
        guard account == me else { return }
        busy = false
        switch result {
        case .loaded(let reply):
            attempt = nil
            carsLeft = reply.carsLeft
            if answer == .takenBack {
                answered.remove(asked.id); saved = nil; question = asked
            } else {
                answered.insert(asked.id); saved = Saved(question: asked, answer: answer, settled: reply.settled); question = reply.next
            }
        case .refused(let why): refusal = why
        case .loading: break
        }
    }
}

struct WhoseCarSection: View {
    @ObservedObject var asking: WhoseCarAsking
    @State private var changedHands: WhoseCarQuestion?

    var body: some View {
        if asking.question != nil || asking.saved != nil {
            Section {
                if let saved = asking.saved { savedRow(saved) }
                if let question = asking.question {
                    card(question)
                    // On one row: a sheet on the section is given to every row of it, and then none of them opens.
                    answers(question).sheet(item: $changedHands) { question in
                        ChangedHandsSheet(question: question) { answer in Task { await asking.answer(answer) } }
                    }
                } else {
                    Text("That was the last one.").foregroundStyle(.secondary).accessibilityIdentifier("whose.done")
                }
            } footer: {
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    if let refusal = asking.refusal { Text(refusal.text).accessibilityIdentifier("whose.refused") }
                    if asking.question != nil {
                        Text("Your own word about the days you worked on it. It is not a title and not an ownership record.")
                    }
                }
            }
        }
    }

    private func card(_ question: WhoseCarQuestion) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Whose car was it?").font(.headline).accessibilityIdentifier("whose.question")
                Spacer(minLength: NukeSpace.md)
                Text(asking.carsLeft == 1 ? "1 car" : "\(asking.carsLeft.formatted()) cars")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            NukePhoto(url: NukeImage.thumb(question.photo, width: 900))
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(question.name).font(.headline).accessibilityIdentifier("whose.car")
                Text(question.work).font(.subheadline).foregroundStyle(.secondary)
                if let hint = question.hint { Text(hint).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, NukeSpace.xs)
        .id(question.id)
    }

    /// Four answers of one size. A stretch of one day can't have changed hands inside it.
    private func answers(_ question: WhoseCarQuestion) -> some View {
        Grid(horizontalSpacing: NukeSpace.sm, verticalSpacing: NukeSpace.sm) {
            GridRow {
                choice("Mine", "whose.mine") { Task { await asking.answer(.mine) } }
                choice("Not mine", "whose.notMine") { Task { await asking.answer(.notMine) } }
            }
            GridRow {
                if question.from < question.until {
                    choice("It changed hands", "whose.changed") { changedHands = question }
                    choice("I don't know", "whose.unknown") { Task { await asking.answer(.unknown) } }
                } else {
                    choice("I don't know", "whose.unknown") { Task { await asking.answer(.unknown) } }.gridCellColumns(2)
                }
            }
        }
        .padding(.vertical, NukeSpace.xs)
        .disabled(asking.busy)
    }

    private func choice(_ title: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
            .buttonStyle(NukeQuietButtonStyle(inset: NukeSpace.sm))
            .accessibilityIdentifier(id)
    }

    private func savedRow(_ saved: WhoseCarAsking.Saved) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NukeSpace.md) {
            Label(saved.text, systemImage: "checkmark").font(.subheadline).accessibilityIdentifier("whose.saved")
            Spacer(minLength: 0)
            Button("Take back") { Task { await asking.takeBack() } }
                .font(.subheadline).buttonStyle(.borderless).disabled(asking.busy)
                .accessibilityIdentifier("whose.takeBack")
        }
    }
}

/// About when it became theirs, or stopped being. Save waits for a day to be picked: the one it opens on is nobody's word.
private struct ChangedHandsSheet: View {
    let question: WhoseCarQuestion
    let save: (WhoseCarAnswer) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var became = true
    @State private var picked = false
    @State private var day: Date
    private let days: ClosedRange<Date>

    init(question: WhoseCarQuestion, save: @escaping (WhoseCarAnswer) -> Void) {
        self.question = question; self.save = save
        let last = Self.date(question.until)
        let first = min(last, Calendar.current.date(byAdding: .day, value: 1, to: Self.date(question.from)) ?? last)
        days = first...last
        _day = State(initialValue: first)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What happened", selection: $became) {
                        Text("It became mine").tag(true)
                        Text("It stopped being mine").tag(false)
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
                Section {
                    DatePicker("About when", selection: $day, in: days, displayedComponents: .date)
                        .onChange(of: day) { picked = true }
                        .accessibilityIdentifier("whose.day")
                } footer: {
                    Text("Near enough will do. It decides which of your work days were on your own car.")
                }
            }
            .navigationTitle(question.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(became ? .becameMine(Self.ymd(day)) : .stoppedBeingMine(Self.ymd(day)))
                        dismiss()
                    }
                    .disabled(!picked)
                    .accessibilityIdentifier("whose.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// A day as the picker shows it, in the phone's own calendar.
    static func date(_ ymd: String) -> Date {
        let parts = ymd.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return Date() }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date()
    }

    static func ymd(_ date: Date) -> String {
        let d = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }
}
