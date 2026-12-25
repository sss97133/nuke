// ConciergeService.swift — auth (forked from the capture app's SupabaseService)
// + the grounding-organ client.
//
// Auth rides supabase-swift exactly as the capture app proved it (Keychain
// session, SIWA id-token exchange). The organ calls (`ground`/`assemble`/
// `rules`) go over plain URLSession to the concierge-ground edge function —
// the app NEVER reads fact tables directly and NEVER invents a value; every
// claim arrives with its source DNA or an honest demotion status.

import AuthenticationServices
import CoreLocation
import Foundation
import Supabase

enum ConciergeService {
    /// Anon-key client — auth, and a person's own plans and deletion request. RLS
    /// denies the concierge tables to anon and authenticated roles by design; facts
    /// flow through the organ.
    static let client = SupabaseClient(
        supabaseURL: Config.supabaseURL,
        supabaseKey: Config.supabaseAnonKey,
        options: SupabaseClientOptions(
            auth: SupabaseClientOptions.AuthOptions(emitLocalSessionAsInitialSession: true)
        )
    )

    // ─── Auth (verbatim contract from the capture app) ───────────────────────

    static var currentUserId: String? {
        client.auth.currentUser?.id.uuidString.lowercased()
    }

    static var currentUserEmail: String? {
        client.auth.currentUser?.email
    }

    static var usesApple: Bool {
        client.auth.currentUser?.identities?.contains { $0.provider == "apple" } ?? false
    }

    static func signIn(email: String, password: String) async throws {
        try await client.auth.signIn(email: email, password: password)
    }

    static func signInWithApple(idToken: String, nonce: String) async throws {
        try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(
                provider: .apple,
                idToken: idToken,
                nonce: nonce
            )
        )
    }

    /// This phone only: the same account may be open in Nuke. The session leaves the
    /// phone before the server hears, so a failed call still signs out.
    static func signOut() async {
        try? await client.auth.signOut(scope: .local)
    }

    /// Clears the account's name and profile now and queues its sign-in for closing,
    /// the same call the Nuke app makes.
    static func requestAccountDeletion() async throws {
        try await client.rpc("request_account_deletion").execute()
    }

    private struct DeletionRequest: Decodable { let status: String }

    /// Whether a deletion asked for has been carried out: the person's own row says so,
    /// or the auth server no longer accepts the account. No connection, a busy server or
    /// a page from something in between is no answer.
    static func accountIsDeleted() async -> Bool {
        do {
            _ = try await client.auth.session
            let asked: [DeletionRequest] = try await client.from("account_deletion_requests")
                .select("status").execute().value
            return asked.first?.status == "processed"
        } catch AuthError.api(_, let code, _, let response) {
            return code != .unexpectedFailure && response.statusCode < 500 && response.statusCode != 429
        } catch {
            return false
        }
    }

    enum PasswordReset { case sent, tooMany, failed }

    /// Asked for directly: the library's own call ties the mailed link to a key only
    /// this phone holds, and the link opens on the web page that sets the password.
    static func requestPasswordReset(email: String) async -> PasswordReset {
        var parts = URLComponents(url: Config.supabaseURL.appendingPathComponent("auth/v1/recover"),
                                  resolvingAgainstBaseURL: false)!
        parts.percentEncodedQueryItems = [URLQueryItem(
            name: "redirect_to", value: "https%3A%2F%2Fnuke.ag%2Freset-password%3Ffrom%3Dapp")]
        var req = URLRequest(url: parts.url!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(["email": email])
        let response = try? await URLSession.shared.data(for: req).1
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return .sent
        case 429: return .tooMany
        default: return .failed
        }
    }

    /// Why a sign-in failed, in words a guest can act on.
    static func plainWords(_ error: Error) -> String {
        if error is URLError { return "No connection. Check it, then try again." }
        guard let code = (error as? AuthError)?.errorCode else { return "That didn’t go through. Try again in a moment." }
        switch code {
        case .invalidCredentials: return "That email and password don’t match an account."
        case .validationFailed: return "Check the email address, then try again."
        case .overRequestRateLimit: return "Too many tries. Wait a few minutes, then try again."
        case .userBanned: return "This account is closed."
        default: return "That didn’t go through. Try again in a moment."
        }
    }

    // ─── The organ wire ──────────────────────────────────────────────────────

    struct Brief: Codable, Equatable {
        var needs: [String]
        var guests: Int?
        var arrival: String?     // yyyy-MM-dd
        var departure: String?   // yyyy-MM-dd
        var budget_weekly: Double?
        var notes: String?
    }

    /// A claim's value can be a number or a string in the wire JSON.
    enum ClaimValue: Codable, Equatable {
        case number(Double)
        case text(String)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Double.self) { self = .number(n); return }
            self = .text(try c.decode(String.self))
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .number(let n): try c.encode(n)
            case .text(let s): try c.encode(s)
            }
        }

        /// Display form. Numbers render grouped, no fake precision.
        var display: String {
            switch self {
            case .text(let s): return s
            case .number(let n):
                let f = NumberFormatter()
                f.numberStyle = .decimal
                f.maximumFractionDigits = n.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2
                return f.string(from: NSNumber(value: n)) ?? String(n)
            }
        }
    }

    struct Claim: Codable, Equatable {
        let label: String
        let value: ClaimValue?
        let unit: String?
        let currency: String?
        let status: String        // GROUNDED | PROJECTED | SOURCING | ON_REQUEST
        let source: String?
        let method: String?
        let observed_at: String?
        let bindable: Bool
        let price_observation_id: String?
    }

    struct Candidate: Codable, Equatable, Identifiable {
        let entity_type: String
        let entity_id: String
        let name: String
        let region: String?
        let lead_image: String?
        let claims: [String: Claim]
        var id: String { entity_id }
    }

    struct NeedNode: Codable, Equatable {
        let need: String
        let via: String
        let relation: String
        let depth: Int
    }

    struct GroundedNeed: Codable, Equatable, Identifiable {
        let need: String
        let via: String
        let relation: String
        let depth: Int
        let candidates: [Candidate]
        let demoted: String?
        var id: String { need }
    }

    struct GroundResponse: Codable {
        let need_tree: [NeedNode]
        let grounded: [GroundedNeed]
    }

    struct AssembledQuote: Codable {
        let id: String
        let status: String
        let created_at: String?
    }

    struct AssembleResponse: Codable {
        let quote: AssembledQuote
        let sourcing_tasks: Int
    }

    struct Rule: Codable, Equatable {
        let trigger_need: String
        let implies_need: String
        let relation: String
        let priority: Int
    }

    private struct RulesResponse: Codable { let rules: [Rule] }
    private struct OrganError: Codable { let error: String }

    private static func call<T: Decodable>(_ payload: [String: Any], timeout: TimeInterval = 60) async throws -> T {
        #if DEBUG
        // Screenshot loop / offline contract: LOFFICIEL_DEBUG_OFFLINE=1 makes
        // every organ call fail like a dead link. The offline-first fallbacks
        // in this file had no way to be exercised on a simulator with perfect
        // wifi, which is precisely how a fallback that silently drops the
        // magazine layer survived. Release ignores it.
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_OFFLINE"] != nil {
            throw URLError(.notConnectedToInternet)
        }
        #endif
        var req = URLRequest(url: Config.groundFunctionURL)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout   // short on offline-first paths → fast local fallback
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Signed-in JWT when present (P7 promote path); anon otherwise.
        let token = client.auth.currentSession?.accessToken ?? Config.supabaseAnonKey
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode(OrganError.self, from: data))?.error
                ?? String(data: data, encoding: .utf8) ?? "unknown"
            throw NSError(domain: "ConciergeService", code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func briefDict(_ brief: Brief) throws -> [String: Any] {
        let data = try JSONEncoder().encode(brief)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    static func ground(_ brief: Brief) async throws -> GroundResponse {
        try await call(["action": "ground", "brief": briefDict(brief)])
    }

    static func assemble(_ brief: Brief, selections: [String: String]? = nil) async throws -> AssembleResponse {
        var payload: [String: Any] = ["action": "assemble", "brief": try briefDict(brief)]
        if let selections { payload["selections"] = selections }
        return try await call(payload)
    }

    /// The active anticipation graph, for the on-device T0 cache.
    static func fetchRules() async throws -> [Rule] {
        let res: RulesResponse = try await call(["action": "rules"])
        return res.rules
    }

    // ─── The island map ──────────────────────────────────────────────────────

    struct MapPin: Codable, Identifiable {
        let org_id: String
        let name: String
        let concierge_category: String
        let relevance_tier: Int
        let phone: String?
        let lead_image: String?
        let lat: Double
        let lon: Double
        /// House-featured (Guestbook) — prominence is curated, never inherited.
        var featured: Bool? = nil
        var featured_page: Int? = nil
        /// Geocode grade: address-grade points (`address`, `poi`, `rooftop`,
        /// `field_survey`) collapse to a particle; only the genuinely coarse
        /// grades (`locality`/`city_fallback`) render as heat — coarse data
        /// never fakes a point. See `isParticle`.
        var precision: String? = nil
        /// Mirrored mark (org-assets/marks/…): the store's own face on the map.
        /// Optional — old carried directories decode nil and keep the stone.
        var logo: String? = nil
        /// The authentication level (0–6) + band — the map reads as the
        /// spectrum. Optional so old carried directories still decode.
        var auth_score: Int? = nil
        var auth_band: String? = nil
        var id: String { org_id }
        var isFeatured: Bool { featured ?? false }
        /// Deeply embedded maisons glow; the rest are quieter by band.
        var isEmbedded: Bool { (auth_score ?? 0) >= 5 }
        /// A point renders unless its geocode is genuinely coarse. The old
        /// whitelist (`== "address"`) silently dropped every OTHER precise
        /// grade — `poi` most of all — so Eden Rock (the island's lone
        /// openstreetmap POI) had no marker at all despite an exact
        /// Apple-confirmed coordinate. Blacklisting the two coarse grades is
        /// the same electron rule stated the robust way: new precise grades
        /// render by default; only locality/city_fallback stay heat.
        var isParticle: Bool {
            switch precision ?? "address" {
            case "locality", "city_fallback": return false
            default: return true
            }
        }
        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }

        /// A pin-less door into an org profile (the house, a brand, search) —
        /// the dossier's identity block fills in the real fields on load.
        static func bare(orgId: String, name: String, category: String = "house") -> MapPin {
            MapPin(org_id: orgId, name: name, concierge_category: category,
                   relevance_tier: 1, phone: nil, lead_image: nil, lat: 0, lon: 0)
        }

        /// The name as the house would print it — the registry ships ALL-CAPS
        /// legal strings with literal HTML entities (59% of the payload, audit
        /// 2026-07-18 blocker #12). Client stopgap until the ingest cleans it.
        var displayName: String { Self.displayName(name) }

        static func displayName(_ raw: String) -> String {
            var s = raw
            for (ent, ch) in [("&#039;", "'"), ("&#39;", "'"), ("&amp;", "&"), ("&quot;", "\""), ("&eacute;", "é"), ("&egrave;", "è")] {
                s = s.replacingOccurrences(of: ent, with: ch)
            }
            s = s.replacingOccurrences(of: #"\s+(SAS|SARL|SASU|EURL|SNC)\b.*$"#,
                                       with: "", options: [.regularExpression, .caseInsensitive])
                 .trimmingCharacters(in: .whitespaces)
            // Only tame strings that are SHOUTING; mixed-case names pass through.
            guard s == s.uppercased(), s.rangeOfCharacter(from: .lowercaseLetters) == nil else { return s }
            let particles: Set<String> = ["de", "la", "le", "les", "du", "des", "et", "au", "aux", "d'", "l'"]
            let words = s.lowercased().split(separator: " ").enumerated().map { i, w -> String in
                let word = String(w)
                // Tokens with digits or ≤2 letters stay as shipped (MC2, SBH, TV).
                if word.rangeOfCharacter(from: .decimalDigits) != nil || word.count <= 2 { return word.uppercased() }
                if i > 0 && particles.contains(word) { return word }
                // Apostrophe compounds: l'opticien → L'Opticien.
                if let apos = word.firstIndex(of: "'"), word.distance(from: word.startIndex, to: apos) <= 1 {
                    let head = String(word[...apos]).capitalized
                    let tail = String(word[word.index(after: apos)...]).capitalized
                    return head + tail
                }
                return word.capitalized
            }
            return words.joined(separator: " ")
        }
    }

    struct Pulse: Codable, Hashable {
        let org_id: String?
        let headline: String
        let note: String?
        let starts_at: String
        let ends_at: String
        let source: String
    }

    private struct MapResponse: Codable { let pins: [MapPin]; var pulse: [Pulse] = [] }

    /// Live pulses from the last map fetch — the whisper the voice speaks from.
    static private(set) var livePulse: [Pulse] = []

    /// Every luxury-relevant org with real coordinates. Pure catalog read.
    /// The island. Carried directory → serve from disk instantly (works with no
    /// signal), then refresh in the background and hand the caller the live set
    /// through `onRefresh`.
    ///
    /// THE BUG THIS FIXES: the background call already fetched `res.pins` and
    /// then kept only `res.pulse`, discarding them. A carried island therefore
    /// froze at whatever was downloaded first, forever — measured on device, the
    /// map rendered 233 villas against the endpoint's live 356, and the category
    /// chips (truthfully) counted the stale array. The directory download is
    /// silent and automatic on first run, so every install past its first launch
    /// was reading a snapshot that could never update.
    ///
    /// Offline contract preserved: `try?` means a failed or timed-out refresh
    /// simply never calls back, and the carried snapshot stands. The live set
    /// REPLACES only on success, and only when it actually differs — an
    /// identical payload must not re-seat ~1,100 annotations and jump the map.
    static func mapPins(onRefresh: (@MainActor @Sendable ([MapPin]) -> Void)? = nil) async throws -> [MapPin] {
        if IslandStore.shared.isDownloaded {
            let local = IslandStore.shared.pins()
            Task {
                let res: MapResponse
                do { res = try await call(["action": "map"], timeout: 8) }
                catch {
                    // A failed refresh is legitimate offline behaviour, but it
                    // also LOOKS exactly like the frozen-island bug this
                    // function was written to fix. Name it so the next one is
                    // findable instead of being read off the pin count.
                    Diagnostics.degraded("map refresh", subject: "island", error)
                    return
                }
                livePulse = res.pulse
                guard !res.pins.isEmpty else { return }          // never blank the island
                let same = res.pins.count == local.count
                    && Set(res.pins.map(\.org_id)) == Set(local.map(\.org_id))
                guard !same else { return }                      // no-op refresh: no re-render
                await MainActor.run { onRefresh?(res.pins) }
            }
            return local
        }
        let res: MapResponse = try await call(["action": "map"])
        livePulse = res.pulse
        return res.pins
    }

    // ─── The carried directory (offline-first) ───────────────────────────────

    /// Download the whole island for offline use — the real directory the
    /// client carries. Returns the org count landed.
    @discardableResult
    static func downloadDirectory() async throws -> Int {
        let snap: IslandStore.Snapshot = try await call(["action": "directory"], timeout: 120)
        try IslandStore.shared.save(snap)
        livePulse = snap.pulse
        return snap.orgs.count
    }

    // ─── The dossier (the loupe's payload) ───────────────────────────────────

    struct DossierOrg: Codable {
        let org_id: String?
        let instagram: String?
        let website: String?
        let subcategory: String?
        var description: String? = nil
    }


    struct MenuItem: Codable {
        let item: String?
        let price_eur: Double?
    }

    struct FeatureDetails: Codable {
        let menu_items: [MenuItem]?
        let chef: String?
        let description_verbatim: String?
    }

    struct DossierFeature: Codable {
        let page: Int
        let printed_page: Int?
        let feature_kind: String
        let details: FeatureDetails?
        let source_url: String?
        /// The actual printed page, served from the house's own mirror.
        var page_image_url: String? = nil
        /// TRUE for L'Officiel house publications (they LEAD the record); FALSE
        /// for third-party citations (rendered separately, gated on evidence).
        var house: Bool = true
        /// The citing publication + issue, from the row's OWN publication —
        /// never a hard-coded label (the "Guest Book 2024" bug).
        var pub_label: String? = nil
        var issue_label: String? = nil

        /// TRUE only when the row carries reader-visible editorial content (a
        /// menu, chef, or verbatim line) — a page-image-only citation belongs in
        /// the spread rail, not a repeated full-page section.
        var hasReadableDetail: Bool {
            (details?.menu_items?.isEmpty == false)
            || (details?.chef?.isEmpty == false)
            || (details?.description_verbatim?.isEmpty == false)
        }
    }

    struct Product: Codable, Identifiable {
        let id: String
        var org_id: String? = nil          // present in the directory snapshot
        let name: String
        let kind: String
        let price: Double?
        let currency: String?
        let description: String?
        let observed_at: String?
        let trust: String?
        let provenance: ProductProvenance?
        var org_id_value: String { org_id ?? "" }
        var priceLabel: String {
            guard let price else { return "on request" }
            let sym = (currency ?? "EUR") == "EUR" ? "€" : "$"
            return "\(Int(price))\(sym)"
        }
    }

    /// One org as the downloadable directory carries it — enough for the map
    /// and a full dossier with no signal.
    struct DirectoryOrg: Codable {
        let org_id: String
        let name: String
        let concierge_category: String
        let relevance_tier: Int
        let phone: String?
        let lead_image: String?
        let instagram: String?
        let website: String?
        let description: String?
        let photos: [String]?
        let lat: Double
        let lon: Double
        let precision: String?
        let featured: Bool?
        let featured_page: Int?
        var logo: String? = nil
        var auth_score: Int? = nil
        var auth_band: String? = nil

        var asPin: MapPin {
            MapPin(org_id: org_id, name: name, concierge_category: concierge_category,
                   relevance_tier: relevance_tier, phone: phone, lead_image: lead_image,
                   lat: lat, lon: lon, featured: featured, featured_page: featured_page,
                   precision: precision, logo: logo, auth_score: auth_score, auth_band: auth_band)
        }
        var asDossierOrg: DossierOrg {
            DossierOrg(org_id: org_id, instagram: instagram, website: website,
                       subcategory: nil, description: description)
        }
    }

    struct ProductProvenance: Codable {
        let page_image_url: String?
        let url: String?
    }

    struct StoryEvent: Codable, Hashable {
        let at: String
        let label: String
        let source: String
    }

    /// The org-profile spine (operator, 2026-07-18: "the pages that define org
    /// profiles are an undeveloped domain"): EVERY org id resolves to the same
    /// identity shape — the house itself, brands, boutiques. Sections render by
    /// what the substrate holds; absence stays honest.
    struct OrgIdentity: Codable {
        let org_id: String
        let name: String?
        let category: String?
        let city: String?
        let logo: String?
        let instagram: String?
        let website: String?
        let phone: String?
        let lead_image: String?
        let lat: Double?
        let lon: Double?
        let featured: Bool?
        var guestbook_pages: [Int] = []

        /// Tolerant by construction — see `MagazineFootprint.init(from:)`.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            org_id     = try c.decode(String.self, forKey: .org_id)   // the one real requirement
            name       = try c.decodeIfPresent(String.self, forKey: .name)
            category   = try c.decodeIfPresent(String.self, forKey: .category)
            city       = try c.decodeIfPresent(String.self, forKey: .city)
            logo       = try c.decodeIfPresent(String.self, forKey: .logo)
            instagram  = try c.decodeIfPresent(String.self, forKey: .instagram)
            website    = try c.decodeIfPresent(String.self, forKey: .website)
            phone      = try c.decodeIfPresent(String.self, forKey: .phone)
            lead_image = try c.decodeIfPresent(String.self, forKey: .lead_image)
            lat        = try c.decodeIfPresent(Double.self, forKey: .lat)
            lon        = try c.decodeIfPresent(Double.self, forKey: .lon)
            featured   = try c.decodeIfPresent(Bool.self, forKey: .featured)
            guestbook_pages = try c.decodeIfPresent([Int].self, forKey: .guestbook_pages) ?? []
        }
    }

    /// The org's record in the magazines, through the org↔brand seam — every
    /// linked advertiser's ads + editorial across all issues, the mag layer's
    /// own dedup'd truth (Chrome Hearts: 70 pages / 9 issues, was showing 1).
    ///
    /// DECODES TOLERANTLY, on purpose. Swift's synthesized `init(from:)` does
    /// NOT honour a stored property's default value — `var by_issue = []` reads
    /// as "optional" but compiles to a REQUIRED key that throws `keyNotFound`
    /// when the server omits it. Measured 2026-07-19 against the live payload:
    /// deleting `by_issue` failed the whole `Dossier`, magazine and all. Paired
    /// with a `try?` at the call site that turned the throw into a silently
    /// poorer screen, one absent key is indistinguishable from a dead network.
    /// The defaults below are real because this initialiser makes them real.
    struct MagazineFootprint: Codable {
        let name: String?
        let total: Int
        let issues: Int
        var ads: Int? = nil
        var editorial: Int? = nil
        var by_issue: [IssueRow] = []
        struct IssueRow: Codable, Hashable {
            let slug: String
            var title: String? = nil
            var date: String? = nil
            var cover: String? = nil
            var count: Int? = nil
            /// THE PAGES THEMSELVES. The endpoint has always sent this array;
            /// the struct didn't declare it, so every page number was dropped at
            /// decode and the footprint could only ever say "20 pages" — a count
            /// with nothing behind it. Owner, 2026-07-19: "if youre gonna show
            /// the pages show the pages." Tenet 1 — never ship a static number.
            var pages: [Int] = []

            /// Tolerant by construction — see `MagazineFootprint.init(from:)`.
            /// `pages` reads as optional and is not: without this, an issue row
            /// that omits it would throw and take the entire dossier with it.
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                slug  = try c.decode(String.self, forKey: .slug)
                title = try c.decodeIfPresent(String.self, forKey: .title)
                date  = try c.decodeIfPresent(String.self, forKey: .date)
                cover = try c.decodeIfPresent(String.self, forKey: .cover)
                count = try c.decodeIfPresent(Int.self, forKey: .count)
                pages = try c.decodeIfPresent([Int].self, forKey: .pages) ?? []
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name      = try c.decodeIfPresent(String.self, forKey: .name)
            total     = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
            issues    = try c.decodeIfPresent(Int.self, forKey: .issues) ?? 0
            ads       = try c.decodeIfPresent(Int.self, forKey: .ads)
            editorial = try c.decodeIfPresent(Int.self, forKey: .editorial)
            by_issue  = try c.decodeIfPresent([IssueRow].self, forKey: .by_issue) ?? []
        }
    }

    /// The authentication level — the profile's measured position on the
    /// spectrum absent→embedded, each axis carrying its evidence and, when
    /// absent, the production service that fills it. The app IS this measure.
    struct Authentication: Codable {
        let score: Int
        let of: Int
        let band: String            // absent | emerging | established | embedded
        var axes: [Axis] = []
        var gaps: [Gap] = []
        struct Axis: Codable, Hashable {
            let key: String
            let present: Bool
            let evidence: String
            var dispatch: String? = nil
        }
        struct Gap: Codable, Hashable { let need: String; let dispatch: String }

        /// Tolerant by construction — see `MagazineFootprint.init(from:)`.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            score = try c.decodeIfPresent(Int.self, forKey: .score) ?? 0
            of    = try c.decodeIfPresent(Int.self, forKey: .of) ?? 6
            band  = try c.decodeIfPresent(String.self, forKey: .band) ?? "absent"
            axes  = try c.decodeIfPresent([Axis].self, forKey: .axes) ?? []
            gaps  = try c.decodeIfPresent([Gap].self, forKey: .gaps) ?? []
        }
    }

    /// The villa weld — the property substrate behind a villa pin, reached
    /// through the org's `canonical_property_id` link (357 of 362 pins welded
    /// 2026-07-20; before it every villa dossier was an empty shell). Beds,
    /// rates, agencies, place — each value tracing to an observation. Rates
    /// are REPORTED, never bound: the bind gate owns bindability, this block
    /// only says "from" — and "on request" when the substrate can't defend a
    /// number (the standing price rule).
    struct Villa: Codable {
        let name: String?
        var quartier: String? = nil
        var region: String? = nil
        var bedrooms: Bedrooms? = nil
        var sleeps: Double? = nil
        var agencies: [String] = []
        var channel_count: Int? = nil
        var calendar_status: String? = nil
        var nearest_dining_m: Double? = nil
        var amenities_within_1km: Double? = nil
        var price: Price? = nil
        var seasons: [Season] = []
        var lead_image: String? = nil
        var source_url: String? = nil
        struct Bedrooms: Codable, Hashable { var min: Double? = nil; var max: Double? = nil }
        struct Price: Codable, Hashable {
            var from: Double? = nil
            var unit: String? = nil
            var currency: String? = nil
            var seasonal: Bool? = nil
            var on_request: Bool? = nil
        }
        struct Season: Codable, Hashable {
            var season_label: String? = nil
            var rate: Double? = nil
            var rate_unit: String? = nil
            var currency: String? = nil
            var source: String? = nil
            var observed_at: String? = nil
        }

        /// Tolerant by construction — see `MagazineFootprint.init(from:)`.
        /// Numerics decode as Double (Postgres numeric arrives fractional);
        /// inner shapes under `try?` so one malformed leg costs itself only.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            quartier = try? c.decodeIfPresent(String.self, forKey: .quartier)
            region = try? c.decodeIfPresent(String.self, forKey: .region)
            bedrooms = try? c.decodeIfPresent(Bedrooms.self, forKey: .bedrooms)
            sleeps = try? c.decodeIfPresent(Double.self, forKey: .sleeps)
            agencies = (try? c.decodeIfPresent([String].self, forKey: .agencies)) ?? []
            channel_count = try? c.decodeIfPresent(Int.self, forKey: .channel_count)
            calendar_status = try? c.decodeIfPresent(String.self, forKey: .calendar_status)
            nearest_dining_m = try? c.decodeIfPresent(Double.self, forKey: .nearest_dining_m)
            amenities_within_1km = try? c.decodeIfPresent(Double.self, forKey: .amenities_within_1km)
            price = try? c.decodeIfPresent(Price.self, forKey: .price)
            seasons = (try? c.decodeIfPresent([Season].self, forKey: .seasons)) ?? []
            lead_image = try? c.decodeIfPresent(String.self, forKey: .lead_image)
            source_url = try? c.decodeIfPresent(String.self, forKey: .source_url)
        }
    }

    struct Dossier: Codable {
        let org: DossierOrg?
        let features: [DossierFeature]
        /// Third-party citations (non-L'Officiel), evidence-gated on the server:
        /// competitors render in a separate, secondary block or not at all.
        var other_citations: [DossierFeature] = []
        var products: [Product] = []
        var photos: [String] = []
        var story: [StoryEvent] = []
        var identity: OrgIdentity? = nil
        var authentication: Authentication? = nil
        var magazine: MagazineFootprint? = nil
        var villa: Villa? = nil

        /// TRUE when this is the carried directory stub, not the live record —
        /// it holds the org, its products and its photos, and NOTHING else: no
        /// identity, no measure, no magazine. The screen must say so; a record
        /// that quietly drops the org's best-documented layer is the silent
        /// failure this whole file was audited for.
        var carried: Bool = false

        init(org: DossierOrg?, features: [DossierFeature], products: [Product] = [],
             photos: [String] = [], story: [StoryEvent] = [], carried: Bool = false) {
            self.org = org; self.features = features; self.products = products
            self.photos = photos; self.story = story; self.carried = carried
        }

        /// Tolerant by construction — see `MagazineFootprint.init(from:)`. Only
        /// the envelope is required; every layer is allowed to be absent,
        /// because absence of a layer must cost that layer and nothing more.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            org      = try c.decodeIfPresent(DossierOrg.self, forKey: .org)
            features = try c.decodeIfPresent([DossierFeature].self, forKey: .features) ?? []
            other_citations = try c.decodeIfPresent([DossierFeature].self, forKey: .other_citations) ?? []
            products = try c.decodeIfPresent([Product].self, forKey: .products) ?? []
            photos   = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
            story    = try c.decodeIfPresent([StoryEvent].self, forKey: .story) ?? []
            identity = try c.decodeIfPresent(OrgIdentity.self, forKey: .identity)
            authentication = try c.decodeIfPresent(Authentication.self, forKey: .authentication)
            magazine = try c.decodeIfPresent(MagazineFootprint.self, forKey: .magazine)
            villa    = try? c.decodeIfPresent(Villa.self, forKey: .villa)
            carried  = false                                  // never on the wire
        }
    }

    /// Everything the substrate holds on one org. Online: the full dossier
    /// (features + story). Offline / bad signal: the carried directory dossier
    /// (org + every product + photos) — served fast after a short network
    /// attempt fails, so a dead connection never hangs the loupe.
    ///
    /// THE FALLBACK IS NOT FREE, and this function used to pretend it was. The
    /// carried stub holds org + products + photos and NOTHING else — no
    /// identity, no measure, no magazine — so for the best-documented maisons
    /// on the island (LOUIS VUITTON 119 pages/14 issues, DIOR 106/14) taking it
    /// silently deletes the single strongest thing the substrate knows. Under
    /// `try?` a decode mismatch, an HTTP 400 and a dead link were one
    /// indistinguishable outcome, and none of them left a trace anywhere.
    ///
    /// So now: the failure is NAMED (`Diagnostics.degraded` — class, subject,
    /// coding path), the stub is FLAGGED as carried so the screen can say what
    /// it is holding, and a full-timeout retry runs behind it so the record
    /// completes itself instead of standing at the stub until the guest thinks
    /// to leave and come back. Same shape as `mapPins(onRefresh:)` above; the
    /// offline contract is unchanged — no signal still means an instant stub.
    static func dossier(orgId: String,
                        onRefresh: (@MainActor @Sendable (Dossier) -> Void)? = nil) async throws -> Dossier {
        let payload: [String: Any] = ["action": "dossier", "brief": ["org_id": orgId]]
        guard IslandStore.shared.isDownloaded else { return try await call(payload) }
        do {
            return try await call(payload, timeout: 6)
        } catch {
            Diagnostics.degraded("dossier", subject: orgId, error)
            // No stub either → the caller must see the real error, not a blank.
            guard var local = IslandStore.shared.dossier(orgId: orgId) else { throw error }
            local.carried = true
            Task {
                do {
                    let net: Dossier = try await call(payload)
                    await MainActor.run { onRefresh?(net) }
                } catch {
                    Diagnostics.degraded("dossier retry", subject: orgId, error)
                }
            }
            return local
        }
    }

    // ─── The living request thread ───────────────────────────────────────────

    struct RequestStatus: Codable, Identifiable {
        let id: String
        let status: String
        let summary: String?
        let arrival: String?
        let departure: String?
        let guests: Int?
        let lines: Int
        let sourcing_open: Int
        let sourcing_done: Int
        let created_at: String
    }

    private struct RequestsResponse: Codable { let requests: [RequestStatus] }

    /// Fresh server state for the device's requests — never cached, never
    /// invented: the thread's heartbeat is the house's actual ledger.
    static func requests(quoteIds: [String]) async throws -> [RequestStatus] {
        guard !quoteIds.isEmpty else { return [] }
        let res: RequestsResponse = try await call(["action": "requests", "brief": ["quote_ids": quoteIds]])
        return res.requests
    }

    // ─── The house wire (house devices only; key from Keychain) ─────────────

    private static var houseFunctionURL: URL {
        Config.supabaseURL.appendingPathComponent("functions/v1/concierge-house")
    }

    private static func houseCall<T: Decodable>(_ payload: [String: Any]) async throws -> T {
        guard let key = HouseKey.load() else {
            throw NSError(domain: "ConciergeService", code: 401,
                          userInfo: [NSLocalizedDescriptionKey: "no house key on this device"])
        }
        var req = URLRequest(url: houseFunctionURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(Config.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        req.setValue(key, forHTTPHeaderField: "x-house-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode(OrganError.self, from: data))?.error ?? "house wire error"
            throw NSError(domain: "ConciergeService", code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct BoardResponse: Codable { let quotes: [HouseQuote] }
    private struct OKResponse: Codable { let ok: Bool }

    static func houseBoard() async throws -> [HouseQuote] {
        let res: BoardResponse = try await houseCall(["action": "board"])
        return res.quotes
    }

    static func housePropose(quoteId: String, spokenPrice: Double?, note: String?, laborMinutes: Int?) async throws {
        var p: [String: Any] = ["action": "propose", "quote_id": quoteId]
        if let spokenPrice { p["spoken_price"] = spokenPrice }
        if let note { p["note"] = note }
        if let laborMinutes { p["labor_minutes"] = laborMinutes }
        let _: OKResponse = try await houseCall(p)
    }

    static func houseWhisper(headline: String, hours: Int) async throws {
        let _: OKResponse = try await houseCall(["action": "whisper", "headline": headline, "hours": hours])
    }
}

// ─── Claim → RootedValue bridge ──────────────────────────────────────────────

extension ConciergeService.Claim {
    /// The organ's claim statuses map 1:1 onto the RootedValue trust ladder.
    var rootStatus: RootStatus {
        switch status {
        case "GROUNDED":   return .attributed   // sourced to a real observation
        case "PROJECTED":  return .projected
        case "SOURCING":   return .pending
        case "ON_REQUEST": return .facade       // honest absence — never a number
        default:           return .pending
        }
    }

    /// Rendered value. A claim with no value renders its honest absence.
    var displayValue: String {
        guard let value else { return status == "ON_REQUEST" ? "on request" : "sourcing…" }
        var s = value.display
        if let currency { s = currency == "USD" ? "$\(s)" : "\(s) \(currency)" }
        if let unit { s += " /\(unit.replacingOccurrences(of: "per_", with: ""))" }
        return s
    }

    /// Freshness line — only when the claim genuinely carries a date.
    var decayLine: String? {
        guard let observed_at, !observed_at.isEmpty else { return nil }
        return String(observed_at.prefix(10))
    }
}
