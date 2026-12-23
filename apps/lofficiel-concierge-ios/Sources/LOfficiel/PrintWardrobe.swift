import Foundation

extension MagazineService {
    struct Wearer: Hashable {
        let index: Int
        let box: CGRect?
        let name: String?
    }

    struct Look {
        var subject: CGRect?
        var pieces: [GarmentCredit] = []
        var other: [GarmentCredit] = []
        var facing: Int?
    }

    static func normalized(_ value:String?) -> String {
        (value ?? "").folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"fr"))
            .split { !$0.isLetter && !$0.isNumber }.joined(separator:" ")
    }

    /// The point orders possibilities, never supplies a credit. The archive
    /// currently places people, not individual shoes, necklaces or dresses.
    static func look(at point:CGPoint?, page:Int, pages:[Int:PageEntities], vision:CGRect?,
                     references:[RunwayReference] = RunwayReference.published) -> Look {
        guard let current = pages[page] else { return Look() }
        let targets = current.subjects.filter { person in point.map { person.box?.contains($0) == true } == true }
        let selected = targets.count == 1 ? targets.first : nil
        let box = selected?.box ?? vision
        var result = Look(subject:box)
        let facing = page.isMultiple(of:2) ? page+1 : page-1
        if page > 1, facing > 1, pages[facing] != nil { result.facing = facing }

        var candidates = current.wardrobe + current.credits
        // Explicit print directions can cross a spread boundary. Do not copy
        // a whole facing page's outfit onto another photograph.
        for n in [page-1,page+1] where n > 0 {
            guard let nearby = pages[n], let text = nearby.printText, PrintDirection.hasMarker(text) else { continue }
            candidates += (nearby.wardrobe + nearby.credits).filter { $0.targetPage == page }
        }
        let y = point.flatMap { p in box.map { (p.y-$0.minY) / max(0.001,$0.height) } }
        var seen = Set<String>()
        for var c in candidates.sorted(by:{ $0.strength > $1.strength }) {
            if let target = c.targetPage, target != page { continue }
            let local = c.printedPage == page
            if local, let selected, let wearer = c.subjectIndex, wearer != selected.index { continue }
            let subjectKey = local && current.subjects.count > 1 ? String(c.subjectIndex ?? -1) : ""
            let key = [subjectKey,normalized(c.brand),normalized(c.product ?? c.category)].joined(separator:"|")
            guard seen.insert(key).inserted else { continue }
            c.targetPage = page
            if let source = pages[c.printedPage] {
                c.reference = references.first { $0.supports(c,source:source) }
            }
            if current.subjects.count > 1 && (!local || selected == nil || c.subjectIndex == nil) {
                result.other.append(c)
            } else {
                result.pieces.append(c)
            }
        }
        func ranked(_ items:[GarmentCredit]) -> [GarmentCredit] {
            func score(_ c:GarmentCredit) -> Int {
                if let point, c.printedPage == page, c.itemBox?.contains(point) == true { return 20 + c.strength }
                return c.rank(y:y)
            }
            return items.sorted { score($0) > score($1) }
        }
        if current.subjects.count == 1, let wearer = current.subjects.first, !current.credits.isEmpty {
            result.pieces = resolvingDuplicates(in:result.pieces,page:page,wearer:wearer.index)
        }
        result.pieces = ranked(result.pieces)
        result.other = ranked(result.other)
        return result
    }

    // Presentation only. Preserve both records in the source page. A caption
    // such as “Bottes” can repeat a photo annotation such as “boots”. Do not
    // use this equivalence to link a wearer, SKU or occurrence in another issue.
    private static func resolvingDuplicates(in pieces:[GarmentCredit],page:Int,wearer:Int) -> [GarmentCredit] {
        let local = pieces.filter { $0.printedPage == page }
        let houses = Dictionary(grouping:local) { normalized($0.brand) }
        var omit = Set<UUID>()
        for (house,items) in houses where !house.isEmpty && items.count == 2 {
            guard let printed = items.first(where:{ $0.recordID != nil && $0.citation != nil }),
                  let photo = items.first(where:{ $0.recordID == nil && $0.subjectIndex == wearer }),
                  photo.itemBox == nil, photo.reference == nil,
                  let noun = printed.simpleNoun, noun == photo.simpleNoun else { continue }
            omit.insert(photo.id)
        }
        return pieces.filter { !omit.contains($0.id) }
    }

    enum PrintDirection {
        private static let markers = [
            ("opposite page",0),("opposite",0),("ci contre",0),("page precedente",-1),("page suivante",1),("previous page",-1),("next page",1),
            ("page de droite",2),("page de gauche",-2),("this page",3),("cette page",3)
        ]
        static func hasMarker(_ text:String) -> Bool {
            let text = normalized(text)
            return markers.contains { text.contains($0.0) }
        }
        static func target(_ item:String, text:String, page:Int) -> Int? {
            let name = normalized(item)
            guard !name.isEmpty else { return nil }
            let content = " " + normalized(text) + " "
            guard let match = content.range(of:" "+name+" "),
                  content[match.upperBound...].range(of:" "+name+" ") == nil else { return nil }
            let before = String(content[...match.lowerBound])
            let last = markers.compactMap { phrase,offset -> (Int,Int)? in
                guard let r = before.range(of:" "+phrase+" ",options:.backwards) else { return nil }
                return (before.distance(from:r.upperBound,to:before.endIndex),offset)
            }.min { $0.0 < $1.0 }
            guard let direction = last?.1 else { return page }
            switch direction {
            case 0: return page > 1 ? (page.isMultiple(of:2) ? page+1 : page-1) : nil
            case 2: return page.isMultiple(of:2) ? page+1 : page
            case -2: return page.isMultiple(of:2) ? page : page-1
            case 3: return page
            default: return page+direction
            }
        }
    }
}

extension MagazineService.GarmentCredit {
    /// Selection can precede the shop response. Keep the chosen photograph
    /// and reference while resolving the current record's exact product links.
    func refreshingShop(in page:MagazineService.PageEntities?) -> Self {
        guard let recordID, let current = page?.credits.first(where:{
            $0.recordID == recordID && $0.printedPage == printedPage
        }) else { return self }
        var copy = self
        copy.shop = current.shop
        return copy
    }

    /// Only bare nouns or a single colour on an unverified image label.
    /// A named design or a material stays a separate choice.
    fileprivate var simpleNoun: String? {
        var words = MagazineService.normalized(product).split(separator:" ")
        if imageOnly, words.count == 2, let colour = words.first,
           ["black","white","blue","red","brown","green","yellow","pink","grey","gray"].contains(colour) {
            words.removeFirst()
        }
        guard words.count == 1 else { return nil }
        switch words.first {
        case "dress","robe": return "dress"
        case "boots","bottes": return "boots"
        case "coat","manteau": return "coat"
        case "gloves","gants": return "gloves"
        case "skirt","jupe": return "skirt"
        case "jacket","veste": return "jacket"
        case "sandals","sandales": return "sandals"
        case "shirt","chemise": return "shirt"
        case "necklace","collier": return "necklace"
        default: return nil
        }
    }

    var choiceDetail: String? {
        if recordID != nil, let noun = simpleNoun, brand != nil { return noun.capitalized }
        return detail
    }

    fileprivate var strength: Int {
        if recordID != nil { return 4 }
        if !imageOnly { return 3 }
        return brand == nil ? 1 : 2
    }

    fileprivate func rank(y:CGFloat?) -> Int {
        guard let y else { return strength }
        let label = MagazineService.normalized(category ?? product)
        // The small region at the neck overlaps a coat, shirt or dress.
        // Resolve it before the broad torso bands, below any actual item
        // box. A broad jewelry category may carry its type in the product.
        let kind = ["jewelry","jewellery","accessories","bijoux","accessoires"].contains(label)
            ? MagazineService.normalized(product) : label
        let words = Set(kind.split(separator:" ").map(String.init))
        if (0.13...0.27).contains(y),
           !words.isDisjoint(with:["collier","colliers","choker","necklace","necklaces","pendant","pendentif"]) {
            return strength + 10
        }
        let zone: ClosedRange<CGFloat>
        switch label {
        case _ where ["shoe","sandal","boot","mule","heel","sneaker","escarpin","talon","chaussure","botte"].contains(where:label.contains):
            zone = 0.84...1
        case _ where ["earring","sunglass","hat","lunette","chapeau","headband","boucles d oreille"].contains(where:label.contains):
            zone = 0...0.18
        case _ where ["necklace","collier","scarf","choker","foulard"].contains(where:label.contains):
            zone = 0.1...0.27
        case _ where ["dress","robe","gown","jumpsuit","swimsuit"].contains(where:label.contains):
            zone = 0.19...0.82
        case _ where ["jean","pants","skirt","jupe","trouser","shorts"].contains(where:label.contains):
            zone = 0.4...0.84
        case _ where ["top","shirt","blouse","jacket","veste","coat","manteau","outerwear"].contains(where:label.contains):
            zone = 0.18...0.42
        default: return strength
        }
        return strength + (zone.contains(y) ? 5 : 0)
    }
}

extension MagazineService.PageEntities {
    /// Join page and wearer evidence only for an unambiguous description and
    /// house on this same page. Keep all other credits available separately.
    mutating func attach(_ original:MagazineService.GarmentCredit) {
        var credit = original
        let key = MagazineService.normalized
        let product = " " + key(credit.product) + " "
        let brand = key(credit.brand)
        let matches = wardrobe.indices.filter { index in
            let candidate = wardrobe[index]
            let name = key(candidate.product)
            return !brand.isEmpty && key(candidate.brand) == brand && !name.isEmpty &&
                (product == " " + name + " " || (name.split(separator:" ").count >= 3 && product.hasSuffix(" " + name + " ")))
        }
        if matches.count == 1, let index = matches.first {
            let item = wardrobe.remove(at:index)
            credit.subjectIndex = item.subjectIndex
            credit.itemBox = item.itemBox
            credit.citation = credit.citation ?? item.citation
            credit.targetPage = credit.targetPage ?? item.targetPage
        }
        credits.append(credit)
    }

    mutating func readWardrobe(_ tags:[String:Any],page:Int) {
        let people = tags["people_in_image"] as? [[String:Any]] ?? []
        let text = printText ?? ""
        func clean(_ any:Any?) -> String? {
            guard let raw = (any as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
                  !["","str","null","none","unknown","n/a","model"].contains(raw.lowercased()) else { return nil }
            return raw
        }
        func piece(_ row:[String:Any], owner:Int?) -> MagazineService.GarmentCredit? {
            guard row["suspect"] as? Bool != true, let name = clean(row["garment"]) else { return nil }
            var brand = clean(row["brand"])
            if let b = brand, MagazineService.brandNoise.contains(b.lowercased()) { brand = nil }
            if let b = brand, MagazineService.normalized(b) == MagazineService.normalized(name) { return nil }
            let item = MagazineService.normalized(name)
            // Preserve a short original caption when the brand is in it.
            // A word in an article, by itself, cannot name the piece.
            let lines = text.components(separatedBy:CharacterSet(charactersIn:".\n;")).filter { part in
                guard let brand, part.count <= 200 else { return false }
                return (" " + MagazineService.normalized(part) + " ").contains(" " + MagazineService.normalized(brand) + " ")
            }
            let translations = ["dress":["robe"],"earrings":["boucles d oreilles","boucles d oreille"],
                                "necklace":["collier"],"shoes":["escarpin","escarpins","chaussures"],
                                "boots":["bottes"],"skirt":["jupe"],"hat":["chapeau"],"top":["haut"],
                                "shirt":["chemise"],"trousers":["pantalon"],"bag":["sac"]]
            let labels = [item] + (translations[item] ?? [])
            let exact = lines.filter { part in
                let words = " " + MagazineService.normalized(part) + " "
                let house = " " + MagazineService.normalized(brand) + " "
                // Only an adjacent maker can confirm an item. Allow a short,
                // known material phrase between them, never another garment,
                // a conjunction or an arbitrary span from a multi-brand line.
                let materials = [""," en soie"," en cuir"," en vermeil"," en coton"," en lin",
                                 " en laine"," en maille"," in silk"," in leather"," in cotton"]
                return labels.contains { label in
                    materials.contains { words.contains(" " + label + $0 + house) }
                }
            }
            let line = exact.count == 1 ? exact[0].trimmingCharacters(in:.whitespacesAndNewlines) : nil
            // The direction can name a piece in a list without establishing
            // its maker. Preserve that placement as an annotation only.
            let named = item.split(separator:" ").count >= 2
            var target = (line != nil || named) ? MagazineService.PrintDirection.target(name,text:text,page:page) : nil
            if target == nil, let brand, line != nil, lines.count == 1 {
                target = MagazineService.PrintDirection.target(brand,text:text,page:page)
            }
            return .init(category:name,product:name,brand:brand,printedPage:page,citation:line,
                         imageOnly:line == nil,targetPage:target,subjectIndex:owner,
                         itemBox:MagazineService.normBox(row["bbox"] ?? row["bounding_box"]))
        }
        for (index,person) in people.enumerated() where person["suspect"] as? Bool != true {
            subjects.append(.init(index:index,box:MagazineService.normBox(person["bbox"] ?? person["bounding_box"]),
                                  name:clean(person["name"])))
            for row in person["wearing"] as? [[String:Any]] ?? [] {
                if let c = piece(row,owner:index) { wardrobe.append(c) }
            }
        }
        for row in tags["garments_visible"] as? [[String:Any]] ?? [] {
            let wearer = clean(row["worn_by"])
            let matching = subjects.filter { wearer != nil && $0.name == wearer }
            if wearer != nil && matching.isEmpty { continue }
            guard let c = piece(row,owner:matching.count == 1 ? matching.first?.index : nil) else { continue }
            let copies = wardrobe.indices.filter {
                MagazineService.normalized(wardrobe[$0].brand) == MagazineService.normalized(c.brand)
                && MagazineService.normalized(wardrobe[$0].product) == MagazineService.normalized(c.product)
                && (c.subjectIndex == nil || c.subjectIndex == wardrobe[$0].subjectIndex)
            }
            if !copies.isEmpty {
                if copies.count == 1, wardrobe[copies[0]].itemBox == nil { wardrobe[copies[0]].itemBox = c.itemBox }
                continue
            }
            wardrobe.append(c)
        }
    }
}

/// A public editorial reference. A product name and its maker must both be
/// in the current caption. A visual comparison additionally needs the
/// specific page witness, and can never supply an exact-product match.
struct RunwayReference: Decodable, Hashable {
    struct Appearance: Decodable, Hashable {
        let title: String
        let source: URL
    }
    let brand, item, collection, credit: String
    let look: Int
    let image, source: URL
    let pageWitness, printedWords: String?
    let appearances: [Appearance]
    var visual: Bool { pageWitness != nil }

    static let published: [Self] = {
        guard let url = Bundle.main.url(forResource:"RunwayReferences",withExtension:"json",subdirectory:"GuideFolio"),
              let data = try? Data(contentsOf:url) else { return [] }
        return (try? JSONDecoder().decode([Self].self,from:data)) ?? []
    }()

    func supports(_ piece:MagazineService.GarmentCredit,source:MagazineService.PageEntities) -> Bool {
        let key = MagazineService.normalized
        guard key(piece.brand) == key(brand), key(piece.product) == key(item),
              !piece.imageOnly, let citation = piece.citation, let printText = source.printText,
              !item.isEmpty, !brand.isEmpty, image.scheme == "https", self.source.scheme == "https" else { return false }
        let line = key(citation)
        let identity = MagazineService.PrintName(brand)
        guard !identity.blocked, (" " + key(printText) + " ").contains(" " + line + " ") else { return false }
        if let pageWitness {
            let uses = identity.readings(citation,supported:true)
            return pageWitness == source.pageID && printedWords != nil && line == key(printedWords)
                && uses.count == 1 && uses[0].role == .piece
        }
        return identity.supportsCredit(product:item,caption:citation)
    }
}
