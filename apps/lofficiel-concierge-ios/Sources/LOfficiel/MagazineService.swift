// MagazineService.swift — the reading room's data layer.
//
// WEB PARITY (the standing law): the website is the source of truth. This
// mirrors the web reader's data model VERBATIM — the same Supabase project,
// the same `publications` / `publication_pages.spatial_tags` / `garments`
// tables, and the SAME noise filters + bbox normalization the web's
// `/api/mag/[slug]/pages` and `/analysis` routes apply. Numbers must match the
// website exactly; this file invents nothing.
//
// These publication tables are the PUBLIC editorial layer — anon-readable by
// RLS, exactly as the public /read web page consumes them. That is a different
// contract from the concierge PRICING facts (villa/dining), which must route
// through the grounding organ and never be read raw. Editorial entities
// (brands/people/garment credits a vision model detected in print) are not
// priced claims; a garment credit shows its brand + product and NEVER a price
// it can't defend (RootStatus governs the render).

import CoreGraphics
import Foundation

enum MagazineService {
    static let bucket = "magazines"

    /// Publishers the house owns the rights to show (mirror of the web's
    /// OWNED_PUBLISHERS + BRANDS map in src/lib/publications.ts).
    static let ownedPublishers = ["lofficiel_stbarth", "lofficiel_riviera"]

    // ─── Models ──────────────────────────────────────────────────────────────

    struct Issue: Identifiable, Hashable, Codable {
        let id: String            // publication uuid
        let slug: String
        let title: String
        let publisher: String
        let pageCount: Int
        let issueNumber: String?
        let date: String?         // yyyy-MM-dd
        let season: String?       // metadata.season ("été"), canon fallback
        let year: Int?            // metadata.year, canon year source

        var coverURL: URL { MagazineService.pageURL(slug: slug, page: 1) }

        /// The story-spine key for this issue — a VERBATIM mirror of the web's
        /// `/api/mag/[slug]/pages` canon (`publisher:num:year`, num =
        /// issue_number → season → slug). `mag_stories.issue_canon` joins on it.
        var storyCanon: String {
            let trimmed = issueNumber?.trimmingCharacters(in: .whitespaces)
            let num = (trimmed?.isEmpty == false ? trimmed : nil) ?? season ?? slug
            let yr = year.map(String.init) ?? (date.map { String($0.prefix(4)) } ?? "")
            return "\(publisher):\(num):\(yr)"
        }

        /// "L'Officiel Riviera" / "L'Officiel St Barth" — the library name.
        var brandName: String {
            switch publisher {
            case "lofficiel_stbarth": return "L'Officiel St Barth"
            case "lofficiel_riviera": return "L'Officiel Riviera"
            default: return publisher
            }
        }

        var caption: String {
            var parts: [String] = []
            if let n = issueNumber, !n.isEmpty { parts.append("Issue \(n.replacingOccurrences(of: "#", with: ""))") }
            if let d = date, d.count >= 4 { parts.append(String(d.prefix(4))) }
            return parts.joined(separator: " · ")
        }
    }

    /// A person the vision model located in the page image, with the stored
    /// normalized bounding box (0…1) when present — the subject-lift fallback.
    struct PersonTag: Identifiable, Hashable {
        let id = UUID()
        let name: String
        let role: String?
        let bbox: CGRect?         // normalized 0…1, nil when off-image (a credit)
        let src: Source           // where the name came from

        /// A face located IN the image vs. a name lifted from a printed credit
        /// block. Faces become pills on the spread; printed credits render
        /// through the story-spine header, never as a people table (web parity).
        enum Source: String, Hashable { case image, credit }

        var isFace: Bool { src == .image }
    }

    /// One row of the issue's verified story spine (`mag_stories`). The spread a
    /// reader is on belongs to exactly one story; its title + credits headline
    /// the drawer instead of a raw page-level entity dump.
    struct Story: Identifiable, Hashable {
        let id: String
        let kind: String          // story | edito | cover | ad | toc | masthead
        let title: String?
        let pageStart: Int
        let pageEnd: Int
        let credits: [Credit]     // ordered role→name from the spine

        func contains(_ page: Int) -> Bool { page >= pageStart && page <= pageEnd }
        var pages: [Int] { Array(pageStart...max(pageStart, pageEnd)) }

        /// Editorial matter carries a title a reader recognizes; ads / structural
        /// pages (toc/masthead) are spine scaffolding, headlined by kind alone.
        var isEditorial: Bool { ["story", "edito", "cover"].contains(kind) }

        /// The eyebrow above the title — the kind, in the house's words.
        var kindLabel: String {
            switch kind {
            case "story": return "Story"
            case "edito": return "Editorial"
            case "cover": return "Cover"
            case "ad": return "Advertisement"
            case "toc": return "Contents"
            case "masthead": return "Masthead"
            default: return kind.capitalized
            }
        }
    }

    struct Credit: Identifiable, Hashable {
        let id = UUID()
        let role: String
        let name: String
        var label: String { role.replacingOccurrences(of: "_", with: " ").capitalized }
    }

    struct BrandTag: Identifiable, Hashable {
        let id = UUID()
        let name: String
        let category: String?
        var bbox: CGRect? = nil          // normalized 0…1 when the model placed it
    }

    /// Crop URLs from the web API arrive with a stray INTERIOR newline
    /// (`...supabase.co\n/storage/...`) — a template-literal artifact in the
    /// route. `trimmingCharacters` only strips the edges, so the interior `\n`
    /// survived and `URL(string:)` returned nil → every face crop silently
    /// dropped and the strip collapsed empty. A URL never contains whitespace,
    /// so collapsing ALL of it is the correct, defensive normalization.
    /// (Root cause is server-side; this keeps iOS correct regardless.)
    static func sanitizeURLString(_ raw: String) -> String {
        raw.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    /// The in-dock entity drill — footprint + where to shop it in the territory.
    /// A VERBATIM mirror of the web reader's `/api/mag/entity` response (same RPCs:
    /// footprint + network + stockists). Drilling a brand/person NEVER leaves the
    /// book; this is the payload that fills the dock in place.
    struct EntitySummary: Hashable {
        let name: String
        let type: String                 // "brand" | "person"
        let total: Int
        let issues: Int
        let category: String?
        let roles: [String]
        let ads: Int?
        let editorial: Int?
        let alongside: [String]
        let stockists: [Stockist]
        let faces: [Face]
        let featuredIn: [Feature]
        var published: [PublishedQuote] = []   // L'Officiel's own cited words about the brand
        var byIssue: [IssueRef] = []           // the lifetime: the entity's whole arc, per issue

        /// One issue of the entity's lifetime — which book, when, how many pages.
        /// Rendered IN CONJUNCTION with the issue in hand (the rhizomatic layer).
        struct IssueRef: Identifiable, Hashable {
            let id: String               // slug
            let slug: String
            let title: String?
            let date: String?            // yyyy-mm-dd
            let cover: String?           // storage path in the magazines bucket
            let count: Int
            let pages: [Int]
            var year: String? { date.map { String($0.prefix(4)) } }
        }

        /// A sentence the magazine actually PUBLISHED about this entity — grounded
        /// cited text (not synthesis), with the issue+page it came from so the
        /// reader can drill to the source.
        struct PublishedQuote: Identifiable, Hashable {
            let id = UUID()
            let quote: String
            let issue: String?
            let title: String?
            let slug: String
            let page: Int
        }

        /// A verified crop of this person's face on a page — the panel leads with
        /// it (a person panel without the person is a failure).
        struct Face: Identifiable, Hashable {
            let id = UUID()
            let url: String          // whitespace-stripped (the API embeds a newline)
            let slug: String
            let page: Int
            let wearing: [String]
        }

        /// The entity's headline feature story in the issue — pinned first as a
        /// hero row ("His feature · Perse in Paradise · pp. 85–100").
        struct Feature: Identifiable, Hashable {
            let id: String
            let title: String
            let issue: String
            let pageStart: Int
            let pageEnd: Int
        }

        struct Stockist: Identifiable, Hashable {
            let id = UUID()
            let boutique: String
            let orgId: String?
            let level: String?           // "exclusive" (Flagship) | "partner" (Stockist)
            let inventory: Int
            var levelLabel: String { level == "exclusive" ? "Flagship" : "Stockist" }
            var shoppable: Bool { orgId != nil && inventory > 0 }
        }
    }

    /// A piece and its evidence. A description from the image has no authority to name a maker.
    struct GarmentCredit: Identifiable, Hashable {
        let id = UUID()
        let category: String?
        let product: String?
        let brand: String?
        let printedPage:Int
        var recordID:String?
        var citation:String?
        var imageOnly = false
        var targetPage:Int?
        var subjectIndex:Int?
        var itemBox:CGRect?
        var reference:RunwayReference?
        // The extracted product field often contains partial sentences. Keep
        // it for the exact catalogue join. Show what we can cite in print.
        var creditName:String {
            [brand,category].compactMap { $0?.trimmingCharacters(in:.whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "Fashion credit"
        }
        var detail:String? {
            guard let category, !category.isEmpty, category.lowercased() != creditName.lowercased() else { return nil }
            let label = category.replacingOccurrences(of:"_",with:" ")
            return label.prefix(1).uppercased() + label.dropFirst()
        }
        var packshot: String? = nil     // attributes.packshot_url when acquired
        var shop: [ShopLink] = []        // real products in a house-run store (JOIN, not a guess)
    }

    /// A credited piece linked to a REAL product in a house-run boutique (e.g.
    /// Jacques Zolty) — the closed loop: page → the exact product → the boutique.
    /// Present only when the store is one the house runs; a JOIN, never a guess.
    struct ShopLink: Identifiable, Hashable {
        let productId: String
        let productName: String
        let price: Double?
        let currency: String
        let image: String?
        let orgId: String
        let url: String
        var id: String { productId }
    }

    struct PageEntities: Hashable {
        var people: [PersonTag] = []
        var brands: [BrandTag] = []
        var credits: [GarmentCredit] = []
        var subjects: [Wearer] = []
        var wardrobe: [GarmentCredit] = []
        var printText: String?
        var pageID: String?
        var isEmpty: Bool { people.isEmpty && brands.isEmpty && credits.isEmpty }
    }

    // ─── Image URLs ──────────────────────────────────────────────────────────

    /// Full public storage URL for a page image (public bucket, no auth).
    static func pageURL(slug: String, page: Int) -> URL {
        let path = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        return Config.supabaseURL
            .appendingPathComponent("storage/v1/object/public/\(bucket)/\(path)/page-\(page).jpg")
    }

    /// Fetch each published JPEG directly. The fragment is a local decode size
    /// for the contact sheet and never goes over the wire.
    static func pageRenderURL(slug: String, page: Int, width: Int) -> URL? {
        let original = pageURL(slug: slug, page: page)
        guard width < 1000 else { return original }
        return URL(string: original.absoluteString + "#mag-width=\(max(1, width))")
    }

    // ─── Reads (PostgREST, anon — the public editorial layer) ────────────────

    static func restGET(_ path: String, timeout:TimeInterval = 60, query: [URLQueryItem]) async throws -> [[String: Any]] {
        #if DEBUG
        // Honor the same simulator failure mode as ConciergeService.
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_OFFLINE"] != nil {
            throw URLError(.notConnectedToInternet)
        }
        #endif
        var comps = URLComponents(
            url: Config.supabaseURL.appendingPathComponent("rest/v1/\(path)"),
            resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        var req = URLRequest(url: comps.url!,timeoutInterval:timeout)
        req.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(Config.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw NSError(domain: "MagazineService", code: (resp as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: body])
        }
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    /// The shelf: every owned, self-hosted issue, newest first.
    static func issues() async throws -> [Issue] {
        let rows = try await restGET("publications", timeout:8, query: [
            .init(name: "select", value: "id,slug,title,publisher_slug,page_count,issue_number,publication_date,storage_cover_path,metadata"),
            .init(name: "publisher_slug", value: "in.(\(ownedPublishers.joined(separator: ",")))"),
            .init(name: "order", value: "publication_date.desc.nullslast"),
            .init(name: "limit", value: "200"),
        ])
        return rows.compactMap { r in
            guard let id = r["id"] as? String,
                  let slug = r["slug"] as? String,
                  let pc = r["page_count"] as? Int, pc > 0,
                  r["storage_cover_path"] is String   // self-hosted only
            else { return nil }
            let meta = r["metadata"] as? [String: Any]
            // Print proofs are part of the production archive only.
            guard meta?["hidden"] as? Bool != true, meta?["hidden"] as? String != "true" else { return nil }
            let year: Int? = (meta?["year"] as? Int) ?? Int((meta?["year"] as? String) ?? "")
            return Issue(
                id: id,
                slug: slug,
                title: (r["title"] as? String) ?? slug,
                publisher: (r["publisher_slug"] as? String) ?? "",
                pageCount: pc,
                issueNumber: r["issue_number"] as? String,
                date: r["publication_date"] as? String,
                season: meta?["season"] as? String,
                year: year)
        }
    }

    /// The verified story spine for one issue, ordered by page — the mirror of
    /// the web route's `mag_stories` read (`issue_canon = <storyCanon>`, only
    /// `status = verified`, which anon RLS exposes). Empty is a valid answer
    /// (an issue the spine hasn't been verified for yet).
    /// The verified spine for one issue, consumed from the web reader's own
    /// `/api/mag/<slug>/pages` route (its `stories` field) — ONE source of truth,
    /// so the cover-variant star fix (cover rows carry THIS variant's cover_star,
    /// not the collapsed representative) is inherited automatically. Parity forever.
    static func stories(slug: String) async throws -> [Story] {
        guard let url = URL(string: "\(webBase)/api/mag/\(slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug)/pages") else { return [] }
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = j["stories"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String,
                  let ps = r["page_start"] as? Int,
                  let pe = r["page_end"] as? Int else { return nil }
            var credits: [Credit] = []
            if let c = r["credits"] as? [String: Any] {
                for (role, v) in c {
                    let name = ((v as? String) ?? "").trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { credits.append(Credit(role: role, name: name)) }
                }
            }
            return Story(
                id: id,
                kind: (r["kind"] as? String) ?? "story",
                title: (r["title"] as? String)?.trimmingCharacters(in: .whitespaces),
                pageStart: ps,
                pageEnd: pe,
                credits: credits.sorted { creditRank($0.role) < creditRank($1.role) })
        }
    }

    /// Byline order the house reads a masthead in: lead image-makers first.
    private static func creditRank(_ role: String) -> Int {
        switch role.lowercased() {
        case "photographer": return 0
        case "stylist": return 1
        case "author", "writer": return 2
        case "creative_director", "art_director": return 3
        default: return 9
        }
    }

    // Mirror of the web route's BRAND_NOISE / person filters, plus category
    // words that leak in as "brands" (the "hospitality" pill): a category is not
    // a brand, and drilling one returns total=0. The canonicalizer fixes these
    // server-side; this keeps the dock resilient if one slips through.
    static let brandNoise: Set<String> = [
        "str", "l'officiel", "lofficiel", "lofficier_stbarth", "n/a", "unknown", "logo",
        "hospitality", "hotel", "hotels", "dining", "restaurant", "restaurants",
        "fashion", "beauty", "jewelry", "jewellery", "watches", "spa", "wellness",
        "nightlife", "real estate", "lifestyle", "travel", "art", "culture",
    ]
    private static let personNoise: Set<String> = ["str", "model"]

    /// Normalize a bounding box to 0…1 (verbatim port of the web's normBox).
    static func normBox(_ b: Any?) -> CGRect? {
        // analyze_pages_v2 writes corners, unlike the legacy x/y/width/height.
        if let corners = b as? [Double], corners.count == 4,
           corners.allSatisfy({ (0...1).contains($0) }),
           corners[0] < corners[2], corners[1] < corners[3] {
            return CGRect(x:corners[0],y:corners[1],width:corners[2]-corners[0],height:corners[3]-corners[1])
        }
        guard let d = b as? [String: Any] else { return nil }
        func num(_ keys: [String]) -> Double? {
            for k in keys { if let v = d[k] as? Double { return v }; if let v = d[k] as? Int { return Double(v) } }
            return nil
        }
        guard let x = num(["x"]), let y = num(["y"]),
              let w = num(["w", "width"]), let h = num(["h", "height"]) else { return nil }
        let big = max(x, y, w, h)
        let s: Double = big > 1 ? ((x > 100 || w > 100) ? 1000 : 100) : 1
        let r = CGRect(x: x / s, y: y / s, width: w / s, height: h / s)
        guard r.width > 0, r.height > 0, r.minX >= 0, r.minY >= 0,
              r.maxX <= 1, r.maxY <= 1 else { return nil }
        return r
    }

    /// Per-page entity map for one issue — the reader's live control table.
    /// Merges `publication_pages.spatial_tags` (people/brands) with `garments`
    /// (fashion credits), keyed by page number. Same shape the web serves.
    /// The piece→product shop links for an issue, from the web `/pages` route
    /// (which JOINs credited garments to `concierge_products` in house-run stores).
    /// Keyed "page|brand|product" (both lowercased) so it merges onto the REST
    /// credits. Empty for issues with no house-run store links.
    static func shopLinks(slug: String) async throws -> [String: [ShopLink]] {
        let path = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        guard let url = URL(string: "\(webBase)/api/mag/\(path)/pages") else { return [:] }
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = j["pages"] as? [String: Any] else { return [:] }
        var map: [String: [ShopLink]] = [:]
        for (pageStr, v) in pages {
            guard let page = Int(pageStr), let e = v as? [String: Any],
                  let credits = e["credits"] as? [[String: Any]] else { continue }
            for c in credits {
                guard let shopArr = c["shop"] as? [[String: Any]], !shopArr.isEmpty else { continue }
                let brand = ((c["brand"] as? String) ?? "").lowercased()
                let product = ((c["product"] as? String) ?? "").lowercased()
                let links: [ShopLink] = shopArr.compactMap { s in
                    guard let orgId = s["org_id"] as? String, let name = s["product_name"] as? String else { return nil }
                    let price = (s["price"] as? Double) ?? (s["price"] as? Int).map(Double.init)
                    return ShopLink(productId: (s["product_id"] as? String) ?? UUID().uuidString,
                                    productName: name, price: price,
                                    currency: (s["currency"] as? String) ?? "EUR",
                                    image: (s["image"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                    orgId: orgId, url: (s["url"] as? String) ?? "")
                }
                if !links.isEmpty { map["\(page)|\(brand)|\(product)"] = links }
            }
        }
        return map
    }

    static func entities(pubId: String) async throws -> [Int: PageEntities] {
        async let pageRowsT = restGET("publication_pages", timeout:12, query: [
            .init(name: "select", value: "id,page_number,extracted_text,spatial_tags"),
            .init(name: "publication_id", value: "eq.\(pubId)"),
            .init(name: "order", value: "page_number"),
            .init(name: "limit", value: "500"),
        ])
        async let garmentRowsT = restGET("garments", timeout:12, query: [
            .init(name: "select", value: "id,category,brand_name,product_name,attributes"),
            .init(name: "attributes->>publication_id", value: "eq.\(pubId)"),
            .init(name: "limit", value: "2000"),
        ])
        let (pageRows, garmentRows) = try await (pageRowsT, garmentRowsT)

        return pageEntities(pageRows:pageRows,garmentRows:garmentRows)
    }

    static func pageEntities(pageRows:[[String:Any]],garmentRows:[[String:Any]]) -> [Int:PageEntities] {
        var byPage: [Int: PageEntities] = [:]

        for row in pageRows {
            guard let n = row["page_number"] as? Int else { continue }
            let st = row["spatial_tags"] as? [String:Any] ?? [:]
            var rec = PageEntities()
            rec.pageID = row["id"] as? String
            rec.printText = row["extracted_text"] as? String
            rec.readWardrobe(st,page:n)

            // QUARANTINE IS LAW HERE TOO. The nightly invariant suite marks junk
            // tags suspect:true in place (season strings as people, caption
            // echoes like "Imari Is" / brand "A Dress"). The web routes filter
            // them; this parser didn't — so 1,705 quarantined entries rendered
            // as chips (owner caught "Winter 2016 Summer 2017" as a PERSON).
            // A flag nothing reads is not a quarantine.
            for p in (st["people_in_image"] as? [[String: Any]]) ?? [] {
                if (p["suspect"] as? Bool) == true { continue }
                let name = ((p["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                if name.isEmpty || personNoise.contains(name.lowercased()) { continue }
                rec.people.append(PersonTag(name: name, role: p["role"] as? String, bbox: normBox(p["bounding_box"] ?? p["bbox"]), src: .image))
            }
            for c in (st["creative_credits"] as? [[String: Any]]) ?? [] {
                if (c["suspect"] as? Bool) == true { continue }
                let name = ((c["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                if name.isEmpty || name.lowercased() == "str" { continue }
                rec.people.append(PersonTag(name: name, role: (c["role"] as? String) ?? "credit", bbox: nil, src: .credit))
            }
            for b in (st["brands"] as? [[String: Any]]) ?? [] {
                if (b["suspect"] as? Bool) == true { continue }
                let name = ((b["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                if name.isEmpty || brandNoise.contains(name.lowercased()) { continue }
                rec.brands.append(BrandTag(name: name, category: b["category"] as? String, bbox: normBox(b["bounding_box"])))
            }
            byPage[n] = rec
        }

        for g in garmentRows {
            guard let attrs = g["attributes"] as? [String: Any] else { continue }
            let n: Int? = (attrs["page_number"] as? Int) ?? Int((attrs["page_number"] as? String) ?? "")
            guard let page = n else { continue }
            var rec = byPage[page] ?? PageEntities()
            let packshot = (attrs["packshot_url"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            rec.attach(GarmentCredit(
                category: g["category"] as? String,
                product: g["product_name"] as? String,
                brand: g["brand_name"] as? String,
                printedPage:page,
                recordID:g["id"] as? String,
                citation:attrs["credit"] as? String,
                targetPage:PrintDirection.target(g["product_name"] as? String ?? "",text:rec.printText ?? "",page:page),
                packshot: packshot))
            byPage[page] = rec
        }

        return byPage
    }

    /// The in-dock entity drill. Calls the web reader's own `/api/mag/entity`
    /// route (identical RPC join) so the app's stockists / footprint / network
    /// match the website exactly and stay in lockstep as the RPCs evolve.
    static func entitySummary(type: String, name: String) async throws -> EntitySummary {
        var comps = URLComponents(string: "\(webBase)/api/mag/entity")!
        comps.queryItems = [.init(name: "type", value: type), .init(name: "name", value: name)]
        let (data, resp) = try await URLSession.shared.data(from: comps.url!)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "MagazineService", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "entity fetch failed"])
        }
        let stockists = ((j["stockists"] as? [[String: Any]]) ?? []).map { s in
            EntitySummary.Stockist(
                boutique: (s["boutique"] as? String) ?? "Boutique",
                orgId: s["orgId"] as? String,
                level: s["level"] as? String,
                inventory: (s["inventory"] as? Int) ?? Int((s["inventory"] as? String) ?? "0") ?? 0)
        }
        let faces: [EntitySummary.Face] = ((j["faces"] as? [[String: Any]]) ?? []).compactMap { f in
            guard let rawUrl = f["url"] as? String else { return nil }
            let url = sanitizeURLString(rawUrl)
            guard !url.isEmpty, let slug = f["slug"] as? String,
                  let page = (f["page"] as? Int) ?? Int((f["page"] as? String) ?? "") else { return nil }
            return EntitySummary.Face(url: url, slug: slug, page: page,
                                      wearing: (f["wearing"] as? [String]) ?? [])
        }
        let featured: [EntitySummary.Feature] = ((j["featuredIn"] as? [[String: Any]]) ?? []).compactMap { s in
            guard let id = s["id"] as? String,
                  let title = (s["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
                  let ps = (s["pageStart"] as? Int) ?? Int((s["pageStart"] as? String) ?? "") else { return nil }
            let pe = (s["pageEnd"] as? Int) ?? Int((s["pageEnd"] as? String) ?? "") ?? ps
            return EntitySummary.Feature(id: id, title: title, issue: (s["issue"] as? String) ?? "", pageStart: ps, pageEnd: pe)
        }
        let published: [EntitySummary.PublishedQuote] = ((j["published"] as? [[String: Any]]) ?? []).compactMap { q in
            guard let quote = (q["quote"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty,
                  let slug = q["slug"] as? String,
                  let page = (q["page"] as? Int) ?? Int((q["page"] as? String) ?? "") else { return nil }
            return EntitySummary.PublishedQuote(quote: quote, issue: q["issue"] as? String,
                                                title: q["title"] as? String, slug: slug, page: page)
        }
        let byIssue: [EntitySummary.IssueRef] = ((j["byIssue"] as? [[String: Any]]) ?? []).compactMap { i in
            guard let slug = i["slug"] as? String, !slug.isEmpty else { return nil }
            let pages = ((i["pages"] as? [Any]) ?? []).compactMap { ($0 as? Int) ?? Int("\($0)") }
            return EntitySummary.IssueRef(
                id: slug, slug: slug,
                title: (i["title"] as? String)?.trimmingCharacters(in: .whitespaces),
                date: i["date"] as? String,
                cover: i["cover"] as? String,
                count: (i["count"] as? Int) ?? pages.count,
                pages: pages)
        }
        return EntitySummary(
            name: (j["name"] as? String) ?? name,
            type: type,
            total: (j["total"] as? Int) ?? 0,
            issues: (j["issues"] as? Int) ?? 0,
            category: j["category"] as? String,
            roles: (j["roles"] as? [String]) ?? [],
            ads: j["ads"] as? Int,
            editorial: j["editorial"] as? Int,
            alongside: (j["alongside"] as? [String]) ?? [],
            stockists: stockists,
            faces: faces,
            featuredIn: featured,
            published: published,
            byIssue: byIssue)
    }

    // ─── The cover powerhouse + intent capture ───────────────────────────────

    /// Everything the platform can PROVE about a cover variant (star, production,
    /// their feature inside, star-as-brand commerce, faces). Mirror of the web
    /// `/api/mag/cover/<slug>` route; absent layers are omitted, never faked.
    struct CoverInfo: Hashable {
        let star: String?
        let issueLabel: String?
        let production: Production?
        let inside: [EntitySummary.Feature]
        let stockists: [EntitySummary.Stockist]
        let faces: [EntitySummary.Face]

        struct Production: Hashable {
            let theme: String?
            let location: String?
            let dates: [String]
            let team: [Member]
            struct Member: Identifiable, Hashable { let id = UUID(); let name: String; let role: String? }
        }
    }

    static func cover(slug: String) async throws -> CoverInfo? {
        guard let url = URL(string: "\(webBase)/api/mag/cover/\(slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug)") else { return nil }
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let prod: CoverInfo.Production? = (j["production"] as? [String: Any]).map { p in
            CoverInfo.Production(
                theme: p["theme"] as? String,
                location: p["location"] as? String,
                dates: (p["dates"] as? [String]) ?? [],
                team: ((p["team"] as? [[String: Any]]) ?? []).compactMap { t in
                    guard let n = t["name"] as? String, !n.isEmpty else { return nil }
                    return CoverInfo.Production.Member(name: n, role: t["role"] as? String)
                })
        }
        let inside: [EntitySummary.Feature] = ((j["inside"] as? [[String: Any]]) ?? []).compactMap { s in
            guard let id = s["id"] as? String, let t = s["title"] as? String, !t.isEmpty,
                  let ps = (s["pageStart"] as? Int) ?? Int((s["pageStart"] as? String) ?? "") else { return nil }
            return EntitySummary.Feature(id: id, title: t, issue: "", pageStart: ps, pageEnd: ps)
        }
        let stockists = ((j["stockists"] as? [[String: Any]]) ?? []).map { s in
            EntitySummary.Stockist(boutique: (s["boutique"] as? String) ?? "Boutique",
                                   orgId: s["orgId"] as? String, level: s["level"] as? String,
                                   inventory: (s["inventory"] as? Int) ?? 0)
        }
        let faces: [EntitySummary.Face] = ((j["faces"] as? [[String: Any]]) ?? []).compactMap { f in
            guard let raw = f["url"] as? String else { return nil }
            let u = sanitizeURLString(raw)
            guard !u.isEmpty, let slug = f["slug"] as? String,
                  let page = (f["page"] as? Int) ?? Int((f["page"] as? String) ?? "") else { return nil }
            return EntitySummary.Face(url: u, slug: slug, page: page, wearing: [])
        }
        return CoverInfo(star: j["star"] as? String, issueLabel: j["issueLabel"] as? String,
                         production: prod, inside: inside, stockists: stockists, faces: faces)
    }

    /// Intent capture — "I want to talk about buying this." POSTs to the web
    /// `/api/mag/inquire`; the concierge triages in /studio. No price invented,
    /// no checkout — a routed request for a human.
    /// A stable per-install identity — minted once, persisted locally. The
    /// concierge one-ask keys off this (`clientId`), NOT a typed contact: the
    /// house already knows who the tester is, and OAuth replaces it later. Mirrors
    /// the web's keychain-minted clientId (contact fields are gone).
    static var clientId: String {
        let key = "lofficiel.concierge.clientId"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    static func inquire(subjectKind: String, subject: String, slug: String, page: Int,
                        message: String?) async throws {
        guard let url = URL(string: "\(webBase)/api/mag/inquire") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "subjectKind": subjectKind, "subject": subject,
            "context": ["slug": slug, "page": page],
            "message": message ?? "", "clientId": clientId]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(domain: "MagazineService", code: -1, userInfo: [NSLocalizedDescriptionKey: "inquiry failed"])
        }
    }

    /// The public web reader — source of truth for the entity-drill API.
    static let webBase = "https://lofficiel-concierge.vercel.app"

    // ─── Spread math (verbatim mirror of web src/lib/spreads.ts) ─────────────

    /// The bound spreads of an issue: the cover stands alone, then (2,3) (4,5)…
    /// A trailing odd page stands alone. This is the reader's paging unit.
    static func spreads(pageCount: Int) -> [[Int]] {
        guard pageCount >= 1 else { return [] }
        var out: [[Int]] = [[1]]
        var n = 2
        while n <= pageCount {
            if n + 1 <= pageCount { out.append([n, n + 1]); n += 2 }
            else { out.append([n]); n += 1 }
        }
        return out
    }

    /// The spread that contains a page (leading page first): 1→[1], even→[n,n+1],
    /// odd→[n-1,n]. Mirror of web `spreadOf`.
    static func spreadOf(_ n: Int) -> [Int] {
        if n <= 1 { return [1] }
        return n % 2 == 0 ? [n, n + 1] : [n - 1, n]
    }

    /// "Cover" / "pp. 2–3" / "p. 12" — the citation label for a spread.
    static func spreadLabel(_ n: Int, pageCount: Int? = nil) -> String {
        let s = spreadOf(n)
        if s.count == 1 { return n <= 1 ? "Cover" : "p. \(n)" }
        let a = s[0], b = s[1]
        if let pc = pageCount, b > pc { return "p. \(a)" }
        return "pp. \(a)–\(b)"
    }

    // The count and entries have a single source. Names are unique within
    // an issue. A fashion credit is one piece on one particular page.
    struct IssueIndex {
        struct Entry: Identifiable {
            let id:String
            let name:String
            let description:String?
            let page:Int
        }
        let brands:[Entry]
        let people:[Entry]
        let pieces:[Entry]

        init(_ pages:[Int:PageEntities] = [:]) {
            var brands=[String:Entry](), people=[String:Entry](), pieces=[Entry]()
            for (page,info) in pages.sorted(by:{ $0.key < $1.key }) {
                for brand in info.brands {
                    let name = brand.name.trimmingCharacters(in:.whitespacesAndNewlines)
                    let key = name.lowercased()
                    if !key.isEmpty && brands[key] == nil {
                        brands[key] = Entry(id:key,name:name,description:nil,page:page)
                    }
                }
                for person in info.people where person.isFace {
                    let name = person.name.trimmingCharacters(in:.whitespacesAndNewlines)
                    let key = name.lowercased()
                    if !key.isEmpty && people[key] == nil {
                        people[key] = Entry(id:key,name:name,description:nil,page:page)
                    }
                }
                for (line,item) in info.credits.enumerated() {
                    pieces.append(Entry(id:"\(page)-\(line)",name:item.creditName,
                                        description:item.detail,page:page))
                }
            }
            func alphabetical(_ a:Entry,_ b:Entry) -> Bool {
                a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            self.brands = brands.values.sorted(by:alphabetical)
            self.people = people.values.sorted(by:alphabetical)
            self.pieces = pieces
        }
    }
}
