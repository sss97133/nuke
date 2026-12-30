// ExploreFilterBar.swift — the discovery feed's filter chrome: a glass row of removable chips
// and the sheet that sets them. Combination is AND across groups, OR within a group.

import SwiftUI
import CoreLocation

extension View {
    /// Liquid Glass when the system has it; a thin material capsule otherwise.
    @ViewBuilder
    func nukeGlassCapsule(interactive: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule) // glass-control: filter bar buttons
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// The button that opens the filter sheet. It sits in Explore's one bar, beside search, so Browse has no
/// row of its own for it.
struct ExploreFilterButton: View {
    let tuning: ExploreTuning
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            Image(systemName: tuning.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .accessibilityLabel(Text("Tune Browse"))
        .accessibilityValue(Text(tuning.isActive ? "Filters on" : "No filters"))
    }
}

/// Active filters as removable chips. Shown only while a filter is on; the button lives in the bar.
struct ExploreFilterBar: View {
    let tuning: ExploreTuning
    let onOpen: () -> Void
    let onRemove: (ExploreFilterChip) -> Void
    var onRemoveShown: (() -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NukeSpace.sm) {
                if let onRemoveShown {
                    Button(action: onRemoveShown) {
                        HStack(spacing: 6) {
                            Text("Earlier cards").font(.subheadline)
                            Image(systemName: "xmark").font(.caption2.weight(.bold)).opacity(0.6)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: NukeSize.minTap)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .nukeGlassCapsule()
                    .accessibilityLabel("Go back to unseen cards")
                    .accessibilityIdentifier("browse.unseenOnly")
                }
                ForEach(tuning.chips) { chip in
                    Button {
                        onRemove(chip)
                    } label: {
                        HStack(spacing: 6) {
                            chipMark(chip)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .opacity(0.6)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: NukeSize.minTap)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .nukeGlassCapsule()
                    .accessibilityLabel(Text("Remove \(chip.title) filter"))
                }
            }
            .padding(.horizontal, NukeSpace.lg)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func chipMark(_ chip: ExploreFilterChip) -> some View {
        switch chip.group {
        case .make:
            if let name = chip.makeName, MakeWordmarkCatalogue.entry(for: name) != nil {
                MakeIdentityView(make: name, height: 14, maxWidth: 90)
            } else {
                Text(chip.title).font(.subheadline)
            }
        case .source:
            if let name = chip.sourceName, let url = VehicleFirstScreen.sourceMarkURL(label: name) {
                NukeSourceLogo(url: url, name: name)
            } else {
                Text(chip.title).font(.subheadline)
            }
        default:
            Text(chip.title).font(.subheadline)
        }
    }
}

struct ExploreTuningSheet: View {
    @State private var draft: ExploreTuning
    let sample: [ExploreFeedItem]
    private let privateSample: Bool
    @State private var includeShown: Bool
    let onApply: (ExploreTuning, Bool) -> Void
    @State private var placeText = ""
    @State private var finding = false
    @State private var placeError: String?
    @Environment(\.dismiss) private var dismiss
    /// Absent key = on, the same rule ExploreSignalLog.uploadEnabled reads.
    // Held with the rest of the sheet: written on Apply, dropped on Cancel.
    @State private var shareSignals = ExploreSignalLog.uploadEnabled(.standard)
    @AppStorage(ExploreGlassCardFlag.key) private var glassCard = false

    init(current: ExploreTuning, sample: [ExploreFeedItem] = [], includeShown: Bool,
         onApply: @escaping (ExploreTuning, Bool) -> Void) {
        _includeShown = State(initialValue: includeShown)
        _draft = State(initialValue: current)
        self.sample = sample
        privateSample = current.ebayPrivate
        self.onApply = onApply
    }

    private var eraOn: Binding<Bool> {
        Binding(get: { draft.hasEra },
                set: { on in
                    if on { draft.eraFrom = draft.eraFrom ?? 1960; draft.eraTo = draft.eraTo ?? 1979 }
                    else { draft.eraFrom = nil; draft.eraTo = nil }
                })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Model or words",
                              text: Binding(get: { draft.make ?? "" },
                                            set: { draft.make = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }))
                        .textInputAutocapitalization(.words)
                    if !draft.ebayPrivate {
                        chipRow {
                            ForEach(ExploreTuning.Phase.allCases, id: \.self) { phase in
                                toggleChip(title: phase.label, selected: draft.phases.contains(phase)) {
                                    draft.togglePhase(phase)
                                }
                            }
                        }
                    }
                    Toggle("Include cards shown earlier", isOn: $includeShown)
                        .accessibilityIdentifier("browse.includeToggle")
                    Toggle(ExploreTuning.privateLabel, isOn: $draft.ebayPrivate)
                        .accessibilityHint("Show only eBay classifieds that say Private Seller. Pauses listing and source filters.")
                } footer: {
                    if draft.ebayPrivate {
                        Text("Only eBay ads marked Private Seller. Turn off to restore listing and source choices.")
                    } else if !sample.isEmpty, !privateSample {
                        Text(draft.countLine(sample: sample))
                    }
                }

                Section("Make") { makeGrid }

                Section("Era") {
                    Toggle("Limit model years", isOn: eraOn)
                    if draft.hasEra {
                        chipRow {
                            ForEach(Array(stride(from: 1950, through: 2020, by: 10)), id: \.self) { start in
                                toggleChip(title: "\(start)s",
                                           selected: draft.eraFrom == start && draft.eraTo == start + 9) {
                                    draft.applyDecade(start)
                                }
                            }
                        }
                        Stepper("From \(String(draft.eraFrom ?? 1960))",
                                value: Binding(get: { draft.eraFrom ?? 1960 }, set: { draft.eraFrom = min($0, draft.eraTo ?? $0) }),
                                in: ExploreTuning.eraRange)
                        Stepper("To \(String(draft.eraTo ?? 1979))",
                                value: Binding(get: { draft.eraTo ?? 1979 }, set: { draft.eraTo = max($0, draft.eraFrom ?? $0) }),
                                in: ExploreTuning.eraRange)
                    }
                }

                Section("Price") {
                    chipRow {
                        ForEach(Array(ExploreTuning.priceBands.enumerated()), id: \.offset) { _, band in
                            toggleChip(title: band.label,
                                       selected: draft.priceMin == band.min && draft.priceMax == band.max) {
                                draft.applyPriceBand(min: band.min, max: band.max)
                            }
                        }
                    }
                    TextField("Lowest", value: $draft.priceMin, format: .number).keyboardType(.numberPad)
                    TextField("Highest", value: $draft.priceMax, format: .number).keyboardType(.numberPad)
                }

                Section {
                    if draft.hasHome, let label = draft.homeLabel {
                        HStack {
                            Label(label, systemImage: "mappin.and.ellipse")
                            Spacer()
                            Button("Clear") { draft.homeLabel = nil; draft.homeLat = nil; draft.homeLng = nil }
                                .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        TextField("City or ZIP", text: $placeText)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.search)
                            .onSubmit { Task { await findPlace() } }
                        if finding { ProgressView() } else {
                            Button("Find") { Task { await findPlace() } }
                                .buttonStyle(.borderless)
                                .disabled(placeText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    if let placeError { Text(placeError).font(.footnote).foregroundStyle(.secondary) }
                    if draft.hasHome {
                        VStack(alignment: .leading) {
                            Text("Within \(draft.radiusMiles) miles").font(.subheadline)
                            Slider(value: Binding(get: { Double(draft.radiusMiles) },
                                                  set: { draft.radiusMiles = Int($0) }),
                                   in: Double(ExploreTuning.radiusRange.lowerBound)...Double(ExploreTuning.radiusRange.upperBound),
                                   step: 25)
                        }
                    }
                } header: {
                    Text("Distance")
                } footer: {
                    Text("Narrows classified listings. Auction lots have no location on record, so they are not narrowed by place. The count updates after Apply.")
                }

                if !draft.ebayPrivate {
                    Section("Source") {
                        chipRow(glass: true) {
                            ForEach(ExploreTuning.sourceChoices, id: \.self) { name in
                                toggleChip(title: name, selected: draft.hasSource(name), logo: name) {
                                    draft.toggleSource(name)
                                }
                            }
                        }
                    }
                }

                Section {
                    Toggle("Use my Explore activity", isOn: $shareSignals)
                } header: {
                    Text("Recommendations")
                } footer: {
                    Text("Which cards you viewed, for how long, how far you swiped, what you opened and your more or less choices, saved to your account to rank Browse. No one else can read them. Off keeps them on this phone and stops suggestions based on what you open.")
                }

                if #available(iOS 26, *) {
                    Section {
                        Toggle("Liquid Glass cards", isOn: $glassCard)
                    } header: {
                        Text("Card style")
                    } footer: {
                        Text("Preview. Controls float on the photos in Apple's glass. Changes right away.")
                    }
                }

                if draft.isActive || includeShown {
                    Section {
                        Button("Reset") {
                            draft = ExploreTuning()
                            includeShown = false
                        }
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        UserDefaults.standard.set(shareSignals, forKey: ExploreSignalLog.uploadFlagKey)
                        if !shareSignals {
                            let viewer = SupabaseService.currentUserId
                            MapOpenHistory.standard.setEnabled(false, viewer: viewer, authenticated: viewer)
                        }
                        onApply(draft, includeShown)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
    }

    private var makeGrid: some View {
        let entries = MakeWordmarkCatalogue.allEntries
        return chipRow {
            if entries.isEmpty {
                Text("Makes with a bundled wordmark appear here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries, id: \.key) { entry in
                    let name = entry.brand ?? entry.key
                    Button {
                        draft.toggleMake(name)
                    } label: {
                        MakeIdentityView(make: name, height: 16, maxWidth: 100)
                            .padding(.horizontal, 10)
                            .frame(minHeight: NukeSize.minTap)
                            .background(draft.hasMake(name) ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(name))
                    .accessibilityAddTraits(draft.hasMake(name) ? .isSelected : [])
                }
            }
        }
    }

    private func chipRow<Content: View>(glass: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if glass {
                // The source row's chips live in one Liquid Glass container, so their glass
                // blends as a family instead of stacking as separate framed cards.
                GlassEffectContainer(spacing: NukeSpace.sm) {
                    HStack(spacing: NukeSpace.sm) { content() }
                }
            } else {
                HStack(spacing: NukeSpace.sm) { content() }
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private func toggleChip(title: String, selected: Bool, logo: String? = nil, action: @escaping () -> Void) -> some View {
        let logoURL = logo.flatMap { VehicleFirstScreen.sourceMarkURL(label: $0) }
        return Button(action: action) {
            HStack(spacing: 6) {
                if let logoURL {
                    // A source chip is the mark itself: its own glass carries the selected
                    // tint, so no pill frames it. The capsule below is only the tap target.
                    NukeSourceLogo(url: logoURL, name: title, prominent: selected, interactive: true)
                } else {
                    Text(title).font(.subheadline)
                }
            }
            .padding(.horizontal, logoURL == nil ? 12 : 0)
            .frame(minHeight: NukeSize.minTap)
            .background {
                if logoURL == nil {
                    Capsule().fill(selected ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A typed name to a point, here on the phone; the label is the city and state the geocoder returns.
    private func findPlace() async {
        let query = placeText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !finding else { return }
        finding = true
        defer { finding = false }
        do {
            let marks = try await CLGeocoder().geocodeAddressString(query)
            if let m = marks.first, let loc = m.location {
                draft.homeLat = loc.coordinate.latitude
                draft.homeLng = loc.coordinate.longitude
                let label = [m.locality, m.administrativeArea].compactMap { $0 }.joined(separator: ", ")
                draft.homeLabel = label.isEmpty ? (m.name ?? query) : label
                placeText = ""
                placeError = nil
            } else {
                placeError = "No place found for that."
            }
        } catch {
            placeError = "Couldn't look that up. Check your connection and try again."
        }
    }
}

