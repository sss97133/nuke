// VehicleDetailView.swift — the drill target from a photo's "View vehicle" row
// AND from the Explore grid.
//
// Build-2 §5: a real record, drillable. A traditional build sheet — hero, the
// "YEAR MAKE MODEL TRIM" title, a SPEC TABLE (only the fields that exist), a
// PHOTOS strip into a full-screen gallery, the INVESTMENT proof ledger (proven
// vs projected), and a CTA out to the web profile. Read-only, anon-safe.
//
// Two call sites, one view:
//   • PhotoFullScreenView / ProfileTab present it as a .sheet → embedInNavigationStack
//     defaults to TRUE, so it carries its own NavigationStack + Done button.
//   • ExploreView PUSHES it via .navigationDestination → embedInNavigationStack:false,
//     so the pushing stack owns the bar/back chevron (no dead-end Done button).

import SwiftUI
import UIKit
import Supabase
import Charts          // value-trajectory accrual curve
import AVFoundation   // chime on a real arbitrated bid (motion = derivative of data)

/// One vehicles row — exact columns, read-only. Header + full spec set in a
/// single select so one fetch covers the title bar AND the spec table.
/// Hashable so it can be a NavigationLink/​.navigationDestination value.
struct VehicleHeaderRow: Decodable, Identifiable, Hashable {
    let id: UUID
    let year: Int?
    let make: String?
    let model: String?
    let trim: String?
    let primary_image_url: String?
    // Location only — the spec values + their provenance now come from
    // get_vehicle_specs (rooted fact-vs-facade), NOT from this row. The header
    // fetch carries just the title parts, the hero, and the location.
    let city: String?
    let state: String?
    /// The record's image count (denormalized on vehicles, kept by triggers): the population the
    /// gallery's loaded rows are a window onto. Optional: the search door's rows do not carry it.
    var image_count: Int? = nil
    var is_public: Bool? = nil
    var deleted_at: String? = nil
    var merged_into_vehicle_id: UUID? = nil

    /// "YEAR MAKE MODEL TRIM" — only the parts that exist, never a lone "—".
    var title: String {
        var parts: [String] = []
        if let year { parts.append(String(year)) }   // String(): avoid "2,017" locale formatting
        if let make, !make.isEmpty { parts.append(make) }
        if let model, !model.isEmpty { parts.append(model) }
        if let trim, !trim.isEmpty { parts.append(trim) }
        return parts.joined(separator: " ").uppercased()
    }

    // Identity by id is enough — two rows with the same vehicle id are the same
    // record. Avoids hashing every optional spec column.
    static func == (lhs: VehicleHeaderRow, rhs: VehicleHeaderRow) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// One vehicle_images row — the gallery unit. Small Decodable, exact columns.
/// Carries the per-image analysis atoms so a tap opens the photo's analysis
/// (the photo→analysis path) without a second fetch. All atom fields optional —
/// a photo renders "Not analyzed yet" when they're absent, never a fabrication.
struct VehicleGalleryImage: Decodable, Identifiable {
    let id: UUID
    let image_url: String?
    let thumbnail_url: String?
    let is_primary: Bool?
    // Analysis atoms (vision verdict) — present once the image is understood.
    let taken_at: String?
    let labels: [String]?      // 'scene:x' / 'phase:y' / 'intent:z' + components
    let ai_processing_status: String?
    let image_category: String?  // vision: exterior_body / interior / documentation / engine_mechanical…
    let created_at: String?      // upload time — recency fallback when EXIF taken_at is null
    let vision_gate_agent_reasoning: String?  // names the medium → photo vs rendering/receipt (hero pick)
    var is_document: Bool? = nil
    var source: String? = nil
    var photo_imported_at: String? = nil
    var photo_listing_url: String? = nil

    /// The web gallery's population, applied to a vehicle_images query: the shared database
    /// predicate `vehicle_image_gallery_eligible` (gate null or approved, pending only with proven
    /// publication, no mismatch) plus the same document, duplicate, superseded and null-url
    /// exclusions as nuke_frontend/src/lib/fetchVehicleImages.ts. One function so every public
    /// read agrees with the web and with itself. The row policy is the privacy gate; this is
    /// display eligibility.
    static func eligible(_ q: PostgrestFilterBuilder) -> PostgrestFilterBuilder {
        q.eq("vehicle_image_gallery_eligible", value: true)
         .not("is_document", operator: .is, value: "true")
         .not("is_duplicate", operator: .is, value: "true")
         .not("is_superseded", operator: .is, value: "true")
         .not("image_url", operator: .is, value: "null")
    }

    var excludedFromHero: Bool {
        if is_document == true || image_url?.isEmpty != false { return true }
        let category = (image_category ?? "").lowercased()
        let text = ([category, vision_gate_agent_reasoning ?? ""] + (labels ?? [])).joined(separator: " ").lowercased()
        return ["document", "receipt", "invoice", "screenshot", "brochure", "spec sheet", "sketch", "drawing", "illustration", "rendering"].contains { text.contains($0) }
    }

    static func chooseHero(cover: Self?, candidates: [Self], gallery: [Self]) -> Self? {
        if let cover, !cover.excludedFromHero { return cover }
        let photographicCategories: Set<String> = ["exterior_body", "interior", "engine_mechanical", "undercarriage", "exterior_detail"]
        func latest(_ rows: [Self]) -> Self? {
            rows.filter { !$0.excludedFromHero && photographicCategories.contains(($0.image_category ?? "").lowercased()) }
                .min { EventTime.newestFirst(EventTime.clock(takenAt: $0.taken_at), EventTime.clock(takenAt: $1.taken_at), tie: ($0.id.uuidString, $1.id.uuidString)) }
        }
        return latest(candidates) ?? latest(gallery)
    }

    // Legacy importers copied the import clock into taken_at. It is not a
    // camera date, even though the column's name suggests one.
    var isImported: Bool {
        photo_imported_at != nil || source?.lowercased().contains("import") == true
    }
    var galleryGroup: String {
        if isImported { return "Listing photos" }
        return taken_at.map { String($0.prefix(10)) } ?? "undated"
    }
}

private struct MapSourceAuction: Decodable, Identifiable {
    let id: UUID
    let vehicle_id: UUID
    let source_url: String?
    let auction_end_date: String?
    let seller_name: String?
    let outcome: String?
    let total_bids: Int?
}

private struct MapAuctionParent: Decodable {
    let id: UUID
    let status: String?
    let deleted_at: String?
    let auction_events: [MapSourceAuction]
}

private struct MapSourceComment: Decodable, Identifiable {
    let id: UUID
    let vehicle_id: UUID
    let source_url: String?
    let posted_at: String?
    let author_username: String?
    let comment_type: String?
}

// COMMENT INTEL — stored analysis from popup_vehicle_intel
private struct CommentIntelDoc: Decodable {
    let comment_intel: CommentIntelData?

    struct CommentIntelData: Decodable {
        let key_quotes: [StringOrQuote]?
        let expert_insights: [StringOrInsight]?
        let community_concerns: [StringOrConcern]?
        let price_sentiment: PriceSentiment?
        let overall_sentiment: String?
        let comment_count: Int?

        struct PriceSentiment: Decodable {
            let community_view: String?
            let overall: String?
        }
    }

    enum StringOrQuote: Decodable {
        case string(String)
        case object(QuoteObject)
        struct QuoteObject: Decodable { let quote: String?; let significance: String? }
        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { self = .string(s) }
            else { self = .object(try QuoteObject(from: decoder)) }
        }
        var text: String {
            switch self { case .string(let s): return s; case .object(let o): return o.quote ?? "" }
        }
    }

    enum StringOrInsight: Decodable {
        case string(String)
        case object(InsightObject)
        struct InsightObject: Decodable { let insight: String? }
        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { self = .string(s) }
            else { self = .object(try InsightObject(from: decoder)) }
        }
        var text: String {
            switch self { case .string(let s): return s; case .object(let o): return o.insight ?? "" }
        }
    }

    enum StringOrConcern: Decodable {
        case string(String)
        case object(ConcernObject)
        struct ConcernObject: Decodable { let concern: String? }
        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { self = .string(s) }
            else { self = .object(try ConcernObject(from: decoder)) }
        }
        var text: String {
            switch self { case .string(let s): return s; case .object(let o): return o.concern ?? "" }
        }
    }
}

// SALE HISTORY — real sale events from vehicle_timeline_events (same table the build-days
// RPC reads; no new RPC). Deduped by (date|price|listing) because multiple ingest paths
// write the SAME sale, which the profile otherwise reads as "sold twice" — a rendering
// artifact, never a real resale. Each row drills to its source listing.
private struct SaleEventRow: Decodable {
    let id: UUID
    let event_type: String
    let event_date: String?          // "yyyy-MM-dd"
    let title: String?
    let metadata: SaleMeta?
    struct SaleMeta: Decodable {
        let final_price: Double?; let sale_price: Double?; let high_bid: Double?
        let platform: String?; let source_url: String?; let listing_url: String?
        let lot_number: String?; let bid_count: Int?
        var price: Double? { final_price ?? sale_price ?? high_bid }
        var url: String? { listing_url ?? source_url }
    }
}
private struct Sale: Identifiable {
    let id: String                   // "date|int price|url" — the dedup key
    let date: String?; let price: Double?; let platform: String?
    let url: String?; let lot: String?; let bids: Int?
}

/// The signed-in viewer's ASSET relationship to this vehicle — his ownership /
/// provenance. Read from the SAME tables the web uses (vehicle_user_permissions
/// + ownership_verifications), never fabricated. nil when the vehicle is not the
/// viewer's (tenet 5 / C0): the app never claims ownership of a vehicle that
/// isn't his (e.g. a sold truck).
private struct VehiclePermissionRow: Decodable {
    let role: String?
    let granted_at: String?
    let is_active: Bool?
    let revoked_at: String?
}
private struct OwnershipVerificationRow: Decodable {
    let status: String?            // approved | expired | pending | rejected
    let approved_at: String?
    let verification_type: String?
    let verification_category: String?
}
struct VehicleRelationship {
    let role: String               // owner | co_owner | contributor | …
    let since: String?             // "yyyy-MM-dd" granted_at
    let titleVerified: Bool        // an APPROVED title verification exists
    let verificationStatus: String? // honest state when not approved (expired/pending)
    let verifiedAt: String?
}

/// The market-cohort drill a header identity chip opens. Identifiable so it drives
/// a `.sheet(item:)`. id keyed on the triple so re-tapping the same identity is a no-op.
struct CohortDrill: Identifiable, Hashable {
    let make: String
    let model: String
    let year: Int
    var id: String { "\(year)|\(make)|\(model)" }
}

extension View {
    /// Stock inset-grouped card: the data section floats as a rounded
    /// `secondarySystemGroupedBackground` panel on the grouped page — the native
    /// Settings / Photos-info idiom, replacing flat monospace-on-white. The values
    /// inside (RootedValueView, the barcode, the worth bracket) are unchanged; only
    /// the container becomes stock. iOS gives the material + dark-mode for free.
    func nukeCard() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NukeSpace.lg)
            .nukeSurface()
            .padding(.horizontal, NukeSpace.lg)
            .padding(.bottom, NukeSpace.md)
    }
}

/// One vital sign in the living header. The KIND carries the glyph + meaning on ONE
/// vocabulary (so the storm signals slot in beside today's); the text is the count.
/// `live` distinguishes a real, backed signal from a wired-but-dark storm slot.
struct PulseSignal: Identifiable {
    enum Kind { case viewers, weighedIn, following, contributions, activity, bids, estimate }
    let kind: Kind
    let text: String
    var live: Bool = true

    var id: String { "\(kind)" }

    var glyph: String {
        switch kind {
        case .viewers:       return "eye.fill"
        case .weighedIn:     return "bubble.left.fill"
        case .following:     return "person.2.fill"
        case .contributions: return "hammer.fill"
        case .activity:      return "bolt.fill"
        case .bids:          return "gavel.fill"
        case .estimate:      return "hourglass"
        }
    }

    /// $112,200 → "$112k". Short enough to live in a pinned strip.
    static func shortMoney(_ v: Double) -> String {
        if v >= 1000 {
            let k = (v / 1000).rounded()
            return "$\(Int(k))k"
        }
        return "$\(Int(v.rounded()))"
    }
}

/// The activity pulse — the vehicle's vital signs as a tight glyph·count strip in
/// the living header. Live signals read in ink; a dark storm slot reads tertiary.
struct PulseStrip: View {
    let signals: [PulseSignal]
    var body: some View {
        HStack(spacing: 11) {
            ForEach(signals) { sig in
                HStack(spacing: 3) {
                    Image(systemName: sig.glyph).font(.system(.caption2, weight: .semibold))
                    Text(sig.text).font(.caption2.weight(.semibold)).monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(sig.live ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            }
        }
        .fixedSize()   // the vital signs never compress — the title truncates instead
    }
}

/// The canonical live-signal row (public.vehicle_pulse), arbitrated server-side. The
/// living header subscribes to it via Realtime; both web and iOS read the SAME row.
struct VehiclePulse: Decodable {
    let mode: String
    let headline_label: String?
    let headline_amount: Double?
    let is_live: Bool
    let live_state: String
    let liveness: Double
    let urgency_pulse_ms: Int?
    let ends_at: String?       // ISO; parsed client-side so the countdown is smooth
    let live_bid: Double?
    let bid_count: Int
    let source_platform: String?

    var displayBid: Double? { live_bid ?? headline_amount }
    var endsAtDate: Date? {
        guard let s = ends_at else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? { let g = ISO8601DateFormatter(); return g.date(from: s) }()
    }
}

/// Scroll intent on systems without native navigation minimization. Distances
/// accumulate across small updates, so a deliberate slow reversal works too.
struct VehicleHeaderScrollState {
    private(set) var isHidden = false
    private var travel: CGFloat = 0
    private var changedVisibilityInGesture = false

    mutating func observe(from old: CGFloat, to new: CGFloat, interacting: Bool, accessible: Bool) {
        guard !accessible else { reveal(); return }
        if new < 80 { reveal(); return }
        // Native toolbar transitions adjust offset and inset in separate callbacks.
        // Keep this stroke's decision through that layout movement; a new stroke
        // can make the next decision without a velocity requirement.
        guard interacting, !changedVisibilityInGesture else { return }
        let delta = new - old
        guard delta.isFinite, delta != 0 else { return }
        if (delta > 0) != (travel > 0) { travel = 0 }
        travel += delta
        if travel < -8 {
            if isHidden { isHidden = false; changedVisibilityInGesture = true }
            travel = 0
        } else if travel > 28 {
            if !isHidden { isHidden = true; changedVisibilityInGesture = true }
            travel = 0
        }
    }

    mutating func beginGesture() { travel = 0; changedVisibilityInGesture = false }
    mutating func endGesture() { beginGesture() }
    mutating func reveal() { isHidden = false; beginGesture() }
}

enum VehicleGalleryDensity {
    static let steps = [2, 3, 4, 6]

    static func columns(start: Int, magnification: CGFloat) -> Int {
        let startIndex = steps.firstIndex(of: start) ?? 1
        guard magnification.isFinite, magnification > 0 else { return steps[startIndex] }
        let change = -log(max(magnification, 0.05)) / log(1.45)
        // Clamp the floating-point result before converting to Int, even for an
        // extreme input from a cancelled gesture or an accessibility driver.
        let step = Int(min(max(change, -CGFloat(steps.count)), CGFloat(steps.count)).rounded(.towardZero))
        return steps[min(max(startIndex + step, 0), steps.count - 1)]
    }
}

/// Keep Apple's navigation controls in their own interaction layer. Newer systems
/// minimize the native bar without moving the document; iOS 26 has an explicit
/// slow-scroll fallback in the host. VoiceOver always retains the controls.
private struct VehicleNavigationChrome: ViewModifier {
    let hidden: Bool
    let accessible: Bool
    let forceVisible: Bool

    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            content
                .toolbarMinimizationBehavior(accessible || forceVisible ? .never : .onScrollDown, for: .navigationBar)
                .toolbarMinimizationRestoration(.automatic, for: .navigationBar)
                .toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)
        } else {
            content.toolbarVisibility(hidden && !accessible ? .hidden : .visible, for: .navigationBar)
        }
        #else
        content.toolbarVisibility(hidden && !accessible ? .hidden : .visible, for: .navigationBar)
        #endif
    }
}

/// On iOS 26, showing a navigation bar changes the safe area. Let the scrolling
/// viewport extend underneath it so restoring controls cannot move the record.
private struct VehicleStableScrollViewport: ViewModifier {
    let enabled: Bool
    let navigationHidden: Bool
    @State private var topContentInset: CGFloat = 0

    @ViewBuilder func body(content: Content) -> some View {
        let stable = GeometryReader { boundary in
            content
                .contentMargins(.top, topContentInset, for: .scrollContent)
                .background {
                    GeometryReader { viewport in
                        // Measure the overlap from an unextended parent to the
                        // extended viewport, outside the ignored-safe-area tree.
                        let inset = max(0, boundary.frame(in: .global).minY - viewport.frame(in: .global).minY)
                        Color.clear
                            .onChange(of: inset, initial: true) { _, value in
                                if !navigationHidden, value > 0 { topContentInset = value }
                            }
                            .onChange(of: navigationHidden) { _, hidden in
                                if !hidden, inset > 0 { topContentInset = inset }
                            }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .ignoresSafeArea(.container, edges: .top)
        }
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            content
        } else if enabled {
            stable
        } else {
            content
        }
        #else
        if enabled { stable }
        else { content }
        #endif
    }
}

/// One system glass backing, with a full-sized hit region for every distinct action.
private struct VehicleActionRailButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

struct VehicleDetailView: View {
    let vehicleId: String
    /// TRUE (default) = wrap in own NavigationStack + show Done (sheet call sites).
    /// FALSE = pushed onto an existing stack; that stack owns the bar/back chevron.
    var embedInNavigationStack: Bool = true
    let mapContext: MapVehicleContext?
    /// DEBUG screenshot loop only: auto-open this spec field's provenance sheet on
    /// load (deterministic capture of the drill state, no fragile sim-tapping).
    var debugOpenField: String? = nil
    @Environment(\.dismiss) private var dismiss

    @EnvironmentObject private var saveSelection: VehicleSaveSelection
    @EnvironmentObject private var saveSession: SessionStore
    @Environment(\.savedVehicleBeingViewed) private var savedVehicleBeingViewed
    @State private var profileSaveHost = UUID()
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var headerScroll = VehicleHeaderScrollState()
    @State private var forceNavigationVisible = false
    @State private var profileContentVisible = true
    @State private var scrollPhase: ScrollPhase = .idle
    private var scrollIsInteracting: Bool { scrollPhase == .interacting }

    @State private var vehicle: VehicleHeaderRow?
    @State private var specs: [VehicleSpec] = []   // get_vehicle_specs: fact vs facade
    @State private var valuation: VehicleValuation?  // get_vehicle_valuation: comp-based estimate + basis
    // The header's document (vehicle_profile_read): the headline price and the strip of
    // recorded facts as Claims with coverage, viewer-scoped by the database. The same read
    // the web header renders; the phone mirrors it, it does not rebuild it from columns.
    @State private var profile: ProfileRead?
    @State private var profileError = false
    @State private var images: [VehicleGalleryImage] = []
    @State private var galleryTotal: Int? = nil    // exact count of the gallery predicate, from page 0
    @State private var loadingMore = false         // a gallery page is in flight
    @State private var reachedEnd = false          // last page returned < pageSize
    @State private var renderingShare = false      // share card is composing
    @State private var debugCard: UIImage?         // DEBUG: render the card on-screen to verify it
    @State private var days: [DayRecord] = []      // the build's rhythm (get_vehicle_contribution_days)
    @State private var sales: [Sale] = []          // real sale history (deduped), each → its listing
    @State private var salesError = false
    @State private var pulse: VehiclePulse?        // live arbitrated signal (vehicle_pulse, Realtime)
    @State private var liveListing: LiveListing?   // owner live card + possible buyers
    @State private var pulseChannel: RealtimeChannelV2?
    @State private var bookendBefore: VehicleGalleryImage?   // earliest dated frame
    @State private var bookendAfter: VehicleGalleryImage?    // latest dated frame
    @State private var relationship: VehicleRelationship?   // ASSET window (owner-scoped)
    @State private var loadError: String?
    @State private var loaded = false
    // Per-section failure flags — a failed enrichment load must read as "couldn't
    // load · retry", never as a silently-absent (empty) section (Worklight).
    @State private var specsError = false
    @State private var galleryError = false
    @State private var mapAuctions: [MapSourceAuction] = []
    @State private var mapComments: [MapSourceComment] = []
    @State private var mapEvidenceLoading = false
    @State private var mapEvidenceError = false
    @State private var mapDiscussionError = false
    @State private var valuationError = false
    @State private var daysError = false
    // ENGAGEMENT — the unified interaction grammar (record_interaction /
    // get_vehicle_engagement): the visitor's job is to contribute, every action a
    // typed observation. v1 rungs: follow (signal) + comment (testimony).
    @State private var engagement: VehicleEngagement?
    @State private var testimonySummary: VehicleTestimonySummary?
    @State private var engagementError = false
    @State private var followBusy = false
    @State private var showComments = false   // the comment thread lives in a summoned sheet
    // COMMENT INTEL — the stored analysis of auction comments (popup_vehicle_intel)
    @State private var commentIntel: CommentIntelDoc?
    @State private var commentIntelError = false
    // CONTRIBUTE — the user's job: fill what the record needs. The unverified (facade)
    // specs ARE the needs (data-driven, no hardcoded "what matters"); a signed-in user
    // contributes a value → record_interaction(kind=specification) → testimony.
    @State private var contributeField: VehicleSpec?
    @State private var contributeText = ""
    @State private var contributing = false
    @State private var contributed: Set<String> = []   // optimistic: fields just submitted
    @State private var galleryOpen = false
    @State private var selectedPhoto: VehicleGalleryImage?  // photo→analysis drill
    @State private var dayDrill: DayRecord?                 // calendar cell → that day's evidence
    @State private var heroArtwork: IdentityArtworkRead?    // the artwork reader's selection for the title
    @State private var heroArtworkKey: String?              // which car and year that answer is for
    @State private var viewerStart: GalleryStart?           // grid tap → swipeable Photos-style viewer
    @State private var pendingAnalyze: VehicleGalleryImage? // viewer "Analysis" → atoms after dismiss
    @State private var provenanceDrill: SpecDrill?          // spec value → its source
    @State private var cohortTarget: CohortDrill?           // identity chip → its market cohort
    @State private var workLaborRoute: WorkLaborRoute?
    /// Where the car stands on the market (open lot, counts, estimate, seller): one read, drawn by the header's
    /// banner, the seller row and the record table.
    @State private var market = VehicleMarketRead()
    /// An open lot was found on the live board.
    private var marketLive: Bool { market.lot != nil }
    /// The venue or auctioneer the banner drew, so no other row names it again.
    private var marketVenue: String? { market.venueName ?? (auctionFormShown ? auctionLine?.auctioneer : nil) }
    /// The auctioneer's page is open (from the header's auction form or its roster row).
    @State private var auctioneerShown = false
    @State private var appearancesShown = false
    /// The title word whose line items are open.
    @State private var titleTokenDrill: TokenDrill?
    /// The header tokens the read carries line items for: the title words that are doors.
    private var titleTokenDoors: Set<String> {
        guard let items = profile?.masthead?.tokenItems else { return [] }
        return Set(items.tokens.filter { !items[$0].isEmpty })
    }
    /// The hero's title words with their tokens, as the hero draws them.
    private var heroTitleTokens: [VehicleFirstScreen.TitleToken] {
        VehicleFirstScreen.titleTokens(
            words: VehicleFirstScreen.titleWords(
                year: vehicle?.year, make: vehicle?.make, model: vehicle?.model, trim: vehicle?.trim,
                tokens: profile?.masthead.map { VehicleIdentity.tokens($0.identity_source).all }),
            year: vehicle?.year, make: vehicle?.make)
    }
    /// The day the open lot was listed (the board's listed_at): the one listing event that is not a past event.
    private var marketListedDay: String? { market.listedDay }
    /// The arbitrated pulse row as the market block's refresh signal: a new bid, end or state reads the lot again.
    private var marketRefreshKey: String {
        guard let pulse else { return "" }
        return "\(pulse.is_live)|\(pulse.live_state)|\(pulse.live_bid.map { String($0) } ?? "")|\(pulse.ends_at ?? "")|\(pulse.bid_count)"
    }
    @Environment(\.vehicleListingContext) private var listingContext

    private struct WorkLaborRoute: Identifiable, Hashable {
        let id = UUID()
        let accountAtOpen: String?
    }

    init(vehicleId: String, embedInNavigationStack: Bool = true, debugOpenField: String? = nil,
         mapContext: MapVehicleContext? = nil) {
        self.vehicleId = vehicleId
        self.embedInNavigationStack = embedInNavigationStack
        self.debugOpenField = debugOpenField
        self.mapContext = mapContext
    }

    var body: some View {
        // Two shells around one scrolling body: a sheet brings its own stack +
        // Done; a push lets the host stack own the bar.
        Group {
            if embedInNavigationStack {
                NavigationStack {
                    content
                        // The hero owns expanded identity. Native navigation owns
                        // the compact title and controls as the record scrolls.
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(.automatic, for: .navigationBar)
                        .modifier(VehicleNavigationChrome(hidden: headerScroll.isHidden, accessible: voiceOverEnabled || mapContext != nil, forceVisible: forceNavigationVisible))
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") { dismiss() }
                                    .accessibilityIdentifier("vehicle.done")
                            }
                            ToolbarItem(placement: .principal) { compactTitle }
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                if mapContext != nil { saveButton; shareButton }
                                else if collapsed { recordActionsMenu }
                            }
                        }
                        // This sheet owns its stack, so register the vehicle
                        // destination here too — a cohort comp row drills to that
                        // vehicle (vehicle → cohort → comp → its cohort → …).
                        .navigationDestination(for: VehicleHeaderRow.self) { v in
                            VehicleDetailView(vehicleId: v.id.uuidString.lowercased(),
                                              embedInNavigationStack: false)
                        }
                }
            } else {
                content
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(.automatic, for: .navigationBar)
                    .modifier(VehicleNavigationChrome(hidden: headerScroll.isHidden, accessible: voiceOverEnabled || mapContext != nil, forceVisible: forceNavigationVisible))
                    .toolbar {
                        ToolbarItem(placement: .principal) { compactTitle }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            if mapContext != nil { saveButton; shareButton }
                            else if collapsed { recordActionsMenu }
                        }
                    }
            }
        }
        .overlay(alignment: .top) { navigationReveal.padding(.top, 4) }
        .modifier(VehicleSaveHost(id: profileSaveHost))
        .task(id: vehicleId) { await load() }
        .task(id: vehicleId) { if mapContext == nil { await loadHero() } }
        .task(id: vehicle?.primary_image_url) { if mapContext == nil { await loadCover() } }
        .task(id: vehicleId) { if mapContext != nil { await loadMapEvidence() } }
        .task(id: vehicleId) { await loadSpecs() }
        .task(id: vehicleId) { if mapContext == nil { await loadProfileRead() } }
        .task(id: vehicleId) { if mapContext == nil { await loadValuation() } }
        .task(id: vehicleId) { if mapContext == nil { await subscribePulse() } }
        // Below the fold: start once the header/gallery pass has landed, so the
        // first screen's reads aren't competing with sections nobody sees yet.
        .task(id: belowFoldKey) { if mapContext == nil, loaded { await loadVehicleDays() } }
        .task(id: belowFoldKey) { if mapContext == nil, loaded { await loadSaleHistory() } }
        .task(id: belowFoldKey) { if mapContext == nil, loaded { await loadBookends() } }
        .task(id: belowFoldKey) { if mapContext == nil, loaded { await loadEngagement() } }
        .task(id: belowFoldKey) { if mapContext == nil, loaded { await loadCommentIntel() } }
        .task(id: belowFoldKey) { if mapContext == nil, loaded, isOwner { await loadLiveListing() } }
        .sheet(item: $provenanceDrill) { drill in
            FieldProvenanceSheet(vehicleId: vehicleId, drill: drill)
        }
        .sheet(isPresented: $showComments) {
            VehicleDiscussionSheet(vehicleId: vehicleId, onPosted: { await loadEngagement() })
        }
        .fullScreenCover(isPresented: $galleryOpen) {
            FullScreenGalleryView(images: galleryURLs)
        }
        // Photo→analysis drill: open the tapped image's vision atoms +
        // provenance. Reuses the shared AnalyzedEvidenceView so there's one
        // analysis surface, not a parallel one. Atoms parsed from the row's
        // labels; an unanalyzed image shows "Analysis pending" with a path,
        // never fabricated atoms.
        .fullScreenCover(item: $selectedPhoto) { img in
            AnalyzedEvidenceView(photo: analyzedPhoto(from: img))
        }
        // Calendar cell → that day's evidence (fetched on demand, paging-independent).
        .sheet(item: $dayDrill) { d in
            DayDrillSheet(vehicleId: vehicleId, day: d, analyze: analyzedPhoto(from:))
        }
        // The Photos-style swipeable viewer over the loaded build photos. Its "Analysis"
        // action routes to the SAME AnalyzedEvidenceView (after the viewer closes) so the
        // atom drill survives — one analysis surface, reachable from any swiped photo.
        .fullScreenCover(item: $viewerStart, onDismiss: {
            viewerPhotoID = nil
            if let p = pendingAnalyze { pendingAnalyze = nil; selectedPhoto = p }
        }) { start in
            // Opened from the grid, the viewer zooms out of the tapped cell, the grid follows the photo being
            // shown, and closing lands on that photo's cell. Opened from the hero it is a plain cover.
            FullScreenGalleryView(photos: images, startIndex: start.index,
                                  onAnalyze: { img in pendingAnalyze = img; viewerStart = nil },
                                  onIndexChange: start.fromGrid ? { i in
                                      guard images.indices.contains(i) else { return }
                                      viewerPhotoID = images[i].id
                                      if i >= images.count - 3 { Task { await loadGalleryPage() } }
                                  } : nil)
                .modifier(VehicleGalleryZoom(
                    source: start.fromGrid ? (viewerPhotoID ?? (images.indices.contains(start.index) ? images[start.index].id : nil)) : nil,
                    namespace: galleryZoom))
        }
        #if DEBUG
        // Verify the rendered share card on-screen (NUKE_DEBUG_SHARECARD=1) — proves
        // the ImageRenderer output (no blank wells) without going through the share sheet.
        .task(id: loaded) {
            if loaded, debugCard == nil,
               ProcessInfo.processInfo.environment["NUKE_DEBUG_SHARECARD"] == "1" {
                debugCard = await buildShareCard()
            }
        }
        .overlay {
            if let c = debugCard {
                Color.black.ignoresSafeArea()
                    .overlay { Image(uiImage: c).resizable().scaledToFit().padding(8) }
            }
        }
        // Screenshot loop: open the Photos-style viewer once the gallery loads.
        .onChange(of: images.count) { _, n in
            if n > 0, viewerStart == nil,
               ProcessInfo.processInfo.environment["NUKE_DEBUG_VIEWER"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { viewerStart = GalleryStart(index: 0) }
            }
            // Screenshot loop: NUKE_DEBUG_GALLERY_COLUMNS=<2|3|4|6> starts the grid at that density.
            if n > 0, let raw = ProcessInfo.processInfo.environment["NUKE_DEBUG_GALLERY_COLUMNS"], let columns = Int(raw),
               VehicleGalleryDensity.steps.contains(columns), galleryColumnCount != columns {
                galleryColumnCount = columns
            }
        }
        #endif
    }

    /// Build an AnalyzedPhoto (the shared evidence-view model) from a gallery
    /// row. Parses the 'scene:'/'phase:'/'intent:' label facets the BYOK vision
    /// pipeline writes; everything else becomes a component. Real atoms only —
    /// when labels are empty the evidence view renders "Analysis pending".
    private func analyzedPhoto(from img: VehicleGalleryImage) -> AnalyzedPhoto {
        let labels = img.labels ?? []
        func facet(_ prefix: String) -> String? {
            labels.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        let components = labels.filter {
            !$0.hasPrefix("scene:") && !$0.hasPrefix("phase:") && !$0.hasPrefix("intent:")
        }
        return AnalyzedPhoto(
            id: img.id,
            url: img.image_url,
            thumb: img.thumbnail_url ?? img.image_url,
            vehicle_id: UUID(uuidString: vehicleId),
            taken_at: img.isImported ? nil : img.taken_at,
            file_name: nil,
            scene: facet("scene:"),
            phase: facet("phase:"),
            intent: facet("intent:"),
            components: components.isEmpty ? nil : components,
            analyzed_at: nil,
            analyzed_by: nil
        )
    }

    // ─── Scrolling build sheet ───────────────────────────────────────────────
    // The narrative spine — the record told as a story (hero → worth → proof →
    // photos), with the technical reference demoted below it. Not a ledger of
    // stacked sections; the build, top to bottom.
    // The identity drill, gated on REALITY: returns an action only when the
    // make+model+year triple exists (CohortTerminalView needs all three, and the
    // cohort node is only real then). Missing any → nil → chips render flat, never
    // a tappable-looking dead end (the cardinal no-fake-affordance rule).
    private func cohortDrillAction() -> (() -> Void)? {
        guard let v = vehicle,
              let mk = v.make, !mk.isEmpty,
              let md = v.model, !md.isEmpty,
              let yr = v.year else { return nil }
        return { cohortTarget = CohortDrill(make: mk, model: md, year: yr) }
    }

    @ViewBuilder private var mapContextSection: some View {
        if let context = mapContext {
            VStack(alignment: .leading, spacing: 6) {
                Label("Listed in \(context.zip)", systemImage: "map").font(.subheadline.weight(.semibold))
                if let make = context.make {
                    Text("\(context.makeVehicleCount) of \(context.cohortVehicleCount) captured vehicles here are \(make).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.nukeCard()
        }
    }

    @ViewBuilder private var mapSourceSection: some View {
        if let context = mapContext {
            VStack(alignment: .leading, spacing: 12) {
                Text("The auction behind this map point").font(.headline)
                if mapEvidenceLoading { ProgressView("Reading auction and discussion") }
                if mapEvidenceError {
                    sectionError("source auction") { Task { await loadMapEvidence() } }
                } else if !mapEvidenceLoading && mapAuctions.isEmpty {
                    Text("Auction details haven't been connected to this listing yet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(mapAuctions) { auction in
                    VStack(alignment: .leading, spacing: 8) {
                        if let seller = auction.seller_name, !seller.isEmpty {
                            LabeledContent("Seller") {
                                if let url = WebLink.url(auction.source_url),
                                   url.host?.lowercased().replacingOccurrences(of: "www.", with: "") == "bringatrailer.com" {
                                    NavigationLink(seller) {
                                        MarketSellerView(handle: seller)
                                    }
                                } else { Text(seller) }
                            }
                        }
                        if let raw = auction.auction_end_date, let date = AuctionLocationClock.day(raw) {
                            LabeledContent("Auction ended · UTC", value: AuctionLocationClock.label(date))
                        }
                        if let outcome = auction.outcome {
                            LabeledContent("Reported result", value: outcome.replacingOccurrences(of: "_", with: " ").capitalized)
                        }
                        if let bids = auction.total_bids, bids >= 0 {
                            LabeledContent("Bids", value: bids.formatted())
                        }
                    }.font(.subheadline)
                }
                ForEach(context.sourceURLs, id: \.self) { raw in
                    if let url = WebLink.url(raw) {
                        Link("\(sourceName(url)) listing", destination: url)
                            .font(.subheadline)
                    }
                }
                Text("The listing places the vehicle here at that time. Current location and the participants' locations are unknown.")
                    .font(.caption).foregroundStyle(.secondary)
            }.nukeCard()
            if !mapComments.isEmpty || mapDiscussionError {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Around this auction").font(.headline)
                    if mapDiscussionError {
                        sectionError("auction discussion") { Task { await loadMapEvidence() } }
                    } else {
                        let discussion = mapComments.filter { $0.comment_type != "bid" }
                        Text("\(discussion.count) comment records · \(sourceHandleCount) source handles in this sample")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Latest \(mapComments.count) captured interactions for these listings, including bids. Read the source for the full discussion.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.nukeCard()
            }
        }
    }

    private func sourceName(_ url: URL) -> String {
        switch url.host?.lowercased().replacingOccurrences(of: "www.", with: "") {
        case "bringatrailer.com": "Bring a Trailer"
        case "carsandbids.com": "Cars & Bids"
        default: url.host ?? "Source"
        }
    }

    private var sourceHandleCount: Int {
        Set(mapComments.compactMap { row -> String? in
            guard let handle = row.author_username?.trimmingCharacters(in: .whitespacesAndNewlines), !handle.isEmpty,
                  let key = AuctionLocationClock.sourceKey(row.source_url) else { return nil }
            // A handle identifies an account on one source, not a person across
            // platforms or someone resident in the vehicle's ZIP.
            return String(key.prefix { $0 != "/" }) + "|" + handle.lowercased()
        }).count
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if mapContext != nil {
                        loadState
                        if let raw = heroImage?.image_url, !raw.isEmpty {
                            CachedAsyncImage(url: NukeImage.thumb(raw, width: 600)) { image in
                                image.resizable().scaledToFill()
                            } placeholder: { Color(uiColor: .tertiarySystemFill).nukeShimmer() }
                            .frame(height: 190).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: NukeRadius.hero, style: .continuous))
                            .padding(.horizontal, NukeSpace.lg)
                        }
                        mapContextSection
                        VehicleWorkingConceptLinks(vehicleId: vehicleId, accountID: saveSession.viewerId)
                        mapSourceSection
                        photoStrip
                        NavigationLink {
                            VehicleDetailView(vehicleId: vehicleId, embedInNavigationStack: false)
                        } label: {
                            Label("Complete vehicle record", systemImage: "doc.text.magnifyingglass")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.nukeCard()
                        DisclosureGroup("Specifications") { specTable.id("specs") }
                            .padding(.horizontal, 16)
                    } else {
                        heroLayer
                        loadState
                        // History belongs to the vehicle's identity. Keep the barcode and its
                        // full calendar together, directly below the hero's price claim.
                        // Where the car stands on the market is the header's own form: live, time left, the bid and
                        // the venue's mark once (or the reader's auction form). Its measured items are rows of the
                        // record table below; there is no market card.
                        liveAuctionBanner.id("market")
                        // The cards from the price line down to the actors sit close together: one container, so
                        // their glass is sampled once and reads as one material.
                        GlassEffectContainer(spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                        priceHeadline
                        buildInstrument.id("history")
                        heroActionRow
                        if VehicleScreenRules.offersBuyerStep(isOwner: isOwner, onOffer: isOnOffer) {
                            VehicleBuyerNextStep(vehicleId: vehicleId).id("buyer")
                        }
                        VehicleWorkingConceptLinks(vehicleId: vehicleId, accountID: saveSession.viewerId)
                        // The seller heads the strip: a row on the page, so its bubble is real glass.
                        if let seller = market.seller {
                            VehicleSellerRow(seller: seller)
                                .padding(.horizontal, NukeSpace.lg)
                                .padding(.vertical, NukeSpace.sm)
                        }
                        profileHeaderBlock
                        // The organizations behind the vehicle (owner, consigner, shop), each a door to its measures.
                        // The seller and the venue the market block drew are not repeated here.
                        VehicleActorLinks(vehicleId: vehicleId, sellerShownElsewhere: true, venueShownElsewhere: marketVenue)
                            .id("actors")
                        }
                        }
                        .task(id: vehicleId) { await market.follow(vehicleId) }
                        // The first value is the load above; a later one is a live update the screen heard.
                        .task(id: marketRefreshKey) { await market.heard() }
                        .sheet(isPresented: $auctioneerShown) {
                            if let route = auctioneerRoute { NavigationStack { ActorProfileView(route: route) } }
                        }
                        .sheet(isPresented: $appearancesShown) { VehicleAppearanceList(rows: appearanceRows) }
                        // Comment compass — 2D map of auction comment sentiment
                        commentCompassSection
                        recordedEvents.id("events")
                        // Where it's been: the photo-GPS areas (vehicle_location_areas), the web header popup's read.
                        VehicleLocationSection(vehicleId: vehicleId).id("location")
                        valuationSection.id("worth")
                        saleHistorySection.id("sales")
                        beforeAfterSection
                        // What the listing's commenters wrote: the stored summary the web profile's card reads.
                        VehicleCommentSummarySection(vehicleId: vehicleId).id("comments")
                        // Money is never anonymous (owner rule; web #1001/#1007, source gate #1037:
                        // owner, uploader or contributor read it). The viewer is the database's
                        // verdict from vehicle_profile_read, never a client guess, and a missing
                        // read fails closed: no document, no ledger.
                        if let viewer = profile?.viewer, viewer != .anon {
                            // The legacy receipt curve conflates source totals with invested
                            // cash and can anchor an unknown acquisition date to a receipt.
                            // Keep record doors below; restore a curve only with a qualified
                            // money/clock contract. The valuation and sales readers stay above.
                            InvestmentProofView(vehicleId: vehicleId).id("proof")
                        }
                        if let viewer = profile?.viewer, viewer != .anon {
                            VehiclePrivatePhotosSection(vehicleId: vehicleId)
                        }
                        photoStrip.id("photos")
                        assetWindow.id("asset")
                        // Work and labor are the owner's sections. Anyone else sees them only when the car has a work
                        // order or an appraised segment to show (owner, 2026-12-04: on a car for sale they were
                        // "hard to understand in the vehicle state").
                        VehicleWorkSection(vehicleId: vehicleId, ownerContext: isOwner, followsMarketState: true).id("work")
                        // The labor appraisal, segment by segment: the web profile's reader and words (one reader, two renderers).
                        VehicleLaborAppraisalSection(vehicleId: vehicleId, hideUnlessAppraised: !isOwner).id("labor")
                        specTable.id("specs")
                        webCTA
                    }
                    Spacer(minLength: 0)
                }
                // Every card on this screen is Liquid Glass (owner, 2026-12-04): nukeSurface reads this.
                .environment(\.nukeSurfaceStyle, .glass)
            }
            .background(pageBackground.ignoresSafeArea())
            .coordinateSpace(name: "vdscroll")
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                return geometry.contentOffset.y + geometry.contentInsets.top
            } action: { old, new in
                scrollY = -max(0, new)
                updateNavigationChrome(from: old, to: new)
            }
            .onScrollPhaseChange { old, phase in
                scrollPhase = phase
                if phase == .interacting, old != .interacting { headerScroll.beginGesture() }
                if phase == .idle { headerScroll.endGesture() }
            }
            .modifier(VehicleStableScrollViewport(enabled: mapContext == nil, navigationHidden: headerScroll.isHidden))
            .onChange(of: voiceOverEnabled) { _, enabled in
                if enabled { headerScroll.reveal() }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { galleryPlace.viewportHeight = $0 }
            .onChange(of: galleryColumnCount) { _, columns in
                if let anchor = galleryAnchor { holdGalleryAnchor(anchor, columns: columns, proxy: proxy) }
                if !galleryPinchActive { galleryAnchor = nil }
            }
            .onChange(of: galleryPinchActive) { _, active in
                // GestureState also resets when another recognizer wins or the
                // app is interrupted; cancellation need not call onEnded.
                if !active {
                    galleryGestureStart = nil
                    galleryAnchor = nil
                }
            }
            .onChange(of: viewerPhotoID) { old, new in
                // While the viewer pages, keep the cell of the photo it shows on screen behind it, so closing
                // has a cell to land on. The opening tap itself moves nothing.
                guard old != nil, let new, let index = images.firstIndex(where: { $0.id == new }),
                      let target = VehicleGalleryGeometry.scrollTarget(index: index, ids: images.map(\.id), columns: galleryColumnCount)
                else { return }
                proxy.scrollTo(target, anchor: .center)
            }
            // Identity chip → the vehicle's market cohort, PUSHED (native back
            // chevron) so it's part of the navigable system, not a dead-end sheet.
            .navigationDestination(item: $cohortTarget) { c in
                CohortTerminalView(make: c.make, model: c.model, year: c.year)
            }
            .navigationDestination(item: $workLaborRoute) { route in
                VehicleWorkLaborDetail(vehicleId: vehicleId, vehicleTitle: vehicle?.title,
                                       accountAtOpen: route.accountAtOpen)
            }
            #if DEBUG
            // Screenshot loop only: NUKE_DEBUG_SCROLL_TO=worth|proof|asset|specs lands
            // the capture on a below-fold section deterministically (cliclick drag
            // can't drive this ScrollView). Never ships behavior — DEBUG-gated.
            .onChange(of: loaded) { _, done in
                guard done else { return }
                // Force the native compact title for deterministic capture.
                if ProcessInfo.processInfo.environment["NUKE_DEBUG_COLLAPSED"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        scrollY = -300
                    }
                }
                if let target = debugScrollTarget {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {  // let async sections fetch first
                        withAnimation { proxy.scrollTo(target, anchor: .top) }
                    }
                }
                // Screenshot loop: auto-push the cohort to verify the back chevron.
                if ProcessInfo.processInfo.environment["NUKE_DEBUG_PUSH_COHORT"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { cohortDrillAction()?() }
                }
                // Auto-open the calendar day-drill on the richest day — verify it renders + fetches.
                if ProcessInfo.processInfo.environment["NUKE_DEBUG_DAYDRILL"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                        dayDrill = days.max { ($0.photos + $0.work) < ($1.photos + $1.work) }
                    }
                }
            }
            #endif
        }
        .onAppear { profileContentVisible = true }
        .onDisappear { profileContentVisible = false }
    }

    #if DEBUG
    private var debugScrollTarget: String? {
        ProcessInfo.processInfo.environment["NUKE_DEBUG_SCROLL_TO"]
    }
    #endif

    // Page background — the grouped grey that makes the data sections read as stock
    // inset cards (the Settings / Photos-info idiom) instead of flat text on white.
    // Hero, barcode and the photo grid keep their full-bleed; only the cards float.
    private var pageBackground: Color { Color(.systemGroupedBackground) }

    // The hero keeps a stable layout height while scrolling. Resizing it from its own
    // scroll offset caused feedback between content geometry and the pinned header.
    @ViewBuilder private var heroLayer: some View {
        BuildStoryHero(
            pages: heroPages.compactMap { img in img.image_url.map { BuildStoryHero.Page(id: img.id.uuidString, url: $0) } },
            year: vehicle?.year, make: vehicle?.make,
            model: vehicle?.model, trim: vehicle?.trim,
            // The title from the document's identity tokens (normalized model, series, trim, a high-signal
            // transmission), the web's getVehicleIdentityTokens; the row's fields only before the read lands.
            identityTokens: profile?.masthead.map { VehicleIdentity.tokens($0.identity_source).all },
            makeLettering: heroMakeLettering,
            titleTokenDoors: titleTokenDoors,
            onTitleToken: { token in titleTokenDrill = TokenDrill(dimension: token.dimension, title: token.text) },
            takenAt: heroImage?.isImported == true ? nil : heroImage?.taken_at,
            loaded: loaded,
            onOpenPhoto: { i in openHeroPhoto(i) },
            onDrillCohort: cohortDrillAction()
        )
        // A title word opens its token's line items: the sheet the table's row opened before the title's
        // values stopped being repeated there.
        .sheet(item: $titleTokenDrill) { d in
            TokenItemsSheet(vehicleId: vehicleId, drill: d, carried: profile?.masthead?.tokenItems[d.dimension] ?? [])
        }
        // What the artwork reader selected for this car's make, for the title: a dated mark is drawn only when
        // it has a source and its years cover the car's year (VehicleEraMarks).
        .task(id: heroMarkKey) {
            heroArtwork = nil
            heroArtworkKey = nil
            let key = heroMarkKey
            let read: IdentityArtworkRead? = try? await SupabaseService.client
                .rpc("vehicle_identity_artwork", params: ["p_vehicle_id": vehicleId]).execute().value
            guard !Task.isCancelled else { return }
            heroArtwork = read
            heroArtworkKey = key
        }
    }

    private var heroMarkKey: String { "\(vehicleId)|\(vehicle?.make ?? "")|\(vehicle?.year.map(String.init) ?? "")" }

    /// nil until the artwork reader has answered for this car; the make is its name until then.
    private var heroMakeLettering: VehicleEraLettering? {
        guard let make = NukeDisplay.text(vehicle?.make), heroArtworkKey == heroMarkKey else { return nil }
        return VehicleEraMarks.makeLettering(make: make, year: vehicle?.year,
                                             candidates: VehicleEraMarks.candidates(marks: [], artwork: heroArtwork))
    }

    // ─── Hero — sized render thumb (NOT the raw original), tap → full gallery.
    // The hero is a 240pt strip, not a full-screen view, so it must NOT load the
    // raw object url: measured, that was a 2.9 MB decode on the main thread per
    // appear. width=1000 keeps it crisp full-bleed at ~60 KB. Full-res lives
    // only in the full-screen gallery (tap the hero to get there).
    /// The hero's backing image ROW (not just a url) so the lead can drill into
    /// the data that made it — its analysis cascade — and carry its date (decay).
    /// Single source of truth for the hero: image AND date badge read from this so
    /// they can never disagree.
    ///
    /// The lead is the TRUCK, not a document. Two failures produced a data-plate hero:
    /// (1) is_primary is drift-prone (pipeline resets it to a stale frame), so it's not
    /// used; (2) "latest by taken_at" sounds right but taken_at is sparse EXIF — recent
    /// June photos have none, so a deliberately-shot VIN plate with a 2026-02-01 EXIF
    /// kept winning. Fix: a document/plate is acquisition evidence, never the title card
    /// (drop the `documentation` category); lead with the latest EXTERIOR_BODY shot (the
    /// build's current face); recency falls back to created_at so sparse EXIF can't skew it.
    private var heroImage: VehicleGalleryImage? {
        VehicleGalleryImage.chooseHero(cover: coverRow, candidates: heroCandidates, gallery: images)
    }

    /// The hero's pages: the lead photo, then the rest of the first gallery page, so the title
    /// card swipes straight through the photos. Capped so the pager stays light.
    private var heroPages: [VehicleGalleryImage] {
        var out: [VehicleGalleryImage] = []
        let lead = heroImage
        if let lead, NukeDisplay.text(lead.image_url) != nil { out.append(lead) }
        for img in images where out.count < 12 {
            if img.id == lead?.id || NukeDisplay.text(img.image_url) == nil { continue }
            out.append(img)
        }
        return out
    }

    /// A hero tap opens the gallery at that photo (the gallery's own "Analysis" action is the way
    /// to the analysis). A lead that is not in the loaded gallery opens the plain viewer.
    private func openHeroPhoto(_ i: Int) {
        let pages = heroPages
        guard pages.indices.contains(i) else { galleryOpen = true; return }
        if let at = images.firstIndex(where: { $0.id == pages[i].id }) {
            viewerStart = GalleryStart(index: at)
        } else {
            galleryOpen = true
        }
    }

    /// Dedicated lead-image candidates: the gallery is paged taken_at-DESC, and the
    /// latest real exterior PHOTO can sit past page 1 (renderings/receipts that vision
    /// miscategorized as exterior_body carry newer dates). Fetch the exterior_body set
    /// once, with its vision reasoning, and let `heroImage` choose photo-over-art.
    @State private var heroCandidates: [VehicleGalleryImage] = []
    /// The record's cover as a gallery row this viewer may read (nil when it is gated, or when
    /// no row carries that URL). Fetched on its own: it can sit past the gallery's first page.
    @State private var coverRow: VehicleGalleryImage?
    private func loadCover() async {
        guard let cover = vehicle?.primary_image_url?.trimmingCharacters(in: .whitespaces), !cover.isEmpty else {
            coverRow = nil; return
        }
        do {
            let rows = try await VehicleImageLoader.cover(vehicleId: vehicleId, url: cover)
            coverRow = rows.first { !$0.excludedFromHero }
            if coverRow == nil {
                // Imported listing covers need not share the scalar cover's thumbnail URL.
                // An explicitly selected, viewer-permitted gallery row is distinct from
                // taking an arbitrary unclassified frame from gallery pagination.
                let selected = try await VehicleImageLoader.primary(vehicleId: vehicleId)
                coverRow = selected.first { !$0.excludedFromHero }
            }
        } catch {
            NSLog("NukeCapture cover row fetch failed: %@", String(describing: error))
        }
    }
    private func loadHero() async {
        do {
            heroCandidates = try await VehicleImageLoader.heroCandidates(vehicleId: vehicleId)
        } catch {
            NSLog("NukeCapture hero candidates fetch failed: %@", String(describing: error))
        }
    }


    // ─── Load state — only while the header is absent (the title now lives in
    // the hero title card, so this carries just loading/error).
    @ViewBuilder private var loadState: some View {
        if vehicle == nil {
            Group {
                if let loadError {
                    // The page spine failed — one Try again recovers header+gallery+ASSET.
                    VStack(spacing: NukeSpace.md) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.largeTitle).foregroundStyle(.secondary)
                        Text(loadError == "Vehicle not found" ? "We couldn't find this car" : "We couldn't load this car")
                            .font(.nukeHeadline)
                        Text("Check your connection, then try again.")
                            .font(.nukeDetail).foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }
                            .buttonStyle(NukePrimaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(NukeSpace.xl)
                } else {
                    // The photo area above already shimmers; these bars stand in for the title and facts.
                    VStack(alignment: .leading, spacing: NukeSpace.md) {
                        NukeSkeletonBlock(height: 22).frame(maxWidth: 260)
                        NukeSkeletonBlock(height: 14).frame(maxWidth: 180)
                        NukeSkeletonBlock(height: 90, radius: NukeRadius.card)
                    }
                    .padding(NukeSpace.lg)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loading this car")
                }
            }
        }
    }

    // ─── ASSET window — the viewer's real relationship to this vehicle.
    // His ownership/provenance: is it his, what role, title-verified, since
    // when. Sourced from vehicle_user_permissions + ownership_verifications
    // (the same tables the web reads). Renders ONLY when an active permission
    // exists for the signed-in viewer — a vehicle that isn't his shows nothing
    // here, never a false ownership claim (tenet 5 / C0). The title-verified
    // rung lights ONLY on an approved verification; expired/pending read
    // honestly. Each row is a flat record line, structure not color.
    @ViewBuilder private var assetWindow: some View {
        if let rel = relationship {
            VStack(alignment: .leading, spacing: 0) {
                Text("Your link to this car")
                    .font(.nukeCardTitle)
                    .padding(.bottom, NukeSpace.xs)

                // Role — his relationship to the asset (owner / co-owner / …).
                LabeledContent {
                    Text(rel.role.replacingOccurrences(of: "_", with: " ").capitalized)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(.primary)
                } label: {
                    Text("Your role").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
                Divider()

                // Title-verified rung — honest about the verification state.
                LabeledContent {
                    if rel.titleVerified {
                        Label("Title-verified", systemImage: "checkmark.seal.fill")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.green)
                    } else if let vs = rel.verificationStatus {
                        // A verification exists but isn't approved — say so.
                        Text("Title \(vs)")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not title-verified")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Text("Verification").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)

                // Since when — granted_at (verified date when present).
                if let since = rel.verifiedAt ?? rel.since {
                    Divider()
                    LabeledContent {
                        Text(since)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.primary)
                    } label: {
                        Text(rel.verifiedAt != nil ? "Verified" : "Since")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 5)
                }
            }
            .nukeCard()
        }
    }

    // ─── The header document — vehicle_profile_read rendered through the kit's shapes
    // (ProfileDocument.swift / ProfileStripView.swift): the strip of recorded facts, each with
    // its source and clock, closed by its coverage sentence. The headline price leads the first
    // screen instead (priceHeadline), so it is stated once.
    @ViewBuilder private var profileHeaderBlock: some View {
        // The auction's rows are rows of the record table and of nothing else: they draw when the profile read
        // has landed, inside its table, and there is no card of their own before that.
        if let read = profile {
            ProfileHeaderBlock(vehicleId: vehicleId, read: read,
                               extraRows: detailsFolded && !foldedSpecs.isEmpty
                                   ? AnyView(ForEach(foldedSpecs) { specRow($0) }) : nil,
                               auctionRows: auctionRows,
                               // The hero's title words that open their own line items: the table does not
                               // repeat a value that has its door up there.
                               titleTokens: heroTitleTokens.filter { titleTokenDoors.contains($0.dimension) })
        } else if profileError {
            sectionError("the record header") { Task { await loadProfileRead() } }
        }
    }

    /// The headline price on the first screen, off while a live auction's banner or the market block owns the
    /// number (the web's priceOwnedByLiveStack).
    @ViewBuilder private var priceHeadline: some View {
        if let m = profile?.masthead, let price = m.price, pulse?.is_live != true, !marketLive {
            VehiclePriceHeadline(vehicleId: vehicleId, masthead: m, price: price)
            // The headline's sold form: where that sale sat among like sales, and the same rank today.
            VehicleSaleVerdictBlock(vehicleId: vehicleId, headlinePrice: price.value.number,
                                    recordedSaleHeadline: price.source.method == "sold")
                .id(vehicleId)
        }
    }

    /// Fields the read evaluates, so the spec table states each datum once. The read decides them
    /// all once it loads, including a refused odometer ("a reading without a source is a guess, and
    /// a guess is not shown"), so none of them may come back through the older spec reader.
    private var stripOwnedFields: Set<String> { Self.ownedSpecFields(read: profile) }

    static func ownedSpecFields(read: ProfileRead?) -> Set<String> {
        guard let profile = read else { return [] }
        var fields: Set<String> = ["body_style", "engine_size", "transmission", "drivetrain", "mileage"]
        let dimensions = (profile.strip?.facets.map(\.dimension) ?? [])
            + (profile.strip?.gaps.map(\.dimension) ?? [])
            + ProfileHeaderBlock.identityTokens(read: profile)
        for dimension in dimensions {
            fields.insert(ProfileHeaderBlock.field(for: dimension) ?? dimension)
            switch dimension {
            case "paint", "color", "exterior_color": fields.formUnion(["paint", "color", "exterior_color"])
            case "engine", "engine_type", "engine_size": fields.formUnion(["engine", "engine_type", "engine_size"])
            default: break
            }
        }
        if let description = profile.description, !description.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fields.insert("description")
        }
        return fields
    }

    private var stripOwnsLocation: Bool { profile != nil }

    /// Spec rows that actually carry a value. A spec the record has no value for is hidden, not
    /// shown as "Unknown"; it still appears below as something to help fill in.
    private var filledSpecs: [VehicleSpec] {
        specsOutsideStrip.filter {
            NukeDisplay.text($0.value) != nil || NukeDisplay.text($0.reported_value) != nil || $0.reported_conflict == true
        }
    }

    private var specsOutsideStrip: [VehicleSpec] {
        specs.filter { !stripOwnedFields.contains($0.field) }
    }

    /// The record rows the configuration table has no token for (VIN, colours and the like) are drawn inside
    /// that table, once, whenever the table draws. The separate "The details" card repeated its neighbours.
    /// The map's compact sheet draws no configuration table, so nothing folds there.
    private var detailsFolded: Bool {
        mapContext == nil && (profile.map(ProfileHeaderBlock.drawsStripCard(read:)) ?? false)
    }
    private var foldedSpecs: [VehicleSpec] { filledSpecs.filter { $0.field != "description" } }
    /// What is left for the card at the foot: every filled row when there is no table to fold into, else only
    /// a long description the profile reader did not carry.
    private var footSpecs: [VehicleSpec] {
        detailsFolded ? filledSpecs.filter { $0.field == "description" } : filledSpecs
    }

    /// A live strip is already drawn above the market block (the owner's own listing, or the arbitrated pulse).
    private var liveStripShown: Bool { liveListing?.isLive == true || pulse?.is_live == true }
    /// The car is on offer: an open lot, or it was opened from a listing.
    private var isOnOffer: Bool { marketLive || liveStripShown || listingContext }

    /// The header's document, one request, viewer-scoped by the read itself.
    private func loadProfileRead() async {
        profileError = false
        do {
            let read: ProfileRead? = try await SupabaseService.client
                .rpc("vehicle_profile_read", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
            profile = read
        } catch {
            profileError = true
            NSLog("NukeCapture profile read failed: %@", String(describing: error))
        }
    }

    // ─── Spec table — driven by get_vehicle_specs, which marks each value a FACT
    // (rooted: a real atom — a source photo, a field-keyed observation, or real
    // extraction evidence backs it) or a FACADE (a bare column carrying only a
    // source LABEL, e.g. a color copied off a comp's BaT listing, with nothing
    // beneath it). Facts render in ink and DRILL to their source; facades render
    // dimmed and "unverified" and never pretend to be fact. The root-system
    // contract, on the surface. Long-press any value to copy it.
    @ViewBuilder private var specTable: some View {
        if !footSpecs.isEmpty || (locationRow != nil && !stripOwnsLocation)
            || (SupabaseService.currentUserId != nil && !needsToFill.isEmpty && !specsOutsideStrip.isEmpty) {
            VStack(alignment: .leading, spacing: 0) {
                // No "The details" heading: with the configuration table drawn, its rows live there.
                VStack(spacing: 0) {
                    // Rows the strip already states (body, engine, transmission, drivetrain,
                    // odometer, location) are its to show; the table carries the rest.
                    ForEach(footSpecs) { spec in
                        if spec.field == "description" { legacyDescription(spec) }
                        else { specRow(spec) }
                    }
                    if let loc = locationRow, !stripOwnsLocation { plainRow("Location", loc) }
                }

                // WHAT THIS NEEDS — the unverified specs are the gaps; a signed-in
                // user fills them (the contribution rung of engagement). Data-driven:
                // the spec RPC decides fact-vs-facade, not a hardcoded "what matters".
                if SupabaseService.currentUserId != nil, !needsToFill.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Know something about this car? Tap to add it.")
                            .font(.subheadline.weight(.semibold))
                        FlowChips(items: needsToFill.map(\.label))
                            { idx in contributeField = needsToFill[idx]; contributeText = "" }
                    }
                    .padding(.top, footSpecs.isEmpty ? 0 : 14)
                }
            }
            .nukeCard()
            // Sheet on THIS subview (not the top-level view) — avoids stacking a 3rd
            // .sheet on the view that already hosts provenance + comments.
            .sheet(item: $contributeField) { spec in contributeSheet(spec) }
        } else if specsError {
            sectionError("specifications") { Task { await loadSpecs() } }
        }
    }

    /// The record's gaps = unverified specs not just submitted (optimistic).
    private var needsToFill: [VehicleSpec] {
        specs.filter { !$0.rooted && !contributed.contains($0.field) }
    }

    @ViewBuilder private func contributeSheet(_ spec: VehicleSpec) -> some View {
        NavigationStack {
            Form {
                Section {
                    TextField(spec.label, text: $contributeText)
                        .autocorrectionDisabled()
                } header: {
                    Text("What's the \(spec.label.lowercased())?")
                } footer: {
                    Text("We save this as coming from you. It gets reviewed and never quietly replaces what's already here.")
                }
            }
            .navigationTitle("Add \(spec.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { contributeField = nil } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Submit") { Task { await contributeSpec(spec) } }
                        .disabled(contributing || contributeText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.height(220)])
    }

    private func contributeSpec(_ spec: VehicleSpec) async {
        let value = contributeText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        contributing = true
        defer { contributing = false }
        struct P: Encodable {
            let p_kind = "specification"; let p_target_type = "vehicle"
            let p_target_id: String; let p_payload: [String: String]
        }
        do {
            _ = try await SupabaseService.client
                .rpc("record_interaction",
                     params: P(p_target_id: vehicleId, p_payload: ["field": spec.field, "value": value]))
                .execute()
            contributed.insert(spec.field)   // optimistic — drops the chip
            contributeField = nil
        } catch {
            NSLog("NukeCapture contribute spec failed: %@", String(describing: error))
        }
    }

    private var locationRow: String? { vehicle.flatMap { location($0) } }

    /// A compact, honest "this section didn't load" row with a retry — for the
    /// stacked enrichment sections on the vehicle page, where a full-screen
    /// ContentUnavailableView would be too heavy. Never let a failed section read
    /// as a silently-absent one (Worklight).
    @ViewBuilder private func sectionError(_ what: String, retry: @escaping () -> Void) -> some View {
        HStack(spacing: NukeSpace.sm) {
            Label("Couldn't load \(what)", systemImage: "wifi.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Try again", action: retry)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: NukeSize.minTap)
        }
        .padding(.horizontal, NukeSpace.lg)
    }

    // ─── Market estimate — the comp-based model value with its BASIS on the
    // surface (the pencil microline), never a bare number. Labeled "est" because
    // it's modeled, not a fact; flagged stale when the run is old; renders nothing
    // when the asset was never modeled (honest blank, not a facade).
    // Worth as a BRACKET (low · mid · high) + basis, through the shared component —
    // never a bare scalar posing as a price. Renders nothing without a value.
    /// The web's owner rule (VehicleBriefing.tsx marketDefends): an estimate is defended only
    /// against a market event, a typed price (sold, bid or ask) or a live listing. A car that is
    /// not listed, such as an owner's build, has neither, so it shows no estimate to anyone. The
    /// typed price comes from the same read the header renders; the live listing from the pulse.
    private var marketDefendsEstimate: Bool {
        guard let read = profile else { return false }          // no document, nothing defended
        let priced = read.masthead?.price != nil
        let listed = pulse?.is_live == true
        return priced || listed
    }

    @ViewBuilder private var commentCompassSection: some View {
        if let intel = commentIntel?.comment_intel {
            let themes = CommentCompass.themesFromIntel(
                insights: (intel.expert_insights ?? []).map(\.text),
                concerns: (intel.community_concerns ?? []).map(\.text),
                quotes: (intel.key_quotes ?? []).map(\.text),
                priceSentiment: intel.price_sentiment?.overall ?? intel.price_sentiment?.community_view
            )
            if !themes.isEmpty {
                CommentCompass(themes: themes, commentCount: intel.comment_count ?? 0)
                    .padding(.horizontal, 16)
            }
        } else if commentIntelError {
            sectionError("community analysis") { Task { await loadCommentIntel() } }
        }
    }

    @ViewBuilder private var valuationSection: some View {
        if marketDefendsEstimate, let v = valuation, let val = v.value, val > 0 {
            WorthBracketView(valuation: v, make: vehicle?.make, model: vehicle?.model,
                             year: vehicle?.year, excludeId: vehicleId)
                .nukeCard()
        } else if marketDefendsEstimate, valuationError {
            sectionError("the estimate") { Task { await loadValuation() } }
        }
    }

    private func money0(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

    /// One spec row — now the shared rooted-atom primitive. A rooted fact is
    /// ATTRIBUTED (sourced to a real observation, drillable to it); an unrooted
    /// value is a FACADE (dim, "unverified", refuses the tap). Same grammar every
    /// value in the app will speak. (rooted→.proven later, once the spec RPC can
    /// tell owner-confirmed from merely-sourced.)
    @ViewBuilder private func specRow(_ s: VehicleSpec) -> some View {
        RootedValueView(
            label: s.label,
            value: s.value ?? s.reported_value ?? (s.reported_conflict == true ? "Conflicting reports" : "Unknown"),
            status: s.reported_conflict == true ? .conflicting : (s.rooted || s.reported_value != nil ? .attributed : .facade),
            decay: s.reported_conflict == true ? "reports disagree · not resolved" : (s.reported_value != nil ? "reported · not verified" : nil),
            onDrill: s.rooted || s.reported_value != nil || s.reported_conflict == true
                ? { provenanceDrill = SpecDrill(label: s.label, value: s.value ?? s.reported_value ?? "Unknown", field: s.field) }
                : nil
        )
        Divider()
    }

    /// Long testimony is a readable passage, never a right-aligned value cell.
    /// The legacy reader's attribution and drillability stay attached to it.
    private func legacyDescription(_ spec: VehicleSpec) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(spec.label).font(.subheadline.weight(.semibold))
            Text(spec.value ?? spec.reported_value ?? "Unknown")
                .font(.body)
                .foregroundStyle(spec.rooted || spec.reported_value != nil ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if spec.reported_conflict == true {
                Text("Reports disagree · not resolved").font(.caption).foregroundStyle(.secondary)
            } else if spec.reported_value != nil {
                Text("Reported · not verified").font(.caption).foregroundStyle(.secondary)
            } else if !spec.rooted {
                Text("Unverified record description").font(.caption).foregroundStyle(.secondary)
            }
            if let source = spec.inline_source, !source.isEmpty {
                Text(source).font(.caption).foregroundStyle(.secondary)
            }
            if spec.rooted || spec.reported_value != nil || spec.reported_conflict == true {
                Button {
                    provenanceDrill = SpecDrill(label: spec.label, value: spec.value ?? spec.reported_value ?? "Unknown", field: spec.field)
                } label: {
                    Label("Description source", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.glass)
            }
        }
        .padding(.vertical, NukeSpace.md)
    }

    @ViewBuilder private func plainRow(_ label: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).font(.subheadline)
                .foregroundStyle(.primary).multilineTextAlignment(.trailing)
        } label: {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
    }

    /// Share = the build STORY as a card, not just a link. Composes hero + title +
    /// worth + a photo strip into a shareable image and presents it alongside the
    /// URL. Presented imperatively (UIActivityViewController) to avoid stacking a
    /// second SwiftUI .sheet on this view (it already hosts the provenance sheet).
    @ViewBuilder private var shareButton: some View {
        Button { shareRecord() } label: {
            if renderingShare { ProgressView() }
            else { Label("Share", systemImage: "square.and.arrow.up") }
        }
        .accessibilityLabel("Share")
        .accessibilityIdentifier("vehicle.share")
        .disabled(renderingShare)
    }

    @ViewBuilder private var saveButton: some View {
        if let vehicle, vehicle.id != savedVehicleBeingViewed, vehicle.is_public == true,
           vehicle.id == UUID(uuidString: vehicleId), vehicle.deleted_at == nil, vehicle.merged_into_vehicle_id == nil {
            Button("Save to collection", systemImage: "bookmark") {
                saveSelection.select(vehicle.id, title: vehicle.title, viewer: saveSession.viewerId,
                                     host: profileSaveHost)
            }
            .accessibilityIdentifier("vehicle.save")
        }
    }

    /// Compose the shareable card (image + the nuke.ag URL) and present the sheet.
    /// Fired by the nav-bar share button.
    private func shareRecord() {
        guard !renderingShare else { return }
        Task {
            renderingShare = true
            let card = await buildShareCard()
            renderingShare = false
            var items: [Any] = []
            if let card { items.append(card) }
            if let url = URL(string: "https://nuke.ag/vehicle/\(vehicleId)") { items.append(url) }
            presentShare(items)
        }
    }

    /// Pre-decode the hero + up to 3 strip photos (ImageRenderer won't await async
    /// loads), then render the card. Returns nil → caller shares the URL alone.
    @MainActor private func buildShareCard() async -> UIImage? {
        // Match the on-screen hero (latest frame), not the drift-prone primary_image_url,
        // so the shared card shows the build's current state.
        let heroURL = NukeImage.thumb(heroImage?.image_url, width: 1200)
        let hero = heroURL == nil ? nil : await RemoteImageCache.shared.image(heroURL!)
        var strip: [UIImage] = []
        for img in images where strip.count < 3 {
            if let u = NukeImage.thumb(img.image_url, width: 500),
               let d = await RemoteImageCache.shared.image(u) { strip.append(d) }
        }
        guard hero != nil || !strip.isEmpty else { return nil }   // nothing to show → URL only
        // The card carries a worth line only when the screen would (the market defends it).
        return renderShareCard(hero: hero, title: vehicle?.title ?? "", valuation: marketDefendsEstimate ? valuation : nil,
                               strip: strip, days: days, vehicleId: vehicleId)
    }

    private func presentShare(_ items: [Any]) {
        guard !items.isEmpty,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.keyWindow?.rootViewController else { return }
        let avc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        avc.popoverPresentationController?.sourceView = root.view   // iPad anchor
        avc.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.midX,
                                                               y: root.view.bounds.midY,
                                                               width: 0, height: 0)
        (root.presentedViewController ?? root).present(avc, animated: true)
    }

    /// Full-screen gallery list: every loaded photo, or the hero alone as a
    /// fallback so tapping the hero never opens an empty gallery.
    private var galleryURLs: [String] {
        let urls = images.compactMap { $0.image_url }
        if !urls.isEmpty { return urls }
        if let primary = heroImage?.image_url { return [primary] }
        return []
    }

    private func location(_ v: VehicleHeaderRow) -> String? {
        let parts = [v.city, v.state].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // ─── Photos — a CONTINUOUS grid, not a strip + "view all" dead-end. The full
    // set streams in as you scroll (loadGalleryPage fires off the tail cell), so
    // there's no cap and nowhere to "go". Each cell taps into ITS analysis (vision
    // atoms + provenance) — the image is a window into the data that made it.
    @State private var galleryColumnCount = 3
    @GestureState private var galleryPinchActive = false
    @State private var galleryGestureStart: Int?
    /// The photo a change of density keeps in place, and how far down the viewport it sits.
    @State private var galleryAnchor: GalleryAnchor?
    @State private var galleryWidth: CGFloat = 0
    @State private var galleryPlace = VehicleGalleryPlace()
    @Namespace private var galleryZoom
    /// The photo the viewer is showing, when it was opened from the grid: the cell it closes back onto.
    @State private var viewerPhotoID: UUID?
    @Environment(\.displayScale) private var displayScale
    private let galleryDensitySteps = VehicleGalleryDensity.steps

    /// What a change of density keeps: a photo, the height of the scroll view the fingers were at, and how far
    /// down that photo's row they were.
    private struct GalleryAnchor: Equatable {
        let index: Int
        let height: CGFloat
        let within: CGFloat
    }

    private var galleryPitch: CGFloat {
        VehicleGalleryGeometry.cellSide(width: galleryWidth, columns: galleryColumnCount, scale: displayScale) + VehicleGalleryGeometry.gap
    }

    /// The photo under a point of the photo section, read from the rows as they are laid out.
    private func galleryAnchor(atSectionPoint point: CGPoint) -> GalleryAnchor? {
        galleryAnchor(height: galleryPlace.minY + point.y, x: point.x)
    }

    private func galleryAnchor(height: CGFloat, x: CGFloat) -> GalleryAnchor? {
        let pitch = galleryPitch
        guard galleryWidth > 0, pitch > 0, let row = galleryPlace.row(at: height, pitch: pitch),
              let photos = galleryRows.first(where: { $0.id == row.id })?.photos else { return nil }
        let column = VehicleGalleryGeometry.index(at: CGPoint(x: x, y: 0), width: galleryWidth, columns: galleryColumnCount,
                                                  scale: displayScale, count: photos.count) ?? 0
        return GalleryAnchor(index: photos.lowerBound + column, height: height,
                             within: min(max((height - row.minY) / pitch, 0), 1))
    }

    /// The Library's logarithmic density steps: spread for larger photos, pinch for more photos. The photo
    /// under the fingers when the pinch began stays at the fingers' height as the grid reflows.
    private var galleryDensityPinch: some Gesture {
        MagnifyGesture()
            .updating($galleryPinchActive) { _, active, _ in active = true }
            .onChanged { value in
                if galleryGestureStart == nil {
                    galleryGestureStart = galleryColumnCount
                    galleryAnchor = galleryAnchor(atSectionPoint: value.startLocation)
                }
                let next = VehicleGalleryDensity.columns(
                    start: galleryGestureStart ?? galleryColumnCount, magnification: value.magnification
                )
                if next != galleryColumnCount {
                    withAnimation(.snappy(duration: 0.28)) { galleryColumnCount = next }
                }
            }
            .onEnded { _ in
                galleryGestureStart = nil
                galleryAnchor = nil
            }
    }

    /// The menu's change keeps the first whole row in view where it is.
    private func setGalleryDensity(_ count: Int) {
        guard count != galleryColumnCount else { return }
        let top = galleryPlace.rowMinY.values.filter { $0 >= 0 }.min() ?? galleryPlace.rowMinY.values.min()
        galleryAnchor = top.flatMap { galleryAnchor(height: $0, x: 0) }
        withAnimation(.snappy(duration: 0.28)) { galleryColumnCount = count }
    }

    /// After the density changed: send the scroll view to the row that now holds the anchored photo, then read
    /// where that row landed and correct, until the photo is back at the height the fingers were at.
    private func holdGalleryAnchor(_ anchor: GalleryAnchor, columns: Int, proxy: ScrollViewProxy) {
        guard let target = VehicleGalleryGeometry.scrollTarget(index: anchor.index, ids: images.map(\.id), columns: columns) else { return }
        let pitch = galleryPitch
        var landing = VehicleGalleryLanding(wanted: anchor.height - anchor.within * pitch, rowHeight: pitch - VehicleGalleryGeometry.gap,
                                            viewportHeight: galleryPlace.viewportHeight)
        var fraction = landing.first
        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: fraction))
        Task { @MainActor in
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(50))
                guard galleryColumnCount == columns else { return }
                if let at = galleryPlace.rowMinY[target] {
                    guard let next = landing.next(after: fraction, landed: at) else { return }
                    fraction = next
                }
                proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: fraction))
            }
        }
    }

    /// One row of the grid: an id the scroll view can be sent to, and the photos in it.
    private struct GalleryRow: Identifiable {
        let id: String
        let photos: Range<Int>
    }

    private var galleryRows: [GalleryRow] {
        VehicleGalleryGeometry.rows(count: images.count, columns: galleryColumnCount).map {
            GalleryRow(id: VehicleGalleryGeometry.rowID(images[$0.lowerBound].id), photos: $0)
        }
    }

    // ─── The build in two frames — earliest vs latest by capture date. Honest
    // bookends only; suppressed unless two distinct dated frames exist.
    // LIVE AUCTION — the BaT-style living instrument, driven by the server-arbitrated
    // vehicle_pulse. Shows ONLY when the arbiter reports a live auction (never faked); a
    // pulsing LIVE dot, the current bid, and a countdown derived client-side from ends_at
    // (TimelineView ticks it each second, always red, d/h/m/s). A real new bid chimes (applyPulse).
    @ViewBuilder private var liveAuctionBanner: some View {
        if let listing = liveListing, listing.isLive {
            // Owner live card: countdown from auction_events, fresh counts, possible buyers.
            // Replaces the pulse-only banner so each fact appears once on this page.
            // Not a button: this is already the page. NukeLiveStrip with the owner-only buyer lists.
            NukeLiveStrip(listing: listing, showsBuyers: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .overlay(alignment: .bottom) { Divider() }
        } else if let p = pulse, p.is_live {
            // The arbitrated pulse: its bid and end, with the venue's mark once when the market read knows it.
            VehicleLiveStateStrip(bidText: VehicleLiveBanner.bid(p.headline_amount),
                                  bidKnown: NukeDisplay.money(p.headline_amount) != nil,
                                  bidLabel: (p.headline_label ?? "Current Bid").lowercased(),
                                  ends: p.endsAtDate, venueName: market.venueName)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .overlay(alignment: .bottom) { Divider() }
        } else if let lot = market.lot {
            // An open lot the live board holds and the pulse has not arbitrated: the same banner form.
            // The card's own words for a lot with no bid recorded (ExplorePriceRail).
            VehicleLiveStateStrip(bidText: NukeDisplay.money(lot.currentBid) ?? "No bids yet",
                                  bidKnown: NukeDisplay.money(lot.currentBid) != nil,
                                  ends: lot.endsAtDate, noReserve: lot.noReserve, venueName: market.venueName)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .overlay(alignment: .bottom) { Divider() }
        } else if let line = auctionLine {
            // The auction form the profile reader qualified (masthead.header_form): day precision, no price.
            // One door: the auctioneer's page, or for several equally ranked appearances the list of them.
            let door = auctionDoor
            Button {
                switch door {
                case .auctioneer: auctioneerShown = true
                case .appearances: appearancesShown = true
                case .none: break
                }
            } label: {
                VehicleAuctionFormStrip(line: line, opensList: { if case .appearances = door { true } else { false } }())
            }
                .buttonStyle(.plain)
                .disabled(door == .none)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.secondary.opacity(0.06))
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityIdentifier("vehicle.auction.form")
        }
    }

    /// The auction form the profile reader qualified for this car.
    private var headerForm: AuctionHeaderForm? {
        #if DEBUG
        // Screenshot loop: NUKE_DEBUG_HEADER_FORM=<header_form json> draws that form (DEBUG only), for the
        // forms no live record holds today.
        if let raw = ProcessInfo.processInfo.environment["NUKE_DEBUG_HEADER_FORM"],
           let form = try? JSONDecoder().decode(AuctionHeaderForm.self, from: Data(raw.utf8)) { return form }
        #endif
        return profile?.masthead?.headerForm
    }
    /// The header's words for the reader-qualified auction form, when the read carries one this build knows.
    private var auctionLine: AuctionHeaderLine? {
        VehicleScreenRules.auctionHeaderLine(headerForm)
    }
    /// The banner is drawing the reader's auction form (no live listing, pulse or open lot took the banner).
    private var auctionFormShown: Bool {
        auctionLine != nil && liveListing?.isLive != true && pulse?.is_live != true && market.lot == nil
    }
    private var auctionDoor: AuctionBannerDoor { VehicleScreenRules.auctionBannerDoor(headerForm) }
    private var auctioneerRoute: ActorRoute? {
        if case .auctioneer(let route) = auctionDoor { return route }
        return nil
    }
    private var appearanceRows: [AuctionAppearanceRow] {
        if case .appearances(let rows) = auctionDoor { return rows }
        return []
    }
    /// The banner printed "No bids yet" (the open-lot form, with no bid recorded): the table does not answer
    /// with "Bids 0".
    private var bannerSaysNoBids: Bool {
        guard liveListing?.isLive != true, pulse?.is_live != true, let lot = market.lot else { return false }
        return NukeDisplay.money(lot.currentBid) == nil
    }
    /// The auction's measured items for the record table: the open lot's counts and estimate, else the
    /// reader-qualified form's items the banner does not say.
    private var auctionRows: AnyView? {
        if let lot = market.lot,
           VehicleMarketRows.holdsRows(engagement: market.engagement, finish: market.finish, bannerSaysNoBids: bannerSaysNoBids) {
            return AnyView(VehicleMarketRows(lot: lot, engagement: market.engagement, finish: market.finish,
                                             bannerSaysNoBids: bannerSaysNoBids))
        }
        if market.lot == nil, let form = headerForm,
           VehicleAuctionFormRows.holdsRows(form, canCompare: cohortDrillAction() != nil) {
            return AnyView(VehicleAuctionFormRows(form: form,
                                                  onOpenAuctioneer: auctioneerRoute != nil ? { auctioneerShown = true } : nil,
                                                  onCompare: cohortDrillAction()))
        }
        return nil
    }

    // SALE HISTORY — the real transacted record, deduped so duplicate ingest rows of the
    // SAME sale don't read as "sold twice". Money leads (mono); each row drills to its
    // source listing. Honest absence: no sales + no error → no section, never a fake row.
    @ViewBuilder private var saleHistorySection: some View {
        if !sales.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(sales.count == 1 ? "SALE HISTORY" : "SALE HISTORY · \(sales.count)")
                    .font(.system(.caption2, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 6)
                VStack(spacing: 0) { ForEach(sales) { s in saleRow(s) } }
                    .nukeSurface(radius: 12)
                    .padding(.horizontal, 16)
            }
            .padding(.bottom, 16)
        } else if salesError {
            sectionError("the sale history") { Task { await loadSaleHistory() } }
        }
    }

    @ViewBuilder private func saleRow(_ s: Sale) -> some View {
        let body = HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(s.price.map { money0($0) } ?? "Sold")
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                HStack(spacing: 6) {
                    if let p = s.platform {
                        Text(prettySaleSource(p).uppercased())
                            .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    if let d = s.date {
                        Text(String(d.prefix(10)))
                            .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                    }
                    if let b = s.bids, b > 0 {
                        Text("· \(b) bids")
                            .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer(minLength: 0)
            if s.url != nil {
                Image(systemName: "arrow.up.right")
                    .font(.system(.caption2, weight: .semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())

        if let url = WebLink.url(s.url) {
            Link(destination: url) { body }.buttonStyle(.plain)   // drills to the listing
        } else {
            body                                                   // honest non-link (no source)
        }
        Divider().padding(.leading, 14)
    }

    private func prettySaleSource(_ s: String) -> String {
        switch s.lowercased() {
        case "bat", "bringatrailer": return "Bring a Trailer"
        case "mecum": return "Mecum"
        case "barrettjackson": return "Barrett-Jackson"
        case "gaa-classic-cars": return "GAA"
        case "classiccars.com": return "ClassicCars"
        default: return s.capitalized
        }
    }

    @ViewBuilder private var beforeAfterSection: some View {
        if let b = bookendBefore, let a = bookendAfter {
            BeforeAfterPair(before: b, after: a) { selectedPhoto = $0 }
        }
    }

    // ─── The build instrument — ONE thing, two states. Collapsed it is the 1-D
    // barcode (the build's rhythm); tapping it expands the same data into the 2-D
    // calendar. No origin code and no share button here: the nav bar already shares,
    // and the traceable fingerprint (code + QR) lives where it matters — baked into
    // the shared card. In-app this is just the instrument.
    @State private var timelineExpanded = false

    /// "ACTIVITY · 2 days over 6 yr" — leads the collapsed strip with meaning so a
    /// sparse band reads as a fact, not a broken instrument.
    private var buildSpanLabel: String {
        let eps = days.compactMap { BuildBarcode.epochDay($0.day) }
        guard let lo = eps.min(), let hi = eps.max() else { return "ACTIVITY" }
        let span = hi - lo
        let s = span >= 365 ? "\(span / 365) yr" : span >= 30 ? "\(span / 30) mo"
              : span > 0 ? "\(span) days" : "1 day"
        return "ACTIVITY · \(days.count) \(days.count == 1 ? "day" : "days") over \(s)"
    }

    @ViewBuilder private var buildInstrument: some View {
        // A build barcode is the wrong instrument for a scraped comp (its days are
        // event-only ingest dumps, not owner work) — it collapses to one cryptic cell.
        // Show it only when there's a real BUILD signal (work logged, or real photo
        // activity); otherwise the SALE HISTORY above is the honest spine.
        if !days.isEmpty && days.contains(where: { $0.work > 0 || $0.photos > 1 }) {
            VStack(alignment: .leading, spacing: 6) {
                if timelineExpanded {
                    HStack {
                        Spacer()
                        Button { withAnimation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.18)) { timelineExpanded = false } } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(.caption2, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Collapse timeline")
                    }
                    .padding(.horizontal, 16)
                    BarcodeTimeline(days: days) { day in
                        // Every activity day drills to its evidence. Can't rely on the
                        // paged `images` (newest-first; old days like 2016 aren't loaded)
                        // — the day sheet fetches that day's photos + work on demand.
                        dayDrill = day
                    }
                    .transition(.opacity)
                } else {
                    // Headline the strip so a sparse band reads as a true fact, not a
                    // glitch (lead with meaning, per the Fitness pattern).
                    Text(buildSpanLabel)
                        .font(.system(.caption2, design: .monospaced, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                    // The spine: edge-to-edge, full-bleed, on the SHARED surface.
                    // Density reads by filled-green vs faint-empty (no foreign field
                    // to fight light/dark/colorway). Tap → the timeline (the nav).
                    ZStack(alignment: .trailing) {
                        BuildBarcode(days: days, height: 26)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 16)
                        Image(systemName: "chevron.down")
                            .font(.system(.caption2, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 12)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.18)) { timelineExpanded = true } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("vehicle.history-barcode")
                    .accessibilityLabel("Build timeline")
                    .accessibilityHint("Expands the timeline")
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)
                }
            }
            .padding(.bottom, 16)
        } else if daysError {
            sectionError("the build timeline") { Task { await loadVehicleDays() } }
        }
    }

    // Native navigation owns its hit regions. The content never overlays a second
    // full-width tappable header on Done or the navigation controls.
    @State private var scrollY: CGFloat = 0
    private var collapsed: Bool { mapContext != nil || scrollY < -120 }

    @ViewBuilder private var compactTitle: some View {
        if collapsed, let vehicle {
            Text(vehicle.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityIdentifier("vehicle.compact-title")
        }
    }

    /// Use travelled distance rather than velocity on every supported system.
    /// A short reverse restores the native bar before its default threshold;
    /// another deliberate forward gesture lets it minimize again.
    private func updateNavigationChrome(from old: CGFloat, to new: CGFloat) {
        let wasHidden = headerScroll.isHidden
        headerScroll.observe(from: old, to: new, interacting: scrollIsInteracting,
                             accessible: voiceOverEnabled || mapContext != nil)
        if headerScroll.isHidden { forceNavigationVisible = false }
        else if wasHidden { forceNavigationVisible = true }
    }

    @ViewBuilder private var navigationReveal: some View {
        if profileContentVisible && headerScroll.isHidden && !voiceOverEnabled {
            Button {
                headerScroll.reveal()
                forceNavigationVisible = true
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 36, height: 16)
                    .glassEffect(.regular, in: Capsule())
                    .frame(width: 64, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show vehicle controls")
            .accessibilityIdentifier("vehicle.reveal-controls")
        }
    }

    @ViewBuilder private var recordedEvents: some View {
        // A list of dated past events, open. An auction that is still running is the car's state (the market
        // block above), not a past event, so the listing event dated the day that lot was listed is not a row
        // here. A listing the open lot is not matched to stays: it is history. With no past event there is no list.
        if let timeline = profile?.timeline {
            let days = VehicleScreenRules.pastDays(timeline.days, openLotListedDay: marketLive ? marketListedDay : nil)
            if !days.isEmpty {
                // The reader's count is of every event it returned; with one held out it would miscount.
                let events: ([ProfileSection.TimelineDay]) -> Int = { $0.reduce(0) { $0 + $1.kinds.values.reduce(0, +) } }
                ProfileTimelineCard(timeline: ProfileSection.Timeline(coverage: timeline.coverage, days: days),
                                    shownDays: 8, title: "Recorded events",
                                    showsCoverage: events(days) == events(timeline.days), expandable: true)
                    .accessibilityIdentifier("vehicle.recorded-events")
            }
        }
    }

    /// The vehicle's vital signs, assembled from REAL engagement + valuation data.
    /// Order = primacy. A signal renders only when its data genuinely exists; the
    /// "storm" signals (viewers/presence, bids/auction) are defined in PulseKind but
    /// not appended until their backing systems exist — wired, dark, never fabricated.
    private var pulseSignals: [PulseSignal] {
        var out: [PulseSignal] = []
        if let e = engagement {
            if e.comment_count > 0 {
                out.append(.init(kind: .weighedIn, text: "\(e.comment_count)"))
            }
            if e.following_count > 0 {
                out.append(.init(kind: .following, text: "\(e.following_count)"))
            }
            if e.contribution_count > 0 {
                out.append(.init(kind: .contributions, text: "\(e.contribution_count)"))
            }
        }
        // Same gate as the body's estimate (marketDefendsEstimate): an unlisted, unpriced car
        // shows no estimate in the header either.
        if marketDefendsEstimate, let val = valuation, let mid = val.value, mid > 0 {
            out.append(.init(kind: .estimate, text: PulseSignal.shortMoney(mid)))
        }
        // STORM — auction now ROUTED via the server-arbitrated vehicle_pulse. Lights ONLY
        // when the arbiter reports a live auction WITH a real bid; dormant → stays dark.
        // No fabricated number (viewers/presence still dark — no backing system yet).
        if let p = pulse, p.is_live, let bid = p.displayBid {
            out.insert(.init(kind: .bids, text: PulseSignal.shortMoney(bid)), at: 0)  // leads when live
        }
        return out
    }

    // One even grid, the Photos idiom: square cells that the photo fills, one 2 pt gap across and down, edge
    // to edge. Rows are direct children of the lazy stack, so a change of density can scroll to a row. A
    // photo's date is in its accessibility label and in the viewer, not between the rows.
    @ViewBuilder private var photoStrip: some View {
        if !images.isEmpty {
            let side = VehicleGalleryGeometry.cellSide(width: galleryWidth, columns: galleryColumnCount, scale: displayScale)
            let inset = VehicleGalleryGeometry.inset(width: galleryWidth, columns: galleryColumnCount, scale: displayScale)
            LazyVStack(alignment: .leading, spacing: VehicleGalleryGeometry.gap) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Photos").font(.nukeCardTitle)
                        Text(VehicleGalleryGeometry.countLine(loaded: images.count, total: galleryTotal, reachedEnd: reachedEnd))
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("vehicle.gallery-count")
                    }
                    Spacer()
                    Menu {
                        ForEach(galleryDensitySteps, id: \.self) { count in
                            Button { setGalleryDensity(count) } label: {
                                Label("\(count) columns", systemImage: galleryColumnCount == count ? "checkmark" : "square.grid.3x3")
                            }
                        }
                    } label: {
                        Label("Photo size", systemImage: "square.grid.3x3")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("vehicle.gallery-density")
                    .accessibilityValue("\(galleryColumnCount) columns")
                    .accessibilityHint("Pinch the photos for smaller photos, spread for larger.")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

                if galleryWidth > 0 {
                    ForEach(galleryRows) { row in
                        HStack(spacing: VehicleGalleryGeometry.gap) {
                            ForEach(images[row.photos]) { img in photoTile(img, side: side) }
                        }
                        .padding(.leading, inset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("vdscroll")).minY }) {
                            galleryPlace.rowMinY[row.id] = $0
                        }
                        .onDisappear { galleryPlace.rowMinY[row.id] = nil }
                    }
                }

                // The end of the grid asks for the next page by itself; a new page moves the end, so it asks again.
                if !reachedEnd {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
                        .id("gallery-more:\(images.count)")
                        .onAppear { Task { await loadGalleryPage() } }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { galleryWidth = $0 }
            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("vdscroll")).minY }) { galleryPlace.minY = $0 }
            .simultaneousGesture(galleryDensityPinch)
            .padding(.bottom, 16)
        } else if galleryError {
            sectionError("photos") { Task { await loadGalleryPage(reset: true) } }
        } else if reachedEnd {
            VStack(spacing: NukeSpace.sm) {
                Image(systemName: "photo.on.rectangle.angled").font(.title).foregroundStyle(.tertiary)
                Text("No photos available on this profile").font(.nukeCardTitle)
                Text("Photos show up here once they're matched to this car.")
                    .font(.nukeDetail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, NukeSpace.lg).padding(.vertical, NukeSpace.xl)
        }
    }

    private func prettyDay(_ s: String) -> String {
        guard s != "undated" else { return "Undated" }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: s) else { return s }
        let out = DateFormatter(); out.dateStyle = .long
        return out.string(from: d)
    }

    @ViewBuilder private func photoTile(_ img: VehicleGalleryImage, side: CGFloat) -> some View {
        Button {
            // A slow pan can release over a photo and also trigger its Button.
            // Open only for a tap; recognized scrolling and pinching already own
            // that interaction. Tracking still permits the normal touch-up tap.
            guard scrollPhase == .idle || scrollPhase == .tracking,
                  !galleryPinchActive else { return }
            viewerPhotoID = img.id
            viewerStart = GalleryStart(index: images.firstIndex { $0.id == img.id } ?? 0, fromGrid: true)
        } label: {
            Color(.secondarySystemFill)
                .frame(width: side, height: side)
                .overlay {
                    CachedAsyncImage(url: NukeImage.thumb(img.image_url, width: VehicleGalleryGeometry.thumbWidth(columns: galleryColumnCount))) { i in
                        i.resizable().scaledToFill()
                    } placeholder: { Image(systemName: "car.side").foregroundStyle(.secondary) }
                }
                .clipped().contentShape(Rectangle())
        }
        // The viewer zooms out of this cell, and back into the cell of the photo it ends on.
        .matchedTransitionSource(id: img.id, in: galleryZoom)
        .buttonStyle(.plain)
        .accessibilityLabel("Photo · \(img.galleryGroup == "Listing photos" ? "Listing photo; capture date unknown" : prettyDay(img.galleryGroup))")
        .accessibilityIdentifier("vehicle.photo.\(img.id.uuidString.lowercased())")
        .contextMenu {
            if isOwner {
                Button { Task { await setBuildImage(img.id, role: "before_image") } } label: {
                    Label("Set as the 'before' shot", systemImage: "flag.checkered")
                }
                Button { Task { await setBuildImage(img.id, role: "after_image") } } label: {
                    Label("Set as the 'after' shot", systemImage: "flag.checkered.2.crossed")
                }
            }
        }
    }

    /// Actions share one glass surface. Following, saving, discussion and sharing
    /// keep their own meaning and their existing writers/presenters.
    private var workAndLaborShortcut: some View {
        Button {
            workLaborRoute = WorkLaborRoute(accountAtOpen: SupabaseService.currentUserId)
        } label: {
            Label("Work & labor", systemImage: "wrench.and.screwdriver")
        }
        .accessibilityIdentifier("vehicle.work-labor")
    }

    @ViewBuilder private var followButton: some View {
        if let engagement {
            Button { Task { await toggleFollow() } } label: {
                Label(engagement.is_following ? "Following" : "Follow",
                      systemImage: engagement.is_following ? "checkmark" : "plus")
            }
            .disabled(followBusy)
            .accessibilityIdentifier("vehicle.follow")
        } else if engagementError {
            Button { Task { await loadEngagement() } } label: {
                Label("Retry following status", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("vehicle.follow-retry")
        }
    }

    private var discussionButton: some View {
        Button { showComments = true } label: {
            Label(engagement.map { $0.comment_count > 0 ? "\($0.comment_count) Nuke comment\($0.comment_count == 1 ? "" : "s")" : "Comment" } ?? "Comment",
                  systemImage: "bubble.left")
        }
        .accessibilityIdentifier("vehicle.discussion")
    }

    private var recordActionsMenu: some View {
        Menu {
            followButton
            discussionButton
            workAndLaborShortcut
            Divider()
            saveButton
            shareButton
        } label: {
            Label("Vehicle actions", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("vehicle.actions-menu")
    }

    private var heroActionRow: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            GlassEffectContainer {
                HStack(spacing: 0) {
                    followButton.frame(maxWidth: .infinity, minHeight: 44)
                    discussionButton.frame(maxWidth: .infinity, minHeight: 44)
                    workAndLaborShortcut.frame(maxWidth: .infinity, minHeight: 44)
                    saveButton.frame(maxWidth: .infinity, minHeight: 44)
                    shareButton.frame(maxWidth: .infinity, minHeight: 44)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(VehicleActionRailButtonStyle())
                .font(.body)
                .foregroundStyle(.primary)
                .padding(.horizontal, NukeSpace.xs)
                .glassEffect(.regular, in: Capsule())
            }
            if let testimonySummary, testimonySummary.total > 0 {
                Text(testimonySummary.sentence)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, NukeSpace.lg)
        .padding(.vertical, NukeSpace.md)
    }

    private func loadEngagement() async {
        engagementError = false
        do {
            async let engTask: VehicleEngagement = SupabaseService.client
                .rpc("get_vehicle_engagement", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
            async let testTask: VehicleTestimonySummary? = try? SupabaseService.client
                .rpc("vehicle_testimony_summary", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
            let (eng, testSum) = try await (engTask, testTask)
            engagement = eng
            if let testSum { testimonySummary = testSum }
        } catch {
            engagementError = true
            NSLog("NukeCapture engagement load failed: %@", String(describing: error))
        }
    }

    private func loadCommentIntel() async {
        commentIntelError = false
        do {
            let result: CommentIntelDoc = try await SupabaseService.client
                .rpc("popup_vehicle_intel", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
            commentIntel = result
        } catch {
            commentIntelError = true
            NSLog("NukeCapture comment intel load failed: %@", String(describing: error))
        }
    }

    private func toggleFollow() async {
        followBusy = true
        defer { followBusy = false }
        do {
            _ = try await SupabaseService.client
                .rpc("record_interaction", params: [
                    "p_kind": "follow", "p_target_type": "vehicle", "p_target_id": vehicleId,
                ])
                .execute()
            await loadEngagement()
        } catch {
            NSLog("NukeCapture follow failed: %@", String(describing: error))
        }
    }

    // ─── CTA — the web profile (verified 200). The system's glass button, like the screen's other actions.
    @ViewBuilder private var webCTA: some View {
        if let url = URL(string: "https://nuke.ag/vehicle/\(vehicleId)") {
            Link(destination: url) {
                Label("See the full page on the web", systemImage: "arrow.up.right.square")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.roundedRectangle(radius: 16))
            .accessibilityIdentifier("vehicle.web")
            .padding(.horizontal, NukeSpace.lg)
            .padding(.bottom, NukeSpace.xl)
        }
    }

    private func load() async {
        // Header, first gallery page and the viewer relationship are independent
        // reads — run them together instead of back to back.
        async let header: Void = loadHeader()
        async let gallery: Void = loadGalleryPage(reset: true)
        async let relationship: Void = loadRelationship()
        _ = await (header, gallery, relationship)
        loaded = true
    }

    private func loadHeader() async {
        do {
            // One select covers header + spec table.
            let rows: [VehicleHeaderRow] = try await SupabaseService.client
                .from("vehicles")
                .select("id,year,make,model,trim,city,state,primary_image_url,image_count,is_public,deleted_at,merged_into_vehicle_id")
                .eq("id", value: vehicleId)
                .limit(1)
                .execute()
                .value
            vehicle = rows.first
            loadError = rows.first == nil ? "Vehicle not found" : nil
        } catch {
            loadError = "Load failed"
            NSLog("NukeCapture vehicle detail load failed: %@", String(describing: error))
        }
        // Gallery (first page) and the ASSET relationship (owner-scoped via RLS;
        // non-owner → nil → section hidden) load alongside this in load().
    }

    private static let galleryPageSize = 60

    /// Keys the deferred below-the-fold loads: they fire once per vehicle, after `loaded`.
    private var belowFoldKey: String { "\(vehicleId)|\(loaded)" }

    private func loadMapEvidence() async {
        guard let context = mapContext, !mapEvidenceLoading else { return }
        mapEvidenceLoading = true; mapEvidenceError = false; mapDiscussionError = false
        defer { mapEvidenceLoading = false }
        let sourceKeys = Set(context.sourceURLs.compactMap(AuctionLocationClock.sourceKey))
        guard !sourceKeys.isEmpty else { return }
        do {
            let parents: [MapAuctionParent] = try await SupabaseService.client.from("vehicles")
                .select("id,status,deleted_at,auction_events(id,vehicle_id,source_url,auction_end_date,seller_name,outcome,total_bids)")
                .eq("id", value: vehicleId).eq("is_public", value: true)
                .or("listing_kind.is.null,listing_kind.neq.non_vehicle_item")
                .limit(1).execute().value
            try Task.checkCancellation()
            guard let parent = parents.first, parents.count == 1,
                  parent.id.uuidString.lowercased() == vehicleId.lowercased(), parent.deleted_at == nil,
                  !["deleted", "merged", "rejected", "duplicate"].contains(parent.status ?? ""),
                  parent.auction_events.count < 1_000 else { throw URLError(.cannotParseResponse) }
            let matched = parent.auction_events.filter {
                $0.vehicle_id == parent.id && AuctionLocationClock.sourceKey($0.source_url).map(sourceKeys.contains) == true
            }
            let grouped = Dictionary(grouping: matched) { AuctionLocationClock.sourceKey($0.source_url)! }
            // Aliased captures of one episode cannot become two auctions. Do
            // not choose a result arbitrarily when their recorded claims disagree.
            guard grouped.values.allSatisfy({ rows in
                Set(rows.compactMap(\.seller_name)).count <= 1 && Set(rows.compactMap(\.outcome)).count <= 1
                    && Set(rows.compactMap(\.total_bids)).count <= 1
                    && Set(rows.compactMap { $0.auction_end_date.flatMap(AuctionLocationClock.day) }).count <= 1
            }) else { throw URLError(.cannotParseResponse) }
            mapAuctions = grouped.values.compactMap { rows in rows.sorted { $0.id.uuidString < $1.id.uuidString }.first }
                .sorted { ($0.auction_end_date ?? "") > ($1.auction_end_date ?? "") }
        } catch {
            guard !Task.isCancelled else { return }
            mapEvidenceError = true
            NSLog("NukeCapture map source auction load failed: %@", String(describing: error))
            return
        }
        do {
            let aliases = Set((context.sourceURLs + mapAuctions.compactMap(\.source_url)).flatMap { raw -> [String] in
                let withoutSlash = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
                return [raw, withoutSlash, withoutSlash + "/"]
            }).sorted()
            // Parent eligibility is repeated in the child read. The sample is
            // exact-source and bounded; it is neither regional mood nor a census.
            let comments: [MapSourceComment] = try await SupabaseService.client.from("auction_comments")
                .select("id,vehicle_id,source_url,posted_at,author_username,comment_type,vehicles!inner(id,status,deleted_at)")
                .eq("vehicle_id", value: vehicleId).in("source_url", values: aliases)
                .eq("vehicles.is_public", value: true)
                .is("vehicles.deleted_at", value: nil)
                .or("and(or(status.is.null,status.not.in.(deleted,merged,rejected,duplicate)),or(listing_kind.is.null,listing_kind.neq.non_vehicle_item))", referencedTable: "vehicles")
                .order("posted_at", ascending: false).limit(100).execute().value
            try Task.checkCancellation()
            mapComments = comments.filter {
                $0.vehicle_id.uuidString.lowercased() == vehicleId.lowercased()
                    && AuctionLocationClock.sourceKey($0.source_url).map(sourceKeys.contains) == true
            }
        } catch {
            guard !Task.isCancelled else { return }
            mapDiscussionError = true
            NSLog("NukeCapture map source discussion load failed: %@", String(describing: error))
        }
    }

    /// One page of the gallery, appended to `images`. Continuous scroll: the grid
    /// triggers the next page when its tail appears, so there's no cap and no
    /// "view all" dead-end.
    ///
    /// Two rules, both from Skylar's report (the grid was showing un-analyzed,
    /// cross-vehicle junk in ingest order):
    ///   1. ANALYZED ONLY — `ai_processing_status IN ('completed','analyzed')`. The
    ///      web pipeline marks frames `'completed'`; the iOS capture runner marks them
    ///      `'analyzed'` — both mean "vision has read it", so accept either. Pending/
    ///      processing frames (incl. the doppelganger shop photos not yet attributed)
    ///      don't pollute the profile; they appear once they're understood.
    ///   2. LATEST FIRST — order by `taken_at` desc, not `created_at`. Capture date
    ///      is what "newest" means; ingest order was a jumble.
    /// Both ride the `vehicle_images_taken_date` partial index (vehicle_id, taken_at
    /// WHERE taken_at IS NOT NULL) → backward index scan, ~1ms, no RLS full-sort
    /// timeout.
    ///
    /// The population is the web's: the shared predicate `vehicle_image_gallery_eligible`
    /// (nuke_frontend/src/lib/fetchVehicleImages.ts), with the same document, duplicate,
    /// superseded and null-url exclusions. Page 0 carries the exact count of that same
    /// predicate, so the header's "n of N" divides one population (web #1051). The phone's
    /// one difference is stated beside the count: it groups by capture day, so it orders by
    /// taken_at and shows undated frames last.
    private func loadGalleryPage(reset: Bool = false) async {
        if loadingMore { return }
        if !reset && reachedEnd { return }
        loadingMore = true
        defer { loadingMore = false }
        galleryError = false
        let from = reset ? 0 : images.count
        let to = from + Self.galleryPageSize - 1
        do {
            let request = VehicleGalleryImage.eligible(SupabaseService.client
                .from(VehicleImageLoader.source)
                .select(VehicleImageLoader.columns, count: reset ? .exact : nil)
                .eq("vehicle_id", value: vehicleId))
            // created_at is only an indexed paging order for a source listing's gallery, never a label.
            let response = try await request
                .order(mapContext == nil ? "taken_at" : "created_at", ascending: false, nullsFirst: false)
                .order("id", ascending: false).range(from: from, to: to).execute() as PostgrestResponse<[VehicleGalleryImage]>
            let page = response.value
            if reset {
                images = page; reachedEnd = false
                galleryTotal = response.count      // the exact count of the predicate loaded, from page 0
            } else {
                images.append(contentsOf: page)
            }
            if page.count < Self.galleryPageSize { reachedEnd = true }
        } catch {
            // Only the FIRST page (empty strip) surfaces as an error; a tail-page
            // failure leaves the populated strip intact (images.isEmpty == false).
            if images.isEmpty { galleryError = true }
            NSLog("NukeCapture vehicle gallery page load failed: %@", String(describing: error))
        }
    }

    /// Load the spec set with rootedness (get_vehicle_specs). Separate from the
    /// header fetch so a slow/failed specs call never blanks the rest of the page.
    private func loadSpecs() async {
        specsError = false
        do {
            let rows: [VehicleSpec] = try await SupabaseService.client
                .rpc("get_vehicle_specs", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
            specs = rows
            #if DEBUG
            if let f = debugOpenField, let s = specs.first(where: { $0.field == f && $0.rooted }) {
                provenanceDrill = SpecDrill(label: s.label, value: s.value ?? "", field: f)
            }
            #endif
        } catch {
            specsError = true
            NSLog("NukeCapture specs load failed: %@", String(describing: error))
        }
    }

    /// Load the comp-based market estimate + its basis. Null when unmodeled.
    private func loadValuation() async {
        valuationError = false
        do {
            valuation = try await SupabaseService.client
                .rpc("get_vehicle_valuation", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
        } catch {
            valuationError = true
            NSLog("NukeCapture valuation load failed: %@", String(describing: error))
        }
    }

    /// The build's working days for the timeline — same (day,kind,n) grouping as
    /// the profile (ProfileTab.loadContributionDays). Vehicle-scoped.
    private func loadVehicleDays() async {
        daysError = false
        do {
            let rows: [ContributionRow] = try await SupabaseService.client
                .rpc("get_vehicle_contribution_days", params: ["p_vehicle_id": vehicleId])
                .execute()
                .value
            var byDay: [String: DayRecord] = [:]
            for row in rows {
                var rec = byDay[row.day] ?? DayRecord(day: row.day)
                switch row.kind {
                case "photo": rec.photos += row.n
                case "work":  rec.work += row.n
                default:      rec.events += row.n
                }
                byDay[row.day] = rec
            }
            days = byDay.values.sorted { $0.day > $1.day }
        } catch {
            if days.isEmpty { daysError = true }
            NSLog("NukeCapture vehicle days load failed: %@", String(describing: error))
        }
    }

    /// Real sale events, deduped so duplicate ingest rows of the SAME sale don't read as
    /// "sold twice" (a rendering artifact — the cohort has zero genuine resales). Reads
    /// vehicle_timeline_events directly (RLS off; same table the build-days RPC uses).
    private func loadSaleHistory() async {
        salesError = false
        do {
            let rows: [SaleEventRow] = try await SupabaseService.client
                .from("vehicle_timeline_events")
                .select("id,event_type,event_date,title,metadata")
                .eq("vehicle_id", value: vehicleId)
                .in("event_type", values: ["auction_sold", "listing_sold", "sale", "sold"])
                .order("event_date", ascending: false)
                .execute().value
            var seen = Set<String>(); var out: [Sale] = []
            for r in rows {
                let price = r.metadata?.price; let url = r.metadata?.url
                let key = "\(r.event_date ?? "")|\(price.map { String(Int($0)) } ?? "")|\(url ?? "")"
                guard !seen.contains(key) else { continue }   // collapse duplicate ingest rows
                seen.insert(key)
                out.append(Sale(id: key, date: r.event_date, price: price,
                                platform: r.metadata?.platform, url: url,
                                lot: r.metadata?.lot_number, bids: r.metadata?.bid_count))
            }
            sales = out
        } catch {
            if sales.isEmpty { salesError = true }
            NSLog("NukeCapture sale history load failed: %@", String(describing: error))
        }
    }

    // ─── LIVE PULSE ─────────────────────────────────────────────────────────────
    // Hydrate from the canonical row, then subscribe to its Realtime changes. The header
    // re-headlines off the SAME server-arbitrated row the web reads (WEB_PARITY) — the
    // client never reconciles sources. Reconnect re-hydrates (postgres_changes has no replay).
    private func loadLiveListing() async {
        guard isOwner else {
            liveListing = nil
            return
        }
        if case .loaded(let rows) = await LiveListingReader.load() {
            liveListing = rows.first { $0.garageVehicleId.lowercased() == vehicleId.lowercased() }
        }
    }

    private func loadPulse() async {

        let rows: [VehiclePulse]? = try? await SupabaseService.client
            .from("vehicle_pulse").select()
            .eq("vehicle_id", value: vehicleId).limit(1)
            .execute().value
        await applyPulse(rows?.first)
    }

    private func subscribePulse() async {
        await loadPulse()
        let channel = SupabaseService.client.channel("vp-\(vehicleId)")
        await MainActor.run { self.pulseChannel = channel }
        let stream = channel.postgresChange(AnyAction.self, schema: "public",
                                            table: "vehicle_pulse", filter: "vehicle_id=eq.\(vehicleId)")
        await channel.subscribe()
        for await _ in stream { await loadPulse() }   // already-arbitrated truth; refetch the row
        // The view left (its task was cancelled): close the channel, or every vehicle ever opened
        // keeps one subscribed on the socket.
        await SupabaseService.client.removeChannel(channel)
    }

    @MainActor private func applyPulse(_ p: VehiclePulse?) {
        let prev = pulse
        pulse = p
        // Chime + haptic ONLY on a real higher live bid — motion is a derivative of data,
        // never theater; never on hydrate/reconnect (prev nil) or a non-increase.
        guard let p, p.is_live, p.live_state == "live",
              let bid = p.displayBid, let was = prev?.displayBid, bid > was else { return }
        AudioServicesPlaySystemSound(1057)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// The build's bookends — earliest + latest frame by capture date. Two 1-row
    /// fetches via the vehicle_images_taken_date index (fast; nulls sort last by
    /// default so LIMIT 1 lands on a real dated frame). Only set when they're two
    /// distinct frames on distinct dates — never a fake before/after.
    /// True when the signed-in viewer owns this vehicle (gates owner-only actions).
    private var isOwner: Bool {
        let r = relationship?.role.lowercased() ?? ""
        return r == "owner" || r == "co_owner"
    }

    /// Owner designates a build frame (before = acquisition shot, after = current
    /// state). THE BUILD is an owner STATEMENT, not a guess: min/max(taken_at)
    /// picked indefensible frames (a 2016 interior shot vs a 2026 VIN data-plate —
    /// the most recent capture session happened to photograph the tag). So both
    /// ends are owner-designated through one generalized RPC.
    private func setBuildImage(_ imageId: UUID, role: String) async {
        struct P: Encodable { let p_vehicle_id: String; let p_image_id: String; let p_role: String }
        do {
            _ = try await SupabaseService.client
                .rpc("set_vehicle_build_image",
                     params: P(p_vehicle_id: vehicleId,
                               p_image_id: imageId.uuidString.lowercased(), p_role: role))
                .execute()
            await loadBookends()
        } catch {
            NSLog("NukeCapture set build image (%@) failed: %@", role, String(describing: error))
        }
    }

    /// The owner-designated image id for a role, if one exists (latest non-superseded
    /// kind=media observation with the matching structured_data.role). EXIF can't be
    /// trusted to pick build frames, so only the owner's pick counts.
    private func ownerDesignatedImageId(role: String) async -> UUID? {
        struct Obs: Decodable { let structured_data: SD; struct SD: Decodable { let image_id: String? } }
        do {
            let rows: [Obs] = try await SupabaseService.client
                .from("vehicle_observations").select("structured_data")
                .eq("vehicle_id", value: vehicleId)
                .eq("kind", value: "media")
                .eq("structured_data->>role", value: role)
                .neq("is_superseded", value: true)
                .order("observed_at", ascending: false)
                .limit(1).execute().value
            if let s = rows.first?.structured_data.image_id { return UUID(uuidString: s) }
        } catch {
            NSLog("NukeCapture %@ designation lookup failed: %@", role, String(describing: error))
        }
        return nil
    }

    /// Fetch one image row by id (for an owner-designated bookend), through the same gate as
    /// every other frame on the page: a designation names a row, it does not admit one. A
    /// bookend the gate has not approved, or that is a document, duplicate or superseded frame,
    /// is read as absent and the section stays hidden (review 2026-10-13, finding 16).
    private func image(id: UUID) async -> VehicleGalleryImage? {
        do {
            let rows = try await VehicleImageLoader.image(id: id)
            return rows.first
        } catch {
            NSLog("NukeCapture bookend image fetch failed: %@", String(describing: error))
            return nil
        }
    }

    /// THE BUILD's two frames — BOTH owner-designated, no auto min/max guess. The
    /// guess produced indefensible pairs (interior vs VIN plate), so the section
    /// shows only when the owner has picked both ends; otherwise it stays hidden
    /// (an honest blank beats a wrong before/after). Owner sets each via the photo
    /// long-press menu.
    private func loadBookends() async {
        async let beforeIdT = ownerDesignatedImageId(role: "before_image")
        async let afterIdT  = ownerDesignatedImageId(role: "after_image")
        let (beforeId, afterId) = await (beforeIdT, afterIdT)
        guard let bId = beforeId, let aId = afterId, bId != aId else {
            bookendBefore = nil; bookendAfter = nil; return
        }
        async let bT = image(id: bId)
        async let aT = image(id: aId)
        let (b, a) = await (bT, aT)
        guard let b, let a else { bookendBefore = nil; bookendAfter = nil; return }
        bookendBefore = b
        bookendAfter = a
    }

    /// Load the viewer's ASSET relationship from the same tables the web reads.
    /// vehicle_user_permissions (role/since) + ownership_verifications (title
    /// rung). RLS scopes both to the signed-in user, so a non-owner gets empty
    /// results and the ASSET window stays hidden. Never claims ownership the
    /// data doesn't support (tenet 5 / C0).
    private func loadRelationship() async {
        // anon: no asset window. The relationship is THIS viewer's, so it must
        // be scoped to the signed-in user id — vehicle_user_permissions is
        // publicly readable, so without the user_id filter a signed-in viewer
        // would see ANOTHER owner's grant and the UI would falsely claim the
        // vehicle is theirs (tenet 5 violation). Scope to currentUserId.
        guard let uid = SupabaseService.currentUserId else { return }
        do {
            let perms: [VehiclePermissionRow] = try await SupabaseService.client
                .from("vehicle_user_permissions")
                .select("role,granted_at,is_active,revoked_at")
                .eq("vehicle_id", value: vehicleId)
                .eq("user_id", value: uid)
                .execute()
                .value
            // Active, non-revoked grants only; prefer 'owner'.
            let active = perms.filter { ($0.is_active ?? true) && $0.revoked_at == nil }
            guard let perm = active.first(where: { $0.role == "owner" }) ?? active.first,
                  let role = perm.role else {
                relationship = nil
                return
            }

            // Title verification rung — approved lights the badge; other states
            // surface honestly.
            let vers: [OwnershipVerificationRow] = try await SupabaseService.client
                .from("ownership_verifications")
                .select("status,approved_at,verification_type,verification_category")
                .eq("vehicle_id", value: vehicleId)
                .eq("user_id", value: uid)
                .execute()
                .value
            let titleVers = vers.filter {
                $0.verification_type == "title" || $0.verification_category == "title_document"
            }
            let approved = titleVers.first { $0.status == "approved" }
            let anyVer = approved ?? titleVers.first

            relationship = VehicleRelationship(
                role: role,
                since: perm.granted_at.map { String($0.prefix(10)) },
                titleVerified: approved != nil,
                verificationStatus: approved == nil ? anyVer?.status : nil,
                verifiedAt: approved?.approved_at.map { String($0.prefix(10)) }
            )
        } catch {
            NSLog("NukeCapture vehicle relationship load failed: %@", String(describing: error))
        }
    }
}

/// Reuses the profile's current readers without navigating past the auto-paging gallery.
private struct VehicleWorkLaborDetail: View {
    let vehicleId: String
    let vehicleTitle: String?
    // SwiftUI may rebuild a destination after account changes; keep the opening identity.
    @State private var accountAtOpen: String?
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var readGeneration = 0
    @State private var hasAppeared = false
    @State private var selectedLaborSegment: String?

    init(vehicleId: String, vehicleTitle: String?, accountAtOpen: String?) {
        self.vehicleId = vehicleId
        self.vehicleTitle = vehicleTitle
        _accountAtOpen = State(initialValue: accountAtOpen)
    }

    private var accountKey: String {
        "\(SupabaseService.currentUserId ?? "signed-out")|\(session.isSignedIn)|\(readGeneration)"
    }

    var body: some View {
        Group {
            if scenePhase != .active {
                ProgressView("Refreshing work…")
            } else if SupabaseService.currentUserId != accountAtOpen || (accountAtOpen != nil && !session.isSignedIn) {
                Text("Your account changed. Return to the vehicle and reopen Work & labor.")
                    .padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let title = vehicleTitle, !title.isEmpty {
                            Text(title).font(.caption).foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                        }
                        VehicleWorkSection(vehicleId: vehicleId, requireAuthoritativeAccess: true)
                        VehicleLaborAppraisalSection(vehicleId: vehicleId, showEmptyState: true) { segment in
                            selectedLaborSegment = segment
                        }
                    }
                    .padding(.vertical, 12)
                }
                .id(accountKey)
            }
        }
        // The source route survives the parent work screen's foreground/account revalidation.
        .navigationDestination(item: $selectedLaborSegment) { segment in
            LaborPhotoEvidenceList(vehicleId: vehicleId, segment: segment, accountAtOpen: accountAtOpen)
        }
        .onAppear {
            if hasAppeared { readGeneration += 1 } else { hasAppeared = true }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Work & labor")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// ─── Full-screen gallery — in-app, full-res originals. A paged TabView; every
// CTA resolves in-app (C10 dead-link rule). Carries its own dismiss.
/// Drives the swipeable viewer's `.fullScreenCover(item:)` — the index to open at.
private struct GalleryStart: Identifiable {
    let index: Int
    /// Opened by a tap on a grid cell (not the hero): the viewer zooms out of that cell and back into one.
    var fromGrid = false
    var id: Int { index }
}

// ─── DAY DRILL ────────────────────────────────────────────────────────────────
/// A calendar cell → that day's real evidence. The build calendar shows EVERY
/// activity day across years; a given day's photos usually live PAST the paged
/// gallery's first page (newest-first), so this fetches the day's photos on demand
/// — that's why the cells "did nothing" before. Shows the day's work summary (the
/// labor that day) + its photos as a contact sheet (tap → full screen).
private struct DayDrillSheet: View {
    let vehicleId: String
    let day: DayRecord
    let analyze: (VehicleGalleryImage) -> AnalyzedPhoto
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [VehicleGalleryImage] = []
    @State private var loaded = false

    @State private var photoReadFailed = false
    @State private var retryAttempt = 0
    @State private var selectedPhoto: VehicleGalleryImage?

    private let cols = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if day.work > 0 || day.workMinutes > 0 || day.workCost > 0 { summaryRow }
                    if day.events > 0 {
                        Label("\(day.events) event\(day.events == 1 ? "" : "s") recorded", systemImage: "calendar")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !photos.isEmpty {
                        Text("\(photos.count) photo\(photos.count == 1 ? "" : "s") shown")
                            .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        LazyVGrid(columns: cols, spacing: 2) {
                            ForEach(photos) { p in
                                Button { selectedPhoto = p } label: {
                                    CachedAsyncImage(url: NukeImage.thumb(p.image_url, width: 300)) { i in
                                        i.resizable().scaledToFill()
                                    } placeholder: { Color(.secondarySystemFill) }
                                    .frame(height: 120).frame(maxWidth: .infinity).clipped()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Inspect photo")
                                .accessibilityIdentifier("day.photo.\(p.id.uuidString.lowercased())")
                            }
                        }
                    } else if !loaded {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                    } else if photoReadFailed {
                        Text("Couldn't load photos for this day.")
                            .accessibilityIdentifier("day.photos.error")
                        Button("Retry photos") { retryAttempt += 1 }
                            .accessibilityIdentifier("day.photos.retry")
                    } else {
                        Text("No photos available in this day's view.")
                            .font(.footnote).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("day.photos.empty")
                    }
                }
                .padding(16)
            }
            .navigationTitle(prettyDayLong(day.day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: retryAttempt) { await load() }
        .fullScreenCover(item: $selectedPhoto, onDismiss: {
            // Evidence inspection can include a reassignment. Keep the day,
            // but re-read its current membership rather than retaining a moved photo.
            VehicleImageLoader.invalidate(vehicleId: vehicleId)
            retryAttempt += 1
        }) { photo in
            AnalyzedEvidenceView(photo: analyze(photo))
                .accessibilityIdentifier("day.evidence.\(photo.id.uuidString.lowercased())")
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 22) {
            if day.workMinutes > 0 { stat("HOURS", String(format: "%.1f", Double(day.workMinutes) / 60.0)) }
            if day.workCost > 0 { stat("SPEND", day.workCost.formatted(.currency(code: "USD").precision(.fractionLength(0)))) }
            if day.work > 0 { stat("ENTRIES", "\(day.work)") }
        }
    }
    private func stat(_ l: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(l).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
            Text(v).font(.system(.title3, design: .monospaced).weight(.medium))
        }
    }
    private func prettyDayLong(_ s: String) -> String {
        let inF = DateFormatter(); inF.dateFormat = "yyyy-MM-dd"; inF.locale = Locale(identifier: "en_US_POSIX")
        let outF = DateFormatter(); outF.dateFormat = "EEEE, MMMM d, yyyy"
        return inF.date(from: s).map { outF.string(from: $0) } ?? s
    }
    private func load() async {
        loaded = false
        photoReadFailed = false
        photos = []
        defer { loaded = true }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        guard let d = f.date(from: day.day),
              let next = Calendar.current.date(byAdding: .day, value: 1, to: d) else {
            photoReadFailed = true
            return
        }
        do {
            photos = try await VehicleImageLoader.day(vehicleId: vehicleId, from: day.day, to: f.string(from: next))
        } catch {
            guard !Task.isCancelled else { return }
            photoReadFailed = true
            NSLog("NukeCapture day drill load failed: %@", String(describing: error))
        }
    }
}

// ─── Legacy financial evidence — source records without a reconciled total ──
// Preserve the existing reader's transport names, not their implied proof claims.

struct InvestmentProof: Decodable {
    struct Cell: Decodable {
        let value: Double?
        let count: Int?
        let source: String?
        let confidence: String?
    }
    struct Proven: Decodable {
        let parts: Cell
        let confirmed_labor: Cell
        let money_in: Cell
        let money_out: Cell
    }
    struct Projected: Decodable { let labor: Cell }
    /// The attributed / owner-stated rung: paid-by-other (no receipt) + gifted
    /// value. Above projected, below proven on the trust ladder.
    struct Attributed: Decodable { let cost: Cell; let income: Cell }
    struct Totals: Decodable {
        let invested_proven: Double?
        let invested_with_attributed: Double?
        let invested_with_projected: Double?
        let proven_income: Double?
        let net_proven: Double?
        let roi_proven_pct: Double?
    }
    /// One counterparty's net contribution to the asset — the per-party rung.
    /// Owner-only; empty when no recorded payments carry a counterparty.
    /// trust = "proven" (receipted/paid) or "attributed" (owner-stated).
    struct Party: Decodable, Identifiable {
        let party: String
        let direction: String?
        let count: Int?
        let total: Double?
        let trust: String?
        var id: String { party + (direction ?? "") + (trust ?? "") }
    }
    let is_owner_view: Bool
    let proven: Proven
    let attributed: Attributed?
    let projected: Projected
    let market: Cell
    let totals: Totals
    let by_party: [Party]?
    /// Backing records from the legacy reader, when returned for this viewer.
    /// Their mixed units are not a reconciled investment or cash balance.
    let audit: Audit?

    struct Audit: Decodable {
        // Optional: for a non-owner viewer the proof returns audit = {} (empty
        // object). Non-optional arrays would throw keyNotFound on {} and null
        // the ENTIRE proof — hiding the whole INVESTMENT section for everyone
        // who isn't the owner. Optional → {} decodes to all-nil cleanly.
        let receipts: [Row]?
        let payments: [Row]?
        let work_sessions: [Row]?
        struct Row: Decodable, Identifiable {
            let id: UUID
            let source: String?
            // receipts
            let vendor: String?
            let amount: Double?
            let date: String?
            // payments
            let direction: String?
            let counterparty: String?
            let method: String?
            let confirmation: String?
            let description: String?
            // work_sessions
            let cost: Double?
            let confirmed: Bool?
        }
    }
}

/// A ledger cell tapped for its backing rows — the drill target.
struct LedgerDrill: Identifiable {
    enum Kind { case receipts, payments, labor }
    let title: String
    let kind: Kind
    let rows: [InvestmentProof.Audit.Row]
    var id: String { title }
}

/// The existing writer can refuse within an HTTP 200 response.
struct SessionConfirmationReceipt: Decodable {
    let ok: Bool
    let session_id: UUID?
    let confirmed: Bool?
    func acknowledges(_ id: UUID) -> Bool { ok && session_id == id && confirmed == true }
}

struct InvestmentProofView: View {
    let vehicleId: String
    @State private var proof: InvestmentProof?
    @State private var loadFailed = false
    @State private var readFailure: String?
    @State private var readAt: Date?
    @State private var showAttest = false
    @State private var ledgerDrill: LedgerDrill?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let vehicle = UUID(uuidString: vehicleId) {
                NavigationLink("Book allocation records") { VehicleAllocationRecordsView(vehicleId: vehicle) }
                    .accessibilityIdentifier("vehicle-book-allocations")
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
            legacyEvidence
        }
        .task(id: vehicleId) { await load() }
        .sheet(isPresented: $showAttest) {
            AttestContributionView(vehicleId: vehicleId) { Task { await load() } }
        }
    }

    // Independent of the legacy fold's success or owner flag: the canonical reader
    // decides allocation visibility using its existing book AND vehicle permissions.
    private var legacyEvidence: some View {
        Group {
            if let p = proof {
                VStack(alignment: .leading, spacing: 8) {
                    Text("FINANCIAL EVIDENCE")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    Text("These source records are not a reconciled investment or cash balance.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let readFailure {
                        NukeLoadFailed(message: readFailure) { Task { await load() } }
                    }
                    recordsDoor("Receipt sources", title: "Receipt sources", kind: .receipts,
                                rows: p.audit?.receipts, identifier: "investment-parts")
                    recordsDoor("Payment reports", title: "Payment reports", kind: .payments,
                                rows: p.audit?.payments, identifier: "investment-payments")
                    recordsDoor("Session records", title: "Session records", kind: .labor,
                                rows: p.audit?.work_sessions, identifier: "investment-sessions")
                    if p.audit?.receipts?.isEmpty != false && p.audit?.payments?.isEmpty != false && p.audit?.work_sessions?.isEmpty != false {
                        Text("No backing rows returned. This does not establish zero spending or no work.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let readAt {
                        Text("Records read \(readAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if p.is_owner_view {
                        Divider()
                        Button { showAttest = true } label: {
                            Label("Add a contribution statement", systemImage: "plus.circle")
                        }.buttonStyle(.plain).foregroundStyle(.blue)
                    }
                }
                .font(.footnote)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .sheet(item: $ledgerDrill) { drill in
                    LedgerEvidenceSheet(drill: LedgerDrill(title: drill.title, kind: drill.kind,
                        rows: rows(for: drill.kind) ?? []), vehicleId: UUID(uuidString: vehicleId)) {
                        Task { await load() }
                    }
                }
            } else if loadFailed {
                NukeLoadFailed(message: readFailure ?? "Financial records could not load.") {
                    Task { await load() }
                }.padding(.horizontal, 16).padding(.vertical, 10)
            } else {
                // A mounted child gives the initial record-read task a host.
                ProgressView("Reading financial records…")
                    .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }

    private func rows(for kind: LedgerDrill.Kind) -> [InvestmentProof.Audit.Row]? {
        switch kind {
        case .receipts: return proof?.audit?.receipts
        case .payments: return proof?.audit?.payments
        case .labor: return proof?.audit?.work_sessions
        }
    }

    @ViewBuilder private func recordsDoor(_ label: String, title: String, kind: LedgerDrill.Kind,
                                         rows: [InvestmentProof.Audit.Row]?, identifier: String) -> some View {
        let content = HStack {
            Text(label)
            Spacer()
            Text(rows.map { $0.isEmpty ? "No rows returned" : "\($0.count) record\($0.count == 1 ? "" : "s")" } ?? "Not returned")
                .font(.caption).foregroundStyle(.secondary)
            if rows?.isEmpty == false { Image(systemName: "chevron.right").font(.caption2) }
        }.padding(.vertical, 6).contentShape(Rectangle())
        if let rows, !rows.isEmpty {
            Button { ledgerDrill = LedgerDrill(title: title, kind: kind, rows: rows) } label: { content }
                .buttonStyle(.plain).accessibilityIdentifier(identifier)
        } else {
            content.accessibilityIdentifier(identifier)
        }
    }

    private func load() async {
        // Retain the existing bounded cold-start retries; a failed refresh keeps
        // its last-read clock and says why, rather than making a zero balance.
        for attempt in 0..<3 {
            guard !Task.isCancelled else { return }
            do {
                let result: InvestmentProof = try await SupabaseService.client
                    .rpc("compute_vehicle_investment_proof", params: ["p_vehicle_id": vehicleId])
                    .execute().value
                guard !Task.isCancelled else { return }
                proof = result
                readAt = Date()
                readFailure = nil
                loadFailed = false
                break
            } catch {
                guard !Task.isCancelled else { return }
                NSLog("NukeCapture investment proof attempt %d failed: %@", attempt, String(describing: error))
                readFailure = ReadFailure.text(error)
                loadFailed = (proof == nil)
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
        #if DEBUG
        // Screenshot loop: auto-open a ledger drill (NUKE_DEBUG_LEDGER=labor).
        if ledgerDrill == nil,
           let kind = ProcessInfo.processInfo.environment["NUKE_DEBUG_LEDGER"],
           kind == "labor", let rows = proof?.audit?.work_sessions, !rows.isEmpty {
            ledgerDrill = LedgerDrill(title: "Session records", kind: .labor, rows: rows)
        }
        #endif
    }
}

// ─── Attest a contribution: the owner-stated rung's write surface ────────────
// The owner records a party's contribution (dad bought the tires; seats
// reupholstered, no payment). Lands as an owner-stated payment_event via
// record_owner_contribution; the proof re-rolls with a new attributed rung.
// The owner's attestation IS the value-confirmation signal (the $410 guard).

private struct AttestContributionView: View {
    let vehicleId: String
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var party = ""
    @State private var amount = ""
    @State private var direction = "out"
    @State private var basis = ""
    @State private var saving = false
    @State private var error: String?

    /// Mixed-type RPC params need an Encodable struct (not a [String:String] dict).
    private struct Params: Encodable {
        let p_vehicle_id: String
        let p_party: String
        let p_amount: Double
        let p_direction: String
        let p_basis: String
    }

    private var amountValue: Double? {
        Double(amount.trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Who contributed") {
                    TextField("Party — e.g. Dad", text: $party)
                        .textInputAutocapitalization(.words)
                }
                Section("What") {
                    TextField("Amount (USD)", text: $amount)
                        .keyboardType(.decimalPad)
                    Picker("Type", selection: $direction) {
                        Text("Cost — paid for it").tag("out")
                        Text("Income — paid in").tag("in")
                    }
                    TextField("Basis — e.g. bought tires, no receipt",
                              text: $basis, axis: .vertical)
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Owner-stated")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || (amountValue ?? 0) <= 0)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        guard let amt = amountValue, amt > 0 else { return }
        saving = true; error = nil
        defer { saving = false }
        do {
            _ = try await SupabaseService.client
                .rpc("record_owner_contribution", params: Params(
                    p_vehicle_id: vehicleId,
                    p_party: party.trimmingCharacters(in: .whitespaces),
                    p_amount: amt,
                    p_direction: direction,
                    p_basis: basis.trimmingCharacters(in: .whitespaces)
                ))
                .execute()
            onSaved()
            dismiss()
        } catch {
            self.error = "Couldn't save — \(error.localizedDescription)"
            NSLog("NukeCapture record_owner_contribution failed: %@", String(describing: error))
        }
    }
}

// ─── Spec drill-to-source: the value, then the table behind it ───────────────
// A spec row descriptor + the tapped-field token + the provenance sheet. This is
// the three-shelf law applied to the spec table: a value that has a recorded
// source opens to that source — the inline source string, how sure, the SOURCE
// PHOTO (e.g. the door-jamb VIN plate), and the observations that recorded it.
// Nothing renders here that the data didn't call into existence.

/// A tapped spec value awaiting its provenance sheet.
struct SpecDrill: Identifiable {
    let label: String
    let value: String
    let field: String
    var id: String { field + value }
}

/// One row from get_vehicle_specs — a spec value tagged FACT vs FACADE.
/// `rooted` = a real atom (source photo / field-keyed observation / extraction
/// evidence) backs it; a bare {field}_source label is NOT a root.
struct VehicleSpec: Decodable, Identifiable {
    let field: String
    let label: String
    let value: String?
    let rooted: Bool
    let inline_source: String?
    let evidence_count: Int?
    let reported_value: String?
    let reported_conflict: Bool?
    var id: String { field }
}

/// get_vehicle_valuation — the comp-based market estimate + the basis it leaned on.
/// A horizontal strip of tappable "+ field" chips — the record's gaps as one-tap
/// contribution prompts.
private struct FlowChips: View {
    let items: [String]
    let onTap: (Int) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, label in
                    Button { onTap(idx) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(.caption2, weight: .bold))
                            Text(label).font(.caption2.weight(.medium))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundStyle(.primary)
                        .overlay { Capsule().stroke(.secondary.opacity(0.4), lineWidth: 1) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct VehicleValuation: Decodable {
    let value: Double?
    let value_low: Double?
    let value_high: Double?
    let confidence: Int?
    let comp_count: Int?
    let is_stale: Bool?
    let calculated_at: String?
    let price_tier: String?
    let model_version: String?
    // The power under the hood — the model's real backing, so the surface can be
    // honest about how thin (or rich) the estimate actually is.
    let input_count: Int?
    let confidence_interval_pct: Double?
    let is_circular: Bool?
    let comp_method: String?
    let deal_score: Double?
    let deal_score_label: String?
    let heat_score: Double?
    let heat_score_label: String?
    let signals: [Signal]?

    struct Signal: Decodable, Identifiable {
        let name: String
        let weight: Double?
        let source_count: Int?
        let fired: Bool?
        var id: String { name }
    }

    /// How many of the model's signals actually had data behind them.
    var signalsFired: Int { (signals ?? []).filter { $0.fired == true }.count }
    var signalsTotal: Int { (signals ?? []).count }
    /// NOT defensible — block the price — until the comps are build-class-stratified.
    /// A resto-mod priced on stock-truck comps is wrong even with many signals firing
    /// (condition/originality fire now, but the comp ANCHOR is still class-blind), so
    /// the estimate stays "Not priced yet" until comp_method proves the comps match
    /// this vehicle's build class. Then the ≤1-signal / ≤1-input floor still applies.
    var isThin: Bool {
        guard comp_method == "class_stratified" else { return signalsTotal > 0 }
        return signalsFired <= 1 || (input_count ?? 0) <= 1
    }
}

/// get_vehicle_engagement(vehicle) → one jsonb object: the engagement ladder's
/// surface (signal counts + recent testimony). Bare object, decode directly.
struct VehicleEngagement: Decodable {
    let following_count: Int
    let is_following: Bool
    let comment_count: Int
    let contribution_count: Int
    let recent_comments: [Comment]

    struct Comment: Decodable, Identifiable {
        let id: UUID
        let text: String?
        let at: String?
        let author: String?
        let is_me: Bool?
    }
}

/// get_field_provenance(vehicle, field) → one jsonb object. Every piece optional
/// so a sparse field still decodes; the sheet renders only what exists.
struct FieldProvenance: Decodable {
    let field: String?
    let value: String?
    let inline_source: String?
    let inline_confidence: String?     // to_jsonb text ("1","0.95")
    let source_image_url: String?
    let evidence: [Evidence]
    let observations: [Observation]
    // Optional for older reader payloads. These are claim-specific citations,
    // already filtered by the RPC's vehicle and image visibility gates.
    let image_observations: [ImageObservation]?
    /// The withheld shape (20261125175500): the caller may not read this field; value and evidence are empty.
    var withheld: Bool? = nil
    /// "column_not_public" | "field_not_recognized"
    var withheld_reason: String? = nil

    var imageObservations: [ImageObservation] { image_observations ?? [] }

    /// The withheld shape in words, the same on web and iOS (useFieldProvenance.ts withheldFieldWords).
    static func withheldWords(_ reason: String?) -> String {
        switch reason {
        case "column_not_public": return "Private: only the owner and the people tied to this car can see this field."
        case "field_not_recognized": return "This record has no field by that name."
        default: return "Withheld for this viewer."
        }
    }

    var hasSharedImageSource: Bool {
        let citations = imageObservations
        guard Set(citations.map(\.image_id)).count > 1,
              let family = citations.first?.source_family, !family.isEmpty else { return false }
        return citations.allSatisfy { $0.source_family == family }
    }

    // The legacy verified flag includes accepted field evidence. Its record
    // time never establishes when a value was independently verified.
    func acceptedSourceRecordedAt(for value: String) -> String? {
        evidence.filter { $0.verified == true && $0.value == value }.compactMap { $0.at }.max()
    }

    struct ImageObservation: Decodable, Identifiable {
        let observation_id: UUID
        let image_id: UUID
        let image_url: String?
        let value: String?
        let source_url: String?
        let source_family: String?
        let extraction_method: String?
        let agent_model: String?
        let observed_at: String?
        let ingested_at: String?
        let confidence: Double?
        let visual_relation: String?
        let limitation: String?
        let is_inferred: Bool?
        let image_region: Region?
        let reference: Reference?
        var id: String { "\(observation_id)|\(image_id)" }
        var inspectionOrder: Int {
            switch visual_relation {
            case "direct_code": return 0
            case "direct_visual": return 1
            case "component_inference": return 2
            default: return 3
            }
        }
        var relationLabel: String {
            switch visual_relation {
            case "direct_code": return "Coded specification"
            case "direct_visual": return "Visible appearance"
            case "component_inference": return "Component inference"
            default: return "Recorded image citation"
            }
        }
        struct Region: Decodable { let label: String? }
        struct Reference: Decodable {
            let url: String?
            let pdf_page: Int?
        }
    }

    struct Evidence: Decodable, Identifiable {
        let source: String?
        let value: String?
        let source_type: String?
        let confidence: Double?
        let verified: Bool?
        let reasoning: String?
        let image_id: String?
        let at: String?
        var id: String { (source_type ?? "") + (at ?? "") + (value ?? "") }
    }
    struct Observation: Decodable, Identifiable, Equatable {
        let id: UUID
        let content: String?
        let value: String?
        let confidence: Double?
        let observed_at: String?
        let ingested_at: String?
        let extraction_method: String?
        let kind: String?
        let source_slug: String?
        let trust: Double?
        let source_url: String?
    }

    struct GroupedObservation: Identifiable, Equatable {
        let observation: Observation
        let repeatCount: Int
        let firstObservedAt: String?
        let latestObservedAt: String?
        var id: UUID { observation.id }
    }

    /// Mirrors `groupRepeatedReports` in `nuke_frontend/src/pages/vehicle-profile/useFieldProvenance.ts` (#1469):
    /// collapses repeated captures of the same listing claim into one row with a repeat count.
    static func groupRepeatedObservations(_ rows: [Observation]) -> [GroupedObservation] {
        var groups: [GroupedObservation] = []
        var byKey: [String: Int] = [:]
        for row in rows {
            let key = [
                row.kind,
                row.source_slug,
                row.source_url,
                row.value,
                row.content,
                row.extraction_method
            ]
            .map { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: "\u{001F}")

            if let idx = byKey[key] {
                let prev = groups[idx]
                let obsAt = row.observed_at
                let firstAt: String? = {
                    guard let a = prev.firstObservedAt, let b = obsAt else { return prev.firstObservedAt ?? obsAt }
                    return b < a ? b : a
                }()
                let latestAt: String? = {
                    guard let a = prev.latestObservedAt, let b = obsAt else { return prev.latestObservedAt ?? obsAt }
                    return b > a ? b : a
                }()
                groups[idx] = GroupedObservation(
                    observation: prev.observation,
                    repeatCount: prev.repeatCount + 1,
                    firstObservedAt: firstAt,
                    latestObservedAt: latestAt
                )
            } else {
                byKey[key] = groups.count
                groups.append(GroupedObservation(
                    observation: row,
                    repeatCount: 1,
                    firstObservedAt: row.observed_at,
                    latestObservedAt: row.observed_at
                ))
            }
        }
        return groups
    }
}

struct FieldProvenanceSheet: View {
    let vehicleId: String
    let drill: SpecDrill
    @Environment(\.dismiss) private var dismiss

    @State private var prov: FieldProvenance?
    @State private var context: SpecContext?
    @State private var loaded = false
    @State private var loadFailed = false   // a failed trace ≠ "no source exists"
    @State private var zoomURL: String?
    @State private var zoomOpen = false
    @State private var sheetDetent: PresentationDetent = .medium

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    valueHeader
                    Divider()
                    // Context section: what this value means + how it compares
                    if let ctx = context { contextSection(ctx) }
                    if let p = prov, p.withheld == true {
                        // A field the caller may not read: private, never "no source" and never an empty card.
                        Label(FieldProvenance.withheldWords(p.withheld_reason), systemImage: "lock")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                            .accessibilityIdentifier("field-provenance-withheld")
                    } else if let p = prov {
                        sourceLine(p)
                        if let img = p.source_image_url, !img.isEmpty { sourceImage(img) }
                        if !p.imageObservations.isEmpty { imageObservationsSection(p) }
                        let cited = Set(p.imageObservations.map(\.observation_id))
                        let reports = p.observations.filter { !cited.contains($0.id) }
                        if !reports.isEmpty { observationsSection(reports) }
                        if !p.evidence.isEmpty { evidenceSection(p.evidence) }
                        if hasNothing(p) { emptyState }
                    } else if loadFailed {
                        // The trace failed — don't claim "no source exists yet".
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Couldn't trace the source", systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Retry") { Task { await load() } }
                                .font(.footnote)
                        }.padding(16)
                    } else if loaded {
                        emptyState
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Tracing source…").font(.footnote).foregroundStyle(.secondary)
                        }.padding(16)
                    }
                }
            }
            .refreshable { VehicleImageLoader.invalidate(vehicleId: vehicleId); await load() }
            .navigationTitle(drill.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large], selection: $sheetDetent)
        .task { await load() }
        .fullScreenCover(isPresented: $zoomOpen) {
            FullScreenGalleryView(images: zoomURL.map { [$0] } ?? [])
        }
    }

    // ─── Value header — the figure, its confidence, copy ─────────────────────
    private var valueHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(drill.value)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                if let c = confidenceText {
                    Label(c, systemImage: "gauge.with.dots.needle.50percent")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button { UIPasteboard.general.string = drill.value } label: {
                    Label("Copy", systemImage: "doc.on.doc").font(.caption)
                }
            }
            // Source acceptance and record time are not independent verification.
            if let v = acceptedSource {
                Label(v.aging ? "Accepted source recorded \(v.label) · may be out of date" : "Accepted source recorded \(v.label)",
                      systemImage: v.aging ? "clock.badge.exclamationmark" : "doc.text")
                    .font(.caption2)
                    .foregroundStyle(v.aging ? Color.orange : Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    @ViewBuilder private func imageObservationsSection(_ p: FieldProvenance) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("INTERPRETATIONS FROM PHOTOGRAPHS")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            Text("Inspect the photographs behind each report. A citation does not verify the vehicle's recorded value.")
                .font(.footnote).foregroundStyle(.secondary)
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
                        Button { zoomURL = url.absoluteString; zoomOpen = true } label: {
                            CachedAsyncImage(url: NukeImage.thumb(url.absoluteString, width: 700)) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                Label("Photo unavailable · tap to open", systemImage: "photo")
                                    .font(.caption).frame(maxWidth: .infinity, minHeight: 100)
                            }
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Inspect cited photograph: \(o.value ?? drill.label)")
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
                    Text(o.agent_model.map { "Model: \($0)" } ?? "Model identifier not recorded")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let method = o.extraction_method, !method.isEmpty {
                        Text("Method: \(method)").font(.caption2).foregroundStyle(.secondary)
                    }
                    if let url = webURL(o.source_url) { Link("View source", destination: url).font(.caption) }
                    if let reference = o.reference, let url = webURL(reference.url) {
                        let target = reference.pdf_page.flatMap { page -> URL? in
                            guard page > 0, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
                            parts.fragment = "page=\(page)"
                            return parts.url
                        } ?? url
                        Link("Manufacturer reference", destination: target).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
    }

    @ViewBuilder private func sourceLine(_ p: FieldProvenance) -> some View {
        if let src = p.inline_source, !src.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("RECORDED SOURCE")
                    .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                Text(src).font(.footnote).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
        }
    }

    @ViewBuilder private func sourceImage(_ url: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SOURCE PHOTO")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            Button { zoomURL = url; zoomOpen = true } label: {
                CachedAsyncImage(url: NukeImage.thumb(url, width: 1000)) { i in
                    i.resizable().scaledToFit()
                } placeholder: {
                    Color(.secondarySystemFill).frame(height: 200).overlay { ProgressView() }
                }
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            Text("The on-vehicle evidence this value was read from. Tap to enlarge.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        Divider()
    }

    @ViewBuilder private func observationsSection(_ obs: [FieldProvenance.Observation]) -> some View {
        let grouped = FieldProvenance.groupRepeatedObservations(obs)
        VStack(alignment: .leading, spacing: 10) {
            Text("OBSERVED")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            ForEach(grouped) { g in
                let o = g.observation
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let value = o.value, !value.isEmpty {
                            Text("Reported: \(value)").font(.system(.footnote, design: .monospaced))
                        }
                        Spacer(minLength: 0)
                        if g.repeatCount > 1 {
                            Text("Repeated \(g.repeatCount)×")
                                .font(.system(.caption2, design: .monospaced, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color(.tertiarySystemFill)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let c = o.content, !c.isEmpty {
                        Text(c).font(.footnote).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        ForEach(observationFacets(o), id: \.self) { facet in
                            Text(facet).font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if g.repeatCount > 1,
                           let first = whenLabel(g.firstObservedAt),
                           let latest = whenLabel(g.latestObservedAt),
                           first != latest {
                            Text("\(first) – \(latest)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        } else if let w = whenLabel(o.observed_at) {
                            Text(w).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                    if let u = o.source_url, let link = URL(string: u) {
                        Link("View source ↗", destination: link).font(.caption2)
                    }
                    if let learned = whenLabel(o.ingested_at) {
                        Text("Learned \(learned)").font(.caption2).foregroundStyle(.secondary)
                    }
                    if let method = o.extraction_method, !method.isEmpty {
                        Text(method).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
    }

    @ViewBuilder private func evidenceSection(_ ev: [FieldProvenance.Evidence]) -> some View {
        let timeline = ev.sorted { ($0.at ?? "") > ($1.at ?? "") }   // newest first = the chronology
        VStack(alignment: .leading, spacing: 10) {
            Text("EVIDENCE · NEWEST FIRST")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            ForEach(Array(timeline.enumerated()), id: \.element.id) { idx, e in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(e.source_type ?? "source").font(.footnote.weight(.medium))
                        if idx == 0 {   // the current reading
                            Text("LATEST").font(.system(.caption2, design: .monospaced).weight(.bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                .foregroundStyle(Color.accentColor)
                        }
                        Spacer()
                        if let w = whenLabel(e.at) {
                            Text(w).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        if let c = pct(e.confidence) {
                            Text(c).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                        }
                        if e.verified == true {
                            Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(.green)
                        }
                    }
                    if let r = e.reasoning, !r.isEmpty {
                        Text(r).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("We have this on file but haven't confirmed where it came from yet.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    // ─── helpers ─────────────────────────────────────────────────────────────
    private func hasNothing(_ p: FieldProvenance) -> Bool {
        (p.inline_source?.isEmpty != false) && p.source_image_url == nil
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
        guard let d = f.date(from: String(iso.prefix(10))) else { return String(iso.prefix(10)) }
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
        var f: [String] = []
        if let s = o.source_slug, !s.isEmpty { f.append(s) }
        if let t = pct(o.trust) { f.append("trust \(t)") }
        if let c = pct(o.confidence) { f.append(c) }
        if let at = o.observed_at { f.append(String(at.prefix(10))) }
        return f
    }

    private var confidenceText: String? {
        guard let raw = prov?.inline_confidence, let v = Double(raw) else { return nil }
        return pct(v).map { "Confidence \($0)" }
    }

    /// 0–1 fractions scale ×100; values already >1 are treated as whole percent.
    private func pct(_ v: Double?) -> String? {
        guard let v else { return nil }
        let p = v <= 1.0 ? v * 100 : v
        return "\(Int(p.rounded()))%"
    }

    private func load() async {
        loadFailed = false
        // Load context and provenance in parallel
        async let contextTask: SpecContext? = {
            do {
                return try await SupabaseService.client
                    .rpc("get_spec_context", params: [
                        "p_vehicle_id": vehicleId,
                        "p_field": drill.field,
                        "p_value": drill.value
                    ])
                    .execute()
                    .value
            } catch {
                NSLog("NukeCapture spec context failed: %@", String(describing: error))
                return nil
            }
        }()
        do {
            prov = try await SupabaseService.client
                .rpc("get_field_provenance",
                     params: ["p_vehicle_id": vehicleId, "p_field": drill.field])
                .execute()
                .value
            if !loaded, prov?.imageObservations.isEmpty == false { sheetDetent = .large }
        } catch {
            loadFailed = true
            NSLog("NukeCapture field provenance failed: %@", String(describing: error))
        }
        context = await contextTask
        loaded = true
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
                        Text("Source: \(src)")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding(16)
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
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(16)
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
                .padding(16)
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

// ─── Retained financial evidence and session testimony ─────────────────────
// No row or confirmation here is a reconciled cash/investment measure. The legacy
// session cost is total_job_cost (labor + parts + tools), without a currency field.
// Existing confirmation writes testimony only; it does not verify payment.

private struct LedgerEvidenceSheet: View {
    typealias Row = InvestmentProof.Audit.Row
    let drill: LedgerDrill
    let vehicleId: UUID?
    var onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var confirmed: Set<UUID> = []   // statements accepted by the existing writer
    @State private var working: UUID?
    @State private var failed: Set<UUID> = []      // RPC failed — surface, don't swallow
    @State private var unavailableReceipts: Set<UUID> = []
    @State private var detent: PresentationDetent = .medium

    private func recordedNumber(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "Not returned" }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }

    private var unconfirmedCount: Int {
        drill.rows.filter { $0.confirmed == false && !confirmed.contains($0.id) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    switch drill.kind {
                    case .receipts:
                        Text("Reported totals are rounded; currency is not returned in this record list. Open a source for its current lines and currency. A receipt alone does not establish payment or allocation.")
                    case .payments:
                        Text("Payment reports and contribution statements use the records' USD field; amounts in this list are rounded. A method or reference alone does not verify who paid or received funds.")
                    case .labor:
                        Text("Rounded session values may include labor, parts and tool depreciation. Currency is not returned. Confirmation records a statement about the session; it does not verify hours, who performed work, or payment.")
                        if unconfirmedCount > 0 {
                            Text("\(unconfirmedCount) session\(unconfirmedCount == 1 ? "" : "s") awaiting confirmation.")
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(drill.rows) { row in
                    switch drill.kind {
                    case .receipts:
                        if let vehicleId {
                            NavigationLink {
                                ReceiptEvidenceView(receiptId: row.id, vehicleId: vehicleId) {
                                    unavailableReceipts.insert(row.id)
                                    onChanged()
                                }
                                .onAppear { detent = .large }
                            } label: { receiptRow(row) }
                            .accessibilityIdentifier("receipt-source-\(row.id.uuidString.lowercased())")
                        } else { receiptRow(row) }
                    case .payments: paymentRow(row)
                    case .labor:    laborRow(row)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(drill.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear { if drill.kind != .receipts { detent = .large } }
    }

    @ViewBuilder private func receiptRow(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.vendor ?? "Receipt source").font(.footnote)
            if let date = row.date {
                Text("Recorded date \(String(date.prefix(10)))").font(.caption2).foregroundStyle(.secondary)
            }
            if unavailableReceipts.contains(row.id) {
                Text("Source detail unavailable").font(.caption).foregroundStyle(.secondary)
            } else {
                RootedValueView(label: "Rounded reported total", value: recordedNumber(row.amount), status: .attributed)
                    .accessibilityIdentifier("receipt-total-\(row.id.uuidString.lowercased())")
            }
        }
    }

    @ViewBuilder private func paymentRow(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.counterparty ?? row.description ?? "Payment report").font(.footnote)
            if let date = row.date {
                Text("Recorded date \(String(date.prefix(10)))").font(.caption2).foregroundStyle(.secondary)
            }
            if let method = row.method {
                RootedValueView(label: "Method as recorded", value: JobWords.humanize(method), status: .recorded)
            }
            if let direction = row.direction {
                RootedValueView(label: "Direction as recorded", value: JobWords.humanize(direction), status: .recorded)
            }
            RootedValueView(label: row.method == "owner_attestation" ? "Stated value (USD)" : "Reported amount (USD)",
                            value: recordedNumber(row.amount), status: .attributed)
                .accessibilityIdentifier("payment-value-\(row.id.uuidString.lowercased())")
            if let reference = row.confirmation, !reference.isEmpty {
                RootedValueView(label: "Recorded reference", value: reference, status: .attributed)
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func laborRow(_ row: Row) -> some View {
        let isConfirmed = row.confirmed == true || confirmed.contains(row.id)
        VStack(alignment: .leading, spacing: 6) {
            Text(row.date.map { "Recorded day " + String($0.prefix(10)) } ?? "Session day not returned")
                .font(.footnote)
            RootedValueView(label: "Rounded session value", value: recordedNumber(row.cost), status: .recorded)
                .accessibilityIdentifier("session-value-\(row.id.uuidString.lowercased())")
            if isConfirmed {
                RootedValueView(label: "Confirmation", value: "Session confirmation recorded", status: .attributed)
                    .accessibilityIdentifier("session-confirmation-\(row.id.uuidString.lowercased())")
            } else if working == row.id {
                ProgressView()
            } else if failed.contains(row.id) {
                Text("Confirmation could not be verified.").font(.caption).foregroundStyle(.secondary)
                Button { Task { await confirm(row.id) } } label: {
                    Label("Retry confirmation", systemImage: "exclamationmark.arrow.circlepath")
                }.buttonStyle(.bordered).controlSize(.small).tint(.red)
                    .accessibilityIdentifier("session-confirm-\(row.id.uuidString.lowercased())")
            } else if row.confirmed == false {
                Button("Confirm session record") { Task { await confirm(row.id) } }
                    .buttonStyle(.bordered).controlSize(.small)
                    .accessibilityIdentifier("session-confirm-\(row.id.uuidString.lowercased())")
            } else {
                Text("Confirmation not returned").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }

    private func confirm(_ id: UUID) async {
        working = id
        defer { working = nil }
        struct P: Encodable { let p_session_id: String; let p_confirm: Bool }
        do {
            let reply: SessionConfirmationReceipt = try await SupabaseService.client
                .rpc("confirm_work_session", params: P(p_session_id: id.uuidString, p_confirm: true))
                .execute().value
            // A refusal is HTTP 200 with ok:false. Only the exact successful
            // acknowledgement records a statement; transport success is not it.
            guard reply.acknowledges(id) else {
                failed.insert(id)
                return
            }
            failed.remove(id)
            confirmed.insert(id)   // testimony accepted; not a cash/proven promotion
            onChanged()            // refresh the existing record read
        } catch {
            failed.insert(id)      // surface it — the row shows Retry, not silence
            NSLog("NukeCapture confirm_work_session failed: %@", String(describing: error))
        }
    }
}
