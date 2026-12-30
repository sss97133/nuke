// CareerView.swift — the Photos tab opens here: every year of a person's library on one screen, coloured by where they
// were, with the cars they worked on. A year opens in place. The camera roll is one tap away (PhotoHomeView).

import SwiftUI

struct CareerView: View {
    let model: CareerModel
    let access: ProfileLibraryCount.Access
    @State private var open: Int?
    /// The colour picked in the legend or under a year. The whole screen is then about it.
    @State private var picked: CareerYear.Spot?
    @State private var earlier = false
    @State private var everyCar = false
    @State private var choosing = false
    @State private var day: CareerDayPick?
    @State private var car: CareerCarPick?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let years = CareerFold.split(model.years)
        ScrollViewReader { scroll in
            List {
                Group {
                    if !model.years.isEmpty { CareerHeader(model: model, years: model.years.map(cut), picked: $picked) }
                    CareerNotices(model: model, access: access)
                    ForEach(years.shown) { rows($0) }
                    if !years.earlier.isEmpty {
                        earlierRow(years.earlier.map(cut))
                        if earlier { ForEach(years.earlier) { rows($0) } }
                    }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: NukeSpace.lg, bottom: 5, trailing: NukeSpace.lg))
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
            // Once its rows are there, so the last year can come up too.
            .onChange(of: open) { _, year in
                if let year { withAnimation(.snappy) { scroll.scrollTo(year, anchor: .top) } }
            }
        }
        .overlay { if model.years.isEmpty { waiting } }
        .refreshable { await model.load(access, force: true) }
        .task(id: Wake(active: phase == .active, access: access)) { if phase == .active { await model.load(access) } }
        .sheet(item: $day) { CareerDaySheet(model: model, day: $0.id) }
        .navigationDestination(item: $car) { CareerCarDays(model: model, pick: $0) }
        .navigationDestination(isPresented: $choosing) { PhotoDaysScreen() }
    }

    private struct Wake: Equatable { let active: Bool; let access: ProfileLibraryCount.Access }

    private func cut(_ year: CareerYear) -> CareerYear { year.only(picked, hues: model.hues) }

    @ViewBuilder private var waiting: some View {
        switch model.blank(access) {
        case .reading: ProgressView("Reading your years…")
        case .unread: EmptyView()   // the notice in the list says what couldn't be read
        case .choose:
            NukeEmptyState(icon: "calendar", title: "No photo days yet", message: "Your photos fill the years here.",
                           actionTitle: "Choose photos") { choosing = true }
                .accessibilityIdentifier("photos.access")
        case .empty: NukeEmptyState(icon: "calendar", title: "No photo days yet", message: "Days appear here as photos are taken.")
        }
    }

    private func earlierRow(_ years: [CareerYear]) -> some View {
        Button { withAnimation(.snappy) { earlier.toggle() } } label: {
            HStack {
                CareerLine(beside: .firstTextBaseline) {
                    Text(CareerWords.range(years) ?? "").font(.headline.monospacedDigit()).fixedSize()
                    Text(CareerWords.days(years.reduce(0) { $0 + $1.known })).font(.caption).foregroundStyle(.secondary)
                }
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

    @ViewBuilder private func rows(_ year: CareerYear) -> some View {
        let isOpen = open == year.year, only = cut(year)
        // An open year that never had the picked colour shows all of itself, not a blank.
        let here = isOpen && only.isBlank ? nil : picked, shown = here == nil ? year : only
        CareerYearRow(year: shown, record: model.record, hues: model.hues, isOpen: isOpen) {
            withAnimation(.snappy) {
                open = isOpen ? nil : year.year
                everyCar = false
            }
        }
        .id(year.id)
        if isOpen {
            CareerYearDays(year: shown, hues: model.hues) { day = .init(id: $0) }
            ForEach(year.stays, id: \.place) { stay in
                CareerPlaceRow(model: model, stay: stay, picked: $picked)
            }
            cars(shown, at: here)
        }
    }

    @ViewBuilder private func cars(_ year: CareerYear, at here: CareerYear.Spot?) -> some View {
        let cars = year.cars.filter { $0.owner.car != nil }, more = year.carCount > 8 && !everyCar
        if cars.contains(where: { !CareerModel.Answers($0.days).open.isEmpty }) {
            Text("Are these work days right?").font(.footnote).foregroundStyle(.secondary).padding(.top, NukeSpace.sm)
        }
        ForEach(more ? Array(cars.prefix(8)) : cars) { row in
            CareerCarRow(model: model, year: year, car: row, key: [String(year.year), row.id, here?.id].compactMap { $0 }.joined(separator: ".")) {
                car = .init(year: year.year, car: row.id)
            }
        }
        if more {
            Button("All \(CareerWords.cars(year.carCount))") { withAnimation(.snappy) { everyCar = true } }
                .frame(minHeight: NukeSize.minTap)
                .accessibilityIdentifier("career.allCars")
        } else {
            ForEach(year.closed, id: \.words) { line in
                VStack(alignment: .leading, spacing: 0) {
                    Text(line.words).font(.body)
                    Text(CareerWords.days(line.days)).font(.caption).foregroundStyle(.secondary)
                }
                .frame(minHeight: NukeSize.minTap)
            }
        }
    }
}

/// Side by side, and one under the other at the accessibility sizes, where there is no room for two.
struct CareerLine<Content: View>: View {
    var beside: VerticalAlignment = .top
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.xs))
                                              : AnyLayout(HStackLayout(alignment: beside, spacing: NukeSpace.sm))
        layout { content }
    }
}

struct CareerDayPick: Identifiable, Hashable { let id: Int }
struct CareerCarPick: Hashable { let year: Int; let car: String }

// MARK: Header

private struct CareerHeader: View {
    let model: CareerModel
    /// Cut to the picked colour, so the numbers are about what is drawn.
    let years: [CareerYear]
    @Binding var picked: CareerYear.Spot?
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .caption) private var swatch: CGFloat = 10

    var body: some View {
        let totals = CareerFold.totals(years), marks = model.years.flatMap(\.marks.values)
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(totals.cars > 0 ? CareerWords.cars(totals.cars) : CareerWords.days(years.reduce(0) { $0 + $1.known }))
                    // The app's big number keeps its size, so at these sizes it would be the smallest line here.
                    .font(type.isAccessibilitySize ? .system(.title, design: .rounded).weight(.bold) : .nukeBigNumber)
                    .accessibilityIdentifier("career.total")
                if marks.contains(where: \.worked) {
                    let keys = Group {
                        CareerKey(dot: false, words: CareerWords.workDays(totals.workDays))
                        if marks.contains(where: { !$0.worked }) { CareerKey(dot: true, words: "Photos only") }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: NukeSpace.md) { keys }
                        VStack(alignment: .leading, spacing: 2) { keys }
                    }
                }
            }
            if !model.hues.isEmpty {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.sm))
                                                      : AnyLayout(FlowLayout(spacing: NukeSpace.sm))
                layout {
                    ForEach(model.hues.sorted { $0.value < $1.value }, id: \.key) { id, hue in
                        chip(.place(id), model.record?.label(id) ?? "Unnamed place", "\(hue)")
                    }
                    if marks.contains(where: { CareerFold.belongs($0.spot, to: .elsewhere, hues: model.hues) }) {
                        chip(.elsewhere, "Elsewhere", "elsewhere")
                    }
                    if marks.contains(where: { $0.spot == .unknown }) { chip(.unknown, "Unknown", "unknown") }
                }
            }
        }
    }

    /// The legend. One tap and the screen is only about that colour.
    private func chip(_ spot: CareerYear.Spot, _ words: String, _ id: String) -> some View {
        Button { withAnimation(.snappy) { picked = picked == spot ? nil : spot } } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(CareerTone.color(spot, model.hues)).frame(width: swatch, height: swatch)
                Text(CareerWords.short(words)).font(.nukePill).foregroundStyle(.primary).lineLimit(1)
            }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        .tint(picked == spot ? CareerTone.color(spot, model.hues) : .secondary)
        .accessibilityLabel(words)
        .accessibilityAddTraits(picked == spot ? .isSelected : [])
        .accessibilityIdentifier("career.place.\(id)")
    }
}

/// What a mark means, drawn as the mark it explains.
private struct CareerKey: View {
    let dot: Bool
    let words: String
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 10

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(.secondary)
                .frame(width: dot ? side / 2 : side, height: dot ? side / 2 : side)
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
        if access == .none, !model.years.isEmpty || model.blank(access) == .unread {
            NavigationLink { PhotoDaysScreen() } label: { Label("Choose photos to view", systemImage: "photo.on.rectangle") }
                .frame(minHeight: NukeSize.minTap)
                .accessibilityIdentifier("photos.access")
        } else if access == .limited, model.record?.years.contains(where: { $0.letters != nil }) != true {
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
            if record.status == .notBuilt, record.indexed, model.settled, !model.years.isEmpty {
                line("Your places are still being worked out.").accessibilityIdentifier("career.notBuilt")
            } else if record.status == .stale {
                line(record.builtAt.map { "Places as of \($0.formatted(.dateTime.month().day())). Newer photos aren’t in them yet." }
                     ?? "Newer photos aren’t in your places yet.").accessibilityIdentifier("career.stale")
            }
        }
        if let unread = model.record?.workUnread, unread > 0 {
            line("\(CareerWords.workDays(unread)) couldn’t be read this time.")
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
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .headline) private var column: CGFloat = 54

    var body: some View {
        Button(action: toggle) {
            Group {
                if isOpen {
                    HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                        CareerLine(beside: .firstTextBaseline) {
                            Text(String(year.year)).font(.nukeHeadline.monospacedDigit()).fixedSize()
                            Text(summary).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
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
        CareerSquares(marks: year.marks, weeks: .year(year.jan1, length: year.length), hues: hues)
    }
}

/// One place in the open year. Tapping it picks it; the pencil names it where it stands. A label in grey is only the
/// area: nobody has named the place yet.
private struct CareerPlaceRow: View {
    let model: CareerModel
    let stay: CareerRecord.Stay
    @Binding var picked: CareerYear.Spot?
    @State private var naming = false
    @State private var saving = false
    @State private var name = ""
    @State private var problem: String?
    @FocusState private var typing: Bool
    @ScaledMetric(relativeTo: .body) private var swatch: CGFloat = 14

    var body: some View {
        let row = model.record?.places[stay.place]
        let spot = CareerYear.Spot.place(stay.place), color = CareerTone.color(spot, model.hues)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: NukeSpace.md) {
                RoundedRectangle(cornerRadius: 3).fill(color).frame(width: swatch, height: swatch)
                if naming {
                    TextField(row?.area ?? "Name this place", text: $name)
                        .focused($typing).submitLabel(.done).onSubmit(save).disabled(saving)
                        .onAppear { typing = true }
                        .onChange(of: name) { _, new in if new.count > 80 { name = String(new.prefix(80)) } }
                        .accessibilityIdentifier("career.name.field")
                    if saving { ProgressView() } else {
                        Button { naming = false } label: { Image(systemName: "xmark").frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Cancel")
                        Button("Save", action: save).buttonStyle(.borderless).fontWeight(.semibold)
                            .accessibilityIdentifier("career.name.save")
                    }
                } else {
                    Button { withAnimation(.snappy) { picked = picked == spot ? nil : spot } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(model.record?.label(stay.place) ?? "Unnamed place").font(.body.weight(picked == spot ? .semibold : .regular))
                                .foregroundStyle(row?.name == nil ? .secondary : .primary)
                            Text(detail(row)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked == spot ? .isSelected : [])
                    .accessibilityHint("Shows only this place")
                    .accessibilityIdentifier("career.stay.\(stay.place)")
                    if model.record?.canName == true {
                        Button {
                            name = row?.name ?? ""
                            problem = nil
                            naming = true
                        } label: { Image(systemName: "pencil").frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Name this place")
                            .accessibilityIdentifier("career.name.\(stay.place)")
                    }
                }
            }
            .frame(minHeight: NukeSize.minTap)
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

/// One car's work days, drawn along the year, and whether they are right.
private struct CareerCarRow: View {
    let model: CareerModel
    let year: CareerYear
    let car: CareerYear.Car
    let key: String
    let open: () -> Void

    var body: some View {
        let words = CareerWords.name(car.owner), detail = CareerWords.days(car.days)
        if let row = car.owner.car {
            CareerLine {
                Button(action: open) {
                    NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(row.photo, width: 300), maxPixel: 300, name: words,
                                    year: row.year, make: row.make, model: row.model, detail: detail) {
                        if car.workDays > 0 {
                            CareerSquares(marks: year.marks(of: car), weeks: .year(year.jan1, length: year.length), hues: model.hues)
                                .accessibilityHidden(true)
                        }
                        CareerSaid(model: model, days: car.days, key: key, together: true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("career.car.\(row.id)")
                CareerMarks(model: model, days: car.days, key: key, what: words, together: true)
            }
        }
    }
}

/// The line under a row, only when there is something the marks can't say.
struct CareerSaid: View {
    let model: CareerModel
    let days: [CareerYear.WorkDay]
    let key: String
    /// The row stands for many days at once and doesn't show what was read from each.
    var together = false

    var body: some View {
        if let said = model.said[key] ?? (together ? nil : days.flatMap(\.sessions).compactMap { model.said[$0.id] }.first) {
            Text(said).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("career.said")
        } else if let line = CareerModel.Answers(days).line(together: together) {
            Text(line).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("career.line")
        }
    }
}

/// Right, or not right, about the days in a row. One tap each; both can be taken back.
struct CareerMarks: View {
    let model: CareerModel
    let days: [CareerYear.WorkDay]
    let key: String
    let what: String
    var together = false

    var body: some View {
        let answers = CareerModel.Answers(days), offered = answers.offered(together: together), tapped = model.undo[key] != nil
        HStack(spacing: 0) {
            if model.sending.contains(key) {
                ProgressView().frame(width: NukeSize.minTap * 2, height: NukeSize.minTap)
            } else if answers.asks(together: together, tapped: tapped) {
                if !offered.isEmpty {
                    Button { Task { await model.confirm(offered, row: key) } } label: { mark("checkmark.circle", .green) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Right: \(spoken(offered))")
                        .accessibilityIdentifier("career.right.\(key)")
                }
                wrong(answers.open)
            } else {
                let isWrong = answers.right.isEmpty
                if answers.undoes(together: together, tapped: tapped) {
                    Button("Undo") {
                        Task { if isWrong { await model.say(nil, answers.wrong, row: key) } else { await model.takeBack(answers.right, row: key) } }
                    }
                    .buttonStyle(.borderless).font(.subheadline).frame(minHeight: NukeSize.minTap)
                    .accessibilityIdentifier("career.undo.\(key)")
                }
                mark(isWrong ? "xmark.circle.fill" : "checkmark.circle.fill", isWrong ? .secondary : .green)
                    .accessibilityElement()
                    .accessibilityLabel(!isWrong ? "Confirmed" : answers.onPhone ? "Marked not right on this phone" : "Marked not right")
                    .accessibilityIdentifier("career.done.\(key)")
                // A day called right can still turn out wrong. For many days that is said on each day's own row.
                if !isWrong, !together { wrong(answers.right) }
            }
        }
        .frame(minWidth: NukeSize.minTap * 2, alignment: .trailing)
    }

    private func wrong(_ days: [CareerYear.WorkDay]) -> some View {
        Menu {
            // What an answer does and doesn't do, before it is given: the day stops counting, and its photos are filed nowhere
            // else. It is the menu's title, because iOS 26 draws a second line under a button but VoiceOver doesn't get it.
            // Another day it clears comes first, where a long title is never cut.
            let also = CareerFold.also(days)
            let title = [also.isEmpty ? nil : "Also clears \(CareerWords.list(also))",
                         model.record?.canRefuse == true ? nil : "Stays on this phone",
                         "The photos stay with this car"].compactMap { $0 }.joined(separator: " · ")
            Section(title) {
                ForEach(WorkDaySkips.Reason.allCases, id: \.self) { reason in
                    Button(reason.words) { Task { await model.say(reason, days, row: key) } }
                }
            }
        } label: { mark("xmark.circle", .secondary) }
            .accessibilityLabel("Not right: \(spoken(days))")
            .accessibilityIdentifier("career.wrong.\(key)")
    }

    /// The days a mark is about, for VoiceOver.
    private func spoken(_ days: [CareerYear.WorkDay]) -> String {
        let also = CareerFold.also(days)
        return (together ? "\(CareerWords.workDays(CareerFold.count(days))) on \(what), \(CareerWords.dates(days))" : what)
            + (also.isEmpty ? "" : ", with \(CareerWords.list(also))")
    }

    private func mark(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.title2).foregroundStyle(color)
            .frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap).contentShape(Rectangle())
    }
}
