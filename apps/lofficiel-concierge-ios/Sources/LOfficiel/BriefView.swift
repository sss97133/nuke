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
    @State private var utterance = ""
    @State private var composerPrompt = "Tell the house what you need…"
    @State private var composing = false
    @State private var composedNotes: String?
    @AppStorage("guestName") private var guestName = ""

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
            notes: composedNotes
        )
    }

    /// The harness: utterance + on-device comprehension → structured brief.
    /// The composed result LANDS IN THE CONTROLS (chips, dates, party) so the
    /// client sees exactly what the house understood — nothing hidden.
    private func compose() {
        composing = true
        let text = utterance
        Task {
            do {
                let b = try await HouseModel.composeBrief(utterance: text, guestName: guestName)
                selectedNeeds = Set(b.needs)
                if let g = b.guests { guests = g }
                if let a = b.arrival, let d = Self.dayFormat.date(from: a) { arrival = d }
                if let dep = b.departure, let d = Self.dayFormat.date(from: dep) { departure = d }
                composedNotes = b.notes
                ClientComprehension.note("asked", text)
                Haptics.commit()
            } catch {
                composedNotes = "The house didn't catch that — choose below."
                Haptics.reject()
            }
            composing = false
        }
    }

    private var anticipated: [AnticipationEngine.Node] {
        AnticipationEngine.anticipated(needs: Array(selectedNeeds).sorted(), rules: rules)
    }

    var body: some View {
        // No NavigationStack of its own — pushed from the island (the root stack).
        Group {
            Form {
                // The spoken ask: one sentence to the house, composed into a
                // structured brief by the ON-DEVICE model (sandboxed, private,
                // fed the client's local comprehension). The chips below stay
                // the honest fallback — and the visible result of composition.
                if HouseModel.isAvailable {
                    Section {
                        HStack(spacing: 8) {
                            TextField(composerPrompt, text: $utterance, axis: .vertical)
                                .lineLimit(1...3)
                                .task {
                                    composerPrompt = await HouseVoice.line(for: "composer",
                                        context: .init(pulses: ConciergeService.livePulse, guestName: guestName))
                                }
                            Button {
                                compose()
                            } label: {
                                if composing { ProgressView() }
                                else { Image(systemName: "arrow.up.circle.fill").font(.title3).foregroundStyle(Color.lofficielGold) }
                            }
                            .disabled(composing || utterance.trimmingCharacters(in: .whitespaces).count < 3)
                        }
                        if let composedNotes {
                            Text(composedNotes).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.07))
                }

                Section("The ask") {
                    FlowChips(options: Config.needVocabulary, selection: $selectedNeeds)
                }
                .listRowBackground(Color.white.opacity(0.07))

                Section("Party") {
                    Stepper("Guests  \(guests)", value: $guests, in: 1...24)
                }
                .listRowBackground(Color.white.opacity(0.07))

                Section("Dates") {
                    DatePicker("Arrival", selection: $arrival, displayedComponents: .date)
                    DatePicker("Departure", selection: $departure,
                               in: arrival..., displayedComponents: .date)
                }
                .listRowBackground(Color.white.opacity(0.07))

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
                    .listRowBackground(Color.white.opacity(0.07))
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
                .listRowBackground(Color.white.opacity(0.07))
            }
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 42)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Image("LOfficielWordmark")
                    .resizable().renderingMode(.template).scaledToFit()
                    .frame(height: 13)
                    .foregroundStyle(Color.lofficielGold)
            }
        }
            .toolbar {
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
