// swiftc Sources/LOfficiel/{Config,MagazineService,PrintArchive,PrintWardrobe,ArchiveResearch}.swift Checks/PrintChecks.swift -o /tmp/PrintChecks
import Foundation

@main struct PrintChecks {
    typealias M = MagazineService
    typealias R = ArchiveResearch

    static func main() throws {
        try savedIndex()
        let pages = search()
        access(pages)
        wardrobe()
        print("Passed saved index, live precedence, archive, issue variants, independent research tools, wearer, layer, print direction and runway checks.")
    }

    static func savedIndex() throws {
        let path = URL(fileURLWithPath:"Resources/GuideFolio/BrandPages.json")
        let index = try JSONDecoder().decode(M.BrandIndex.self,from:Data(contentsOf:path))
        let found = index.find("Hermes",allowed:nil)!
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

    static func search() -> [M.Appearance] {
        precondition(M.printPattern("Hermes") == M.printPattern("HERMÈS"))
        precondition(M.printPattern("A.*(x)") == M.printPattern("a x"))
        precondition(M.printPattern("**") == nil && M.printPattern(String(repeating:"A",count:81)) == nil)
        func issue(_ id:String,_ publisher:String = "lofficiel_stbarth") -> M.Issue {
            .init(id:id,slug:id,title:id,publisher:publisher,pageCount:20,issueNumber:"#3",date:"2025-01-01",season:nil,year:2025)
        }
        let books = [issue("a"),issue("b"),issue("c","lofficiel_riviera")]
        let a = M.collect(shelf:books,text:[["publication_id":"a","page_number":7],
            ["publication_id":"a","page_number":1],["publication_id":"b","page_number":1]],
            tags:[["slug":"b","page_number":7,"brand":"Hermès","is_ad":false],
                  ["slug":"c","page_number":7,"brand":"Hermes","is_ad":true],
                  ["slug":"a","page_number":8,"brand":"Hermès Beauty","is_ad":false]],pieces:[])
        precondition(a.pages.count == 5 && a.issueCount == 2 && !a.incomplete)
        let both = a.pages.first { $0.id == "a.7" }!
        precondition(both.indexed && both.inPrint && both.placements.first?.publicationID == "b")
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
                        publications:[.init(id:"b",organization_id:"one"),.init(id:"c",organization_id:"two")])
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
        precondition(reports[.coverage]?.pages == 2 && reports[.coverage]?.issues == 2)
        precondition(reports[.placement]?.ad == 1 && reports[.placement]?.editorial == 0)
        let publisher = run([role("one","magazine.publisher.placement.read")])
        precondition(publisher[.coverage] == nil && publisher[.placement]?.editorial == 1 && publisher[.placement]?.ad == 0)
        precondition(run([allowed])[.placement] == nil && run([]).isEmpty)
        let scoped = run([role("one","magazine.publisher.coverage.read")])
        precondition(scoped[.coverage]?.pages == 1 && scoped[.coverage]?.printed == 0)
        precondition(reports[.coverage]?.printed == 1)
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
