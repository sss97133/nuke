// DarkroomView.swift — THE LAUNCH SCREEN (P5): the brief develops into an
// assembling offer, one grounded line at a time.
//
// C9 — the hook is watching the image appear in the tray: needs resolve to
// real supply with a staggered develop-in. Every value is a RootedValueView
// row whose status came from the organ (GROUNDED / PROJECTED / SOURCING /
// ON REQUEST) — the model never touches the fact path, and this view renders
// only what it is given.
//
// C10 — every price drills to its evidence: the claim sheet shows the full
// source DNA (value · source · method · observed) and opens the original
// listing. The end of the chain is testimony.
//
// Offline: the last developed snapshot for this brief renders from the local
// store with an honest "as of" line — a cached price is SHOWN, never
// presented as live, and nothing here can bind (the data layer owns that).

import SwiftUI

struct DarkroomView: View {
    let brief: ConciergeService.Brief

    @State private var grounded: [ConciergeService.GroundedNeed] = []
    @State private var asOf: Date?              // non-nil ⇒ rendering the offline negative
    @State private var developedCount = 0       // staggered develop-in cursor
    @State private var loadError: String?
    @State private var drilledClaim: ConciergeService.Claim?
    @State private var assembling = false
    @State private var assembled: ConciergeService.AssembleResponse?
    @State private var assembleError: String?

    var body: some View {
        List {
            if let asOf {
                Section {
                    RootedValueView(
                        label: "snapshot",
                        value: "offline",
                        status: .projected,
                        decay: "as of \(asOf.formatted(date: .abbreviated, time: .shortened))"
                    )
                }
            }

            ForEach(Array(grounded.enumerated()), id: \.element.id) { index, need in
                if index < developedCount {
                    needSection(need)
                        .transition(.opacity)
                }
            }

            if let loadError {
                Section {
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if !grounded.isEmpty, developedCount >= grounded.count {
                assembleSection
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Darkroom")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if grounded.isEmpty && loadError == nil {
                ProgressView("Developing…")
            }
        }
        .sheet(item: $drilledClaim) { claim in
            ClaimEvidenceSheet(claim: claim)
                .presentationDetents([.medium])
        }
        .task { await develop() }
    }

    // ── the develop pass ─────────────────────────────────────────────────────

    private func develop() async {
        do {
            let response = try await ConciergeService.ground(brief)
            LocalBriefStore.shared.cacheGround(response, for: brief)
            LocalBriefStore.shared.saveBrief(brief)
            asOf = nil
            grounded = response.grounded
        } catch {
            // Offline / organ unreachable → the last negative, honestly dated.
            if let cached = LocalBriefStore.shared.loadGround(for: brief) {
                grounded = cached.response.grounded
                asOf = cached.fetchedAt
            } else {
                loadError = "Could not reach the concierge — \(error.localizedDescription)"
                return
            }
        }
        // The tray: each need surfaces on its own beat.
        for i in 1...max(grounded.count, 1) {
            withAnimation(.easeIn(duration: 0.35)) { developedCount = i }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }

    // ── one need's tray ──────────────────────────────────────────────────────

    @ViewBuilder
    private func needSection(_ need: ConciergeService.GroundedNeed) -> some View {
        Section {
            if let demoted = need.demoted {
                RootedValueView(label: "supply", value: "sourcing", status: .pending, decay: demoted)
            } else {
                ForEach(need.candidates) { candidate in
                    candidateRow(candidate)
                }
            }
        } header: {
            HStack {
                Text(need.need.replacingOccurrences(of: "_", with: " "))
                if need.depth > 0 {
                    Text("· anticipated")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func candidateRow(_ candidate: ConciergeService.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                if let url = NukeImage.thumb(candidate.lead_image, width: 112) {
                    // Monogram placeholder — the Sibarth image CDN restructured
                    // (lead_image URLs 404, verified 2026-07-02); a letter tile
                    // reads intentional while the re-scrape refreshes them.
                    CachedAsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ZStack {
                            Color(.secondarySystemBackground)
                            Text(candidate.name.prefix(1))
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 56, height: 56)
                    .clipped()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.name)
                        .font(.subheadline.weight(.semibold))
                    if let region = candidate.region {
                        Text(region)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // Claims in a stable order: price leads, the rest follow.
            ForEach(orderedClaims(candidate), id: \.label) { claim in
                RootedValueView(
                    label: claim.label,
                    value: claim.displayValue,
                    status: claim.rootStatus,
                    decay: claim.decayLine,
                    onDrill: claim.source != nil ? { drilledClaim = claim } : nil
                )
            }
        }
        .padding(.vertical, 2)
    }

    private func orderedClaims(_ candidate: ConciergeService.Candidate) -> [ConciergeService.Claim] {
        let order = ["house", "price", "guests", "availability", "contact"]
        return candidate.claims
            .sorted { (order.firstIndex(of: $0.key) ?? 99) < (order.firstIndex(of: $1.key) ?? 99) }
            .map(\.value)
    }

    // ── assemble ─────────────────────────────────────────────────────────────

    @ViewBuilder
    private var assembleSection: some View {
        Section {
            if let assembled {
                RootedValueView(label: "offer", value: "assembling", status: .attributed,
                                decay: "quote \(assembled.quote.id.prefix(8))")
                RootedValueView(label: "confirming", value: "\(assembled.sourcing_tasks) lines", status: .pending,
                                decay: "exact pricing for your dates")
            } else {
                Button {
                    assemble()
                } label: {
                    if assembling {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("ASSEMBLE")
                            .font(.headline)
                            .kerning(2)
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(assembling || asOf != nil)   // an offline negative can't assemble
            }
            if let assembleError {
                Text(assembleError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } footer: {
            if assembled != nil {
                Text("Prices shown are indicative. Nothing is charged or bound until each line is confirmed for your exact dates.")
            }
        }
    }

    private func assemble() {
        assembling = true
        assembleError = nil
        Task {
            do {
                assembled = try await ConciergeService.assemble(brief)
                if let q = assembled?.quote {
                    LocalBriefStore.shared.rememberRequest(quoteId: q.id, label: brief.needs.joined(separator: ", "))
                    ClientComprehension.note("requested", brief.needs.joined(separator: ", "), detail: brief.notes)
                }
                Haptics.commit()
            } catch {
                assembleError = error.localizedDescription
                Haptics.reject()
            }
            assembling = false
        }
    }
}

// ─── The data end (C10): a claim's evidence sheet ────────────────────────────

extension ConciergeService.Claim: Identifiable {
    public var id: String { "\(label)|\(source ?? "")|\(displayValue)" }
}

private struct ClaimEvidenceSheet: View {
    let claim: ConciergeService.Claim

    var body: some View {
        NavigationStack {
            Form {
                Section("Claim") {
                    RootedValueView(label: claim.label, value: claim.displayValue,
                                    status: claim.rootStatus, decay: claim.decayLine)
                }
                Section("Source DNA") {
                    LabeledContent("source") {
                        Text(claim.source ?? "—").font(.footnote.monospaced())
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("method") {
                        Text(claim.method ?? "—").font(.footnote.monospaced())
                    }
                    LabeledContent("observed") {
                        Text(claim.observed_at.map { String($0.prefix(19)) } ?? "—")
                            .font(.footnote.monospaced())
                    }
                    LabeledContent("bindable") {
                        Text(claim.bindable ? "yes — live-confirmed window" : "no — shown, never bound")
                            .font(.footnote.monospaced())
                    }
                }
                if let source = claim.source, let url = URL(string: source), source.hasPrefix("http") {
                    Section {
                        Link(destination: url) {
                            Label("Open original listing", systemImage: "arrow.up.right.square")
                        }
                    }
                }
            }
            .navigationTitle("Evidence")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
