// VesselYear.swift — a yacht's last 365 days, its seasons here, and asking about a charter.
//
// The days and the season count come from v_island_vessel; nothing is counted here
// but squares. A blank day was not heard, which doesn't mean the yacht was away.

import SwiftUI

/// One published or heard season range, with its page.
struct VesselSeason: Codable, Hashable {
    let from: Int
    let to: Int
    let at_least: Int
    let occasion: String?
    let source: String?
    let url: String?
    let date: String?

    /// A season is named by the year it starts in: 2025 is the winter of 2025–26.
    static func winter(_ year: Int) -> String { "\(year)–" + String(format: "%02d", (year + 1) % 100) }
    var line: String {
        from == to ? [occasion, Self.winter(from)].compactMap { $0 }.joined(separator: ", ")
                   : [occasion, "at least \(at_least) of \(from) to \(to)"].compactMap { $0 }.joined(separator: ", ")
    }
}

/// 365 squares in week columns, Monday first: here, heard elsewhere, not heard. A tap names the day.
struct VesselYear: View {
    let marks: [Character]
    let ends: Date
    @State private var picked: Int?

    static let here = Color(red: 0.07, green: 0.24, blue: 0.42)
    static let elsewhere = here.opacity(0.30)
    static let blank = HeatRamp.color(0)
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private var heard: (here: Int, elsewhere: Int) {
        (marks.filter { $0 == "h" }.count, marks.filter { $0 == "e" }.count)
    }
    private func day(_ i: Int) -> Date { Self.calendar.date(byAdding: .day, value: i - (marks.count - 1), to: ends) ?? ends }
    /// Blank squares before the first day, so each row is one weekday.
    private var lead: Int { (Self.calendar.component(.weekday, from: day(0)) + 5) % 7 }
    private var columns: Int { (lead + marks.count + 6) / 7 }
    private func text(_ date: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.timeZone = Self.calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }
    private func words(_ mark: Character) -> String {
        mark == "h" ? "at St Barth" : mark == "e" ? "heard elsewhere" : "not heard"
    }

    private func squares(_ lead: Int) -> [Int: DaySquares.Mark] {
        var squares: [Int: DaySquares.Mark] = [:]
        for (i, mark) in marks.enumerated() where mark == "h" || mark == "e" {
            squares[i + lead] = DaySquares.Mark(color: mark == "h" ? Self.here : Self.elsewhere)
        }
        return squares
    }
    /// The day under a finger, if there is one.
    private func index(at point: CGPoint, width: CGFloat, lead: Int, columns: Int) -> Int? {
        let unit: CGFloat = width / (CGFloat(columns) - 0.16)
        let week = Int(point.x / unit), weekday = min(6, Int(point.y / unit))
        let i = week * 7 + weekday - lead
        return marks.indices.contains(i) ? i : nil
    }
    /// The day each month begins on, where its letter has room.
    private func firsts(_ lead: Int, _ columns: Int) -> [Int] {
        marks.indices.filter { i in
            Self.calendar.component(.day, from: day(i)) == 1 && (i + lead) / 7 < columns - 2
        }
    }
    /// Each month's letter under the week it begins in.
    private func months(_ lead: Int, _ columns: Int) -> some View {
        Text(" ").font(.caption2).frame(maxWidth: .infinity, alignment: .leading).overlay {
            GeometryReader { box in
                let unit = box.size.width / (CGFloat(columns) - 0.16)
                ForEach(firsts(lead, columns), id: \.self) { i in
                    Text(text(day(i), "MMMMM")).font(.caption2).foregroundStyle(.secondary).fixedSize().offset(x: CGFloat((i + lead) / 7) * unit)
                }
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    var body: some View {
        let lead = lead, columns = columns, heard = heard
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                DaySquares(columns: columns, rows: 7, first: lead, count: marks.count,
                           outlines: picked.map { [(square: $0 + lead, color: Color.primary)] } ?? [], marks: squares(lead))
                    .overlay {
                        GeometryReader { box in
                            Color.clear.contentShape(Rectangle()).onTapGesture { point in
                                let i = index(at: point, width: box.size.width, lead: lead, columns: columns)
                                picked = i == picked ? nil : i
                            }
                        }
                    }
                months(lead, columns)
            }
            if let picked {
                Text(text(day(picked), "d MMM yyyy") + ", " + words(marks[picked])).font(.subheadline)
            } else {
                HStack(spacing: 14) {
                    key(Self.here, "Here \(heard.here)")
                    key(Self.elsewhere, "Elsewhere \(heard.elsewhere)")
                    key(Self.blank, "Not heard \(marks.count - heard.here - heard.elsewhere)")
                }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last \(marks.count) days: \(heard.here) heard at St Barth, \(heard.elsewhere) heard elsewhere, \(marks.count - heard.here - heard.elsewhere) not heard")
        .accessibilityIdentifier("vessel.year")
    }

    private func key(_ color: Color, _ words: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(words)
        }
    }
}

/// Asks the house to check a yacht with its broker. Nothing is held or booked here.
struct VesselRequest: View {
    let vessel: IslandVessel
    @State private var from = Date.now.addingTimeInterval(7 * 86400)
    @State private var nights = 7
    @State private var guests = 6
    @State private var note = ""
    @State private var sending = false
    @State private var result: IslandRequest?
    @State private var requests = RequestStore.shared
    @Environment(\.dismiss) private var dismiss

    private var key: String { "yacht:" + vessel.id }
    private var asked: IslandRequest? { result ?? requests.requests.first { $0.context["unit"] == key && !RequestLadder.isClosed($0.status) } }
    private var most: Int { max(1, vessel.guests ?? 12) }

    var body: some View {
        Form {
            if let asked {
                Section {
                    Text(asked.status == "unsent" ? "No receipt yet" : RequestLadder.label(asked.status)).font(.headline)
                        .accessibilityIdentifier("yacht.request.status")
                    VStack(alignment: .leading, spacing: 8) {
                        Text(asked.status == "unsent"
                             ? requests.unsentLine(asked)
                             : "Request received. Check Requests for a reply. Nothing is held until the broker confirms.")
                        NoticeAsk(request: asked)
                    }
                }
            } else {
                Section {
                    DatePicker("From", selection: $from, in: Date.now..., displayedComponents: .date)
                    Stepper("Nights   \(nights)", value: $nights, in: 1...60)
                    Stepper("Guests   \(guests)", value: $guests, in: 1...most)
                    TextField("Anything we should know?", text: $note, axis: .vertical).lineLimit(2...5)
                        .onChange(of: note) { note = String(note.prefix(600)) }
                } footer: {
                    Text(["The house checks dates and price" + (vessel.charter_company.map { " with \($0)" } ?? " with the broker") + ".",
                          vessel.weeklyRate.map { "Published rate: \($0) a week." }, requests.gateLine].compactMap { $0 }.joined(separator: " "))
                        .accessibilityIdentifier("yacht.request.promise")
                }
                Section {
                    HouseButton(title: requests.sendLabel, busy: sending) { send() }
                        .disabled(sending).accessibilityIdentifier("yacht.request.send")
                }.houseRow()
            }
        }
        .houseForm().font(.avenir(16)).tint(.roomRed)
        .navigationTitle(vessel.title).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .environment(\.timeZone, IslandDay.zone)
        .onAppear { guests = min(guests, most) }
        .task { await requests.watchHouse() }
    }

    private func send() {
        guard !sending else { return }
        sending = true
        // The day on the island, whatever the phone's own time zone; the picker shows the same one.
        let day = IslandDay.key(from)
        let saving = requests.saves
        var lines = ["From \(day), \(nights) nights, \(guests) guests", "\(vessel.title), \(vessel.shape)"]
        if let company = vessel.charter_company { lines.append("Listed by \(company)") }
        if let page = vessel.charter_source_url ?? vessel.profile_source_url { lines.append(page) }
        if !note.isEmpty { lines.append(note) }
        Task {
            result = await RequestStore.shared.commit(
                kind: "yacht", subject: "Charter \(vessel.title)",
                context: ["unit": key, "from": day, "nights": String(nights), "guests": String(guests)],
                message: lines.joined(separator: "\n"), saving: saving)
            sending = false
        }
    }
}
