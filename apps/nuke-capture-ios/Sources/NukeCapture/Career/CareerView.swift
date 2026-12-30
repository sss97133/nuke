// CareerView.swift — the Photos tab opens here: every year of a person's library on one screen, coloured by where they
// were, with the cars they worked on. A year opens in place. The camera roll is one tap away (PhotoHomeView).

import SwiftUI

struct CareerView: View {
    let model: CareerModel
    let access: ProfileLibraryCount.Access
    @State private var open: Int?
    /// The colour whose days stand out, in every year.
    @State private var place: CareerYear.Spot?
    @State private var earlier = false
    @State private var everyCar = false
    @State private var day: CareerDayPick?
    @State private var car: CareerCarPick?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let years = CareerFold.split(model.years)
        ScrollViewReader { scroll in
            List {
                Group {
                    if !model.years.isEmpty { CareerHeader(model: model, place: $place) }
                    CareerNotices(model: model, access: access)
                    ForEach(years.shown) { rows($0, scroll) }
                    if !years.earlier.isEmpty {
                        earlierRow(years.earlier)
                        if earlier { ForEach(years.earlier) { rows($0, scroll) } }
                    }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: NukeSpace.lg, bottom: 5, trailing: NukeSpace.lg))
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
        }
        .overlay { if model.years.isEmpty { waiting } }
        .refreshable { await model.load(access, force: true) }
        .task(id: phase) { if phase == .active { await model.load(access) } }
        .sheet(item: $day) { CareerDaySheet(model: model, day: $0.id) }
        .navigationDestination(item: $car) { CareerCarDays(model: model, pick: $0) }
    }

    @ViewBuilder private var waiting: some View {
        if !model.settled {
            ProgressView("Reading your years…")
        } else if access != .none, model.missed.isEmpty {
            NukeEmptyState(icon: "calendar", title: "No photo days yet", message: "Days appear here as photos are taken.")
        }
    }

    private func earlierRow(_ years: [CareerYear]) -> some View {
        Button { withAnimation(.snappy) { earlier.toggle() } } label: {
            HStack {
                Text(CareerWords.range(years) ?? "").font(.headline.monospacedDigit())
                Text(CareerWords.days(years.reduce(0) { $0 + $1.known })).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(earlier ? 180 : 0))
            }
            .frame(minHeight: NukeSize.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("career.earlier")
    }

    @ViewBuilder private func rows(_ year: CareerYear, _ scroll: ScrollViewProxy) -> some View {
        let isOpen = open == year.year
        CareerYearRow(year: year, record: model.record, hues: model.hues, picked: place, isOpen: isOpen) {
            withAnimation(.snappy) {
                open = isOpen ? nil : year.year
                everyCar = false
                if !isOpen { scroll.scrollTo(year.id, anchor: .top) }
            }
        }
        .id(year.id)
        if isOpen {
            CareerYearDays(year: year, hues: model.hues, picked: place) { day = .init(id: $0) }
            ForEach(year.stays, id: \.place) { stay in
                CareerPlaceRow(model: model, year: year, stay: stay, picked: $place)
            }
            cars(year)
        }
    }

    @ViewBuilder private func cars(_ year: CareerYear) -> some View {
        // A place this year never saw doesn't empty the year.
        let here = place.flatMap { p in year.marks.values.contains { CareerFold.belongs($0.spot, to: p, hues: model.hues) } ? p : nil }
        let all = year.cars.compactMap { $0.at(here, hues: model.hues) }.sorted { a, b in
            (a.owner.car == nil) != (b.owner.car == nil) ? b.owner.car == nil : a.days > b.days
        }
        if !all.isEmpty {
            Text("Are these work days right?").font(.footnote).foregroundStyle(.secondary).padding(.top, NukeSpace.sm)
            ForEach(everyCar ? all : Array(all.prefix(8))) { row in
                CareerCarRow(model: model, car: row, key: "\(year.year).\(row.id)" + (here == nil ? "" : ".\(row.sessions.count)")) {
                    car = .init(year: year.year, car: row.id)
                }
            }
            if all.count > 8, !everyCar {
                Button("All \(CareerWords.cars(all.count))") { withAnimation(.snappy) { everyCar = true } }
                    .frame(minHeight: NukeSize.minTap)
                    .accessibilityIdentifier("career.allCars")
            }
            if year.cars.contains(where: { !model.answers($0.sessions).wrong.isEmpty }) {
                Text("“Not right” stays on this phone.").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("career.wrongNote")
            }
        }
    }
}

struct CareerDayPick: Identifiable, Hashable { let id: Int }
struct CareerCarPick: Hashable { let year: Int; let car: String }

// MARK: Header

private struct CareerHeader: View {
    let model: CareerModel
    @Binding var place: CareerYear.Spot?

    var body: some View {
        let totals = CareerFold.totals(model.years)
        let marks = model.years.flatMap(\.marks.values)
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(totals.cars > 0 ? CareerWords.cars(totals.cars) : CareerWords.days(model.years.reduce(0) { $0 + $1.known }))
                    .font(.nukeBigNumber)
                    .accessibilityIdentifier("career.total")
                if totals.workDays > 0 {
                    HStack(spacing: NukeSpace.md) {
                        CareerKey(shape: .square, words: CareerWords.workDays(totals.workDays))
                        if marks.contains(where: { !$0.worked }) { CareerKey(shape: .dot, words: "Photos only") }
                    }
                }
            }
            if !model.hues.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NukeSpace.sm) {
                        ForEach(model.hues.sorted { $0.value < $1.value }, id: \.key) { id, hue in
                            chip(.place(id), model.record?.label(id) ?? "Unnamed place", "\(hue)")
                        }
                        if marks.contains(where: { CareerFold.belongs($0.spot, to: .elsewhere, hues: model.hues) }) {
                            chip(.elsewhere, "Elsewhere", "elsewhere")
                        }
                        if marks.contains(where: { $0.spot == .unknown }) { chip(.unknown, "Unknown", "unknown") }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    /// The legend, and one tap to see only that colour.
    private func chip(_ spot: CareerYear.Spot, _ words: String, _ id: String) -> some View {
        Button { withAnimation(.snappy) { place = place == spot ? nil : spot } } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(CareerTone.color(spot, model.hues)).frame(width: 10, height: 10)
                Text(words).font(.nukePill).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        .tint(place == spot ? CareerTone.color(spot, model.hues) : .secondary)
        .accessibilityAddTraits(place == spot ? .isSelected : [])
        .accessibilityIdentifier("career.place.\(id)")
    }
}

/// What a mark means, drawn as the mark it explains.
private struct CareerKey: View {
    enum Shape { case square, dot }
    let shape: Shape
    let words: String

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(.secondary)
                .frame(width: shape == .dot ? 5 : 10, height: shape == .dot ? 5 : 10)
            Text(words).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Only what changes how the years below should be read, one line each.
private struct CareerNotices: View {
    let model: CareerModel
    let access: ProfileLibraryCount.Access

    var body: some View {
        if access == .none {
            NavigationLink { PhotoDaysScreen() } label: { Label("Choose photos to view", systemImage: "photo.on.rectangle") }
                .frame(minHeight: NukeSize.minTap)
                .accessibilityIdentifier("photos.access")
        } else if access == .limited {
            line("Dots count only the photos you picked for Nuke.")
        }
        if model.settled, !model.missed.isEmpty {
            Button { Task { await model.refresh() } } label: {
                Label(missed, systemImage: "arrow.clockwise").font(.footnote)
            }
            .frame(minHeight: NukeSize.minTap)
            .accessibilityIdentifier("career.retry")
        }
        if let record = model.record, !model.missed.contains(.places) {
            if record.status == .notBuilt, model.settled, !model.years.isEmpty {
                line("Your places are still being worked out.").accessibilityIdentifier("career.notBuilt")
            } else if record.status == .stale {
                line(record.builtAt.map { "Places as of \($0.formatted(.dateTime.month().day())). Newer photos aren’t in them yet." }
                     ?? "Newer photos aren’t in your places yet.").accessibilityIdentifier("career.stale")
            }
        }
        if let unread = model.record?.sessionsUnread, unread > 0 {
            line("\(PhotoDaysWords.count(unread, "work record")) couldn’t be read this time.")
        }
    }

    private var missed: String {
        let parts: [(CareerReader.Part, String)] = [(.places, "places"), (.work, "work days"), (.cars, "cars")]
        return "Couldn’t read your " + ListFormatter.localizedString(byJoining: parts.filter { model.missed.contains($0.0) }.map(\.1))
    }

    private func line(_ words: String) -> some View { Text(words).font(.footnote).foregroundStyle(.secondary) }
}

// MARK: Rows

private struct CareerYearRow: View {
    let year: CareerYear
    let record: CareerRecord?
    let hues: [String: Int]
    let picked: CareerYear.Spot?
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .headline) private var column: CGFloat = 54

    var body: some View {
        Button(action: toggle) {
            Group {
                if isOpen {
                    HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                        Text(String(year.year)).font(.nukeHeadline.monospacedDigit())
                        Text(summary).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: NukeSize.minTap)
                } else if type.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: NukeSpace.xs) { words; squares }
                } else {
                    HStack(spacing: NukeSpace.sm) { words.frame(width: column, alignment: .leading); squares }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CareerWords.spoken(year, record: record))
        .accessibilityHint(isOpen ? "Closes the year" : "Opens the year")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("career.year.\(year.year)")
    }

    private var summary: String {
        [year.carCount > 0 ? CareerWords.cars(year.carCount) : nil,
         year.workDays > 0 ? CareerWords.workDays(year.workDays) : CareerWords.days(year.known)].compactMap { $0 }.joined(separator: " · ")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(year.year)).font(.headline.monospacedDigit())
            if year.carCount > 0 {
                Text(CareerWords.cars(year.carCount)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var squares: some View {
        CareerSquares(year: year, weeks: .year(year.jan1, length: year.length), hues: hues, picked: picked)
    }
}

/// One place in the open year. Tapping it leaves only its days drawn; the pencil names it where it stands.
private struct CareerPlaceRow: View {
    let model: CareerModel
    let year: CareerYear
    let stay: CareerRecord.Stay
    @Binding var picked: CareerYear.Spot?
    @State private var naming = false
    @State private var saving = false
    @State private var name = ""
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        let row = model.record?.places[stay.place]
        let spot = CareerYear.Spot.place(stay.place), color = CareerTone.color(spot, model.hues)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: NukeSpace.md) {
                RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 14)
                if naming {
                    TextField(row?.area ?? "Name this place", text: $name)
                        .focused($typing).submitLabel(.done).onSubmit(save).disabled(saving)
                        .onAppear { typing = true }
                        .onChange(of: name) { _, new in if new.count > 80 { name = String(new.prefix(80)) } }
                        .accessibilityIdentifier("career.name.field")
                    if saving { ProgressView() } else {
                        Button { naming = false } label: { Image(systemName: "xmark").frame(width: NukeSize.minTap, height: NukeSize.minTap) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Cancel")
                        Button("Save", action: save).buttonStyle(.borderless).fontWeight(.semibold)
                            .accessibilityIdentifier("career.name.save")
                    }
                } else {
                    Button { withAnimation(.snappy) { picked = picked == spot ? nil : spot } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(model.record?.label(stay.place) ?? "Unnamed place").font(.body.weight(picked == spot ? .semibold : .regular))
                                .foregroundStyle(row?.name == nil && row?.area == nil ? .secondary : .primary)
                            Text(detail(row)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked == spot ? .isSelected : [])
                    .accessibilityHint("Shows only the days here")
                    .accessibilityIdentifier("career.stay.\(stay.place)")
                    if model.record?.canName == true {
                        Button {
                            name = row?.name ?? ""
                            problem = nil
                            naming = true
                        } label: { Image(systemName: "pencil").frame(width: NukeSize.minTap, height: NukeSize.minTap) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Name this place")
                            .accessibilityIdentifier("career.name.\(stay.place)")
                    }
                }
            }
            .frame(minHeight: NukeSize.minTap)
            CareerStayLine(spans: stay.spans, weeks: .year(year.jan1, length: year.length), color: color)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("career.name.problem") }
        }
        .onChange(of: naming) { _, now in if !now { problem = nil } }
    }

    private func detail(_ row: CareerRecord.Place?) -> String {
        [CareerWords.days(stay.days), CareerWords.photos(stay.photos), row?.unsure == true ? "name not certain" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            problem = await model.name(stay.place, name)
            saving = false
            if problem == nil { naming = false }
        }
    }
}

/// One car's work days, and whether they are right.
struct CareerCarRow: View {
    let model: CareerModel
    let car: CareerYear.Car
    let key: String
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let words = CareerWords.name(car.owner)
        let detail = "\(CareerWords.workDays(car.days)) · \(CareerWords.dates(car.sessions))"
        if let row = car.owner.car {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.xs))
                                                  : AnyLayout(HStackLayout(alignment: .top, spacing: NukeSpace.sm))
            layout {
                Button(action: open) {
                    NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(row.photo, width: 300), maxPixel: 300, name: words,
                                    year: row.year, make: row.make, model: row.model, detail: detail) {
                        CareerSaid(model: model, sessions: car.sessions, key: key)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("career.car.\(row.id)")
                CareerMarks(model: model, sessions: car.sessions, key: key, what: "\(CareerWords.workDays(car.days)) on \(words)")
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(words).font(.body)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: NukeSize.minTap)
        }
    }
}

/// The line under a row, only when there is something the marks can't say.
struct CareerSaid: View {
    let model: CareerModel
    let sessions: [CareerRecord.Session]
    let key: String

    var body: some View {
        let answers = model.answers(sessions)
        if let said = model.said[key] {
            Text(said).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("career.said")
        } else if !answers.open.isEmpty, answers.open.count < sessions.count {
            Text("\(answers.open.count) left to check").font(.caption).foregroundStyle(.secondary)
        } else if answers.open.isEmpty, let reason = answers.reason {
            Text(reason.words).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("career.reason")
        }
    }
}

/// Right, or not right, about the days in a row. One tap each; both can be taken back.
struct CareerMarks: View {
    let model: CareerModel
    let sessions: [CareerRecord.Session]
    let key: String
    let what: String

    var body: some View {
        let answers = model.answers(sessions)
        HStack(spacing: 0) {
            if model.sending.contains(key) {
                ProgressView().frame(width: NukeSize.minTap * 2, height: NukeSize.minTap)
            } else if !answers.open.isEmpty {
                Button { Task { await model.confirm(answers.open, row: key) } } label: { mark("checkmark.circle", .green) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Right: \(what)")
                    .accessibilityIdentifier("career.right.\(key)")
                Menu {
                    ForEach(WorkDaySkips.Reason.allCases, id: \.self) { reason in
                        Button(reason.words) { model.wrong(answers.open, reason, row: key) }
                    }
                } label: { mark("xmark.circle", .secondary) }
                    .accessibilityLabel("Not right: \(what)")
                    .accessibilityIdentifier("career.wrong.\(key)")
            } else {
                let isWrong = answers.right.isEmpty
                if isWrong || model.undo[key] != nil {
                    Button("Undo") {
                        if isWrong { model.restore(answers.wrong) } else { Task { await model.takeBack(row: key) } }
                    }
                    .buttonStyle(.borderless).font(.subheadline).frame(height: NukeSize.minTap)
                    .accessibilityIdentifier("career.undo.\(key)")
                }
                mark(isWrong ? "xmark.circle.fill" : "checkmark.circle.fill", isWrong ? .secondary : .green)
                    .accessibilityElement()
                    .accessibilityLabel(isWrong ? "Marked not right on this phone" : "Confirmed")
                    .accessibilityIdentifier("career.done.\(key)")
            }
        }
        .frame(minWidth: NukeSize.minTap * 2, alignment: .trailing)
    }

    private func mark(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.title2).foregroundStyle(color)
            .frame(width: NukeSize.minTap, height: NukeSize.minTap).contentShape(Rectangle())
    }
}
