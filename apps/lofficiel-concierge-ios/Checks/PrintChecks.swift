// From the app directory, make the app resources available to Bundle.main.
// d=$(mktemp -d) && ln -s "$PWD/Resources/GuideFolio" "$d/GuideFolio"
// swiftc Sources/LOfficiel/{Config,MagazineService,PrintArchive,PrintContext,PrintWardrobe,ArchiveResearch}.swift Checks/PrintChecks.swift -o "$d/PrintChecks" && "$d/PrintChecks"
import Foundation

@main struct PrintChecks {
    typealias M = MagazineService
    typealias R = ArchiveResearch

    static func main() throws {
        try savedIndex()
        contextChecks()
        let pages = search()
        access(pages)
        wardrobe()
        print("Passed local name resolution, competing meanings, per-file research, saved index, live precedence, archive, issue variants, independent research tools, wearer, layer, print direction and runway checks.")
    }

    static func savedIndex() throws {
        let path = URL(fileURLWithPath:"Resources/GuideFolio/BrandPages.json")
        let index = try JSONDecoder().decode(M.BrandIndex.self,from:Data(contentsOf:path))
        let found = index.find("Hermes",allowed:nil)!
        let ysl = index.find("YSL",allowed:nil)!
        precondition(ysl.pages.map(\.id) == index.find("Saint Laurent",allowed:nil)!.pages.map(\.id))
        precondition(M.PrintName("YSL",catalog:index).key == "saint laurent")
        precondition(M.PrintName("Loewe",catalog:index).key != M.PrintName("Loewe Paula’s Ibiza",catalog:index).key)
        let ambiguous = M.BrandIndex(date:index.date,books:index.books,aliases:["marque":nil],printed:[:],indexed:[:])
        precondition(M.PrintName("Marque",catalog:ambiguous).readings("Dress by Marque",supported:true).first?.role == .review)
        let other = index.find("HERMÈS",allowed:index.books)!
        precondition(found.pages.map(\.id) == other.pages.map(\.id))
        precondition(found.pages.count == 44 && found.issueCount == 12 && found.savedOn == index.date)
        precondition(found.pages.filter(\.inPrint).count == 40)
        precondition(found.pages.allSatisfy { $0.placements.isEmpty })
        let subset = index.books.filter { $0.publisher == "lofficiel_riviera" }
        let riviera = index.find("Hermès",allowed:subset)!
        precondition(riviera.pages.count == 17 && riviera.issueCount == 5)
        precondition(index.find("Hermes",allowed:[]) == nil)
        precondition(index.find("Unknown archived search term",allowed:nil) == nil)
        precondition(index.find("Louis Vuitton",allowed:nil)!.pages.count > 100)
        let offline = M.Archive(incomplete:true).preferComplete(found)
        precondition(offline.incomplete && offline.pages.count == 44 && offline.savedOn == index.date)
        let additional = found.pages.first { $0.issue.publisher != "lofficiel_riviera" }!
        let partial = M.Archive(pages:[additional, riviera.pages[0]],incomplete:true).preferComplete(riviera)
        precondition(partial.pages.count == 18 && partial.incomplete && partial.savedOn == index.date)
        precondition(partial.pages.contains { $0.id == additional.id })
        let empty = M.Archive().preferComplete(found)
        precondition(empty.pages.isEmpty && empty.savedOn == nil && !empty.incomplete)
        let live = M.Archive(pages:[additional]).preferComplete(found)
        precondition(live.pages.count == 1 && live.savedOn == nil)
    }

    static func contextChecks() {
        typealias Role = M.PrintName.Role
        func roles(_ text:String,_ term:String = "Hermes",_ related:[String] = []) -> [Role] {
            M.PrintName(term).readings(text,related:related,supported:true).map(\.role)
        }
        precondition(roles("Hermes, the Greek god of trade. Robe en soie, HERMÈS.") == [.other,.piece])
        precondition(roles("Le dieu grec Hermès. Hermes is a Greek god.") == [.other,.other])
        precondition(roles("Hermès sun towel.") == [.piece])
        precondition(roles("Hermès, messager des dieux. La maison Hermès.") == [.other,.house])
        precondition(roles("A dress by Hermes Logistics. Our gallery next to Hermès.") == [.other,.retail])
        precondition(roles("The design resembles Hermes.") == [.review])
        precondition(roles("Robe en soie, DIOR. HERMÈS.") == [.review])
        precondition(roles("Robe DIOR, Hermès, bag CHANEL.") == [.review])
        precondition(roles("Dress by Mercury Shipping. Necklace by Mercury.","Mercury") == [.other,.piece])
        precondition(roles("Blouse by Aurora. Lunch at Aurora.","Aurora") == [.piece,.retail])
        precondition(roles("Chloé Genevaux et un sac en cuir, CHLOÉ.","Chloe",["Chloé Genevaux"]) == [.other,.piece])
        precondition(roles("Maison Saint Laurent. Saint Laurent Productions.","Saint Laurent") == [.house,.other])
        precondition(roles("Tee-shirt by See by Chloé.","Chloe") == [.other])
        precondition(roles("Son ami Yves Saint Laurent. Maison de couture Yves Saint Laurent.","YSL") == [.other,.house])
        precondition(roles("Arrivée chez Chloé en tant que directrice. En vente chez Chloé.","Chloe") == [.house,.retail])
        precondition(roles("Combinaison ajourée en tissu stretch, Marque par Anne Smith.","Marque",
                           ["Marque par Anne Smith"]) == [.piece])
        let separate = M.PrintName("Marque").readings("Robe, Marque par Anne Smith.",related:["Marque par Anne Smith"])
        precondition(separate.first?.role == .other)
        precondition(roles("Hermès Logistics delivers a dress by Hermès.").last == .piece)
        precondition(roles("Hermès Logistics delivers a dress by Hermès.").first == .other)
    }

    static func search() -> [M.Appearance] {
        precondition(M.printPattern("Hermes") == M.printPattern("HERMÈS"))
        precondition(M.printPattern("A.*(x)") == M.printPattern("a x"))
        precondition(M.printPattern("**") == nil && M.printPattern(String(repeating:"A",count:81)) == nil)
        func issue(_ id:String,_ publisher:String = "lofficiel_stbarth") -> M.Issue {
            .init(id:id,slug:id,title:id,publisher:publisher,pageCount:20,issueNumber:"#3",date:"2025-01-01",season:nil,year:2025)
        }
        let books = [issue("a"),issue("b"),issue("c","lofficiel_riviera")]
        let a = M.collect(shelf:books,text:[
                ["publication_id":"a","page_number":7,"id":"a7","extracted_text":"Hermes, the god of trade."],
                ["publication_id":"b","page_number":7,"id":"b7","extracted_text":"Robe en soie, HERMÈS."],
                ["publication_id":"a","page_number":1,"id":"a1","extracted_text":"Hermes Logistics."],
                ["publication_id":"b","page_number":1,"id":"b1","extracted_text":"Next to Hermès."],
                ["publication_id":"c","page_number":7,"id":"c7","extracted_text":"Bottes, Hermès."],
                ["publication_id":"a","page_number":9,"id":"a9","extracted_text":"Maison Hermès."],
                ["publication_id":"a","page_number":10,"id":"a10","extracted_text":"Hermes the god. Shoes, Hermès."],
                ["publication_id":"a","page_number":11,"id":"a11","extracted_text":"Robe, Hermès."]],
            tags:[["slug":"a","page_number":7,"page_id":"a7","brand":"Hermes","is_ad":true],
                  ["slug":"b","page_number":7,"page_id":"b7","brand":"Hermès","is_ad":false],
                  ["slug":"c","page_number":7,"page_id":"c7","brand":"Hermes","is_ad":true],
                  ["slug":"a","page_number":8,"page_id":"a8","brand":"Hermes","is_ad":true],
                  ["slug":"a","page_number":10,"page_id":"a10","brand":"Hermes","is_ad":true],
                  ["slug":"a","page_number":11,"page_id":"other","brand":"Hermes","is_ad":true]],
            pieces:[],name:M.PrintName("Hermes"))
        precondition(a.pages.count == 8 && a.issueCount == 2 && !a.incomplete)
        let both = a.pages.first { $0.id == "b.7" }!
        precondition(both.indexed && both.inPrint && both.placements.count == 2)
        precondition(both.copies.map(\.id) == ["b.7","a.7"])
        precondition(both.copies[0].roles == [.piece] && both.copies[1].roles == [.other])
        precondition(both.copies[0].placements.first?.reading.excerpt == "Robe en soie, HERMÈS")
        precondition(both.copies[1].placements.first?.reading.excerpt == "Hermes, the god of trade")
        precondition(both.matching(.other)?.copies.map(\.id) == ["a.7"])
        precondition(both.matching(.other)?.id == "a.7" && both.matching(.piece)?.id == "b.7")
        precondition(a.pages.first { $0.id == "a.8" }!.primaryRole == .review)
        let maker = M.PrintName("Hermes")
        precondition(maker.supportsCredit(product:"Robe en soie",caption:"Robe en soie, HERMÈS."))
        precondition(!maker.supportsCredit(product:"Robe en soie",caption:"Robe en soie, DIOR. Bottes, HERMÈS."))
        precondition(!maker.supportsCredit(product:"Robe en soie",caption:"Robe en soie, HERMES LOGISTICS."))
        precondition(!maker.supportsCredit(product:"Robe en soie",caption:"Robe en soie. HERMÈS."))
        let conflict = M.collect(shelf:books,text:[
            ["publication_id":"a","page_number":3,"id":"a3","extracted_text":"Dress by Aurora Groupement."]],
            tags:[["slug":"a","page_number":3,"brand":"Aurora Groupement","page_id":"a3"]],
            pieces:[],name:M.PrintName("Aurora"))
        precondition(conflict.pages.first?.primaryRole == .other)
        let typed = M.collect(shelf:books,text:[[
            "publication_id":"a","page_number":6,"id":"a6",
            "extracted_text":"Saint-Laurent-du-Var. Lunettes de soleil en métal, SAINT LAURENT.",
            "places":[["name":"Saint-Laurent-du-Var"]],"brands":[["name":"SAINT LAURENT"]]]],
            tags:[],pieces:[],name:M.PrintName("YSL"))
        precondition(typed.pages.first?.roles == [.other,.piece])
        let pageID = "ea1f3da1-c1c1-4bde-9d0e-72c2b88abca2"
        let fingerprint = "b3b3c9e8c718f8c0"
        func scan(_ id:String,_ hash:String,_ text:[[String:Any]] = [],maker:String = "Hermes") -> M.Appearance {
            M.collect(shelf:books,text:text,tags:[["slug":"a","page_number":3,"page_id":id,
                "vphash":hash,"brand":maker,"is_ad":true]],pieces:[],name:M.PrintName(maker)).pages[0]
        }
        let label = scan(pageID,fingerprint)
        precondition(label.primaryRole == .piece && label.placements.first?.reading.transcribed == true)
        precondition(label.placements.first?.reading.excerpt == "stool HERMÈS")
        precondition(label.placements.first?.ad == nil && label.placements.first?.linkedIndex == false)
        precondition(scan(pageID,fingerprint,maker:"Frederic Malle").primaryRole == .piece)
        precondition(scan(pageID,fingerprint,maker:"Unknown").primaryRole == .review)
        precondition(scan("new",fingerprint).primaryRole == .review)
        precondition(scan(pageID,"changed").primaryRole == .review)
        precondition(scan(pageID,fingerprint,[["publication_id":"a","page_number":3,"id":pageID,
            "extracted_text":"Next to Hermès."]]).primaryRole == .retail)
        let orphan = M.collect(shelf:books,text:[],tags:[],pieces:[
            ["publication_id":"b","page_number":"3","brand_name":"Hermes","category":"dress","product_name":"Robe en soie",
             "credit":"Robe en soie, HERMÈS."],
            ["publication_id":"b","page_number":"4","brand_name":"Hermes","category":"dress","suspect":"true"]],
            name:M.PrintName("Hermes"))
        precondition(orphan.pages.count == 1 && orphan.pages.first?.primaryRole == .piece)
        let incomplete = M.collect(shelf:books,text:nil,tags:[["slug":"excluded","page_number":6]],
                                    pieces:[["publication_id":"b","page_number":"3","category":"dress"]])
        precondition(incomplete.incomplete && incomplete.pages.map(\.id) == ["b.3"])
        return a.pages
    }

    static func access(_ pages:[M.Appearance]) {
        let house = R.Brand(brand_name:"Hermès",brand_organization_id:"maison")
        func role(_ organization:String,_ key:String,_ user:String = "me",status:String = "active",
                  from:String? = nil,to:String? = nil) -> R.Membership {
            .init(user_id:user,business_id:organization,status:status,permissions:[key],start_date:from,end_date:to)
        }
        func run(_ roles:[R.Membership],_ brands:[R.Brand]? = nil) -> [R.Tool:R.Summary] {
            R.summarize(pages,term:"Hermes",user:"me",day:"2026-12-22",roles:roles,brands:brands ?? [house],
                        publications:[.init(id:"a",organization_id:"other"),.init(id:"b",organization_id:"one"),.init(id:"c",organization_id:"two")])
        }
        let key = "magazine.brand.coverage.read"
        let allowed = role("maison",key)
        precondition(run([]).isEmpty)
        precondition(run([allowed],[]).isEmpty)
        precondition(run([allowed],[house,.init(brand_name:"HERMES",brand_organization_id:"other")]).isEmpty)
        precondition(run([role("stockist",key),role("maison","director"),role("maison",key,"other"),
                          role("maison",key,status:"inactive"),role("maison",key,from:"2026-12-23"),
                          role("maison",key,to:"2026-12-21")]).isEmpty)
        let reports = run([allowed,role("two","magazine.publisher.placement.read")])
        precondition(reports[.coverage]?.pages == 5 && reports[.coverage]?.issues == 2)
        precondition(reports[.placement]?.ad == 1 && reports[.placement]?.editorial == 0)
        let publisher = run([role("one","magazine.publisher.placement.read")])
        precondition(publisher[.coverage] == nil && publisher[.placement]?.editorial == 1 && publisher[.placement]?.ad == 0)
        precondition(run([allowed])[.placement] == nil && run([]).isEmpty)
        let scoped = run([role("one","magazine.publisher.coverage.read")])
        precondition(scoped[.coverage]?.pages == 1 && scoped[.coverage]?.printed == 1)
        precondition(reports[.coverage]?.printed == 5 && reports[.coverage]?.ad == 0)
        let both = run([role("maison","magazine.brand.placement.read")])
        precondition(both[.placement]?.pages == 2 && both[.placement]?.ad == 1 && both[.placement]?.editorial == 1)
        precondition(run([role("other","magazine.publisher.placement.read")]).isEmpty)
    }

    static func wardrobe() {
        let people:[[String:Any]] = [
            ["bbox":[0.0,0.0,0.6,1.0],"name":"First","wearing":[["garment":"dress","brand":"House"],
                ["garment":"boots"],["garment":"necklace"],["garment":"omit","suspect":true]]],
            ["bbox":[0.5,0.0,1.0,1.0],"name":"Second","wearing":[["garment":"jacket"]]],
            ["bbox":[0,0,1,1],"name":"Third","suspect":true,"wearing":[["garment":"quarantined"]]]
        ]
        let garments:[[String:Any]] = [["garment":"purse","worn_by":"First","bbox":[0.1,0.35,0.2,0.55]],
                                        ["garment":"quarantined","worn_by":"Third"]]
        var page = M.PageEntities()
        page.readWardrobe(["people_in_image":people,"garments_visible":garments],page:4)
        precondition(page.wardrobe.count == 5 && page.subjects.count == 2)
        func look(_ x:CGFloat,_ y:CGFloat) -> M.Look {
            M.look(at:.init(x:x,y:y),page:4,pages:[4:page],vision:nil)
        }
        precondition(look(0.3,0.16).pieces.first?.product == "necklace")
        precondition(look(0.3,0.5).pieces.first?.product == "dress")
        precondition(look(0.3,0.95).pieces.first?.product == "boots")
        precondition(look(0.15,0.5).pieces.first?.product == "purse")
        precondition(look(0.9,0.5).pieces.map(\.product) == ["jacket"])
        precondition(look(0.55,0.5).pieces.isEmpty && look(0.55,0.5).other.count == 5)
        precondition(M.look(at:nil,page:4,pages:[4:page],vision:nil).pieces.isEmpty)
        // A catalogued dress can cover the same region as jewelry known
        // only from the photograph. The press changes order, not provenance.
        var layered = M.PageEntities()
        layered.readWardrobe(["people_in_image":[["bbox":[0.0,0.0,1.0,1.0],
            "wearing":[["garment":"necklace","brand":"House"],["garment":"black coat"]]]]],page:8)
        layered.attach(.init(category:"dress",product:"Robe",brand:"Maker",printedPage:8,recordID:"gown"))
        layered.attach(.init(category:"shoes",product:"Bottes",brand:"Maker",printedPage:8,recordID:"boots"))
        func first(_ y:CGFloat) -> M.GarmentCredit {
            M.look(at:.init(x:0.5,y:y),page:8,pages:[8:layered],vision:nil).pieces.first!
        }
        precondition(first(0.23).product == "necklace" && first(0.23).imageOnly)
        precondition(first(0.60).recordID == "gown" && first(0.92).recordID == "boots")
        layered.attach(.init(category:"jewelry",product:"Collier en or",brand:"Atelier",printedPage:8,recordID:"jewel"))
        precondition(first(0.23).recordID == "jewel")
        layered.credits[0].itemBox = CGRect(x:0.4,y:0.2,width:0.2,height:0.1)
        precondition(first(0.23).recordID == "gown")
        func choices(_ tags:[[String:Any]],people:Int = 1) -> [M.GarmentCredit] {
            var photo = M.PageEntities()
            let person:[String:Any] = ["bbox":[0.0,0.0,1.0,1.0],"wearing":tags]
            photo.readWardrobe(["people_in_image":Array(repeating:person,count:people)],page:2)
            photo.attach(.init(category:"shoes",product:"Bottes",brand:"House",printedPage:2,
                               recordID:"boots",citation:"Bottes, House"))
            let result = M.look(at:.init(x:0.5,y:0.95),page:2,pages:[2:photo],vision:nil)
            precondition(photo.wardrobe.count == tags.count * people)
            return result.pieces + result.other
        }
        let boots = ["garment":"black boots","brand":"House"]
        let pair = choices([boots])
        precondition(pair.count == 1 && pair.first?.recordID == "boots" && pair.first?.choiceDetail == "Boots")
        precondition(choices([boots,["garment":"sandals","brand":"House"]]).count == 3)
        precondition(choices([["garment":"boots","brand":"Other"]]).count == 2)
        precondition(choices([["garment":"leather boots","brand":"House"]]).count == 2)
        precondition(choices([["garment":"boots","brand":"House","bbox":[0.2,0.8,0.7,1.0]]]).count == 2)
        precondition(choices([boots],people:2).count == 3)
        let sentence = "Hat HOUSE. Opposite page — Pleated dress HOUSE. Previous page — Shoes HOUSE."
        precondition(M.PrintDirection.target("Pleated dress",text:sentence,page:6) == 7)
        precondition(M.PrintDirection.target("Shoes",text:sentence,page:6) == 5)
        precondition(M.PrintDirection.target("Hat",text:sentence,page:6) == 6)
        precondition(M.PrintDirection.target("dress",text:"dress. opposite page — dress.",page:6) == nil)
        precondition(M.PrintDirection.target("Robe",text:"CI-CONTRE : Robe HOUSE.",page:7) == 6)
        var source = M.PageEntities(printText:sentence,pageID:"witness")
        source.readWardrobe(["garments_visible":[["garment":"Pleated dress","brand":"House"],
                                                 ["garment":"hat","brand":"House"]]],page:6)
        let url = URL(string:"https://example.org")!
        let ref = RunwayReference(brand:"House",item:"Pleated dress",collection:"Cruise",credit:"Source",
                                  look:3,image:url,source:url,pageWitness:"witness",
                                  printedWords:"Opposite page — Pleated dress HOUSE",appearances:[])
        let pages = [6:source,7:M.PageEntities()]
        let matched = M.look(at:nil,page:7,pages:pages,vision:nil,references:[ref]).pieces
        precondition(matched.count == 1 && matched[0].printedPage == 6 && matched[0].targetPage == 7)
        precondition(matched[0].reference?.visual == true && M.canCompare(matched[0]))
        source.pageID = "another"
        precondition(!ref.supports(matched[0],source:source))
        var mismatch = M.PageEntities(printText:"Visor, HOUSE.")
        mismatch.readWardrobe(["garments_visible":[["garment":"bracelet","brand":"House"]]],page:1)
        precondition(mismatch.wardrobe.first?.imageOnly == true && !M.canCompare(mismatch.wardrobe[0]))
        var mixed = M.PageEntities(printText:"Robe DIOR et chaussures HERMÈS. Boucles d’oreilles en vermeil, HOUSE.")
        mixed.readWardrobe(["garments_visible":[["garment":"dress","brand":"Hermès"],
            ["garment":"shoes","brand":"Hermès"],["garment":"earrings","brand":"House"]]],page:8)
        precondition(mixed.wardrobe.map(\.imageOnly) == [true,false,false])
        precondition(mixed.wardrobe[0].citation == nil && mixed.wardrobe[0].targetPage == nil)

        var listed = M.PageEntities(printText:"Opposite page — Woven belt, leather bag HOUSE.")
        listed.readWardrobe(["garments_visible":[["garment":"Woven belt","brand":"House"]]],page:8)
        let facing = M.look(at:nil,page:9,pages:[8:listed,9:.init()],vision:nil)
        precondition(facing.pieces.first?.imageOnly == true && facing.pieces.first?.targetPage == 9)
        var selected = matched[0]
        selected.recordID = "credit"
        var enriched = selected
        enriched.shop = [.init(productId:"product",productName:"Pleated dress",price:nil,
                               currency:"EUR",image:nil,orgId:"shop",url:"https://example.org")]
        var other = enriched
        other.recordID = "other"
        let current = selected.refreshingShop(in:.init(credits:[other,enriched]))
        precondition(current.shop == enriched.shop && current.targetPage == 7 && current.reference == ref)
        precondition(selected.refreshingShop(in:.init(credits:[other])).shop.isEmpty)
    }
}
