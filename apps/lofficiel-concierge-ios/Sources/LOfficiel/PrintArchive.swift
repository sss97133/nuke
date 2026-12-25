import Foundation

extension MagazineService {
    /// Search the two published libraries. Keep the actual edition file on
    /// every hit. A grouped brand footprint can attribute one variant's
    /// cover to the first file in an issue.
    struct Placement: Hashable {
        let issue: Issue
        var publicationID: String { issue.id }
        var slug: String { issue.slug }
        let brand: String
        let ad: Bool?
        let reading: PrintName.Reading
        let printed: Bool
        let linkedIndex: Bool
        let occurrence: Int
    }

    struct Appearance: Identifiable {
        let issue: Issue
        let page: Int
        let inPrint: Bool
        var indexed: Bool
        let caption: String?
        var placements: Set<Placement> = []
        var roles: Set<PrintName.Role> { Set(placements.map(\.reading.role)) }
        var primaryRole: PrintName.Role? { PrintName.Role.allCases.first(where:roles.contains) }
        // Filter physical witnesses before collapsing a publication. Keep the
        // actual source attached when a different cover file carries the match.
        func matching(_ role:PrintName.Role?) -> Self? {
            guard let role else { return self }
            let rows = placements.filter { $0.reading.role == role }
            guard let first = rows.sorted(by:{ $0.slug < $1.slug }).first else { return nil }
            let book = rows.first(where:{ $0.issue.id == issue.id })?.issue ?? first.issue
            let local = rows.filter { $0.issue.id == book.id }
            return Self(issue:book,page:page,inPrint:local.contains(where:\.printed),
                        indexed:local.contains(where:\.linkedIndex),caption:book.id == issue.id ? caption : nil,
                        placements:rows)
        }
        /// A grouped interior can have different words on different scans.
        /// Never quote a sibling file beneath the currently selected cover.
        var copies: [Self] {
            let groups = Dictionary(grouping:placements,by:\.publicationID)
            return groups.values.compactMap { rows -> Self? in
                guard let book = rows.first?.issue else { return nil }
                return Self(issue:book,page:page,inPrint:rows.contains(where:\.printed),
                            indexed:rows.contains(where:\.linkedIndex),caption:book.id == issue.id ? caption : nil,
                            placements:Set(rows))
            }.sorted {
                if ($0.issue.id == issue.id) != ($1.issue.id == issue.id) { return $0.issue.id == issue.id }
                return $0.issue.slug < $1.issue.slug
            }
        }
        var id: String { "\(issue.slug).\(page)" }
        var source: String {
            if inPrint { return "In print" }
            return caption == nil ? "Listed, no page text" : "Credit"
        }
    }

    struct Archive {
        var pages: [Appearance] = []
        var incomplete = false
        var savedOn:String?
        var issueCount: Int { Set(pages.map(\.issue.storyCanon)).count }
    }

    /// PostgREST imatch accepts a regular expression. Build it only from
    /// letters and digits, never from a reader's punctuation or operators.
    static func printPattern(_ term: String) -> String? {
        let plain = term.folding(options: [.diacriticInsensitive,.caseInsensitive], locale: Locale(identifier:"fr"))
        let words = plain.split { !$0.isLetter && !$0.isNumber }
        guard words.joined().count >= 2, plain.count <= 80 else { return nil }
        let letters: [Character:String] = [
            "a":"[aàáâäãå]","c":"[cç]","e":"[eèéêë]","i":"[iìíîï]",
            "n":"[nñ]","o":"[oòóôöõø]","u":"[uùúûü]","y":"[yÿý]"
        ]
        let pattern = words.map { word in word.map { letters[$0] ?? String($0) }.joined() }
            .joined(separator:"[^[:alnum:]]{1,}")
        return "\\m" + pattern + "\\M"
    }

    static func archive(_ term: String, shelf: [Issue]) async throws -> Archive {
        let name = PrintName(term)
        guard printPattern(term) != nil, let pattern = name.pattern else { return Archive() }
        let books = shelf.filter { ownedPublishers.contains($0.publisher) && $0.pageCount > 0 }
        guard !books.isEmpty else { throw URLError(.resourceUnavailable) }
        let ids = "in.(\(books.map(\.id).joined(separator:",")))"
        let slugs = "in.(\(books.map(\.slug).joined(separator:",")))"
        let match = "imatch." + pattern
        // Cap very broad requests, explicitly reporting a partial result.
        let limit = URLQueryItem(name:"limit", value:"500")
        async let text = try? restGET("publication_pages", timeout:8, query:[
            .init(name:"select", value:"publication_id,id,page_number,page_type,extracted_text,brands:spatial_tags->brands,businesses:spatial_tags->businesses,people:spatial_tags->people_mentioned,places:spatial_tags->locations"),
            .init(name:"publication_id", value:ids), .init(name:"extracted_text", value:match),
            .init(name:"order", value:"publication_id,page_number"), limit])
        async let tags = try? restGET("mag_brand_page_facts", timeout:8, query:[
            .init(name:"select", value:"slug,page_number,page_id,vphash,brand,is_ad"),
            .init(name:"slug", value:slugs), .init(name:"brand", value:match),
            .init(name:"order", value:"slug,page_number,brand"), limit])
        async let pieces = try? restGET("garments", timeout:8, query:[
            .init(name:"select", value:"publication_id:attributes->>publication_id,page_number:attributes->>page_number,category,brand_name,product_name,credit:attributes->>credit,suspect:attributes->>suspect"),
            .init(name:"attributes->>publication_id", value:ids), .init(name:"brand_name",value:match),
            .init(name:"order", value:"id"), limit])
        let results = await (text,tags,pieces)
        try Task.checkCancellation()
        return collect(shelf:books, text:results.0, tags:results.1, pieces:results.2,name:name)
    }

    /// Short transcriptions checked against the public scan. They never
    /// create a page hit or inherit a page-wide advertising classification.
    private struct ScanCaption: Decodable {
        let pageID, vphash: String
        let lines: [String]
        static let published: [Self] = {
            guard let url = Bundle.main.url(forResource:"ScanCaptions",withExtension:"json",subdirectory:"GuideFolio"),
                  let bytes = try? Data(contentsOf:url) else { return [] }
            return (try? JSONDecoder().decode([Self].self,from:bytes)) ?? []
        }()
    }

    private struct FilePage {
        let issue:Issue
        let page:Int
        var printRow:[String:Any]?
        var index:[[String:Any]] = []
        var garments:[[String:Any]] = []

        func resolve(_ name:PrintName?) -> Appearance {
            var hit = Appearance(issue:issue,page:page,inPrint:printRow != nil,indexed:!index.isEmpty,
                                 caption:garments.first?["category"] as? String)
            guard let name else { return hit }
            let printID = printRow?["id"] as? String
            let exact = index.filter { name.forms.contains(normalized($0["brand"] as? String)) }
            let tags = exact.filter { printID != nil && $0["page_id"] as? String == printID }
            let owned = garments.filter { name.forms.contains(normalized($0["brand_name"] as? String)) }
            var neighbors = index.compactMap { row -> String? in
                guard let printID, row["page_id"] as? String == printID else { return nil }
                return row["brand"] as? String
            }
            neighbors += garments.compactMap { $0["brand_name"] as? String }
            func titles(_ field:String) -> [String] {
                (printRow?[field] as? [[String:Any]] ?? []).compactMap {
                    $0["suspect"] as? Bool == true ? nil : $0["name"] as? String
                }
            }
            let brands = titles("brands")
            let active = brands.contains { name.forms.contains(normalized($0)) }
            neighbors += brands + titles("businesses")
            let body = printRow?["extracted_text"] as? String ?? ""
            let pageType = printRow?["page_type"] as? String ?? ""
            var readings = name.readings(body,pageType:pageType,related:neighbors,
                                         people:titles("people"),places:titles("places"),
                                         supported:active || !tags.isEmpty || !owned.isEmpty)
            // Recover missing words only from the same indexed file and scan.
            // A new extraction, different image or conflicting witness wins.
            if printRow == nil, !exact.isEmpty {
                let sources = ScanCaption.published.filter { source in
                    !source.pageID.isEmpty && !source.vphash.isEmpty && exact.allSatisfy {
                        ($0["page_id"] as? String) == source.pageID && ($0["vphash"] as? String) == source.vphash
                    }
                }
                if sources.count == 1, let caption = sources.first {
                    for line in caption.lines {
                        readings += name.readings(line,supported:true).map { use in
                            var reading = use
                            reading.transcribed = true
                            return reading
                        }
                    }
                }
                if !readings.isEmpty { hit = Appearance(issue:issue,page:page,inPrint:true,indexed:true,caption:hit.caption) }
            }
            let printedCount = readings.count
            // A garment is a separate witness. Never substitute its words
            // for a competing occurrence in the actual page text.
            if body.isEmpty {
                for record in owned {
                    guard let caption = record["credit"] as? String, let product = record["product_name"] as? String,
                          name.supportsCredit(product:product,caption:caption) else { continue }
                    readings += name.readings(caption,supported:true)
                }
            }
            if readings.isEmpty {
                readings = [.init(role:.review,reason:"The page doesn’t say more about this name.",excerpt:"")]
            }
            // An unanchored page classification cannot be assigned to
            // one occurrence when the same name has competing meanings.
            let linked = !tags.isEmpty && readings.allSatisfy { $0.role.qualifies }
            let flags = Set(tags.map { $0["is_ad"] as? Bool })
            for (offset,reading) in readings.enumerated() {
                hit.placements.insert(.init(issue:issue,brand:name.key,
                    ad:linked && flags.count == 1 ? (flags.first ?? nil) : nil,reading:reading,
                    printed:offset < printedCount,linkedIndex:linked,occurrence:offset))
            }
            return hit
        }
    }

    static func collect(shelf:[Issue], text:[[String:Any]]?, tags:[[String:Any]]?, pieces:[[String:Any]]?,
                        name:PrintName? = nil) -> Archive {
        let byID = Dictionary(shelf.map { ($0.id,$0) }, uniquingKeysWith: { first,_ in first })
        let bySlug = Dictionary(shelf.map { ($0.slug,$0) }, uniquingKeysWith: { first,_ in first })
        var partial = [text,tags,pieces].contains { $0 == nil || ($0?.count ?? 0) >= 500 }
        var matches: [String:FilePage] = [:]
        for (source,rows) in [text,tags,pieces].enumerated() {
            for row in rows ?? [] {
                if row["suspect"] as? Bool == true || row["suspect"] as? String == "true" { continue }
                let issue = source == 1 ? bySlug[row["slug"] as? String ?? ""] : byID[row["publication_id"] as? String ?? ""]
                guard let issue,
                      let page = row["page_number"] as? Int ?? Int(row["page_number"] as? String ?? ""),
                      page > 0, page <= issue.pageCount else { partial = true; continue }
                let key = "\(issue.slug).\(page)"
                var file = matches[key] ?? FilePage(issue:issue,page:page)
                switch source {
                case 0: file.printRow = row
                case 1: file.index.append(row)
                default: file.garments.append(row)
                }
                matches[key] = file
            }
        }
        return groupPages(matches.values.map { $0.resolve(name) },incomplete:partial)
    }

    fileprivate static func groupPages(_ matches:[Appearance],incomplete:Bool = false) -> Archive {
        // Keep separate covers. Repeated interior pages across cover
        // variants count once. Prefer the copy carrying the printed words.
        let grouped = Dictionary(grouping:matches) { hit in
            hit.page == 1 ? hit.id : "\(hit.issue.storyCanon):\(hit.page)"
        }
        let pages = grouped.values.compactMap { group -> Appearance? in
            var hit = group.sorted {
                let a = $0.primaryRole?.qualifies == true, b = $1.primaryRole?.qualifies == true
                if a != b { return a }
                if $0.inPrint != $1.inPrint { return $0.inPrint }
                if ($0.caption != nil) != ($1.caption != nil) { return $0.caption != nil }
                if $0.indexed != $1.indexed { return $0.indexed }
                return $0.id < $1.id
            }.first
            hit?.placements = Set(group.flatMap(\.placements))
            hit?.indexed = group.contains(where: \.indexed)
            return hit
        }.sorted {
            if $0.issue.date != $1.issue.date { return ($0.issue.date ?? "") > ($1.issue.date ?? "") }
            if $0.issue.storyCanon != $1.issue.storyCanon { return $0.issue.storyCanon < $1.issue.storyCanon }
            if $0.page != $1.page { return $0.page < $1.page }
            return $0.id < $1.id
        }
        return Archive(pages:pages,incomplete:incomplete)
    }
}

extension MagazineService {
    static func canCompare(_ credit:GarmentCredit) -> Bool {
        guard !credit.imageOnly, let brand = credit.brand, let product = credit.product,
              normalized(product).split(separator:" ").count >= 2 else { return false }
        guard let caption = credit.citation, printPattern(brand) != nil, printPattern(product) != nil else { return false }
        return PrintName(brand).supportsCredit(product:product,caption:caption)
    }

    /// The same credit can occur in two editions. Wording alone never
    /// identifies a physical sample, or even a specific runway look.
    static func otherCredits(_ credit:GarmentCredit,in issue:Issue) async throws -> Archive {
        let identity = PrintName(credit.brand ?? "")
        guard canCompare(credit), let maker = identity.pattern,
              let item = printPattern(credit.product ?? "") else { return Archive() }
        let books = try await issues().filter { $0.storyCanon != issue.storyCanon }
        guard !books.isEmpty else { return Archive() }
        let rows = try await restGET("garments",timeout:8,query:[
            .init(name:"select",value:"publication_id:attributes->>publication_id,page_number:attributes->>page_number,category,brand_name,product_name,credit:attributes->>credit,suspect:attributes->>suspect"),
            .init(name:"attributes->>publication_id",value:"in.(\(books.map(\.id).joined(separator:",")))"),
            .init(name:"brand_name",value:"imatch.^" + maker + "$"),
            .init(name:"product_name",value:"imatch.^" + item + "$"),
            .init(name:"order",value:"id"),.init(name:"limit",value:"500")])
        let supported = rows.filter { row in
            guard let caption = row["credit"] as? String, let product = row["product_name"] as? String,
                  identity.forms.contains(normalized(row["brand_name"] as? String)),
                  normalized(product) == normalized(credit.product) else { return false }
            return identity.supportsCredit(product:product,caption:caption)
        }
        var result = collect(shelf:books,text:[],tags:[],pieces:supported)
        if rows.count >= 500 { result.incomplete = true }
        return result
    }
}

extension MagazineService {
    /// Public page pointers only. Live results replace them, even for zero
    /// matches. A missing term here never means the live archive is empty.
    struct BrandIndex: Decodable {
        let date:String
        let books:[Issue]
        let aliases:[String:String?]
        let printed,indexed:[String:[String:[Int]]]

        static let bundled:Self? = {
            guard let url = Bundle.main.url(forResource:"BrandPages",withExtension:"json",subdirectory:"GuideFolio"),
                  let bytes = try? Data(contentsOf:url) else { return nil }
            return try? JSONDecoder().decode(Self.self,from:bytes)
        }()

        func find(_ term:String,allowed:[Issue]?) -> Archive? {
            let names = PrintName(term,catalog:self).forms
            guard names.contains(where:{ indexed[$0] != nil }) else { return nil }
            let eligible = (allowed ?? books).filter { book in
                ownedPublishers.contains(book.publisher) &&
                    books.contains { $0.id == book.id && $0.slug == book.slug }
            }
            let copies = Dictionary(eligible.map { ($0.slug,$0) },uniquingKeysWith:{ first,_ in first })
            var hits:[String:Appearance] = [:]
            let sources = names.flatMap { [(true,printed[$0]),(false,indexed[$0])] }
            for (inPrint,source) in sources {
                for (slug,pages) in source ?? [:] {
                    guard let book = copies[slug] else { continue }
                    for page in pages where page > 0 && page <= book.pageCount {
                        let key = slug + "." + String(page)
                        let prior = hits[key]
                        hits[key] = Appearance(issue:book,page:page,inPrint:inPrint || prior?.inPrint == true,
                                               indexed:!inPrint || prior?.indexed == true,caption:nil)
                    }
                }
            }
            guard !hits.isEmpty else { return nil }
            var result = groupPages(Array(hits.values))
            result.savedOn = date
            return result
        }
    }
}

extension MagazineService.Archive {
    func preferComplete(_ saved:Self?) -> Self {
        guard incomplete, let saved else { return self }
        // A failed source can still leave live matches absent from the snapshot.
        var result = MagazineService.groupPages(pages + saved.pages,incomplete:true)
        result.savedOn = saved.savedOn
        return result
    }
}
