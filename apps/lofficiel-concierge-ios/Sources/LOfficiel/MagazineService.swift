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

    struct Issue: Identifiable, Hashable {
        let id: String            // publication uuid
        let slug: String
        let title: String
        let publisher: String
        let pageCount: Int
        let issueNumber: String?
        let date: String?         // yyyy-MM-dd

        var coverURL: URL { MagazineService.pageURL(slug: slug, page: 1) }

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
    }

    struct BrandTag: Identifiable, Hashable {
        let id = UUID()
        let name: String
        let category: String?
    }

    /// A fashion credit parsed from a caption (the `garments` table).
    struct GarmentCredit: Identifiable, Hashable {
        let id = UUID()
        let category: String?
        let product: String?
        let brand: String?
    }

    struct PageEntities: Hashable {
        var people: [PersonTag] = []
        var brands: [BrandTag] = []
        var credits: [GarmentCredit] = []
        var isEmpty: Bool { people.isEmpty && brands.isEmpty && credits.isEmpty }
    }

    // ─── Image URLs ──────────────────────────────────────────────────────────

    /// Full public storage URL for a page image (public bucket, no auth).
    static func pageURL(slug: String, page: Int) -> URL {
        let path = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        return Config.supabaseURL
            .appendingPathComponent("storage/v1/object/public/\(bucket)/\(path)/page-\(page).jpg")
    }

    /// Render-endpoint URL sized for a frame (reuses NukeImage's contain rule so
    /// portrait pages are never cropped). Shelf covers ~420px, reader ~1400px.
    static func pageRenderURL(slug: String, page: Int, width: Int) -> URL? {
        NukeImage.thumb(pageURL(slug: slug, page: page).absoluteString, width: width)
    }

    // ─── Reads (PostgREST, anon — the public editorial layer) ────────────────

    private static func restGET(_ path: String, query: [URLQueryItem]) async throws -> [[String: Any]] {
        var comps = URLComponents(
            url: Config.supabaseURL.appendingPathComponent("rest/v1/\(path)"),
            resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        var req = URLRequest(url: comps.url!)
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
        let rows = try await restGET("publications", query: [
            .init(name: "select", value: "id,slug,title,publisher_slug,page_count,issue_number,publication_date,storage_cover_path"),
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
            return Issue(
                id: id,
                slug: slug,
                title: (r["title"] as? String) ?? slug,
                publisher: (r["publisher_slug"] as? String) ?? "",
                pageCount: pc,
                issueNumber: r["issue_number"] as? String,
                date: r["publication_date"] as? String)
        }
    }

    // Mirror of the web route's BRAND_NOISE / person filters.
    private static let brandNoise: Set<String> = [
        "str", "l'officiel", "lofficiel", "lofficier_stbarth", "n/a", "unknown", "logo",
    ]
    private static let personNoise: Set<String> = ["str", "model"]

    /// Normalize a bounding box to 0…1 (verbatim port of the web's normBox).
    private static func normBox(_ b: Any?) -> CGRect? {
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
        return r.width > 0 && r.height > 0 ? r : nil
    }

    /// Per-page entity map for one issue — the reader's live control table.
    /// Merges `publication_pages.spatial_tags` (people/brands) with `garments`
    /// (fashion credits), keyed by page number. Same shape the web serves.
    static func entities(pubId: String) async throws -> [Int: PageEntities] {
        async let pageRowsT = restGET("publication_pages", query: [
            .init(name: "select", value: "page_number,spatial_tags"),
            .init(name: "publication_id", value: "eq.\(pubId)"),
            .init(name: "order", value: "page_number"),
            .init(name: "limit", value: "500"),
        ])
        async let garmentRowsT = restGET("garments", query: [
            .init(name: "select", value: "category,brand_name,product_name,attributes"),
            .init(name: "attributes->>publication_id", value: "eq.\(pubId)"),
            .init(name: "limit", value: "2000"),
        ])
        let (pageRows, garmentRows) = try await (pageRowsT, garmentRowsT)

        var byPage: [Int: PageEntities] = [:]

        for row in pageRows {
            guard let n = row["page_number"] as? Int,
                  let st = row["spatial_tags"] as? [String: Any], !st.isEmpty else { continue }
            var rec = byPage[n] ?? PageEntities()

            for p in (st["people_in_image"] as? [[String: Any]]) ?? [] {
                let name = ((p["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                if name.isEmpty || personNoise.contains(name.lowercased()) { continue }
                rec.people.append(PersonTag(name: name, role: p["role"] as? String, bbox: normBox(p["bounding_box"])))
            }
            for c in (st["creative_credits"] as? [[String: Any]]) ?? [] {
                let name = ((c["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                if name.isEmpty || name.lowercased() == "str" { continue }
                rec.people.append(PersonTag(name: name, role: (c["role"] as? String) ?? "credit", bbox: nil))
            }
            for b in (st["brands"] as? [[String: Any]]) ?? [] {
                let name = ((b["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                if name.isEmpty || brandNoise.contains(name.lowercased()) { continue }
                rec.brands.append(BrandTag(name: name, category: b["category"] as? String))
            }
            byPage[n] = rec
        }

        for g in garmentRows {
            guard let attrs = g["attributes"] as? [String: Any] else { continue }
            let n: Int? = (attrs["page_number"] as? Int) ?? Int((attrs["page_number"] as? String) ?? "")
            guard let page = n else { continue }
            var rec = byPage[page] ?? PageEntities()
            rec.credits.append(GarmentCredit(
                category: g["category"] as? String,
                product: g["product_name"] as? String,
                brand: g["brand_name"] as? String))
            byPage[page] = rec
        }

        return byPage
    }
}
