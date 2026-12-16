import Foundation
import ImageIO

/// Run with the GuideChecks sources plus GuideFolio.swift, using this main.
@main struct GuideFolioChecks {
    struct Issue: Decodable { let slug, issueNumber: String; let pageCount: Int }
    static func main() throws {
        let decoder = JSONDecoder()
        let resources = URL(fileURLWithPath:"Resources")
        let folio = try decoder.decode(GuideFolio.self,from:Data(contentsOf:resources.appendingPathComponent("GuideFolio/GuideFolio.json")))
        let library = try decoder.decode([Issue].self,from:Data(contentsOf:resources.appendingPathComponent("StBarthLibrary.json")))
        var frames = Set<String>(), files = Set<String>(), stories = Set<String>()
        let day = "2026-12-26"
        let morning = IslandDay.clock(day,"10:24")!
        let before = IslandDay.clock(day,"16:59")!
        let evening = IslandDay.clock(day,"17:00")!
        let jacket = folio.photograph(on:day,evening:false,now:morning)!
        let gustavia = folio.photograph(on:day,evening:true,now:morning)!
        precondition(jacket.id == "lofficiel-stbarth-05-87" && jacket.story.credits == 80)
        precondition(gustavia.id == "lofficiel-stbarth-20-115" && gustavia.story.credits == 114)
        precondition(folio.photograph(on:day,evening:false,now:before) == jacket)
        precondition(folio.photograph(on:day,evening:false,now:evening) == gustavia)
        precondition(folio.photograph(on:day,evening:false,now:IslandDay.clock("2026-12-20","22:00")!) == jacket)
        precondition(folio.photograph(on:"invalid",evening:false,now:morning) == nil)
        precondition(folio.rotation.count >= 21)
        for i in folio.rotation.indices {
            let date = IslandDay.shift(folio.firstDay,i)
            for late in [false,true] {
                let photo = folio.photograph(on:date,evening:late,now:morning)!
                let story = photo.story
                let issue = library.first { $0.slug == story.slug }!
                precondition(issue.issueNumber == "#\(story.issue)" && issue.pageCount >= story.last)
                precondition(!story.title.isEmpty && !story.photographer.isEmpty)
                precondition(photo.page != story.credits && frames.insert(photo.id).inserted)
                precondition(folio.photograph(on:IslandDay.shift(date,-folio.rotation.count),evening:late,now:morning) == photo)
                stories.insert(story.id)
                for page in [photo.page,story.credits] {
                    let name = GuideFolio.resource(slug:story.slug,page:page)
                    if files.insert(name).inserted {
                        let source = CGImageSourceCreateWithURL(resources.appendingPathComponent(name) as CFURL,nil)!
                        precondition(CGImageSourceGetCount(source) == 1)
                        let image = CGImageSourceCreateImageAtIndex(source,0,nil)!
                        precondition(image.width >= 1200 && image.height > image.width)
                    }
                }
            }
        }
        precondition(stories.count == folio.stories.count && files.count == frames.count + stories.count)
        print("\(frames.count) Guide photographs, \(stories.count) printed openers, \(files.count) original pages decoded")
    }
}
