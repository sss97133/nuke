import Foundation

extension MagazineService {
    /// Names retrieve candidates. They never establish a placement, grant or SKU.
    struct PrintName {
        let key: String
        let forms: Set<String>
        let blocked: Bool
        let catalogued: Bool
        private let phrases: [[String]]
        private let longer: [String]

        init(_ text:String, catalog:BrandIndex? = .bundled) {
            let term = normalized(text)
            let aliases = catalog?.aliases ?? [:]
            let canonical = aliases[term] ?? nil
            blocked = aliases.keys.contains(term) && canonical == nil
            key = canonical ?? term
            var names: Set<String> = [term]
            if let canonical {
                names.insert(canonical)
                for (alias,owner) in aliases where owner == canonical { names.insert(alias) }
            }
            forms = names
            phrases = names.sorted { $0.count > $1.count }.map { $0.components(separatedBy:" ") }
            catalogued = canonical != nil || catalog?.indexed[term] != nil
            // A joint collection in the catalog retains its own identity.
            longer = aliases.keys.filter { other in
                !names.contains(other) && names.contains { (" " + other + " ").contains(" " + $0 + " ") }
            }
        }

        var pattern: String? {
            let parts = forms.sorted().compactMap { printPattern($0) }
            return parts.isEmpty ? nil : "(" + parts.joined(separator:"|") + ")"
        }

        /// A repeated credit must place this exact product beside this
        /// maker. "Dress by A. Accessories by B" cannot link B to the dress.
        func supportsCredit(product:String,caption:String) -> Bool {
            let item = normalized(product)
            guard !blocked, !item.isEmpty, !key.isEmpty else { return false }
            let uses = readings(caption,supported:true)
            guard uses.count == 1, let role = uses.first?.role, role != .other, role != .retail else { return false }
            let words = " " + normalized(uses[0].excerpt) + " "
            return forms.contains { maker in
                [" "," by "," par "].contains { words.contains(" " + item + $0 + maker + " ") }
            }
        }

        enum Role: String, CaseIterable {
            case piece = "Product"
            case house = "Brand mention"
            case retail = "Retail / directory"
            case other = "Other name"
            case review = "Needs review"

            var qualifies: Bool { self == .piece || self == .house }
        }

        struct Reading: Hashable {
            let role: Role
            let reason: String
            let excerpt: String
            var transcribed = false
        }

        /// One decision per occurrence, even when two meanings share a page.
        /// Nil context, conflicts and index-only matches do not earn a brand credit.
        func readings(_ text:String, pageType:String = "", related:[String] = [],
                      people:[String] = [], places:[String] = [], supported:Bool = false) -> [Reading] {
            let words = text.split { !$0.isLetter && !$0.isNumber }
            let tokens = words.map { normalized(String($0)) }
            let neighbors = related.map { normalized($0) }.filter { !forms.contains($0) }
            let persons = people.map { normalized($0) }
            let locations = places.map { normalized($0) }
            var decisions:[Reading] = []
            var i = 0
            while i < tokens.count {
                guard let phrase = phrases.first(where:{ tokens[i...].starts(with:$0) }) else { i += 1; continue }
                let end = i + phrase.count
                var lo = i, hi = end
                func stop(_ boundary:Int) -> Bool {
                    let gap = text[words[boundary-1].endIndex..<words[boundary].startIndex]
                    return gap.contains(where:{ ".!?;•".contains($0) })
                }
                while lo > 0 && i-lo < 28 && !stop(lo) { lo -= 1 }
                while hi < tokens.count && hi-end < 12 && !stop(hi) { hi += 1 }
                let left = Array(tokens[lo..<i])
                let right = Array(tokens[end..<hi])
                let list = left.contains("clients") && (left.contains("include") || left.contains("including"))
                let start = list ? lo : max(i-12,lo)
                let excerpt = String(text[words[start].startIndex..<words[hi-1].endIndex].prefix(320))
                    .split(whereSeparator:\.isWhitespace).joined(separator:" ")
                let prefix = text[words[lo].startIndex..<words[i].startIndex]
                // Product names often appear in quotes between the type and maker.
                let withoutTitle = prefix.replacingOccurrences(
                    of:#"[“"«][^“”"«»\n]{1,48}[”"»][,\s]*$"#,with:"",options:.regularExpression)
                let garmentWords = withoutTitle.count == prefix.count ? left :
                    normalized(withoutTitle).components(separatedBy:" ")
                let rightGap = end < hi ? text[words[end-1].endIndex..<words[end].startIndex] : ""
                let (role,why) = classify(left,right,phrase,neighbors,persons,locations,pageType,supported,
                                         garmentWords:garmentWords,joined:rightGap.allSatisfy { $0 == " " })
                let note = list && role == .review ? "The name appears in a client list. The relationship needs separate evidence." : why
                decisions.append(.init(role:role,reason:note,excerpt:excerpt))
                i = end
            }
            return decisions
        }

        private func classify(_ left:[String],_ right:[String],_ phrase:[String],_ neighbors:[String],
                              _ persons:[String],_ locations:[String],_ pageType:String,
                              _ supported:Bool,garmentWords:[String],joined:Bool) -> (Role,String) {
            let before = " " + left.joined(separator:" ")
            let after = right.joined(separator:" ") + " "
            func follows(_ clues:[String]) -> Bool { clues.contains { before.hasSuffix(" " + $0) } }
            func precedes(_ clues:[String]) -> Bool { clues.contains { after.hasPrefix($0 + " ") } }
            if blocked { return (.review,"Multiple catalog identities share this spelling.") }
            if follows(["god","dieu","greek deity","dieu grec","greek figure","mythological figure","divinite grecque","greek god","deity","messenger god","myth of","mythe de","greek mythology",
                        "messenger of the gods","messager des dieux","son of zeus","fils de zeus"]) ||
                precedes(["the god","the greek god","god of","greek god","dieu","le dieu","divinite","messenger of",
                          "the messenger of","messager des","son of zeus","fils de zeus","is the god","is a greek god","is the greek god","est le dieu","est un dieu","the messenger god","the greek messenger","greek mythology","in greek mythology","the greek figure","the greek deity","the deity","the mythological figure"]) {
                return (.other,"The words around the name describe mythology.")
            }
            let combined = left + phrase + right
            // Only a longer name that overlaps this exact span can conflict.
            func overlaps(_ other:String) -> Bool {
                let full = other.components(separatedBy:" ")
                guard full.count > phrase.count else { return false }
                let first = max(0,left.count + phrase.count - full.count)
                return (first...left.count).contains { combined[$0...].starts(with:full) }
            }
            if persons.contains(where:overlaps) || follows(["son ami","son amie","her friend","his friend"]) {
                return (.other,"The words here refer to a person.")
            }
            if locations.contains(where:overlaps) {
                return (.other,"This is part of a place name.")
            }
            let exact = phrase.joined(separator:" ")
            let conflict = neighbors.contains { title in
                guard overlaps(title) else { return false }
                // A byline can be part of a longer index tag. Require the
                // house itself as a separate source and an actual local credit.
                let byline = [" by "," par "].contains { title.hasPrefix(exact + $0) }
                return !byline || !supported
            }
            if conflict || longer.contains(where:overlaps) || follows(["see by"]) || precedes(["logistics","capital","shipping","courier","parcel","bank","productions",
                                     "holdings","foundation","university","airlines","transport","hotel","resort",
                                     "beach club","restaurant","insurance","investment","group","express","gmbh","ltd","inc","llc"]) ||
                follows(["hotel","restaurant","bank","hotel de","fondation","banque"]) {
                return (.other,"This use belongs to a longer name or another organization.")
            }
            if follows(["photography by","photographe","model","mannequin","styling by","portrait de","portraits of",
                        "by photographer","photo by","interview with","interview de","monsieur","madame"]) ||
                precedes(["was born","est ne","est nee","is a photographer","a grandi","the designer was"]) {
                return (.other,"The surrounding words refer to a person.")
            }
            if pageType != "directory", supported || catalogued,
               follows(["creative director at","creative director of","arrivee chez","directrice artistique chez",
                        "directeur artistique chez","maison de couture","fashion house","design houses"]) ||
                (follows(["chez","at"]) && precedes(["en tant que directrice","en tant que directeur","as creative director"])) {
                return (.house,"A fashion house or a role at the house is named here.")
            }
            if pageType == "directory" || follows(["at","chez","next to","sold at","au magasin","au sein de la boutique","near","beside","opposite","a cote de",
                                                 "face a","en vente chez","available from","sold by","stockist",
                                                 "rue","avenue","hotel","boutique","store","flagship"]) ||
                precedes(["com","boutique","store","flagship","www"]) ||
                (left.contains("flagships") && left.contains("including")) {
                return (.retail,"Store, stockist, location or directory reference.")
            }
            guard supported || catalogued else { return (.review,"No matching brand source for this name.") }

            // Require a local product relationship. A brand on another line,
            // a page-wide tag or a second brand in the same list cannot supply it.
            let items:Set<String> = ["robe","dress","gown","jupe","skirt","shirt","chemise","blouse","haut","top",
                "manteau","coat","veste","jacket","short","shorts","pantalon","trousers","jeans","tailleur","blazer",
                "combinaison","jumpsuit","maillot","bain","swimsuit","bikini","culotte","brassiere","bottes","boots",
                "sandal","sandals","spartiates","escarpin","handbag","cape","caftan","pumps","glasses","cardigan","sandales","sabots","escarpins","heels","souliers","chaussures","shoes","sneakers",
                "talons","sac","sacs","bag","bags","pouch","pochette","tote","clutch","cabas","ceinture","belt",
                "lunettes","sunglasses","foulard","scarf","chapeau","hat","visiere","casquette","carre","gants","gloves",
                "bagues","bague","ring","collier","necklace","boucles","bracelet","pendant","broche","bijoux",
                "jewelry","bracelets","bangles","chaine","earrings","montre","watch","parfum","fragrance","rouge","lipstick","maquillage","mascara",
                "stool","table","chair","tabouret","chaise","serviette","towel","notebook","carnet","raquettes","assiette","assiettes","bridge","perfume","beachwear"]
            let links:Set<String> = ["by","par","de","d","en","in","leather","cotton","silk","cuir","soie","laine",
                "coton","lin","metal","maille","or","argent","vermeil","longue","a","pain","et","and","plage",
                "oreilles","oreille","soleil","tissu","stretch","ajouree","ajoure","une","piece","facon","cordage","ancre","cm","twill","jersey","polyamide","elasthanne","imprimee","mousseline","compensees","raphia"]
            let adjacent = garmentWords.suffix(12).reversed().drop(while:{ links.contains($0) || Int($0) != nil }).first
            let following = right.dropFirst().joined(separator:" ") + " "
            let anotherMaker = neighbors.contains { !$0.isEmpty && following.hasPrefix($0 + " ") }
            let productAfter = right.first.map(items.contains) == true ||
                precedes(["sun towel","silk scarf","leather bag","silk dress","leather boots"])
            if adjacent.map(items.contains) == true ||
                (joined && !anotherMaker && productAfter) {
                if left.contains(where:{ ["sculpture","sculptures","bronzes","portrait","portraits","painting"].contains($0) }) {
                    return (.house,"A product is referenced in a description of an artwork.")
                }
                return (.piece,"The name is next to a product description.")
            }
            if follows(["maison","house of","couturier","collection","collection de","directeur artistique de",
                        "ambassador for","egerie","egerie de","marque","brand","campagne","defile","parfumeur de",
                        "for the house","parfumeuse de","creative director of"]) ||
                precedes(["collection","runway","fashion show","defile","en organisant","campaign","a nomme","a presente sa collection",
                          "spring summer","fall winter","haute couture","couture","automne hiver","printemps ete"]) {
                return (.house,"A house, collection or campaign is named in the text.")
            }
            return (.review,"The surrounding text does not establish a brand relationship.")
        }
    }
}
