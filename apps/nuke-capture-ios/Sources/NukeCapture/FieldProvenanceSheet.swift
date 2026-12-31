import SwiftUI
import Supabase
import UIKit

struct FieldProvenanceSheet: View {
    let vehicleId: String
    let drill: SpecDrill
    /// true = a page in the vehicle's navigation (the data pane or a push), no sheet chrome.
    var asPage = false
    @Environment(\.dismiss) private var dismiss
    @State private var sheetDetent: PresentationDetent = .medium

    @EnvironmentObject private var session: SessionStore
    @State private var initialAccount: String? = SupabaseService.currentUserId
    @State private var prov: FieldProvenance?
    @State private var context: SpecContext?
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var selectedPhoto: SourcePhoto?

    private struct SourcePhoto: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var accountMatches: Bool {
        initialAccount == session.viewerId && initialAccount == SupabaseService.currentUserId
    }

    var body: some View {
        EvidenceShell(asPage: asPage, title: "Sources", detent: $sheetDetent) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !accountMatches {
                        Text("Reopen this evidence for the current account.")
                    } else if let p = prov, p.withheld == true {
                        Label(FieldProvenance.withheldWords(p.withheld_reason), systemImage: "lock")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("field-provenance-withheld")
                    } else if let p = prov {
                        valueHeader
                        Divider()
                        sourceLine(p)
                        if let img = WebLink.url(p.source_image_url) { sourceImage(img) }
                        if !p.imageObservations.isEmpty { imageObservationsSection(p) }
                        let cited = Set(p.imageObservations.map(\.observation_id))
                        let reports = p.observations.filter { !cited.contains($0.id) }
                        if !reports.isEmpty { observationsSection(reports) }
                        if !p.evidence.isEmpty { evidenceSection(p.evidence) }
                        if hasNothing(p) { emptyState }
                        if let context { contextSection(context) }
                    } else if loadFailed {
                        Label("Couldn’t trace the source", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }
                            .buttonStyle(.glass)
                    } else if loaded {
                        Text("Source details aren’t available for this field.")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView("Tracing source…")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .refreshable { VehicleImageLoader.invalidate(vehicleId: vehicleId); await load() }
        }
        .task(id: drill.id) { await load() }
        .onChange(of: session.viewerId) { _, _ in
            prov = nil
            context = nil
            selectedPhoto = nil
            // A page stays and says "Reopen this evidence for the current account."; a sheet closes.
            if !asPage { dismiss() }
        }
        .fullScreenCover(item: $selectedPhoto) { photo in
            if accountMatches { FullScreenGalleryView(recordedImageURL: photo.url) }
        }
    }

    private var valueHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            EvidenceSheetHeader(eyebrow: drill.label, title: drill.provenanceHeadline,
                                detail: drill.reportedConflict ? "The recorded sources disagree." : confidenceText)
            if !drill.reportedConflict, let v = acceptedSource {
                Label(v.aging ? "Accepted source recorded \(v.label) · may be out of date" : "Accepted source recorded \(v.label)",
                      systemImage: v.aging ? "clock.badge.exclamationmark" : "doc.text")
                    .font(.caption)
                    .foregroundStyle(v.aging ? Color.orange : Color.secondary)
            }
            if drill.canCopyValue {
                Button {
                    guard accountMatches else { return }
                    UIPasteboard.general.string = drill.value
                } label: {
                    Label("Copy value", systemImage: "doc.on.doc")
                }
                .buttonStyle(.glass)
            }
        }
    }

    @ViewBuilder private func imageObservationsSection(_ p: FieldProvenance) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Photo readings")
            if p.hasSharedImageSource {
                Text("These photographs share a source family. Multiple views are not independent confirmations.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Match the web's inspection order, preserving RPC order within each
            // class. This is not a confidence or correctness ranking.
            ForEach(p.imageObservations.enumerated().sorted {
                $0.element.inspectionOrder == $1.element.inspectionOrder
                    ? $0.offset < $1.offset
                    : $0.element.inspectionOrder < $1.element.inspectionOrder
            }.map(\.element)) { o in
                VStack(alignment: .leading, spacing: 8) {
                    Text(o.relationLabel).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if let value = o.value, !value.isEmpty {
                        Text(value).font(.footnote.weight(.medium)).textSelection(.enabled)
                    }
                    if let url = webURL(o.image_url) {
                        inspectPhoto(url, label: "Inspect cited photograph: \(o.value ?? drill.label)")
                    }
                    if let report = p.observations.first(where: { $0.id == o.observation_id })?.content,
                       !report.isEmpty {
                        Text(report).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let region = o.image_region?.label, !region.isEmpty {
                        Text("Visible region: \(region)").font(.caption).foregroundStyle(.secondary)
                    }
                    if o.is_inferred == true {
                        Label("Interpretation · not independently verified", systemImage: "eye")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let limitation = o.limitation, !limitation.isEmpty {
                        Text(limitation).font(.caption).foregroundStyle(.secondary)
                    }
                    if let confidence = pct(o.confidence) {
                        Text("Stored confidence: \(confidence) · not calibrated")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("Reviewed: \(reviewClock(o.observed_at) ?? "time not recorded")")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let learned = reviewClock(o.ingested_at) {
                        Text("Learned: \(learned)").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("Photo capture time not recorded")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let method = EvidenceWords.readingMethod(o.extraction_method) {
                        Text(method).font(.caption).foregroundStyle(.secondary)
                    }
                    technicalDetails([
                        ("Reading method", o.extraction_method),
                        ("Reading model", o.agent_model)
                    ])
                    if let url = webURL(o.source_url) { Link("View source", destination: url).font(.caption) }
                    if let target = o.reference?.pageURL {
                        Link("Manufacturer reference", destination: target).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private func sourceLine(_ p: FieldProvenance) -> some View {
        if let src = NukeDisplay.text(p.inline_source) {
            let label = EvidenceWords.provenanceSource(src)
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("Source recorded for this field")
                Text(label)
                if src != label { technicalDetails([("Recorded as", src)]) }
            }
        }
    }

    private func sourceImage(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Photo recorded for this field")
            inspectPhoto(url, label: "Inspect source photo")
        }
    }

    private func inspectPhoto(_ url: URL, label: String) -> some View {
        Button {
            guard accountMatches else { return }
            selectedPhoto = SourcePhoto(url: url)
        } label: {
            CachedAsyncImage(url: url, maxPixel: 1000) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Label("Open photograph", systemImage: "photo")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 100)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func savedRecords(_ group: FieldProvenance.GroupedObservation) -> some View {
        let label = group.capturedAt == nil
            ? "\(group.repeatCount) records from this page"
            : "\(group.repeatCount) records from one capture"
        DisclosureGroup(label) {
            ForEach(group.records) { row in
                VStack(alignment: .leading, spacing: 3) {
                    let name = switch row.extraction_method {
                    case "retained_native_fields_v1": "Listing record"
                    case "retained_listing_property_projection_v1": "Field reading"
                    default: "Source record"
                    }
                    if let link = row.recordURL(vehicleId: vehicleId) {
                        Link(name, destination: link)
                    } else {
                        Text(name)
                    }
                    if let saved = row.ingested_at, let stamp = try? Date(saved, strategy: .iso8601) {
                        Text("Saved \(stamp.formatted(date: .abbreviated, time: .standard))")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .font(.footnote)
    }

    @ViewBuilder private func observationsSection(_ obs: [FieldProvenance.Observation]) -> some View {
        let grouped = FieldProvenance.groupRepeatedObservations(obs)
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Recorded reports")
            ForEach(grouped) { g in
                let o = g.observation
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let value = o.value, !value.isEmpty {
                            Text("Reported: \(value)").font(.system(.footnote, design: .monospaced))
                        }
                        Spacer(minLength: 0)
                    }
                    if let c = o.content, !c.isEmpty {
                        Text(c).font(.footnote).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(observationFacets(o), id: \.self) { facet in
                            Text(facet).font(.caption).foregroundStyle(.secondary)
                        }
                        if let captured = g.capturedAt {
                            Text("Captured \(captured.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if g.repeatCount > 1,
                           let first = whenLabel(g.firstObservedAt),
                           let latest = whenLabel(g.latestObservedAt),
                           first != latest {
                            Text("\(first) – \(latest)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        } else if let w = whenLabel(o.observed_at) {
                            Text(w).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                    if let link = WebLink.url(o.source_url) {
                        Link("View source", destination: link).font(.caption)
                    }
                    if g.repeatCount > 1 {
                        savedRecords(g)
                    } else if let learned = whenLabel(o.ingested_at) {
                        Text("Learned \(learned)").font(.caption2).foregroundStyle(.secondary)
                    }
                    if let method = EvidenceWords.readingMethod(o.extraction_method) {
                        Text(method).font(.caption).foregroundStyle(.secondary)
                    }
                    technicalDetails([("Reading method", o.extraction_method)])
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private func evidenceSection(_ ev: [FieldProvenance.Evidence]) -> some View {
        let timeline = ev.sorted { ($0.at ?? "") > ($1.at ?? "") }   // newest first = the chronology
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Evidence")
            ForEach(Array(timeline.enumerated()), id: \.offset) { _, e in
                VStack(alignment: .leading, spacing: 4) {
                    Text(EvidenceWords.provenanceSource(e.source_type, recordedEvidence: true))
                        .font(.subheadline.weight(.semibold))
                    if e.verified == true {
                        Label("Accepted source", systemImage: "checkmark.seal")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let w = whenLabel(e.at) {
                        Text("Recorded \(w)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let c = pct(e.confidence) {
                        Text("Stored confidence \(c)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let value = NukeDisplay.text(e.value) {
                        Text(value).font(.body).textSelection(.enabled)
                    }
                    if let r = e.reasoning, !r.isEmpty {
                        Text(r).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    technicalDetails([("Source category", e.source_type), ("Stored record", e.source)])
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("We have this on file but haven't confirmed where it came from yet.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // ─── helpers ─────────────────────────────────────────────────────────────
    private func hasNothing(_ p: FieldProvenance) -> Bool {
        NukeDisplay.text(p.inline_source) == nil && WebLink.url(p.source_image_url) == nil
            && p.observations.isEmpty && p.evidence.isEmpty && p.imageObservations.isEmpty
    }

    private func webURL(_ raw: String?) -> URL? {
        WebLink.url(raw)
    }

    private func reviewClock(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: iso)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: iso)
        }
        guard let date else { return nil }
        let output = DateFormatter()
        output.dateStyle = .medium
        output.timeStyle = .short
        return output.string(from: date) + " " + (output.timeZone.abbreviation(for: date) ?? "")
    }

    private func whenLabel(_ iso: String?) -> String? {
        guard let iso, !iso.isEmpty else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        guard let d = f.date(from: String(iso.prefix(10))) else { return nil }
        let out = DateFormatter(); out.dateFormat = "MMM yyyy"
        return out.string(from: d)
    }
    private func monthsAgo(_ iso: String?) -> Int? {
        guard let iso, !iso.isEmpty else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        guard let d = f.date(from: String(iso.prefix(10))) else { return nil }
        return Calendar.current.dateComponents([.month], from: d, to: Date()).month
    }
    private var acceptedSource: (label: String, aging: Bool)? {
        guard let newest = prov?.acceptedSourceRecordedAt(for: drill.value), let lbl = whenLabel(newest) else { return nil }
        return (lbl, (monthsAgo(newest) ?? 0) > 14)   // a build-state value >~14mo old is likely stale
    }

    private func observationFacets(_ o: FieldProvenance.Observation) -> [String] {
        var facets = [
            EvidenceWords.provenanceSource(o.source_slug, kind: o.kind, url: WebLink.url(o.source_url))
        ]
        if let trust = pct(o.trust) { facets.append("Source trust \(trust)") }
        if let confidence = pct(o.confidence) { facets.append("Reading confidence \(confidence)") }
        return facets
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func technicalDetails(_ rows: [(String, String?)]) -> some View {
        let available = rows.compactMap { label, value in NukeDisplay.text(value).map { (label, $0) } }
        if !available.isEmpty {
            DisclosureGroup("Technical details") {
                ForEach(Array(available.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.0).foregroundStyle(.secondary)
                        Text(row.1).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }
            .font(.caption)
        }
    }

    private var confidenceText: String? {
        guard let prov, prov.value == drill.value,
              let raw = prov.inline_confidence, let confidence = Double(raw) else { return nil }
        return pct(confidence).map { "Stored confidence \($0)" }
    }

    /// 0–1 fractions scale ×100; values already >1 are treated as whole percent.
    private func pct(_ v: Double?) -> String? {
        guard let v, v.isFinite, v >= 0, v <= 100 else { return nil }
        let p = v <= 1.0 ? v * 100 : v
        return "\(Int(p.rounded()))%"
    }

    private func load() async {
        guard accountMatches else { return }
        loadFailed = false
        do {
            let response: FieldProvenance? = try await SupabaseService.client
                .rpc("get_field_provenance",
                     params: ["p_vehicle_id": vehicleId, "p_field": drill.field])
                .execute()
                .value
            guard accountMatches, !Task.isCancelled else { return }
            prov = response
            loaded = true
            context = nil
            guard let response, response.withheld != true else { return }
            if !response.imageObservations.isEmpty { sheetDetent = .large }
            guard !drill.reportedConflict else { return }
            let specification: SpecContext? = try? await SupabaseService.client
                .rpc("get_spec_context", params: [
                    "p_vehicle_id": vehicleId, "p_field": drill.field, "p_value": drill.value
                ])
                .execute()
                .value
            guard accountMatches, !Task.isCancelled, prov?.withheld != true else { return }
            context = specification
        } catch {
            guard accountMatches, !Task.isCancelled else { return }
            prov = nil
            context = nil
            loadFailed = true
            NSLog("NukeCapture field provenance failed: %@", String(describing: error))
        }
    }

    // ─── Context section: what this value means + how it compares ─────────────
    @ViewBuilder private func contextSection(_ ctx: SpecContext) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // OEM context for engines
            if let oem = ctx.oem, drill.field == "engine_type" || drill.field == "engine_size" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ENGINE SPECIFICATIONS")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    HStack(spacing: 16) {
                        if let cid = oem.displacement_cid {
                            specPill(label: "CID", value: "\(cid)")
                        }
                        if let liters = oem.displacement_liters {
                            specPill(label: "Liters", value: String(format: "%.1f", liters))
                        }
                        if let config = oem.engine_config {
                            specPill(label: "Config", value: config)
                        }
                    }
                    if let hp = oem.horsepower {
                        HStack(spacing: 16) {
                            specPill(label: "HP", value: "\(hp)")
                            if let torque = oem.torque_ft_lbs {
                                specPill(label: "Torque", value: "\(torque) ft-lb")
                            }
                        }
                    }
                    if let range = oem.year_range {
                        Text("Production: \(range)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let src = oem.source {
                        Text("Source: \(EvidenceWords.provenanceSource(src, kind: "reference"))")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                        Divider()
            }

            // Similar vehicles count
            if ctx.similar_count > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ON NUKE")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    HStack {
                        Text("\(ctx.similar_count) other vehicles")
                            .font(.footnote.weight(.medium))
                        Text("with this \(drill.label.lowercased())")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                        Divider()
            }

            // Sales data if available
            if let sales = ctx.sales, sales.count > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MARKET")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(sales.count) sales")
                                .font(.footnote.weight(.medium))
                            Text("with this spec")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let avg = sales.avg_price {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("$\(avg.formatted())")
                                    .font(.footnote.weight(.medium))
                                Text("avg price")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let min = sales.min_price, let max = sales.max_price, min != max {
                        Text("Range: $\(min.formatted()) – $\(max.formatted())")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                        Divider()
            }
        }
    }

    private func specPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(.footnote, design: .monospaced).weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 6))
    }
}

// ─── SpecContext model ────────────────────────────────────────────────────────
struct SpecContext: Codable {
    let field: String
    let value: String
    let oem: OEMContext?
    let similar_count: Int
    let sales: SalesData?

    struct OEMContext: Codable {
        let engine_size: String?
        let displacement_liters: Double?
        let displacement_cid: Int?
        let engine_config: String?
        let horsepower: Int?
        let torque_ft_lbs: Int?
        let transmission: String?
        let drivetrain: String?
        let fuel_type: String?
        let year_range: String?
        let source: String?
    }

    struct SalesData: Codable {
        let count: Int
        let avg_price: Int?
        let min_price: Int?
        let max_price: Int?
    }
}


extension EvidenceWords {
    /// Legacy field evidence carries both named sources and typed mechanisms.
    static func provenanceSource(
        _ raw: String?, kind: String? = nil, url: URL? = nil, recordedEvidence: Bool = false
    ) -> String {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "vin_decode", "nhtsa_vpic": return "VIN decode"
        case "owner_input", "owner_verified", "owner_report": return "Owner report"
        case "manual_entry": return "Manual entry"
        case "manufacturer_data", "oem_specs", "oem_reference": return "Manufacturer reference"
        case "vision_ai", "image_analysis", "photo_extraction": return "Photo reading"
        case "bat_listing": return "Bring a Trailer listing"
        case "fb_marketplace_listing": return "Facebook Marketplace listing"
        case "auction_listing": return "Auction listing"
        case "factory_service_manual": return "Factory service manual"
        case "ai_extraction": return "Automated reading"
        case "ai_description_discovery": return "Description reading"
        case "ai_title_extraction": return "Title reading"
        case "system_update": return "Record update"
        case "vehicle_field_sources", "field_evidence": return "Recorded evidence"
        case "vehicles": return "Vehicle record"
        default:
            let sourceURL = url ?? WebLink.url(raw)
            let label = !recordedEvidence && sourceURL == nil &&
                raw?.contains(where: \.isWhitespace) == true ? raw : nil
            let category = kind ?? (recordedEvidence ? raw : nil)
            return source(label: label, slug: raw, kind: category?.lowercased(), url: sourceURL)
        }
    }

    static func readingMethod(_ raw: String?) -> String? {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "backfill-from-vehicles": return "Copied from a Nuke vehicle record"
        case "vin_decode": return "Decoded from the VIN"
        case "manual_entry", "manual_review": return "Entered or reviewed manually"
        case "ocr", "apple_vision_ocr": return "Read from text in a photo"
        case "bat_listing_scrape": return "Collected from a Bring a Trailer listing"
        case "owner_document": return "Read from a document provided by the owner"
        case "vision_ai", "image_analysis", "image_reading": return "Automated photo reading"
        default: return nil
        }
    }
}
