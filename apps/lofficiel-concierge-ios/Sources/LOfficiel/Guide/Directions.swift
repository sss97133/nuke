import Foundation

/// A route in Apple Maps to a point we hold. Maps opens by itself, as it does for every address in the guide.
enum Directions {
    static func link(_ lat: Double, _ lon: Double) -> URL? {
        var link = URLComponents(string: "https://maps.apple.com/")
        link?.queryItems = [URLQueryItem(name: "daddr", value: "\(lat),\(lon)")]
        return link?.url
    }
}
