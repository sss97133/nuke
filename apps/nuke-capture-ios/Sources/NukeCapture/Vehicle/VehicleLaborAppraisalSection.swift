import SwiftUI
import Supabase

// vehicle_labor_appraisal, segment by segment, as the reader returns it: the phone twin of the web's
// nuke_frontend/src/pages/vehicle-profile/LaborAppraisal.tsx. One reader, two renderers: every hour figure, grade and
// count is the reader's; nothing is added, averaged or blended here, and the words match the web's line for line
// (UnitTests/LaborAppraisalTests.swift follows LaborAppraisal.test.tsx). The reader masks for untied viewers itself.

struct LaborRange: Decodable, Equatable {
    var hours_min: Double?
    var hours_typical: Double?
    var hours_max: Double?
}

struct LaborPart: Decodable, Equatable {
    struct CatalogPart: Decodable, Equatable { var catalog_part_id: String?; var name: String? }
    var judgment_id: String?
    var item_id: String?
    /// A gallery-eligible photo linked by the reassembly reading, when the reader returns one.
    var image_id: String?
    var hours: Double?
    var operation_code: String?
    var name: String?
    var description: String?
    var part: CatalogPart?
    /// fitted | not_fitted | unwitnessed | cannot_tell
    var witness: String?
    var question_state: String?
}

struct LaborStageStep: Decodable, Equatable {
    var from_stage: String?
    var to_stage: String?
    var zone: String?
    var status: String?
    var photo_phase: String?
    var images: Int?
    var panel_count: Int?
    /// stage_transition_labor_map key; its words are in the reader's names.transitions.
    var transition_id: String?
    var hours_min: Double?
    var hours_typical: Double?
    var hours_max: Double?
    var pieces: [LaborPart]?
}

struct LaborWitnessShare: Decodable, Equatable {
    var pieces: [LaborPart]?
    var fitted_with_operation: Int?
    var fitted_without_operation: Int?
    var not_fitted: Int?
    var unwitnessed: Int?
    var cannot_tell: Int?
    var none_raised: Int?
}

struct LaborSegment: Decodable, Equatable, Identifiable {
    struct Reassembly: Decodable, Equatable { var matched: [LaborPart]?; var unmatched: [LaborPart]? }
    var segment: String
    var hours_min: Double?
    var hours_typical: Double?
    var hours_max: Double?
    var evidence_grade: String?
    var hours_basis: String?
    var paper_hours: Double?
    var book_hours: LaborRange?
    var range_below_paper: Bool?
    var evidence_count: Int?
    var hours_counted_elsewhere: Double?
    var stage_steps: [LaborStageStep]?
    var reassembly: Reassembly?
    /// The rule's identifier: kept off the screen (the web puts it in a title attribute).
    var citation: String?
    /// witnessed | unwitnessed (unwitnessed_purchase before the labor reader's rename): which of the reader's two totals the segment's hours belong to.
    var counts_in: String?
    var witnessed_hours_min: Double?
    var witnessed_hours_typical: Double?
    var witnessed_hours_max: Double?
    var witnessed_reason: String?
    var witness_share: LaborWitnessShare?
    var id: String { segment }
}

struct LaborAppraisal: Decodable, Equatable {
    struct FoldState: Decodable, Equatable {
        var fresh: Bool?
        var computed: Bool?
        var computed_at: String?
        var error: String?
    }
    struct WitnessedTotal: Decodable, Equatable {
        var hours_min: Double?
        var hours_typical: Double?
        var hours_max: Double?
        var unknown_min_segments: Int?
        /// Segments whose witnessed max is unknown (20261125033000): hours_max is then not a bound.
        var unknown_max_segments: Int?
        /// false: the reader says its max is not witnessed (a book bound), so only the floor and typical are.
        var max_witnessed: Bool?
    }
    struct Totals: Decodable, Equatable {
        var hours_min: Double?
        var hours_typical: Double?
        var hours_max: Double?
        var by_grade: [String: LaborRange]?
        var by_basis: [String: LaborRange]?
        var witnessed: WitnessedTotal?
        /// with_unwitnessed is the renamed with_unwitnessed_purchases (an alias for one release).
        var with_unwitnessed: LaborRange?
        var with_unwitnessed_purchases: LaborRange?
        var priced_segments: Int?
        var rule: String?
    }
    var vehicle_id: String?
    var as_of: String?
    var logic_version: String?
    var status: String?
    var state: FoldState?
    var applicable: Bool?
    var segments: [LaborSegment]
    var totals: Totals?
    /// The keys' words, read from their own rows (20261125073000).
    var names: LaborNames?
}

/// vehicle_labor_segment_sources (labor_sources_v1): what each evidence id behind one segment is, and the receipt to open
/// for a receipt line this account may open. The reader decides openability; nothing here guesses it from an id.
struct LaborSourceEntry: Decodable, Equatable {
    var kind: String?
    var openable: Bool?
    var id: String?
    var receipt_id: String?
    var line_number: Int?
    var page_date: String?
}

struct LaborSegmentSources: Decodable, Equatable {
    var vehicle_id: String?
    var segment: String?
    var tied: Bool?
    var sources: [LaborSourceEntry]?
    var openable_count: Int?
    var unopenable_count: Int?
}

/// One receipt the segment's evidence points at, with the lines of it that the segment counts.
struct LaborReceiptSource: Identifiable, Equatable {
    let receiptId: UUID
    let pageDate: String?
    let lines: [Int]
    var id: UUID { receiptId }
    var label: String {
        let lineWords = lines.isEmpty ? nil : "line " + lines.map(String.init).joined(separator: ", ")
        return (["Receipt", pageDate].compactMap { $0 }.joined(separator: " ") + (lineWords.map { " · \($0)" } ?? ""))
    }
}

enum LaborSourceWords {
    static let generic = "Some sources for this segment cannot be opened here yet."

    /// The reader's answer for this car and segment, or nil when it answers for another one (or says nothing).
    static func accepted(_ read: LaborSegmentSources?, vehicleId: String, segment: String) -> LaborSegmentSources? {
        guard let read, let returned = read.vehicle_id.flatMap(UUID.init(uuidString:)),
              let expected = UUID(uuidString: vehicleId), returned == expected, read.segment == segment,
              read.sources != nil else { return nil }
        return read
    }

    /// Receipts the reader says this account may open, once each, in the reader's order.
    static func receipts(_ read: LaborSegmentSources?, vehicleId: String, segment: String) -> [LaborReceiptSource] {
        guard let read = accepted(read, vehicleId: vehicleId, segment: segment) else { return [] }
        var order: [UUID] = []
        var dates: [UUID: String] = [:]
        var lines: [UUID: [Int]] = [:]
        for s in read.sources ?? [] where s.kind == "receipt_line" && s.openable == true {
            guard let id = s.receipt_id.flatMap(UUID.init(uuidString:)) else { continue }
            if lines[id] == nil { order.append(id); lines[id] = [] }
            if let d = s.page_date { dates[id] = d }
            if let n = s.line_number, !(lines[id] ?? []).contains(n) { lines[id]?.append(n) }
        }
        return order.map { LaborReceiptSource(receiptId: $0, pageDate: dates[$0], lines: (lines[$0] ?? []).sorted()) }
    }

    /// What is left unopened, said by count. Nothing when every source opens (or the segment has none); the old
    /// blanket sentence when the reader did not answer, because then nothing is known to open.
    static func unavailable(_ read: LaborSegmentSources?, vehicleId: String, segment: String) -> String? {
        guard let read = accepted(read, vehicleId: vehicleId, segment: segment) else { return generic }
        let all = read.sources ?? []
        let closed = read.unopenable_count ?? all.filter { $0.openable != true }.count
        guard closed > 0 else { return nil }
        let head = "\(closed) of \(all.count) \(all.count == 1 ? "source" : "sources") for this segment cannot be opened here"
        if read.tied == false, all.contains(where: { $0.kind == "receipt_line" }) {
            return head + ". Receipts open only for accounts tied to this vehicle."
        }
        return head + " yet."
    }
}

struct LaborNames: Decodable, Equatable {
    struct Transition: Decodable, Equatable { var label: String? }
    struct Operation: Decodable, Equatable { var name: String? }
    struct Basis: Decodable, Equatable { var label: String?; var meaning: String?; var rank: Int? }
    var transitions: [String: Transition]?
    var operations: [String: Operation]?
    /// labor_hours_bases rows by basis_key: the reader's words for each basis.
    var bases: [String: Basis]?
}

/// The web renderer's words (LaborAppraisal.tsx), ported one function to one function.
enum LaborWords {
    /// A stored fold can be older than its inputs or have failed to update.
    static func foldStatus(_ a: LaborAppraisal) -> String? {
        guard let state = a.state else { return nil }
        if state.computed == false {
            return state.error == nil
                ? "Labor appraisal has not been calculated yet."
                : "Labor appraisal could not be calculated."
        }
        guard state.fresh == false else { return nil }
        let date = ProfileClock.day(state.computed_at ?? a.as_of)
        let prefix = date.map { "Last calculated \($0). " } ?? ""
        return prefix + (state.error == nil ? "An update is needed." : "The update failed.")
    }
    private static let number: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US"); f.numberStyle = .decimal; f.maximumFractionDigits = 2
        return f
    }()

    static func h(_ n: Double?) -> String? {
        guard let n else { return nil }
        return "\(number.string(from: NSNumber(value: n)) ?? String(n)) h"
    }

    /// "8 h to 16 h, typical 12 h", or one figure when the reader's min and max agree.
    static func range(_ min: Double?, _ typical: Double?, _ max: Double?) -> String? {
        guard let typical else { return nil }
        guard let min, let max, min != max else { return h(typical) }
        return "\(h(min)!) to \(h(max)!), typical \(h(typical)!)"
    }

    /// A basis key in the reader's words (names.bases), else the key itself.
    static func basisWords(_ key: String, _ names: LaborNames? = nil) -> String {
        names?.bases?[key]?.label.flatMap { $0.isEmpty ? nil : $0 } ?? ItemText.codeText(key)
    }

    static func range(_ r: LaborRange?) -> String? { r.flatMap { range($0.hours_min, $0.hours_typical, $0.hours_max) } }

    /// A stage step: the reader's label for its transition when it names one, else its two stages.
    static func step(_ s: LaborStageStep, _ names: LaborNames? = nil) -> String {
        [
            s.transition_id.flatMap { names?.transitions?[$0]?.label }
                ?? [s.from_stage, s.to_stage].compactMap { $0 }.map(ItemText.codeText).joined(separator: " to "),
            s.zone.flatMap { $0 != "*" && !$0.contains("*") ? ItemText.codeText($0) : nil },
            s.status.map(ItemText.codeText),
            s.photo_phase.map { "photographed as \(ItemText.codeText($0))" },
            s.images.map { "\($0) \($0 == 1 ? "photo" : "photos")" },
            s.panel_count.map { "\($0) panels" },
            range(s.hours_min, s.hours_typical, s.hours_max),
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func partWords(_ p: LaborPart, _ names: LaborNames? = nil) -> String? {
        [p.part?.name, p.name, p.description, p.operation_code.flatMap { names?.operations?[$0]?.name }]
            .compactMap { $0 }.first { !$0.isEmpty }
    }

    /// Each named part with its hours, the rest counted. Operation codes are keys, not words: never printed.
    static func parts(_ title: String, _ parts: [LaborPart], _ names: LaborNames? = nil) -> String {
        let said = parts.compactMap { p in partWords(p, names).map { [$0, h(p.hours)].compactMap { $0 }.joined(separator: ", ") } }
        let others = parts.count - said.count
        var line = "\(title): \(parts.count)"
        if !said.isEmpty { line += ". " + said.joined(separator: "; ") }
        if !said.isEmpty && others > 0 { line += "; \(others) more" }
        return line
    }

    private static func said(_ n: Int?, _ words: String) -> String? {
        guard let n, n > 0 else { return nil }
        return "\(n) \(words)"
    }

    /// The reader's witness counts for a segment. A piece bought but not seen fitted is never "not fitted".
    static func witness(_ s: LaborSegment) -> String? {
        var out: [String?] = []
        if let ws = s.witness_share, ws.fitted_with_operation != nil || ws.unwitnessed != nil {
            out += [
                said(ws.fitted_with_operation, "fitted with a book operation"),
                said(ws.fitted_without_operation, "fitted without a book operation"),
                said(ws.not_fitted, "not fitted"),
                (ws.unwitnessed ?? 0) > 0
                    ? "\(ws.unwitnessed!) bought, not seen fitted" + ((ws.none_raised ?? 0) > 0 ? " (\(ws.none_raised!) with no fitted question raised)" : "")
                    : nil,
                said(ws.cannot_tell, "cannot tell"),
            ]
        }
        let pieces = ((s.stage_steps ?? []).flatMap { $0.pieces ?? [] }
                      + (s.reassembly?.matched ?? []) + (s.reassembly?.unmatched ?? [])).filter { $0.witness != nil }
        if !pieces.isEmpty {
            func count(_ f: (LaborPart) -> Bool) -> Int { pieces.filter(f).count }
            var states: [String] = []
            for p in pieces where p.witness == "unwitnessed" {
                let st = p.question_state ?? "not raised"
                if !states.contains(st) { states.append(st) }
            }
            out.append(said(count { $0.witness == "fitted" }, "fitted"))
            out.append(said(count { $0.witness == "not_fitted" }, "not fitted"))
            for st in states {
                out.append(said(count { $0.witness == "unwitnessed" && ($0.question_state ?? "not raised") == st },
                                "bought; fitted question \(ItemText.codeText(st))"))
            }
            out.append(said(count { $0.witness == "cannot_tell" }, "cannot tell"))
        }
        let line = out.compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// The segment's witnessed hours when they differ from its hours. A missing minimum is said, never filled.
    static func witnessedHours(_ s: LaborSegment) -> String? {
        let lo = s.witnessed_hours_min, mid = s.witnessed_hours_typical, hi = s.witnessed_hours_max
        if lo == nil && mid == nil && hi == nil { return s.witnessed_reason.map { "Witnessed: \($0)" } }
        if lo == s.hours_min && mid == s.hours_typical && hi == s.hours_max { return nil }
        let r = mid != nil ? range(lo, mid, hi) : hi.map { "minimum unknown, at most \(h($0)!)" }
        return "Witnessed: " + [s.witnessed_reason, r].compactMap { $0 }.joined(separator: "; ")
    }

    /// The witnessed total as the reader marks it: a floor when the reader marks its max unwitnessed or sends none.
    static func witnessedTotal(_ w: LaborAppraisal.WitnessedTotal?) -> String? {
        guard let w, let typical = w.hours_typical else { return nil }
        if w.max_witnessed == false || (w.unknown_max_segments ?? 0) > 0 || (w.hours_max == nil && w.hours_min != nil) {
            if let lo = w.hours_min, lo != typical { return "at least \(h(lo)!), typical \(h(typical)!)" }
            return "at least \(h(typical)!)"
        }
        return range(w.hours_min, typical, w.hours_max)
    }

    /// The reader's counts of segments with no witnessed minimum or maximum, said beside the witnessed total.
    static func witnessedUnknown(_ w: LaborAppraisal.WitnessedTotal?) -> String {
        let said = [
            (w?.unknown_min_segments ?? 0) > 0 ? "\(w!.unknown_min_segments!) segments with no witnessed minimum" : nil,
            (w?.unknown_max_segments ?? 0) > 0 ? "\(w!.unknown_max_segments!) with no witnessed maximum" : nil,
        ].compactMap { $0 }
        return said.joined(separator: ", ")
    }

    /// A segment is attributed only when all displayed hours come directly from the reported shop-paper total.
    /// A book range, a mixed basis, or a missing bound remains projected.
    static func hoursStatus(_ segment: LaborSegment) -> RootStatus {
        guard segment.hours_basis == "shop_paper", let paper = segment.paper_hours,
              segment.hours_min == paper, segment.hours_typical == paper, segment.hours_max == paper else {
            return .projected
        }
        return .attributed
    }

    /// How the segment's hours are known, then its witness, stages and parts: the web's caption lines in order.
    static func lines(_ s: LaborSegment, _ names: LaborNames? = nil) -> [String] {
        let known = [
            s.evidence_grade.map { "Evidence: \(ItemText.codeText($0))" } ?? "Ungraded by the reader",
            s.counts_in == "unwitnessed" || s.counts_in == "unwitnessed_purchase" ? "counted with work not witnessed" : nil,
            s.hours_basis.map { "hours from \(ItemText.codeText($0))" },
            s.paper_hours.map { "\(h($0)!) on shop paper" },
            range(s.book_hours).map { "book range \($0)" },
            s.hours_counted_elsewhere.map { "\(h($0)!) counted in other segments" },
            s.evidence_count.map { "\($0) evidence rows" },
        ].compactMap { $0 }.joined(separator: " · ")
        var out = [known]
        if let w = witnessedHours(s) { out.append(w) }
        if let w = witness(s) { out.append("Pieces: \(w)") }
        if s.range_below_paper == true { out.append("The book range is below the hours on shop paper; the paper hours are used.") }
        if let steps = s.stage_steps, !steps.isEmpty { out.append("Stages: " + steps.map { step($0, names) }.joined(separator: "; ")) }
        if let m = s.reassembly?.matched, !m.isEmpty { out.append(parts("Fitted parts with a book operation", m, names)) }
        if let u = s.reassembly?.unmatched, !u.isEmpty { out.append(parts("Fitted parts without a book operation", u, names)) }
        return out
    }

    /// The coverage line, as the kit's CoverageView prints it.
    static func coverage(_ a: LaborAppraisal) -> String {
        let priced = a.segments.filter { $0.hours_typical != nil }.count
        return "\(priced) of \(a.segments.count) segments with hours" + (ProfileClock.day(a.as_of).map { " · \($0)" } ?? "")
    }
}

/// The vehicle profile's labor appraisal. Nothing until the reader answers; nothing when it has no priced segment,
/// except the reader's own "nothing priced" answer, which is printed as one.
struct VehicleLaborAppraisalSection: View {
    let vehicleId: String
    var showEmptyState = false
    /// For a viewer who is not the owner: draw only an appraisal with a priced segment, or one the reader says
    /// is being calculated. No reading line, no "not appraised" note, no retry row on someone else's car.
    var hideUnlessAppraised = false
    var openPhotoLinks: ((String) -> Void)? = nil
    @State private var appraisal: LaborAppraisal?
    @State private var failed = false
    @State private var loading = true

    /// The car has an appraisal to show: a segment with hours, or the reader's own statement that one is being
    /// calculated (it states that only for a car with labor evidence to fold).
    static func isAppraised(_ a: LaborAppraisal?) -> Bool {
        guard let a else { return false }
        if a.state?.computed == false { return true }
        return a.applicable == true && a.segments.contains { $0.hours_typical != nil }
    }

    var body: some View {
        // A VStack, not a Group: an empty Group holds no view, so its .task would never run.
        VStack(alignment: .leading, spacing: 0) {
            if hideUnlessAppraised, !VehicleScreenRules.showsOwnerSection(isOwner: false, hasContent: Self.isAppraised(appraisal)) {
                EmptyView()
            } else if let appraisal {
                LaborAppraisalContent(appraisal: appraisal, vehicleId: vehicleId, showEmptyState: showEmptyState,
                                      openPhotoLinks: openPhotoLinks)
            }
            else if loading { Text("Reading the labor appraisal…").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16) }
            else if failed {
                HStack {
                    Text("The labor appraisal could not load.").font(.caption).foregroundStyle(.secondary)
                    Button("Retry") { Task { await load() } }.font(.caption)
                }.padding(.horizontal, 16)
            } else if showEmptyState {
                Text("No labor appraisal is available for this vehicle.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
                    .accessibilityIdentifier("labor.empty")
            }
        }
        .task(id: vehicleId) { await load() }
    }

    private func load() async {
        loading = true; failed = false
        defer { loading = false }
        // The reader is 1-2 s warm and slower under load: two retries with backoff, as the web hook does.
        for attempt in 0..<3 {
            do {
                // null: the reader has nothing for this vehicle, which renders nothing (not a failure).
                let read: LaborAppraisal? = try await SupabaseService.client
                    .rpc("vehicle_labor_appraisal", params: ["p_vehicle_id": vehicleId]).execute().value
                guard !Task.isCancelled else { return }
                appraisal = read
                return
            } catch {
                if Task.isCancelled { return }
                NSLog("NukeCapture labor appraisal read failed: %@", String(describing: error))
                if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(1_500_000_000 * pow(2.0, Double(attempt)))) }
            }
        }
        appraisal = nil; failed = true
    }
}

struct LaborAppraisalContent: View {
    let appraisal: LaborAppraisal
    var vehicleId: String? = nil
    var showEmptyState = false
    var openPhotoLinks: ((String) -> Void)? = nil

    private var priced: [LaborSegment] { appraisal.segments.filter { $0.hours_typical != nil } }
    private var calculationClock: String {
        ProfileClock.day(appraisal.state?.computed_at ?? appraisal.as_of).map { "Calculated \($0)" }
            ?? "Calculation date not returned"
    }

    var body: some View {
        if appraisal.state?.computed == false {
            section { if let status = LaborWords.foldStatus(appraisal) { caption(status) } }
        } else if appraisal.applicable == true, appraisal.totals?.priced_segments == 0, !appraisal.segments.isEmpty {
            section {
                if let status = LaborWords.foldStatus(appraisal) { caption(status) }
                caption("Not appraised: the reader has no segment with hours for this car yet.")
            }
        } else if appraisal.applicable == true, !priced.isEmpty {
            section {
                if let status = LaborWords.foldStatus(appraisal) { caption(status) }
                caption("Reported hours and estimates are shown where available; totals come from the appraisal.")
                if appraisal.totals != nil { caption("Receipts open from each segment below. Some other sources cannot be opened here yet.") }
                if let totals = appraisal.totals, totals.witnessed != nil, let with = LaborWords.range(totals.with_unwitnessed ?? totals.with_unwitnessed_purchases) {
                    Text("Appraisal totals").font(.caption.weight(.semibold)).padding(.top, 4)
                    row("Witnessed", LaborWords.witnessedTotal(totals.witnessed) ?? "none established")
                    let unknown = LaborWords.witnessedUnknown(totals.witnessed)
                    if !unknown.isEmpty { caption(unknown) }
                    row("With work not witnessed", with)
                }
                if let byBasis = appraisal.totals?.by_basis, !byBasis.isEmpty {
                    Text("Hours by basis").font(.caption.weight(.semibold)).padding(.top, 4)
                    ForEach(byBasis.keys.sorted(), id: \.self) { basis in
                        row(LaborWords.basisWords(basis, appraisal.names), LaborWords.range(byBasis[basis]) ?? "No hours")
                    }
                }
                if let byGrade = appraisal.totals?.by_grade, !byGrade.isEmpty {
                    Text("Hours by evidence grade").font(.caption.weight(.semibold)).padding(.top, 4)
                    ForEach(byGrade.keys.sorted(), id: \.self) { grade in
                        row(ItemText.codeText(grade), LaborWords.range(byGrade[grade]) ?? "No hours")
                    }
                }
                ForEach(priced) { segment in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(LaborWords.lines(segment, appraisal.names).enumerated()), id: \.offset) { _, line in caption(line) }
                            if let vehicleId, !LaborPhotoReference.from(segment, names: appraisal.names).isEmpty {
                                let count = LaborPhotoReference.from(segment, names: appraisal.names).count
                                Group {
                                    if let openPhotoLinks {
                                        Button { openPhotoLinks(segment.segment) } label: {
                                            Label("View \(count) photo link\(count == 1 ? "" : "s")", systemImage: "photo")
                                        }
                                    } else {
                                        NavigationLink {
                                            LaborPhotoEvidenceList(vehicleId: vehicleId, segment: segment.segment,
                                                                   accountAtOpen: SupabaseService.currentUserId)
                                        } label: {
                                            Label("View \(count) photo link\(count == 1 ? "" : "s")", systemImage: "photo")
                                        }
                                    }
                                }
                                .font(.caption.weight(.medium))
                                .accessibilityIdentifier("labor-photos-\(segment.segment)")
                            }
                            if let vehicleId {
                                LaborSegmentSourcesBlock(vehicleId: vehicleId, segment: segment.segment)
                            } else {
                                caption(LaborSourceWords.generic)
                                    .accessibilityIdentifier("labor-source-unavailable-\(segment.segment)")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    } label: {
                        RootedValueView(label: ItemText.codeText(segment.segment),
                            value: LaborWords.range(segment.hours_min, segment.hours_typical, segment.hours_max) ?? "No hours",
                            status: LaborWords.hoursStatus(segment), decay: calculationClock)
                            .accessibilityIdentifier("labor-segment-\(segment.segment)")
                    }
                }
            }
        } else if let status = LaborWords.foldStatus(appraisal) {
            section { caption(status) }
        } else if showEmptyState {
            section { caption("No labor appraisal is available for this vehicle.") }
        }
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("Labor appraisal by segment", systemImage: "wrench.and.screwdriver")
                    .accessibilityIdentifier("vehicle-labor-appraisal")
                Spacer()
                if appraisal.state?.computed != false {
                    Text(LaborWords.coverage(appraisal)).foregroundStyle(.secondary)
                }
            }.font(.caption)
            content()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ label: String, _ value: String) -> some View {
        RootedValueView(label: label, value: value, status: .projected, decay: calculationClock)
    }
}

/// A segment's receipts, opened in the receipt viewer, and what still cannot be opened, by count. The read is the
/// reader's (vehicle_labor_segment_sources); a failed or foreign answer leaves the old sentence, never a link.
struct LaborSegmentSourcesBlock: View {
    let vehicleId: String
    let segment: String
    @State private var read: LaborSegmentSources?
    @State private var loaded = false

    var body: some View {
        let receipts = LaborSourceWords.receipts(read, vehicleId: vehicleId, segment: segment)
        VStack(alignment: .leading, spacing: 4) {
            if let vehicle = UUID(uuidString: vehicleId) {
                ForEach(receipts) { receipt in
                    NavigationLink {
                        ReceiptEvidenceView(receiptId: receipt.receiptId, vehicleId: vehicle)
                    } label: {
                        Label(receipt.label, systemImage: "doc.text")
                    }
                    .font(.caption.weight(.medium))
                    .accessibilityIdentifier("labor-receipt-\(receipt.receiptId.uuidString.lowercased())")
                }
            }
            if loaded, let words = LaborSourceWords.unavailable(read, vehicleId: vehicleId, segment: segment) {
                Text(words).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("labor-source-unavailable-\(segment)")
            }
        }
        .task(id: "\(vehicleId)|\(segment)|\(SupabaseService.currentUserId ?? "signed-out")") { await load() }
    }

    @MainActor private func load() async {
        let account = SupabaseService.currentUserId
        do {
            let answer: LaborSegmentSources? = try await SupabaseService.client
                .rpc("vehicle_labor_segment_sources", params: ["p_vehicle_id": vehicleId, "p_segment": segment])
                .execute().value
            guard !Task.isCancelled, account == SupabaseService.currentUserId else { return }
            read = answer
        } catch {
            guard !Task.isCancelled else { return }
            read = nil
        }
        loaded = true
    }
}
