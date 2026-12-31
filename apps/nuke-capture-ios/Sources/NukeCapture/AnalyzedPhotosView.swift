// AnalyzedPhotosView.swift — the evidence behind the ANALYZED counter.
//
// The Today tab shows a big number: how many of the owner's photos vision has
// analyzed. That number was a dead end — no way to SEE the images or the atoms
// the engine extracted from them. This screen is the drill: count → grid of
// analyzed thumbnails → full-screen evidence rail per photo (scene / phase /
// intent chips, the component list, a provenance line).
//
// Design: traditional instrument grammar. A square thumbnail grid (the contact
// sheet), and a black evidence sheet that reads like a work-order back side —
// no gradients, no glow, monospaced where it's a record. Render only atoms
// that ACTUALLY exist on the row; a photo with no vision atoms says "Analysis
// pending" rather than printing empty rows.
//
// Server truth: rpc get_user_analyzed_photos(p_user_id) → SETOF, owner-gated.
// Thumbnails go through the render endpoint; the full-res original appears only
// in the full-screen viewer (IMAGE RULE).

import SwiftUI

/// get_user_analyzed_photos named params (mixed types → a struct, not [String:String]).
struct AnalyzedPhotosParams: Encodable {
    let p_user_id: String
    let p_limit: Int
    let p_offset: Int
}

// ─── The analyzed-photo row (1:1 with the RPC element shape) ──────────────────

/// One analyzed photo as returned by get_user_analyzed_photos. Every field but
/// id/url is optional — the RPC emits whatever atoms exist, skips the rest.
struct AnalyzedPhoto: Decodable, Identifiable {
    let id: UUID
    let url: String?
    let thumb: String?
    let vehicle_id: UUID?
    let taken_at: String?
    let file_name: String?
    let scene: String?
    let phase: String?
    let intent: String?
    let components: [String]?
    let analyzed_at: String?
    let analyzed_by: String?
}

/// The pages read so far. The offset counts the rows the server sent; a photo already shown (the list moved between
/// two reads) is not shown twice.
struct AnalyzedPhotoPages {
    static let size = 500
    /// The next page is read when one of the last photos comes on screen: twenty rows before the end.
    static let lookahead = 60

    private(set) var photos: [AnalyzedPhoto] = []
    private(set) var offset = 0
    private(set) var more = true
    private var seen: Set<UUID> = []
    private var nearEnd: Set<UUID> = []

    /// Returns whether the page brought a photo that was not here yet.
    @discardableResult
    mutating func append(_ page: [AnalyzedPhoto], size: Int = Self.size) -> Bool {
        offset += page.count
        more = page.count == size
        let new = page.filter { seen.insert($0.id).inserted }
        photos += new
        nearEnd = Set(photos.suffix(Self.lookahead).map(\.id))
        return !new.isEmpty
    }

    func wantsMore(at id: UUID) -> Bool { more && nearEnd.contains(id) }

    /// The server's total while pages are left, the photos themselves once all are here. Nil when neither is known.
    func total(_ reported: Int?) -> Int? { more ? reported.map { max($0, photos.count) } : photos.count }
}

// ─── The deep-analysis verdict (1:1 with get_image_deep_analysis) ─────────────

/// The full byok_deep_analysis verdict for one image, as returned by the
/// get_image_deep_analysis(p_image_id) RPC. Every field is optional — the rail
/// renders only what the verdict actually carries (PROVENANCE LAW). This is the
/// depth behind the flat scene/phase/intent chips: the model's narrative, its
/// reasoning notes, state observations, components WITH confidence, and the
/// open questions that become the owner-contribution hook.
struct ImageDeepAnalysis: Decodable {
    let narrative: String?
    let intent: String?
    let intent_confidence: Double?
    let scene_type: String?
    let build_phase: String?
    let place_hint: String?
    let confidence: Double?
    let agent_model: String?
    let agent_notes: String?
    let analyzed_at: String?
    let paint_state: String?
    let rust_severity: String?
    let completeness: String?
    let components: [Component]?
    let open_questions: [String]?
    let needs_review: Bool?
    /// The agent's "is this the subject vehicle?" doubt. The precise attribution flag
    /// (needs_review is a separate, often-false secondary). nil until the RPC projects it.
    let needs_clarification: Bool?

    struct Component: Decodable, Identifiable {
        let label: String?
        let confidence: Double?
        var id: String { (label ?? "") + String(confidence ?? 0) }
    }
}

// ─── The grid (contact sheet) ────────────────────────────────────────────────

/// Loads the owner's analyzed photos and lays them out as a square 3-up contact
/// sheet, a page at a time as the person scrolls. `analyzedTotal` is the count on the row that opened it.
struct AnalyzedPhotosView: View {
    let userId: String
    var analyzedTotal: Int? = nil

    @State private var pages = AnalyzedPhotoPages()
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var loaded = false
    @State private var loadError: String?
    @State private var failureText: String?
    @State private var selected: AnalyzedPhoto?

    // 3 columns, hairline gutter — reads as a film contact sheet, not cards.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            // Subheader: the count this screen is the evidence for.
            if loaded, !pages.photos.isEmpty, let total = pages.total(analyzedTotal) {
                HStack {
                    Text("\(total.formatted()) analyzed")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .kerning(0.5)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
            }

            if !loaded {
                // Worklight: a labeled stage, never a bare spinner.
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Loading analyzed photos…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 48)
            } else if let loadError {
                // Failed ≠ empty — say it, with a way back.
                ContentUnavailableView {
                    Label(loadError, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failureText ?? "The read failed.")
                } actions: {
                    Button("Retry") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.top, 32)
            } else if pages.photos.isEmpty {
                ContentUnavailableView(
                    "No analyzed photos yet",
                    systemImage: "sparkles",
                    description: Text("Photos become analyzed as the pipeline reads them.")
                )
                .padding(.top, 32)
            } else {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(pages.photos) { photo in
                        Button { selected = photo } label: {
                            AnalyzedGridCell(url: NukeImage.thumb(photo.thumb ?? photo.url, width: 200))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open analyzed photo")
                        .onAppear { if !moreFailed, pages.wantsMore(at: photo.id) { Task { await loadMore() } } }
                    }
                }
                .padding(.horizontal, 2)

                if moreFailed {
                    Button("Retry") { Task { await loadMore() } }
                        .buttonStyle(.borderedProminent)
                        .padding(.vertical, 16)
                } else if pages.more {
                    ProgressView().padding(.vertical, 16)
                }
            }
        }
        .navigationTitle("Analyzed")
        .navigationBarTitleDisplayMode(.inline)
        .task { if pages.photos.isEmpty { await load() } }   // coming back keeps the pages and the place
        .fullScreenCover(item: $selected) { photo in
            AnalyzedEvidenceView(photo: photo)
        }
    }

    private func load() async {
        guard !userId.isEmpty else {
            loadError = "Not signed in"
            loaded = true
            return
        }
        loadError = nil   // clear so a successful retry leaves the error branch
        do {
            var first = AnalyzedPhotoPages()
            first.append(try await read(offset: 0))
            pages = first
            moreFailed = false
        } catch {
            loadError = "Couldn't load analyzed photos"
            failureText = ReadFailure.text(error)
            NSLog("NukeCapture analyzed photos failed: %@", String(describing: error))
        }
        loaded = true   // flip regardless — stops the infinite spinner
    }

    private func loadMore() async {
        guard pages.more, !loadingMore else { return }
        loadingMore = true
        moreFailed = false
        defer { loadingMore = false }
        do {
            // A page can hold only photos already shown; read on until one is new or the list ends.
            while pages.more, !pages.append(try await read(offset: pages.offset)) {}
        } catch {
            moreFailed = true
            NSLog("NukeCapture analyzed photos page failed: %@", String(describing: error))
        }
    }

    /// SETOF rows → decode the array directly (NOT array-of-array).
    private func read(offset: Int) async throws -> [AnalyzedPhoto] {
        try await SupabaseService.client
            .rpc("get_user_analyzed_photos",
                 params: AnalyzedPhotosParams(p_user_id: userId, p_limit: AnalyzedPhotoPages.size, p_offset: offset))
            .execute()
            .value
    }

}

/// One square cell in the contact sheet. Remote thumb only — full-res lives in
/// the evidence viewer.
struct AnalyzedGridCell: View {
    let url: URL?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                CachedAsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ProgressView().scaleEffect(0.7)
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }
}

// ─── The evidence viewer (full-res + atom rail) ──────────────────────────────

/// Full-screen black evidence sheet: the original image up top, the extracted
/// atoms below as a work-order back side. Render only what exists.
/// Internal (not private) so the vehicle sheet's photo→analysis drill presents
/// the SAME evidence surface — one analysis view, never a parallel one.
struct AnalyzedEvidenceView: View {
    let photo: AnalyzedPhoto
    /// Opened from an agent's page: that agent's own reads, newest first. Only they are shown; the photo's merged deep read,
    /// which can be another reader's, is not fetched.
    var agentReadings: [AgentReading] = []
    @Environment(\.dismiss) private var dismiss

    // The deep verdict (get_image_deep_analysis). Loads after the view appears;
    // A successful empty read and a transport failure have separate rail states.
    @State private var deep: ImageDeepAnalysis?
    @State private var deepLoaded = false
    @State private var deepReadFailed = false
    @State private var deepRetryAttempt = 0

    // The owner-correction leaf (the operating verb): "not this vehicle" → move it.
    @State private var showReassign = false
    @State private var garage: [SupabaseService.RelinkTarget] = []
    @State private var loadingGarage = false
    @State private var reassignBusy = false
    @State private var reassignError = false
    /// Set once a move succeeds, so the rail reflects "moved" without a refetch.
    @State private var movedTo: SupabaseService.RelinkTarget?
    // The new-profile fork (the white truck): a minimal create form in the chooser.
    @State private var newMake = ""
    @State private var newModel = ""
    @State private var newYear = ""
    @State private var showChat = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    // A screen-sized render (2048 px), not the raw original.
                    CachedAsyncImage(url: NukeImage.thumb(photo.url, width: 2048)) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView().tint(.white)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    EvidenceRail(photo: photo, agentReadings: agentReadings, deep: deep,
                                 isLoading: !deepLoaded, readFailed: deepReadFailed,
                                 onRetry: { deepRetryAttempt += 1 }, movedTo: movedTo,
                                 onReassign: photo.vehicle_id == nil ? nil : { Task { await openReassign() } })
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Ask the agent about THIS photo — the conversational face of the
                    // same correction verbs, grounded in this photo + its vehicle.
                    Button { showChat = true } label: { Image(systemName: "bubble.left.and.text.bubble.right") }
                        .accessibilityLabel("Ask the agent about this photo")
                }
            }
            // No opaque toolbar override — let the system float a Liquid Glass bar
            // over the image (the Photos full-screen idiom), not a flat black slab.
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .task(id: "\(photo.id)|\(deepRetryAttempt)") { await loadDeep() }
        .sheet(isPresented: $showReassign) { reassignSheet }
        .sheet(isPresented: $showChat) {
            AgentChatView(vehicleId: photo.vehicle_id?.uuidString.lowercased(),
                          imageId: photo.id.uuidString.lowercased())
        }
    }

    private func openReassign() async {
        if garage.isEmpty {
            loadingGarage = true
            garage = await SupabaseService.fetchGarage()
            loadingGarage = false
        }
        showReassign = true
    }

    /// The chooser: where does this photo actually belong? Lists the owner's other
    /// vehicles; tapping one MOVES the image (relink_testimony — forks, lineage, logged).
    /// The new-vehicle fork (the white truck) lands here once create_vehicle exists.
    @ViewBuilder private var reassignSheet: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(garage.filter { $0.vehicle_id.lowercased() != photo.vehicle_id?.uuidString.lowercased() }) { v in
                        Button { Task { await move(to: v) } } label: {
                            let title = [v.year.map(String.init), v.make, v.model].compactMap { $0 }.joined(separator: " ")
                            NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(v.image_url, width: 200),
                                            name: title.isEmpty ? "Vehicle record" : title, year: v.year, make: v.make,
                                            model: v.model, vehicleId: v.vehicle_id)
                        }
                        .disabled(reassignBusy)
                    }
                } header: {
                    Text("Move this photo to")
                } footer: {
                    if reassignError {
                        Text("Didn't move — try again.").foregroundStyle(.orange)
                    } else {
                        Text("The photo moves to that vehicle with its history kept. Nothing is deleted.")
                    }
                }

                // The new-profile fork — the white-truck case. Owner-initiated create
                // (the explicit signal an ownership op needs), then the same move verb.
                Section {
                    TextField("Make (e.g. GMC)", text: $newMake)
                        .textInputAutocapitalization(.words)
                    TextField("Model (e.g. Sierra)", text: $newModel)
                        .textInputAutocapitalization(.words)
                    TextField("Year", text: $newYear)
                        .keyboardType(.numberPad)
                    Button { Task { await createAndMove() } } label: {
                        Text("Create profile & move here")
                    }
                    .disabled(reassignBusy || (newMake.trimmingCharacters(in: .whitespaces).isEmpty
                                               && newModel.trimmingCharacters(in: .whitespaces).isEmpty
                                               && newYear.trimmingCharacters(in: .whitespaces).isEmpty))
                } header: {
                    Text("It's a vehicle I don't have yet")
                }
            }
            .overlay { if reassignBusy || loadingGarage { ProgressView().controlSize(.large) } }
            .navigationTitle("Not this vehicle?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { showReassign = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func move(to v: SupabaseService.RelinkTarget) async {
        reassignBusy = true; reassignError = false
        // Carry the agent's own doubt into the audit/training reason.
        let why = (deep?.agent_notes?.prefix(140)).map { "owner correction · " + $0 } ?? "owner correction"
        do {
            try await SupabaseService.relinkImage(imageId: photo.id.uuidString, toVehicleId: v.vehicle_id, reason: String(why))
            movedTo = v
            showReassign = false
        } catch {
            reassignError = true
            NSLog("NukeCapture relink failed: %@", String(describing: error))
        }
        reassignBusy = false
    }

    /// The fork: create the missing profile (owner-initiated) then move the photo onto it.
    private func createAndMove() async {
        reassignBusy = true; reassignError = false
        let yr = Int(newYear.trimmingCharacters(in: .whitespaces))
        let mk = newMake.trimmingCharacters(in: .whitespaces); let md = newModel.trimmingCharacters(in: .whitespaces)
        do {
            let newId = try await SupabaseService.createVehicle(year: yr,
                                                                make: mk.isEmpty ? nil : mk,
                                                                model: md.isEmpty ? nil : md)
            let why = (deep?.agent_notes?.prefix(120)).map { "owner correction · new profile · " + $0 } ?? "owner correction · new profile"
            try await SupabaseService.relinkImage(imageId: photo.id.uuidString, toVehicleId: newId, reason: String(why))
            movedTo = SupabaseService.RelinkTarget(vehicle_id: newId, year: yr,
                                                   make: mk.isEmpty ? nil : mk, model: md.isEmpty ? nil : md,
                                                   image_url: nil, relationship: "built")
            showReassign = false
        } catch {
            reassignError = true
            NSLog("NukeCapture create+relink failed: %@", String(describing: error))
        }
        reassignBusy = false
    }

    /// Pull the full byok_deep_analysis verdict for this photo. Read-only RPC,
    /// owner-gated by RLS; a photo with no verdict simply returns no rows → deep
    /// stays nil; the rail reports the read outcome separately.
    private func loadDeep() async {
        struct P: Encodable { let p_image_id: String }
        guard agentReadings.isEmpty else { deepLoaded = true; return }
        let viewer = SupabaseService.currentUserId
        deep = nil
        deepLoaded = false
        deepReadFailed = false
        do {
            let rows: [ImageDeepAnalysis] = try await SupabaseService.client
                .rpc("get_image_deep_analysis",
                     params: P(p_image_id: photo.id.uuidString.lowercased()))
                .execute()
                .value
            guard !Task.isCancelled, SupabaseService.currentUserId == viewer else { return }
            deep = rows.first
            deepLoaded = true
        } catch {
            guard !Task.isCancelled, SupabaseService.currentUserId == viewer else { return }
            deepReadFailed = true
            deepLoaded = true
            NSLog("NukeCapture deep analysis load failed: %@", String(describing: error))
        }
    }
}

/// The atom rail — the back side of the work order. Skips every field that's
/// null/empty (PROVENANCE LAW), and if no vision atoms exist at all, prints a
/// scoped empty state after a successful read, never inferring analysis is pending.
private struct EvidenceRail: View {
    let photo: AnalyzedPhoto
    /// One agent's reads, newest first, when the photo was opened from its page.
    var agentReadings: [AgentReading] = []
    /// The deep verdict when available; loading/failure are separate from emptiness.
    var deep: ImageDeepAnalysis? = nil
    var isLoading = false
    var readFailed = false
    var onRetry: (() -> Void)? = nil
    /// Set after an owner correction lands — the leaf shows where it went.
    var movedTo: SupabaseService.RelinkTarget? = nil
    /// Present only when the photo is attributed to a vehicle (so it can be corrected).
    var onReassign: (() -> Void)? = nil

    private func vehicleLabel(_ v: SupabaseService.RelinkTarget) -> String {
        [v.year.map(String.init), v.make, v.model].compactMap { $0 }.joined(separator: " ")
    }

    private var readings: [(field: PhotoReadingField, value: String)] {
        [(PhotoReadingField.scene, photo.scene), (.phase, photo.phase), (.intent, photo.intent)]
            .compactMap { field, raw in NukeDisplay.text(raw).map { (field, $0) } }
    }
    private var componentList: [String] {
        (photo.components ?? []).filter { !$0.isEmpty }
    }

    /// The deep verdict carries renderable content even when flat atoms are empty.
    private var hasDepth: Bool {
        guard let d = deep else { return false }
        if let n = d.narrative, !n.isEmpty { return true }
        if let notes = d.agent_notes, !notes.isEmpty { return true }
        if let comps = d.components, !comps.isEmpty { return true }
        if let qs = d.open_questions, !qs.isEmpty { return true }
        let state = [d.paint_state, d.rust_severity, d.completeness]
            .compactMap { $0 }.filter { !$0.isEmpty && $0 != "unknown" }
        return !state.isEmpty
    }

    private var hasAnyAtoms: Bool {
        !agentReadings.isEmpty || !readings.isEmpty || !componentList.isEmpty || hasDepth
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if isLoading {
                    ProgressView("Loading analysis")
                        .accessibilityIdentifier("evidence.analysis.loading")
                } else if readFailed {
                    Text("Couldn't load analysis for this photo.")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("evidence.analysis.error")
                    if let onRetry {
                        Button("Retry analysis", action: onRetry)
                            .accessibilityIdentifier("evidence.analysis.retry")
                    }
                }
                // Capture time — the record's primary timestamp.
                if let taken = photo.taken_at, !taken.isEmpty {
                    Text(taken.prefix(10))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                }

                // The agent's OWN doubt, surfaced honestly as the headline (the reason
                // already prints below in the reasoning/open-questions). Color = data:
                // the flag is a real signal, not decoration. Hidden once corrected.
                if (deep?.needs_review == true || deep?.needs_clarification == true), movedTo == nil {
                    Label("Nuke flagged this — is it the right vehicle?", systemImage: "flag.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if hasAnyAtoms {
                    ForEach(Array(agentReadings.enumerated()), id: \.element.id) { i, read in
                        agentRead(read, next: i + 1 < agentReadings.count ? agentReadings[i + 1] : nil)
                    }
                    ForEach(readings, id: \.field) { reading in
                        if let words = reading.field.words(for: reading.value) {
                            LabeledContent(reading.field.rawValue, value: words)
                                .font(.subheadline).foregroundStyle(.white)
                        } else {
                            DisclosureGroup(reading.field.rawValue + " · additional reading") {
                                Text(reading.value).font(.caption.monospaced()).textSelection(.enabled)
                            }
                            .font(.subheadline).foregroundStyle(.white)
                        }
                    }
                    // Components — the extracted what's-in-frame, as record rows.
                    if !componentList.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("COMPONENTS")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.5))
                                .kerning(0.5)
                                .padding(.bottom, 4)
                            ForEach(Array(componentList.enumerated()), id: \.offset) { _, comp in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("·")
                                        .foregroundStyle(.white.opacity(0.4))
                                    Text(comp)
                                        .font(.footnote)
                                        .foregroundStyle(.white.opacity(0.85))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }

                    // The deep verdict — narrative, reasoning, state, components
                    // with confidence, open questions. Renders only what exists.
                    depthSection
                } else if !isLoading && !readFailed {
                    Text("No analysis available in this view.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.5))
                        .accessibilityIdentifier("evidence.analysis.empty")
                }

                // Provenance line — when this was analyzed and by whom.
                if let analyzedAt = photo.analyzed_at, !analyzedAt.isEmpty {
                    let by = photo.analyzed_by.map { " · " + $0 } ?? ""
                    Text("analyzed " + analyzedAt.prefix(10) + by)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.top, 2)
                }

                // View vehicle — only when this photo is attributed to one.
                if let vid = photo.vehicle_id {
                    NavigationLink {
                        VehicleDetailView(vehicleId: vid.uuidString.lowercased())
                    } label: {
                        HStack {
                            Text(AgentPhoto(id: photo.id, readings: agentReadings).car ?? "View vehicle")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .background {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.white.opacity(0.12))
                        }
                    }
                    .padding(.top, 4)
                } else if !agentReadings.isEmpty {
                    Text("Not on a car yet").font(.footnote).foregroundStyle(.white.opacity(0.6))
                }

                // The correction leaf — the operating verb at the bottom of the drill.
                // Once moved, it states where it went (forks-not-hides, lineage kept).
                if let moved = movedTo {
                    Label("Moved to \(vehicleLabel(moved))", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.green)
                        .padding(.top, 4)
                } else if let onReassign {
                    Button(action: onReassign) {
                        HStack {
                            Image(systemName: "arrow.uturn.backward")
                            Text("Not this vehicle?")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .background {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 280)
        .background(Color.black)
    }

    private func readBy(_ read: AgentReading?) -> String? {
        read.flatMap { NukeDisplay.joined([$0.model, VehicleFirstScreen.age($0.at, now: Date())]) }
    }

    /// One agent's read: its sentence, its answers in the rail's words, then which model read it and when, said once
    /// for reads that share both.
    private func agentRead(_ read: AgentReading, next: AgentReading?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let sentence = read.sentence {
                Text(sentence).font(.subheadline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(read.values, id: \.label) { answer in
                LabeledContent(answer.label, value: answer.value).font(.subheadline).foregroundStyle(.white)
            }
            if !read.hasWords {
                Text("No answers recorded for this read.").font(.subheadline).foregroundStyle(.white)
            }
            if let by = readBy(read), by != readBy(next) {
                Text(by).font(.system(.caption2, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    /// The deep verdict, rendered as the back side of the work order. Each block
    /// is conditional — narrative, the model's reasoning notes (italic/dim, the
    /// part that makes it feel alive + drillable trust), a compact state record
    /// line (paint/rust/completeness, skipping "unknown"), components WITH
    /// confidence, the open questions (the owner-contribution hook), and the
    /// reader credit. Nothing renders when the field is missing (PROVENANCE LAW).
    @ViewBuilder private var depthSection: some View {
        if let d = deep {
            VStack(alignment: .leading, spacing: 8) {
                if let n = d.narrative, !n.isEmpty {
                    Text(n)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                // The model's reasoning — italic/dim, drillable trust.
                if let notes = d.agent_notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption2)
                        .italic()
                        .foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }

                let condition: [(PhotoReadingField, String?)] = [
                    (.paint, d.paint_state), (.rust, d.rust_severity), (.assembly, d.completeness),
                ]
                ForEach(condition, id: \.0) { field, raw in
                    if let raw = NukeDisplay.text(raw), raw != "unknown" {
                        if let words = field.words(for: raw) {
                            LabeledContent(field.rawValue, value: words)
                                .font(.subheadline).foregroundStyle(.white)
                        } else {
                            DisclosureGroup(field.rawValue + " · additional reading") {
                                Text(raw).font(.caption.monospaced()).textSelection(.enabled)
                            }
                            .font(.subheadline).foregroundStyle(.white)
                        }
                    }
                }

                // Components WITH confidence — the depth the flat chip list lacks.
                if let comps = d.components, !comps.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("COMPONENTS")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .kerning(0.5)
                            .padding(.bottom, 4)
                        ForEach(comps) { c in
                            HStack(spacing: 8) {
                                Text("·").foregroundStyle(.white.opacity(0.4))
                                Text(c.label ?? "—")
                                    .font(.footnote)
                                    .foregroundStyle(.white.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if let cf = c.confidence {
                                    Text("\(Int(cf * 100))%")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // What the agent still wants confirmed — the contribution hook.
                if let qs = d.open_questions, !qs.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("OPEN QUESTIONS")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .kerning(0.5)
                        ForEach(qs, id: \.self) { q in
                            Text("· " + q)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                }

                if let m = d.agent_model, !m.isEmpty {
                    Text("read by \(m)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
    }
}

/// A small capsule chip in the rail (scene/phase/intent value).
/// Vocabulary from the existing checked photo verdict contract (byokImageVerdict.mjs).
/// Unrecognized readings stay inspectable under their own field.
enum PhotoReadingField: String, Hashable {
    case scene = "Scene", phase = "Build phase", intent = "Inferred purpose"
    case paint = "Paint", rust = "Rust", assembly = "Assembly"

    func words(for code: String) -> String? {
        if code == "unknown" { return "Undetermined" }
        switch self {
        case .scene: return Self.scenes[code]
        case .phase: return Self.phases[code]
        case .intent: return Self.intents[code]
        case .paint:
            return ["bare_metal": "Bare metal", "primer": "Primer", "sealer": "Sealer",
                    "base": "Base coat", "clear": "Clear coat", "aged": "Aged finish"][code]
        case .rust:
            return ["none": "None observed", "surface": "Surface rust", "pitting": "Pitting",
                    "perforation": "Perforation"][code]
        case .assembly:
            return ["stripped": "Stripped", "partial": "Partially assembled", "assembled": "Assembled"][code]
        }
    }

    private static let scenes = [
        "engine_bay": "Engine bay", "body_exterior": "Body exterior", "body_interior": "Vehicle interior",
        "undercarriage": "Undercarriage", "receipt_document": "Receipt or document", "data_plate": "Data plate",
        "hand_drawn_diagram": "Hand-drawn diagram", "shop_context": "Workshop", "fabrication_in_progress": "Fabrication in progress",
        "paint_booth": "Paint booth", "wheel_assembly": "Wheel assembly", "road_test": "Road test",
        "off_property": "Off-site", "cross_reference": "Reference material", "product_screenshot": "Product screenshot",
        "spreadsheet": "Spreadsheet",
    ]
    private static let phases = [
        "discovery": "Discovery", "teardown": "Teardown", "metalwork": "Metalwork", "paint_prep": "Paint preparation",
        "paint_application": "Painting", "mechanical_assembly": "Mechanical assembly", "wiring": "Wiring",
        "interior": "Interior work", "final_assembly": "Final assembly", "drivable": "Drivable", "show_finish": "Show finish",
    ]
    private static let intents = [
        "labor": "Work on the vehicle", "inspection": "Inspection", "parts_sourcing": "Finding parts",
        "communication": "Communication", "acquisition": "Acquisition", "documentation": "Documentation",
    ]
}
