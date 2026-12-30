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
    static let blank = Color.secondary.opacity(0.13)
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

    var body: some View {
        let lead = lead, columns = columns, heard = heard
        VStack(alignment: .leading, spacing: 10) {
            Canvas { context, size in
                let unit = size.width / (CGFloat(columns) - 0.16)
                for i in marks.indices {
                    let at = i + lead
                    let rect = CGRect(x: CGFloat(at / 7) * unit, y: CGFloat(at % 7) * unit, width: unit * 0.84, height: unit * 0.84)
                    let color = marks[i] == "h" ? Self.here : marks[i] == "e" ? Self.elsewhere : Self.blank
                    context.fill(Path(roundedRect: rect, cornerRadius: unit * 0.15), with: .color(color))
                    if i == picked {
                        context.stroke(Path(roundedRect: rect.insetBy(dx: -unit * 0.08, dy: -unit * 0.08), cornerRadius: unit * 0.2),
                                       with: .color(.primary), lineWidth: 1.5)
                    }
                    let date = day(i)
                    if Self.calendar.component(.day, from: date) == 1, at / 7 < columns - 2 {
                        context.draw(Text(text(date, "MMMMM")).font(.caption2).foregroundStyle(.secondary),
                                     at: CGPoint(x: CGFloat(at / 7) * unit, y: 7 * unit + 3), anchor: .topLeading)
                    }
                }
            }
            .aspectRatio((CGFloat(columns) - 0.16) / 9.2, contentMode: .fit)
            .overlay {
                GeometryReader { box in
                    Color.clear.contentShape(Rectangle()).onTapGesture { point in
                        let unit = box.size.width / (CGFloat(columns) - 0.16)
                        let i = Int(point.x / unit) * 7 + min(6, Int(point.y / unit)) - lead
                        picked = marks.indices.contains(i) && i != picked ? i : nil
                    }
                }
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
                    Text(asked.status == "unsent"
                         ? requests.unsentLine(asked)
                         : "Request received. Check Requests for a reply. Nothing is held until the broker confirms.")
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
