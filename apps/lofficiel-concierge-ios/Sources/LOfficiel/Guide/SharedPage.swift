import Foundation

/// A villa, a place or a yacht as a friend gets it: her page on the web, and the line that matters about her.
/// Opened in the app, the same address leads back to the same page.
struct SharedPage: Equatable {
    let url: URL
    let line: String

    init?(villa id: String, night: String?, _ parts: [String?]) {
        self.init("/island/villa/" + id, night: night, parts)
    }
    /// The web has a page for a place in the island's lists. The guide's own venues and the practical places have none.
    init?(_ place: IslandPlace) {
        guard place.place_id.hasPrefix("org:") || place.place_id.hasPrefix("beach:") else { return nil }
        self.init("/island/place/" + place.place_id, [place.title, place.label, place.area])
    }
    init?(_ vessel: IslandVessel) { self.init("/island/yachts/" + vessel.id, [vessel.title, vessel.shape]) }

    private init?(_ path: String, night: String? = nil, _ parts: [String?]) {
        guard var link = URLComponents(string: MagazineService.webBase) else { return nil }
        link.path = path
        if let night { link.queryItems = [URLQueryItem(name: "night", value: night)] }
        guard let url = link.url else { return nil }
        self.url = url
        line = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What one of our addresses is about.
    enum Address: Equatable {
        case villa(String, night: String?), place(String), yacht(String), event(String)

        init?(_ url: URL) {
            guard let link = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  link.host == URLComponents(string: MagazineService.webBase)?.host else { return nil }
            func asked(_ name: String) -> String? { link.queryItems?.first { $0.name == name }?.value }
            let parts = link.path.split(separator: "/").map(String.init)
            switch (parts.first, parts.count) {
            case ("island", 3) where parts[1] == "villa":
                // A link can be opened after its night. The page is then about tonight.
                self = .villa(parts[2], night: asked("night").flatMap { IslandDay.date($0) != nil && $0 >= IslandDay.key(.now) ? $0 : nil })
            case ("island", 3) where parts[1] == "place": self = .place(parts[2])
            case ("island", 3) where parts[1] == "yachts" && parts[2] != "map": self = .yacht(parts[2])
            case ("island", 2) where parts[1] == "guide":
                guard let event = asked("event") else { return nil }
                self = .event(event)
            default: return nil
            }
        }
    }
}
