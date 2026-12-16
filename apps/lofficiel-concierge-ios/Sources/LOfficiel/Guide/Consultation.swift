import SwiftUI

struct PreviousLimit: View {
    @Binding var maximum:Int?
    var body: some View {
        if let n = maximum {
            Button { maximum = nil } label: {
                Label("Remove saved limit · €\(n) each",systemImage:"xmark.circle")
            }.font(.footnote.weight(.medium)).buttonStyle(.glass)
        }
    }
}

struct Consultation: View {
    var evening = false
    var todayOnly = false
    var startingWith: GuideEvent? = nil
    @Environment(GuideStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var draft = GuideBrief(from:IslandDay.key(.now),through:IslandDay.key(.now),people:2)
    @State private var loaded = false
    @State private var showChoices = false
    @State private var previousParty: Int?
    @State private var compared = Set<String>()
    @State private var moreTastes = false
    private var temporary: Bool { evening || todayOnly || startingWith != nil }
    private var initial: GuideBrief {
        if todayOnly { return store.dayBrief }
        if evening { return store.eveningBrief }
        if let startingWith { return store.briefForEvent(startingWith) }
        return store.suggestedBrief
    }

    var body: some View {
        let suggestions = IslandSuggestions(events:store.events,brief:draft,now:store.now)
        let tastes = suggestions.tastes
        let picks = suggestions.single && !moreTastes
            ? tastes.enumerated().filter { $0.offset < 6 || draft.tastes.contains($0.element.0) }.map(\.element)
            : tastes
        let late = suggestions.today && store.time >= "18:00" && draft.period != "day"
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text(evening ? (draft.from == store.today ? "Tonight" : "One evening") : "What suits us?")
                    .font(.didot(41)).tracking(-1.3)
                if evening {
                    Text("Evening starts · " + IslandDay.label(draft.from,"EEEE, d MMM yyyy"))
                        .font(.headline).accessibilityIdentifier("consult.evening")
                } else if todayOnly {
                    Text("Today only · " + IslandDay.label(draft.from,"d MMM") + " · " + store.time + " island time")
                        .font(.headline).accessibilityIdentifier("consult.today")
                } else if let startingWith {
                    Text("Start with \(startingWith.title) on \(IslandDay.label(startingWith.day)). Choose a second date in your matches.")
                        .font(.subheadline)
                } else {
                    Text("Choose what matters for this stay. Change any detail to compare another evening.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if temporary, let current = store.currentStay {
                    Text("Your stay is unchanged · " + current.caption)
                        .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("consult.kept")
                }
                Divider()
                dates
                if !evening && !late {
                    if size.isAccessibilitySize {
                        periodPicker.pickerStyle(.menu)
                    } else {
                        periodPicker.pickerStyle(.segmented)
                    }
                }
                Divider()
                if !tastes.isEmpty {
                HStack {
                    Eyebrow(suggestions.today ? (late ? "Tonight":"Today") : "What sounds good?")
                    Spacer()
                    if suggestions.single && tastes.count > 6 {
                        Button(moreTastes ? "Fewer" : "More") { moreTastes.toggle() }
                            .font(.footnote.weight(.medium)).accessibilityIdentifier("consult.more")
                    }
                }
                LazyVGrid(columns:[GridItem(size.isAccessibilitySize ? .flexible() : .adaptive(minimum:143),spacing:9)],spacing:9) {
                    ForEach(picks,id:\.0) { tag,title in
                        let picked = draft.tastes.contains(tag)
                        Button {
                            if !draft.tastes.insert(tag).inserted { draft.tastes.remove(tag) }
                        } label: {
                            HStack(spacing:4) {
                                Text(title).font(.footnote.weight(.medium))
                                Spacer(minLength:0)
                                Image(systemName:picked ? "checkmark":"plus").font(.caption2.weight(.bold))
                            }.padding(.horizontal,size.isAccessibilitySize ? 22:12)
                                .padding(.vertical,size.isAccessibilitySize ? 9:0).frame(minHeight:44)
                                .foregroundStyle(picked ? Color.roomBackground:Color.roomInk)
                                .background(picked ? Color.roomInk:Color.roomInk.opacity(0.055),in:Capsule())
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(picked ? .isSelected:[])
                            .accessibilityIdentifier("taste." + tag)
                    }
                }
                }
                if !suggestions.preview.isEmpty {
                    VStack(alignment:.leading,spacing:9) {
                        Eyebrow(suggestions.today ? "Still on the programme":"From your dates")
                        ForEach(suggestions.preview,id:\.event.id) { match in
                            let e = match.event
                            Divider()
                            VStack(alignment:.leading,spacing:5) {
                                HStack(alignment:.firstTextBaseline) {
                                    Text(e.place.name).font(.didot(23,relativeTo:.title3))
                                    Spacer(minLength:4)
                                    Countdown(event:e,small:true)
                                }
                                Text((suggestions.single ? "" : IslandDay.label(e.day) + " · ") + e.when + " · " + e.title)
                                    .font(.subheadline)
                                CostLine(event:e,people:draft.people,compact:true)
                            }.accessibilityIdentifier("suggestion." + e.id)
                        }
                    }
                } else {
                    Text("No listings fit these choices. Try a different area or time.").font(.subheadline).foregroundStyle(.secondary)
                }
                Divider()
                AreaSelection(area:$draft.area,events:suggestions.periodOptions,caption:draft.caption,full:true)
                Toggle("We need a table",isOn:$draft.table).tint(.roomRed)
                PreviousLimit(maximum:$draft.maximum)
                Divider()
                HStack {
                    Text("These choices stay on this phone until you send a request.").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") {
                        if temporary {
                            draft = GuideBrief(from:initial.from, through:initial.through, people:2, period:evening ? "evening":"any")
                        } else {
                            store.apply(nil)
                            draft = store.suggestedBrief
                        }
                        compared = Set([startingWith?.id].compactMap { $0 })
                        moreTastes = false
                    }.buttonStyle(.glass)
                }
            }.padding(.horizontal,21).padding(.bottom,24)
        }
        .background(Color.roomBackground).scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge:.bottom) {
            Button {
                if temporary {
                    store.applyTemporaryParty(draft,previous:previousParty ?? initial.people)
                    previousParty = draft.people
                } else { store.apply(draft) }
                showChoices = true
            } label: {
                Label("See my matches",systemImage:"arrow.right")
                    .font(.headline).frame(maxWidth:.infinity,minHeight:34)
            }.buttonStyle(.glassProminent).tint(.roomInk).foregroundStyle(Color.roomBackground)
                .controlSize(.large).padding(.horizontal,21).padding(.bottom,10)
                .padding(.top,10)
                .background(Color.roomBackground.ignoresSafeArea(edges:.bottom))
                .accessibilityIdentifier("consult.results")
        }
        .onAppear {
            guard !loaded else { return }
            draft = initial
            if let startingWith { compared = [startingWith.id] }
            loaded = true
        }
        .navigationBarTitleDisplayMode(.inline).navigationTitle("L’Officiel")
        .toolbar {
            ToolbarItem(placement:.cancellationAction) { GuideClose() }
        }
        .navigationDestination(isPresented:$showChoices) { MatchResults(brief:draft,compared:$compared) }
        .environment(\.timeZone,IslandDay.zone)
    }

    private func selection(_ first: Bool) -> Binding<Date> {
        Binding(get: { IslandDay.date(first ? draft.from:draft.through) ?? store.now }, set: {
            let key = IslandDay.key($0)
            if first {
                draft.from = key
                if draft.through < key { draft.through = key }
            } else { draft.through = max(key,draft.from) }
        })
    }

    private var periodPicker: some View {
        Picker("Starts",selection:$draft.period) {
            Text("Any time").tag("any")
            Text("Daytime").tag("day")
            Text("Evening").tag("evening")
        }
    }

    private var dates: some View {
        VStack(spacing:11) {
            Stepper(value:$draft.people,in:1...40) {
                Text("\(draft.people) " + (draft.people == 1 ? "guest":"guests")).font(.headline)
            }.accessibilityIdentifier("consult.people")
            if !evening && !todayOnly {
                DatePicker("First day",selection:selection(true), in:IslandDay.calendar.startOfDay(for:store.now)...,displayedComponents:.date)
                DatePicker("Last day",selection:selection(false),in:(IslandDay.date(draft.from) ?? store.now)...,displayedComponents:.date)
            }
        }
    }
}

struct MatchResults: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let brief: GuideBrief
    @State private var choosing = false
    @Binding var compared: Set<String>
    @State private var all = false

    var body: some View {
        let ranked = GuideMatch.ordered(store.events,brief,now:store.now)
        let fits = ranked.filter { $0.fit != .outside }
        let unique = distinct(fits)
        let pair = ranked.filter { compared.contains($0.id) }
        let comparison = pair.count == 2 ? pair : []
        let matches = comparison.isEmpty ? unique : comparison
        let pick = firstPick(matches)
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                Text(brief.caption).font(.didot(29)).accessibilityIdentifier("match.dates")
                if !brief.criteria.isEmpty { Text(brief.criteria).font(.subheadline).foregroundStyle(.secondary) }
                HStack {
                    Button { choosing = true } label: {
                        Label(compared.count == 1 ? "Choose a second date" : "Compare two",systemImage:"arrow.left.arrow.right")
                    }.accessibilityIdentifier("consult.compare").buttonStyle(.glass).tint(.primary)
                    Spacer()
                    if !comparison.isEmpty { Button("All matches") { compared.removeAll() } }
                }
                if matches.isEmpty {
                    Eyebrow("Nothing fits all the details")
                    Text("Try different dates or let the desk check other options. We won’t relax your limits.").font(.body)
                } else {
                    if pick == nil { matchHeader(matches) }
                    ForEach(!comparison.isEmpty ? comparison : all ? fits:Array(unique.prefix(5))) { result in
                        matchRow(result, featured:result.id == pick)
                    }
                    if comparison.isEmpty && fits.count > min(5,unique.count) {
                        Button(all ? "Show fewer":"All matching dates (\(fits.count))") { all.toggle() }.buttonStyle(.glass)
                    }
                }
                NavigationLink { GuideEnquiry(event:nil,brief:brief) } label: {
                    Label("Ask the desk for advice",systemImage:"bubble.left")
                        .font(.headline).frame(maxWidth:.infinity,minHeight:34)
                }.buttonStyle(.glass).controlSize(.large).tint(.primary)
                Text("Matching uses the selected programme and your choices. The host still needs to confirm space.").font(.footnote).foregroundStyle(.secondary)
            }.padding(21).frame(maxWidth:.infinity,alignment:.leading)
        }.background(Color.roomBackground).navigationTitle("For your stay").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Edit brief") { dismiss() }.accessibilityIdentifier("consult.edit")
                }
            }
            .sheet(isPresented:$choosing) { ComparePicker(selected:$compared, ranked:ranked) }
    }

    private func distinct(_ rows: [GuideMatch]) -> [GuideMatch] {
        var seen = Set<String>()
        return rows.filter { seen.insert($0.event.programme.id).inserted }
    }

    private func firstPick(_ ranked: [GuideMatch]) -> String? {
        let next = ranked.dropFirst().first
        guard let first = ranked.first, first.fit == .suitable,
              next == nil || next?.fit != first.fit || next?.relevance != first.relevance else { return nil }
        return first.id
    }

    @ViewBuilder private func matchHeader(_ ranked: [GuideMatch]) -> some View {
        if ranked.allSatisfy({ $0.fit == .outside }) {
            Text("Neither fits this brief.").font(.didot(27))
        } else if ranked.first?.fit == .check {
            Text("Check before choosing").font(.didot(26))
        } else {
            Text("Equally good fits").font(.didot(26))
        }
    }

    private func matchRow(_ item: GuideMatch, featured: Bool) -> some View {
        NavigationLink { GuideDetail(id:item.id,brief:brief,source:.matches) } label: {
            VStack(alignment:.leading,spacing:9) {
                if featured { Eyebrow("Our pick for your brief") } else { Divider() }
                HStack(alignment:.center) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.event.title).font(.didot(featured ? 34:25,relativeTo:featured ? .title:.title3))
                            .tracking(featured ? -0.75 : 0)
                        Text(IslandDay.label(item.event.day) + "  ·  " + item.event.when)
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                        Text(item.event.subtitle).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption.weight(.medium))
                }
                if !item.event.programme.description.isEmpty {
                    Text(item.event.programme.description).font(featured ? .body:.subheadline)
                        .fixedSize(horizontal:false,vertical:true)
                }
                if !featured { Text(item.verdict).font(.footnote.weight(.semibold)) }
                Text(item.explanation).font(.subheadline).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("match." + item.id)
    }
}

struct ComparePicker: View {
    @Environment(GuideStore.self) private var store
    @Binding var selected: Set<String>
    let ranked: [GuideMatch]
    @State private var draft = Set<String>()
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let events = choices()
        NavigationStack {
            List {
                ForEach(events) { event in
                    Button {
                        if draft.contains(event.id) { draft.remove(event.id) }
                        else if draft.count < 2 { draft.insert(event.id) }
                    } label: {
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Text(event.title).font(.didot(21,relativeTo:.title3))
                                Text(IslandDay.label(event.day) + "  ·  " + event.place.name).font(.footnote)
                            }
                            Spacer()
                            Image(systemName:draft.contains(event.id) ? "checkmark.circle.fill":"circle")
                                .foregroundStyle(draft.contains(event.id) ? Color.roomRed:Color.secondary)
                        }
                    }.tint(.primary).accessibilityIdentifier("compare."+event.id)
                        .disabled(draft.count == 2 && !draft.contains(event.id))
                }
            }.listStyle(.plain).searchable(text:$query,prompt:"Artist, venue or date")
                .navigationTitle("Compare two").navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge:.bottom) {
                    HStack {
                        if !draft.isEmpty { Button("Clear") { draft.removeAll() } }
                        Spacer()
                        Button(draft.count == 2 ? "Compare" : "Choose \(2 - draft.count) more") {
                            selected = draft; dismiss()
                        }.buttonStyle(.glassProminent).tint(.roomInk).foregroundStyle(Color.roomBackground)
                            .disabled(draft.count != 2).accessibilityIdentifier("compare.apply")
                    }.padding(.horizontal,20).padding(.vertical,10).background(Color.roomBackground)
                }
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { GuideClose() }
                }
        }.onAppear { draft = selected.intersection(Set(ranked.map(\.id))) }
    }

    private func choices() -> [GuideEvent] {
        // Keep the first selection visible even if it is outside the brief,
        // then show dates from the same programme before the general list.
        let visible = ranked.map(\.event).filter { !$0.finished(store.now) && $0.matches(query) }
        let pinned = visible.filter { draft.contains($0.id) }
        let series = Set(pinned.compactMap(\.programme.series))
        var seen = Set(pinned.map(\.programme.id))
        var related = [GuideEvent](), top = [GuideEvent](), other = [GuideEvent]()
        for event in visible where !draft.contains(event.id) {
            if let name = event.programme.series, series.contains(name) {
                related.append(event)
            } else if seen.insert(event.programme.id).inserted {
                top.append(event)
            } else { other.append(event) }
        }
        return pinned + related + top + other
    }
}
