// SearchRowText.swift — how a search hit's recorded strings read on its row. Presentation only: nothing here
// edits a record. A model recorded in lowercase ("k10", "mustang mach 1") prints in the case a model is written in; a
// trim that is a sentence, a list or a listing's shouting ("4 SPEED CONVERTIBLE-PHS DOCS-CLEAN-SEE VIDEO",
// "Base, RS") is left off the row rather than printed as a trim. The producers that wrote those strings are the fix.

import Foundation

enum SearchRowText {
    /// The model as a row prints it: unchanged unless it has letters and no capital, then each word capitalised
    /// and a letter-digit code (k10, c10, f150) in capitals. A leading repeat of the make is dropped
    /// ("Chevrolet" + "chevrolet k10" prints "K10").
    static func model(_ raw: String?, make: String? = nil) -> String? {
        guard var model = NukeDisplay.text(raw) else { return nil }
        if let make = NukeDisplay.text(make), model.count > make.count,
           model.lowercased().hasPrefix(make.lowercased() + " ") {
            model = String(model.dropFirst(make.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        let hasLetters = model.contains { $0.isLetter }
        guard hasLetters, !model.contains(where: { $0.isUppercase }) else { return model }
        return model.split(separator: " ", omittingEmptySubsequences: true).map { word -> String in
            let w = String(word)
            let isCode = w.range(of: #"^[a-z]{1,2}-?\d{1,4}[a-z]?$"#, options: .regularExpression) != nil
            return isCode ? w.uppercased() : w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }

    /// The recorded trim when it reads as one: short, one phrase, not the model again, not capitals.
    static func trim(_ raw: String?, model: String? = nil) -> String? {
        guard let t = NukeDisplay.text(raw), t.count <= 24 else { return nil }
        if t.contains(",") || t.contains("(") || t.contains("/") || t.contains(";") { return nil }
        let letters = t.filter { $0.isLetter }
        if letters.count > 6, letters.allSatisfy({ $0.isUppercase }) { return nil }
        if let m = NukeDisplay.text(model), m.lowercased().contains(t.lowercased()) { return nil }
        return t
    }

    /// The listing platform's name from the door's one-code-per-platform `source` ("bat" → "Bring a Trailer").
    /// Names feed `VehicleFirstScreen.sourceMarkURL(label:)`, which finds the logo; a name without a logo prints as text.
    static func sourceName(_ code: String?) -> String? {
        guard let c = NukeDisplay.text(code)?.lowercased() else { return nil }
        switch c {
        case "bat", "bat_core", "bat-core": return "Bring a Trailer"
        case "cars_and_bids", "carsandbids", "cars-and-bids": return "Cars & Bids"
        case "craigslist": return "Craigslist"
        case "facebook_marketplace", "facebook": return "Facebook Marketplace"
        case "ebay_motors", "ebay": return "eBay Motors"
        case "mecum": return "Mecum"
        case "barrett-jackson", "barrett_jackson": return "Barrett-Jackson"
        case "barnfinds": return "Barn Finds"
        case "collecting_cars", "collecting-cars": return "Collecting Cars"
        case "classiccars": return "ClassicCars.com"
        case "pcarmarket": return "PCarMarket"
        case "hemmings": return "Hemmings"
        default:
            return c.split(whereSeparator: { $0 == "_" || $0 == "-" })
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }
}
