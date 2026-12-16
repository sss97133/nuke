import Foundation

/// A Guide photograph is a particular page of a particular variant. Page
/// numbers don't transfer between covers, even within the same issue.
struct GuideFolio: Decodable {
    struct Story: Decodable, Equatable {
        let id, slug, title, photographer: String
        let issue, first, last, credits: Int
        func contains(_ page: Int) -> Bool { page >= first && page <= last }
    }

    struct Frame: Decodable {
        let story: String
        let page: Int
        /// Percentage of the surplus height above the window onto the page.
        let offset: Int?
        let headroom: Bool?
    }

    struct Pair: Decodable { let day, evening: Frame }
    let firstDay: String
    let rotation: [Pair]
    let stories: [Story]

    struct Photograph: Identifiable, Equatable {
        let story: Story
        let page, offset: Int
        let headroom: Bool
        var id: String { "\(story.slug)-\(page)" }
        var label: String { "\(story.title), Issue \(story.issue), page \(page). Photography by \(story.photographer)" }
    }

    func resolve(_ frame: Frame) -> Photograph? {
        guard let story = stories.first(where: { $0.id == frame.story }),
              story.contains(frame.page), story.contains(story.credits),
              (0...100).contains(frame.offset ?? 0) else { return nil }
        return Photograph(story:story, page:frame.page, offset:frame.offset ?? 0, headroom:frame.headroom == true)
    }

    func photographs(in story: Story) -> [Photograph] {
        rotation.flatMap { [$0.day,$0.evening] }.filter { $0.story == story.id }
            .compactMap(resolve).sorted { $0.page < $1.page }
    }

    /// Browsing from abroad uses the same island date as reading on St Barth.
    /// No reshuffle on opening a listing, choosing a neighbourhood or returning.
    func photograph(on day: String, evening: Bool, now: Date) -> Photograph? {
        guard let anchor = IslandDay.date(firstDay), let date = IslandDay.date(day),
              let distance = IslandDay.calendar.dateComponents([.day],from:anchor,to:date).day,
              !rotation.isEmpty else { return nil }
        let index = (distance % rotation.count + rotation.count) % rotation.count
        let late = evening || (day == IslandDay.key(now) && IslandDay.calendar.component(.hour,from:now) >= 17)
        return resolve(late ? rotation[index].evening : rotation[index].day)
    }

    static let bundled: Self? = {
        guard let file = Bundle.main.url(forResource:"GuideFolio",withExtension:"json",subdirectory:"GuideFolio"),
              let bytes = try? Data(contentsOf:file) else { return nil }
        return try? JSONDecoder().decode(Self.self,from:bytes)
    }()

    static func resource(slug: String, page: Int) -> String {
        if slug == "lofficiel-stbarth-05", [81,87].contains(page) {
            return "LindseyWixsonLeToiny\(page).jpg"
        }
        return "GuideFolio/\(slug.suffix(2))-\(page).jpg"
    }
}
