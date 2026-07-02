// BriefView.swift — the brief composer. The app's root; no auth required.
//
// One screen, one sentence of intent: what, who, when. The ANTICIPATED
// section is the on-device T0 organ — the closure of the brief over the
// cached operator rules graph, computed locally with the network off. If no
// operator rules are cached yet, the section renders nothing: honest absence,
// never a guessed need (C0).
//
// DEVELOP pushes the darkroom (C9): the brief resolves against real supply,
// line by line.

import SwiftUI

struct BriefView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var selectedNeeds: Set<String> = ["villa_stay"]
    @State private var guests = 2
    @State private var arrival = Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now
    @State private var departure = Calendar.current.date(byAdding: .day, value: 37, to: .now) ?? .now
    @State private var rules: [ConciergeService.Rule] = LocalBriefStore.shared.loadRules()
    @State private var showingSignIn = false

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var brief: ConciergeService.Brief {
        ConciergeService.Brief(
            needs: Array(selectedNeeds).sorted(),
            guests: guests,
            arrival: Self.dayFormat.string(from: arrival),
            departure: Self.dayFormat.string(from: departure),
            budget_weekly: nil,
            notes: nil
        )
    }

    private var anticipated: [AnticipationEngine.Node] {
        AnticipationEngine.anticipated(needs: Array(selectedNeeds).sorted(), rules: rules)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("The ask") {
                    FlowChips(options: Config.needVocabulary, selection: $selectedNeeds)
                }

                Section("Party") {
                    Stepper("Guests  \(guests)", value: $guests, in: 1...24)
                }

                Section("Dates") {
                    DatePicker("Arrival", selection: $arrival, displayedComponents: .date)
                    DatePicker("Departure", selection: $departure,
                               in: arrival..., displayedComponents: .date)
                }

                // The T0 proof: computed on-device from cached operator rules.
                // Empty graph → the section does not exist. No guessed needs.
                if !anticipated.isEmpty {
                    Section("Anticipated") {
                        ForEach(anticipated) { node in
                            RootedValueView(
                                label: node.need.replacingOccurrences(of: "_", with: " "),
                                value: node.relation == "requires" ? "required" : "suggested",
                                status: .attributed,
                                decay: "implied by \(node.via.replacingOccurrences(of: "_", with: " "))"
                            )
                        }
                    }
                }

                Section {
                    NavigationLink {
                        DarkroomView(brief: brief)
                    } label: {
                        Text("DEVELOP")
                            .font(.headline)
                            .kerning(2)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(selectedNeeds.isEmpty)
                }
            }
            .navigationTitle("L'Officiel")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        IslandMapView()
                    } label: {
                        Image(systemName: "map")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSignIn = true
                    } label: {
                        Image(systemName: session.isSignedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                    }
                }
            }
            .sheet(isPresented: $showingSignIn) {
                SignInView()
            }
            .task {
                // Refresh the T0 rules cache when online; offline keeps the
                // last pull. Failure is silent — the engine runs on the cache.
                if let fresh = try? await ConciergeService.fetchRules() {
                    LocalBriefStore.shared.saveRules(fresh)
                    rules = fresh
                }
            }
        }
    }
}

// ─── Need chips ──────────────────────────────────────────────────────────────

/// Wrapping chip picker for the need vocabulary — stock buttons, no custom
/// grammar; selection state carries the accent.
private struct FlowChips: View {
    let options: [(slug: String, label: String)]
    @Binding var selection: Set<String>

    private let columns = [GridItem(.adaptive(minimum: 128), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(options, id: \.slug) { option in
                let isOn = selection.contains(option.slug)
                Button {
                    if isOn { selection.remove(option.slug) } else { selection.insert(option.slug) }
                } label: {
                    Text(option.label)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
                // .tint(nil) resets to the system accent (blue), not the
                // inherited gold — the brand color must be explicit here.
                .tint(isOn ? .lofficielGold : Color.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
