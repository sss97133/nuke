// TokenItemsSheet.swift — a header token's line items, as the web's kit/Items.tsx renders them.
//
// Tapping a header token on the web opens HeaderTokenItems: one row per item of
// `vehicle_facet_items`, grouped by facet (As built / Current / Decoded / Derived), each with its
// status, its sources (photo witness thumb, label, clock, what the source said, what it decoded,
// its limitation), its rule, its candidates (gear ratio sets), its cited availability rows, its
// equation and what would establish it. This is the same sheet on the phone. The reader decides
// every status, order and source; nothing here folds, ranks or computes. Location is read when it
// opens, exactly as the web does; every other token is carried by the profile read's masthead.
//
// `ItemText` is a port of Items.tsx's pure functions so the words match the web's character for
// character (UnitTests/TokenItemsTests.swift pins them to HeaderTokenItems.test.tsx).

import SwiftUI
import Supabase

/// The kit's words for items (`itemLabel`, `codeText`, `valueText`, `ratioText`, `equationText`).
enum ItemText {
    static func facetTitle(_ facet: String) -> String {
        switch facet {
        case "decode": return "Decoded"
        case "as_built": return "As built"
        case "current": return "Current"
        case "derived": return "Derived"
        default: return capitalizeFirst(facet.replacingOccurrences(of: "_", with: " "))
        }
    }

    /// Key segments that place the item (its facet, or the source list it belongs to), not its name.
    private static let facetSegments: Set<String> = ["as_built", "current", "derived", "sources"]

    /// The item's name from its key: `transmission.current.case_casting` → "Case casting".
    static func itemLabel(key: String, facet: String) -> String {
        let words = key.split(separator: ".", omittingEmptySubsequences: false).dropFirst()
            .map(String.init).filter { !facetSegments.contains($0) }
            .joined(separator: " ").replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return capitalizeFirst(words.isEmpty ? facetTitle(facet) : words)
    }

    static func itemLabel(_ item: FacetItem) -> String { itemLabel(key: item.key, facet: item.facet) }

    private static func capitalizeFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + s.dropFirst()
    }

    private static let grouped: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    /// Whole numbers with separators ("2,450"); others as written ("4.1").
    static func numberText(_ n: Double) -> String {
        if n.isFinite, n == n.rounded(), abs(n) < 1e15 {
            return grouped.string(from: NSNumber(value: n)) ?? String(Int64(n))
        }
        return String(n)
    }

    private static let codePattern = try! NSRegularExpression(pattern: #"\b[a-z0-9]+(?:_[a-z0-9]+)+\b"#)

    /// Machine codes the reader sent without a label (`not_original_unit`), as words.
    static func codeText(_ s: String) -> String {
        let ns = s as NSString
        var out = s
        for m in codePattern.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            out.replaceSubrange(r, with: ns.substring(with: m.range).replacingOccurrences(of: "_", with: " "))
        }
        return out
    }

    /// Gear and axle ratios read to two places (1 → "1.00"), the way ratio charts print them.
    static func ratioText(_ v: ItemJSON?) -> String? {
        guard let v else { return nil }
        let list = v.array ?? [v]
        let parts = list.compactMap { $0.number.map { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0) } }
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }

    /// An equation as the reader wrote it, with its names as words; the arithmetic is unchanged.
    static func equationText(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\bpi\(\)"#, with: "π", options: .regularExpression)
        t = t.replacingOccurrences(of: "<>", with: "≠")
        t = t.replacingOccurrences(of: #"([a-z_])\.([a-z_])"#, with: "$1 $2", options: .regularExpression)
        return codeText(t)
    }

    /// A value as words. Arrays are sequences (gear ratios); objects are the area shapes location carries.
    static func valueText(_ value: ItemJSON?, unit: String? = nil) -> String? {
        guard let value else { return nil }
        func withUnit(_ t: String) -> String { if let unit, !unit.isEmpty { return "\(t) \(unit)" }; return t }
        switch value {
        case .null: return nil
        case .bool(let b): return b ? "Yes" : "No"
        case .number(let n): return withUnit(numberText(n))
        case .string(let s): return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : withUnit(s)
        case .array(let a):
            let parts = a.compactMap { valueText($0) }
            return parts.isEmpty ? nil : withUnit(parts.joined(separator: " / "))
        case .object(let o):
            if let label = o["label"]?.string { return label }
            if let areas = o["areas"]?.array {
                let text = areas.compactMap { $0.object.map(areaText) }.joined(separator: "; ")
                return text.isEmpty ? nil : text
            }
            if let n = o["observations"]?.number {
                return "\(numberText(n)) \(n == 1 ? "observation" : "observations"), \(day(o["first_at"]?.string)) to \(day(o["last_at"]?.string))"
            }
            return nil
        }
    }

    static func areaText(_ a: [String: ItemJSON]) -> String {
        func n(_ k: String) -> String? { a[k]?.number.map(numberText) }
        var parts: [String] = []
        if let label = a["label"]?.string, !label.isEmpty { parts.append(label) }
        if let p = n("photos") { parts.append("\(p) photos") }
        if let d = n("days") { parts.append("\(d) days") }
        if let first = a["first_taken_at"]?.string, let last = a["last_taken_at"]?.string, !first.isEmpty, !last.isEmpty {
            parts.append("\(day(first)) to \(day(last))")
        }
        return parts.joined(separator: " · ")
    }

    /// The kit's `day()`: "Jan 2, 2026", or "unknown date".
    static func day(_ iso: String?) -> String { ProfileClock.day(iso) ?? "unknown date" }

    /// Prefer an attributed name, publisher or evidence class before a technical identifier.
    static func sourceName(_ s: FacetItemSource) -> String {
        EvidenceWords.source(label: s.label, slug: s.slug, kind: s.kind, url: WebLink.url(s.url))
    }

    /// A citation is allowed to name a resized or signed image. Keep its supplied URL
    /// intact and never reconstruct an original from a storage key or a listing URL.
    static func witnessPhoto(_ source: FacetItemSource) -> URL? {
        guard source.witness?.kind == "image", let raw = source.witness?.thumb,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host?.isEmpty == false else { return nil }
        return url
    }

    /// What a source said: the reader's label for it, else the value with codes as words.
    static func said(_ s: FacetItemSource) -> String? {
        if let l = s.value_label { return l }
        if let str = s.value?.string { return codeText(str) }
        return valueText(s.value)
    }

    /// Fields publicly named by the facet reader's technical reference and paint/body-tag rules.
    private static let decodedLabels = [
        "body_style": "body style", "tag_model_year": "model year on tag",
        "assembly_plant": "assembly plant", "assembly_plant_code": "assembly plant code",
        "body_build_month": "body build month", "body_build_week_of_month": "body build week",
        "seat_code": "seat code", "factory_interior": "factory interior",
        "transmission_speeds": "transmission speeds", "excluded_models": "excluded models",
        "vin_derivative_present": "partial VIN present", "bellhousing_material": "bellhousing material",
        "clutch_actuation": "clutch actuation", "shifter_linkage": "shifter linkage",
        "block_casting_year": "block casting year", "engine_code_application": "engine code application",
        "engine_production_number_partial": "partial engine production number",
    ]

    static func decodedLine(_ source: FacetItemSource) -> String? {
        let fields = (source.decoded ?? [:]).sorted { $0.key < $1.key }.compactMap { key, value -> String? in
            guard let label = decodedLabels[key], let words = valueText(value) else { return nil }
            return "\(label): \(words)"
        }
        return fields.isEmpty ? nil : fields.joined(separator: " · ")
    }

    static func otherDecodedFields(_ source: FacetItemSource) -> [String] {
        (source.decoded ?? [:]).sorted { $0.key < $1.key }.compactMap { key, value in
            guard decodedLabels[key] == nil, let words = valueText(value) else { return nil }
            return "\(key): \(words)"
        }
    }

    /// "Rule: <label>" (or its key as words), its code and its effect.
    static func ruleText(_ rule: [String: ItemJSON]) -> String {
        var t = rule["label"]?.string ?? rule["key"]?.string.map(codeText) ?? "rule"
        if let code = rule["code"]?.string { t += " · code \(code)" }
        if let effect = rule["effect"]?.string { t += " · \(effect)" }
        return t
    }

    static func ruleName(_ rule: [String: ItemJSON]) -> String {
        rule["label"]?.string ?? rule["key"]?.string.map(codeText) ?? "rule"
    }

    static func equationLine(_ equation: [String: ItemJSON]?) -> String? {
        guard let e = equation?["expression"]?.string else { return nil }
        return "Computed: \(equationText(e))"
    }

    /// A gear ratio candidate: "M20 · 2.56 / 1.91 / 1.48 / 1.00 · reverse 3.16 · 7/8 in countershaft".
    static func candidateLine(_ c: [String: ItemJSON]) -> String {
        var parts: [String] = []
        if let code = c["code"].flatMap({ valueText($0) }) { parts.append(code) }
        if let g = ratioText(c["gears"]) { parts.append(g) }
        if let r = c["reverse"], !r.isNull, let rt = ratioText(r) { parts.append("reverse \(rt)") }
        if let cs = c["countershaft_in"].flatMap({ valueText($0) }) { parts.append("\(cs) in countershaft") }
        return parts.joined(separator: " · ")
    }

    static func availableWord(_ v: ItemJSON?) -> String? {
        switch v {
        case .bool(true)?, .string("true")?: return "available"
        case .bool(false)?, .string("false")?: return "not available"
        case .string("implied")?: return "available by inference"
        default: return nil
        }
    }

    /// A cited availability row: "US · not available · M20 4-speed".
    static func availabilityLine(_ a: [String: ItemJSON]) -> String {
        [a["market"].flatMap { valueText($0) }, availableWord(a["available"]), a["transmission"].flatMap { valueText($0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func examinedLine(_ e: [String: ItemJSON]) -> String {
        let what = e["result"].flatMap { valueText($0) } ?? e["method"].flatMap { valueText($0) } ?? ""
        return "Examined: \(codeText(what)) · \(day(e["observed_at"]?.string))"
    }

    /// Runs of items sharing a facet, in the reader's order (a facet may appear in more than one run).
    static func groups(_ items: [FacetItem]) -> [(facet: String, items: [FacetItem])] {
        var out: [(facet: String, items: [FacetItem])] = []
        for item in items {
            if let last = out.indices.last, out[last].facet == item.facet { out[last].items.append(item) }
            else { out.append((item.facet, [item])) }
        }
        return out
    }

    /// Only an unmet check with no recorded content can start compact. A missing
    /// status may still carry a witness, candidates or a rule worth seeing.
    static func isUnfilledCheck(_ item: FacetItem) -> Bool {
        item.status == "missing" && !hasRecordedContent(item)
    }

    static func hasRecordedContent(_ item: FacetItem) -> Bool {
        valueText(item.value, unit: item.unit) != nil || NukeDisplay.text(item.stated) != nil
            || item.status == "conflict" || !item.sources.isEmpty || !item.sides.isEmpty
            || !item.candidates.isEmpty || !item.examined.isEmpty || !item.availability.isEmpty
            || item.rule != nil || item.equation != nil
    }

    /// The token's one value for the header row: the reader's lead item, else its first established
    /// item, else its first item with a value. Nil when the reader established nothing.
    static func headline(_ items: [FacetItem]) -> FacetItem? {
        let valued = items.filter { valueText($0.value, unit: $0.unit) != nil }
        return valued.first(where: \.lead) ?? valued.first(where: { $0.status == "established" }) ?? valued.first
    }

    /// A canonical family can illustrate its explicitly recorded full model name,
    /// but a similar prefix or a different source's alias cannot establish that link.
    static func modelArtworkMatches(value: String, canonical: String, recorded: String?) -> Bool {
        guard !canonical.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if value.caseInsensitiveCompare(canonical) == .orderedSame { return true }
        guard let recorded, value.caseInsensitiveCompare(recorded) == .orderedSame else { return false }
        return VehicleIdentity.modelSuffix(in: value, after: canonical) != nil
    }

    /// The item's status on the app's one trust ladder. Nothing is proven from the read alone.
    static func rootStatus(_ status: String) -> RootStatus {
        switch status {
        case "established", "reading", "claim": return .attributed
        case "conflict": return .conflicting
        default: return .pending
        }
    }
}

/// A header token awaiting its line items sheet.
struct TokenDrill: Identifiable {
    let dimension: String
    let title: String
    /// The strip's claim for this token, when it has one: opened from the sheet, as before.
    var claim: Claim? = nil
    var spec: SpecDrill? = nil
    var id: String { "token:\(dimension)" }
}

/// The token's items: carried by the read, or (location) read when the sheet opens.
struct TokenItemsSheet: View {
    let vehicleId: String
    let drill: TokenDrill
    let carried: [FacetItem]
    let identity: VehicleIdentityArtwork.Subject
    var recordedModel: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: [FacetItem]?
    @State private var loadFailed = false
    @EnvironmentObject private var session: SessionStore
    @State private var initialAccount: String? = SupabaseService.currentUserId
    @State private var claimDrill: ClaimDrill?
    @State private var selectedDetent: PresentationDetent = .large

    private var readsOnOpen: Bool { drill.dimension == "location" }
    private var items: [FacetItem] { readsOnOpen ? (loaded ?? []) : carried }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if initialAccount != session.viewerId || initialAccount != SupabaseService.currentUserId {
                        Text("Reopen this evidence for the current account.").foregroundStyle(.secondary)
                    } else if readsOnOpen && loaded == nil && !loadFailed {
                        ProgressView("Reading location…")
                    } else if loadFailed {
                        Text("Location evidence couldn’t be loaded.").foregroundStyle(.secondary)
                        Button("Try again") { Task { await loadLocation() } }.buttonStyle(.glass)
                    } else {
                        if ["make", "model"].contains(drill.dimension) {
                            // Keep the read attached to visible content while artwork loads.
                            VehicleIdentityArtworkReader(subject: identity) { art in
                                evidenceContent(art)
                            }
                        } else {
                            evidenceContent(.textOnly)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .accessibilityIdentifier("token-items-\(drill.dimension)")
            .navigationTitle(drill.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large], selection: $selectedDetent)
        .presentationDragIndicator(.visible)
        .onChange(of: session.viewerId) { _, _ in claimDrill = nil; dismiss() }
        .task(id: drill.id) { if readsOnOpen && loaded == nil { await loadLocation() } }
        .sheet(item: $claimDrill) { d in ClaimSourceSheet(vehicleId: vehicleId, drill: d) }
    }

    private func evidenceContent(_ art: VehicleIdentityArtwork) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            identityMark(art)
            if items.isEmpty {
                Text("No evidence is recorded here for \(drill.title).")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(ItemText.groups(items).enumerated()), id: \.offset) { _, group in
                if items.contains(where: ItemText.hasRecordedContent),
                   group.items.allSatisfy(ItemText.isUnfilledCheck) {
                    DisclosureGroup {
                        itemRows(group.items).padding(.top, 8)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Evidence still needed", systemImage: "questionmark.circle")
                                .font(.subheadline.weight(.semibold))
                            Text(ItemText.facetTitle(group.facet)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: NukeSize.minTap, alignment: .leading)
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("token-unfilled-\(group.facet)")
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(ItemText.facetTitle(group.facet))
                            .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        itemRows(group.items)
                    }
                }
            }
            if let claim = drill.claim {
                Button {
                    claimDrill = ClaimDrill(title: drill.title, claim: claim, spec: drill.spec)
                } label: {
                    Label("Inspect reported value", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("token-items-header-claim")
            }
        }
    }

    private func itemRows(_ items: [FacetItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider() }
                TokenItemRow(item: item)
            }
        }
    }

    /// Show period artwork only for the current, unambiguous identity value.
    @ViewBuilder private func identityMark(_ art: VehicleIdentityArtwork) -> some View {
        if let head = ItemText.headline(items),
           let value = head.value?.string,
           ["make", "model"].contains(drill.dimension),
           !items.contains(where: { $0.status == "conflict" }) {
            if drill.dimension == "make",
               value.caseInsensitiveCompare(identity.make ?? "") == .orderedSame,
               let mark = art.make, mark.names(value) {
                artworkReference(mark) {
                    MakeIdentityView(make: value, year: identity.year, height: 36, maxWidth: 240, artwork: mark,
                                     allowsBundledFallback: false)
                }
            } else if drill.dimension == "model", let model = identity.model,
                      ItemText.modelArtworkMatches(value: value, canonical: model, recorded: recordedModel),
                      let mark = art.model, mark.names(model) {
                artworkReference(mark) {
                    VehicleModelIdentityView(model: model, artwork: mark, height: 36, title: value)
                }
            }
        }
    }

    @ViewBuilder private func artworkReference<Content: View>(_ mark: VehicleIdentityArtwork.Mark,
                                                               @ViewBuilder content: () -> Content) -> some View {
        if let source = mark.sourceURL {
            Link(destination: source) {
                VStack(alignment: .leading, spacing: 8) {
                    content()
                    Label("View artwork source", systemImage: "arrow.up.right.square")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(minHeight: NukeSize.minTap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(mark.label) artwork source")
            .accessibilityHint("Opens the original reference for this artwork")
            .accessibilityIdentifier("token-artwork-source")
        } else {
            content()
            Text("Reference artwork").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Location's sources are photo areas the profile read does not carry; read them on open, as the web does.
    private func loadLocation() async {
        loadFailed = false
        do {
            let list: LossyList<FacetItem> = try await SupabaseService.client
                .rpc("vehicle_facet_items", params: ["p_vehicle_id": vehicleId, "p_dimension": "location"])
                .execute()
                .value
            guard !Task.isCancelled, initialAccount == SupabaseService.currentUserId else { return }
            loaded = list.items
        } catch {
            loadFailed = true
            NSLog("NukeCapture location items read failed: %@", String(describing: error))
        }
    }
}

/// One item, as the web's ItemRow: name, value and status, then sources (or conflicting sides),
/// candidates, examined readings, availability, rule, equation, and what would establish it.
struct TokenItemRow: View {
    let item: FacetItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ItemText.itemLabel(item)).font(.headline)
                    Spacer(minLength: 8)
                    ItemStatusChip(status: item.status)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(ItemText.itemLabel(item)).font(.headline)
                    ItemStatusChip(status: item.status)
                }
            }
            if let value = ItemText.valueText(item.value, unit: item.unit) {
                Text(value).font(.title3.weight(.medium)).textSelection(.enabled)
            }
            if let stated = item.stated { caption("Stated: \(stated)") }
            if !item.sides.isEmpty {
                ForEach(Array(item.sides.enumerated()), id: \.offset) { _, side in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ItemText.valueText(side.value) ?? "No value").font(.body.weight(.semibold))
                        ForEach(Array(side.sources.enumerated()), id: \.offset) { _, s in ItemSourceLine(source: s) }
                    }
                    .padding(.leading, 8)
                }
            } else {
                ForEach(Array(item.sources.enumerated()), id: \.offset) { _, s in ItemSourceLine(source: s) }
            }
            if !item.candidates.isEmpty || !item.examined.isEmpty || !item.availability.isEmpty || item.rule != nil || item.equation != nil {
                DisclosureGroup("Supporting details") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(item.candidates.enumerated()), id: \.offset) { _, c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ItemText.candidateLine(c)).font(.system(.footnote, design: .monospaced))
                                citation(c)
                            }
                        }
                        ForEach(Array(item.examined.enumerated()), id: \.offset) { _, e in caption(ItemText.examinedLine(e)) }
                        ForEach(Array(item.availability.enumerated()), id: \.offset) { _, a in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ItemText.availabilityLine(a)).font(.footnote)
                                if let q = a["quoted"]?.string { caption("Quoted: “\(q)”") }
                                if let i = a["inference"]?.string { caption("Inference: \(i)") }
                                if let w = a["conflicts_with"]?.string { caption("Disagrees with: \(w)") }
                                citation(a)
                            }
                        }
                        if let rule = item.rule {
                            if let url = WebLink.url(rule["citation_url"]?.string), rule["citation_url"]?.string?.lowercased().hasPrefix("http") == true {
                                Link(destination: url) { Text("Rule: \(ItemText.ruleText(rule))").font(.caption) }
                            } else {
                                caption("Rule: \(ItemText.ruleText(rule))")
                            }
                        }
                        if let eq = ItemText.equationLine(item.equation) { caption(eq) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
            }
            if let needed = item.needed, item.status != "established" { caption("Needed: \(needed)") }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("token-item-\(item.key)")
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func citation(_ row: [String: ItemJSON]) -> some View {
        if let raw = row["citation_url"]?.string, raw.lowercased().hasPrefix("http"), let url = WebLink.url(raw) {
            let title = row["citation_title"].flatMap { ItemText.valueText($0) } ?? "citation"
            let locator = row["citation_locator"]?.string.map { " · \($0)" } ?? ""
            Link(destination: url) { Text(title + locator).font(.caption) }
        }
    }
}

/// The reader's status word, tinted on the trust ladder's colors.
struct ItemStatusChip: View {
    let status: String
    var body: some View {
        Label(statusLabel, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
    }
    private var statusLabel: String {
        switch status {
        case "claim": return "Reported"
        case "reading": return "Reading"
        case "established": return "Established"
        case "conflict": return "Conflicting evidence"
        case "missing": return "Evidence needed"
        default: return "Status unavailable"
        }
    }
    private var symbol: String {
        switch status {
        case "conflict": return "exclamationmark.triangle"
        case "missing": return "questionmark.circle"
        default: return "doc.text"
        }
    }
    private var color: Color {
        switch status {
        case "established": return .green
        case "conflict": return .orange
        case "missing": return .secondary
        default: return .primary
        }
    }
}

/// One source: its photo witness, who said it (opening the source when it is a web page), when,
/// what it said, what it decoded and its limitation.
struct ItemSourceLine: View {
    let source: FacetItemSource

    @EnvironmentObject private var session: SessionStore
    private struct Selection: Identifiable {
        let id: String
        let account: String?
    }
    @State private var selection: Selection?

    private var photo: URL? { ItemText.witnessPhoto(source) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let photo {
                Button {
                    guard session.viewerId == SupabaseService.currentUserId else { return }
                    selection = Selection(id: photo.absoluteString, account: session.viewerId)
                } label: {
                    CachedAsyncImage(url: photo, maxPixel: 1000) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        Color(.secondarySystemBackground).frame(height: 150)
                    }
                    .frame(maxWidth: .infinity).frame(minHeight: 90, maxHeight: 230)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .padding(8).glassEffect(.regular, in: .circle).padding(6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Inspect source photo from \(ItemText.sourceName(source))")
                .accessibilityIdentifier("token-witness-photo")
            }
            if let url = WebLink.url(source.url) {
                Link(destination: url) {
                    Label(ItemText.sourceName(source), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.glass)
            } else {
                Text(ItemText.sourceName(source)).font(.subheadline.weight(.semibold))
            }
            Text(ItemText.day(source.observed_at)).font(.caption).foregroundStyle(.secondary)
            if let said = ItemText.said(source) { Text(said).font(.body) }
            if let decoded = ItemText.decodedLine(source) { Text(decoded).font(.subheadline) }
            let otherFields = ItemText.otherDecodedFields(source)
            if !otherFields.isEmpty {
                DisclosureGroup("Additional decoded fields") {
                    ForEach(otherFields, id: \.self) { Text($0).font(.footnote).textSelection(.enabled) }
                }
            }
            if let limitation = source.limitation {
                Text(limitation).font(.subheadline).foregroundStyle(.secondary)
            }
            if let slug = NukeDisplay.text(source.slug), slug != ItemText.sourceName(source) {
                DisclosureGroup("Source identifier") {
                    Text(slug).font(.footnote.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.subheadline)
            }
        }
        .fullScreenCover(item: $selection) { selected in
            if selected.account == session.viewerId, selected.account == SupabaseService.currentUserId,
               let photo, selected.id == photo.absoluteString {
                FullScreenGalleryView(recordedImageURL: photo)
            }
        }
        .onChange(of: session.viewerId) { _, _ in selection = nil }
    }
}
