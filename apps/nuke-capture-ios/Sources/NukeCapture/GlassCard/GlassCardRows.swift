// GlassCardRows.swift — one car's card, as the database returns it (vehicle_card_layers).
//
// The card is the join of the car's rows and the rule rows: every layer is a shape, a mark or a word with its place, its finish and
// the reason it is there. The phone draws the layers and shows the facts behind them. It decides nothing.
// Lengths are card millimetres on a 63 x 88 card, y down.

import CoreGraphics
import Foundation

struct GlassCardRows: Decodable, Sendable {
    /// One ink of a colour run, and where it stands in it, 0 to 1.
    struct Stop: Decodable, Sendable {
        let at: Float, ink: String
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            at = try row.decode(Float.self)
            ink = try row.decode(String.self)
        }
    }

    /// An ink laid over the picture: none of it at `start`, `share` of it at `end` and beyond.
    struct Shade: Decodable, Hashable, Sendable {
        let start: Float, end: Float, ink: String, share: Float
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            start = try row.decode(Float.self)
            end = try row.decode(Float.self)
            ink = try row.decode(String.self)
            share = try row.decode(Float.self)
        }
    }

    struct Layer: Decodable, Sendable {
        let key: String, finish: String
        /// x, y, width, height.
        let box: [CGFloat]
        /// 0 the sheet, 1 the frame and the body, 2 the car, 3 plates, marks and words.
        let level: Int
        /// The rows it was read from, and the rule that put it there.
        let from: String?, why: String?
        let zone: String?, datum: String?, axis: String?

        /// A drawing, placed on the card already; with `unit`, one that runs from -1 to 1 and is fitted into the box.
        let d: String?, unit: Bool?
        /// A mark's outline, 100 units high and `aspect` times as wide, and the file it was drawn from. On the photo's layer the
        /// file is the photo's address.
        let mark: String?, aspect: CGFloat?, file: String?
        /// A word and its lettering, or a moment to be read by the phone's own clock.
        let type: String?, say: String?, moment: String?

        /// Words that share a line are set together.
        let line: String?, gap: CGFloat?, join: String?, align: String?
        /// Where the row it stands in begins, how often it is repeated and how far apart.
        let at: [CGFloat]?, times: Int?, step: CGFloat?
        let fill: [Stop]?, edge: String?

        var origin: CGPoint { CGPoint(x: at?.first ?? 0, y: at?.dropFirst().first ?? 0) }
        /// Its place on the card. nil when the row does not say.
        var frame: CGRect? {
            guard box.count == 4 else { return nil }
            let more = CGFloat(max(1, times ?? 1) - 1) * (step ?? 0)
            return CGRect(x: box[0] + origin.x, y: box[1] + origin.y, width: box[2] + more, height: box[3])
        }
    }

    /// How a part is made: its material, its colour run, the lines cut into it, the form it is given and its edge.
    struct Finish: Decodable, Sendable {
        let surface: String, fill: String, ridge: String, form: String
        let clear: Float?, milk: Float?
        let fillDeg: CGFloat?
        let ridgeDeg: Float?, ridgeMM: Float?, ridgeShare: Float?, ridgeBend: Float?
        let formMM: Float?, formRise: Float?
        let reliefMM: Float?, seamMM: Float?
        let edgeMM: CGFloat?, edgeSurface: String?
        /// What it would be on a press.
        let process: String?

        enum CodingKeys: String, CodingKey {
            case surface, fill, ridge, form, clear, milk, process
            case fillDeg = "fill_deg", ridgeDeg = "ridge_deg", ridgeMM = "ridge_mm", ridgeShare = "ridge_share", ridgeBend = "ridge_bend"
            case formMM = "form_mm", formRise = "form_rise", reliefMM = "relief_mm", seamMM = "seam_mm"
            case edgeMM = "edge_mm", edgeSurface = "edge_surface"
        }
    }

    /// A size of lettering: its style, the height of its capitals, and the smallest share of it that may still be printed.
    struct Lettering: Decodable, Sendable {
        let lettering: String, cap: CGFloat, min: CGFloat
        let slant: CGFloat?, track: CGFloat?, upper: Bool?
    }

    /// The foil of the car's era: the pattern it is cut in, how strong it is and how far it takes the car's ink.
    struct Foil: Decodable, Sendable {
        let name: String?, parallel: String?, ridge: String
        let pattern: Float, turn: Float, mm: Float, cell: Float, x: Float, y: Float
        let share: Float?
        let colour: Float, ink: Float, gold: Float, strength: Float
    }

    /// One thing the database knows about the car, with where it comes from. Some are read only on the card's panel.
    struct Fact: Decodable, Sendable {
        let datum: String, zone: String?, axis: String?, printed: Bool
        /// Which of the datum's cases it is. "unknown": nothing is on record.
        let which: String?
        let label: String?, words: String?, note: String?
        /// The number behind the words, when they are one.
        let number: Double?
        /// Where it comes from in words, and the reader or the column it was read from.
        let basis: String?, source: String?
        let moment: String?, url: String?, asOf: String?

        enum CodingKeys: String, CodingKey {
            case datum, zone, axis, printed, label, words, note, number, basis, source, moment, url
            case which = "case", asOf = "as_of"
        }
    }

    /// What the car scored on one axis, and by which rule. No points: it has not been scored yet.
    struct Axis: Decodable, Sendable {
        let axis: String, zone: String?, points: Int?
        let rule: String?, says: String?
    }

    /// The layout of these rows. The phone draws only the one it knows.
    static let known = 1
    let v: Int
    /// The same rows give the same id.
    let id: String
    let vehicleId: UUID
    let size: [CGFloat]
    let tier: String?, opening: String?
    /// The make's ink.
    let ink: String
    /// Where the car stands: x, y, width, height.
    let photo: [CGFloat]
    let shades: [Shade]?
    let foil: Foil
    let axes: [Axis]?
    let facts: [Fact]
    let finishes: [String: Finish]
    let types: [String: Lettering]
    let layers: [Layer]

    enum CodingKeys: String, CodingKey {
        case v, id, size, tier, opening, ink, photo, shades, foil, axes, facts, finishes, types, layers
        case vehicleId = "vehicle_id"
    }

    /// The address of the photo the card is printed from.
    var photoURL: String? { layers.first { finishes[$0.finish]?.fill == "photo" }?.file }
    /// Where the car stands on the card.
    var place: CGRect? { photo.count == 4 ? CGRect(x: photo[0], y: photo[1], width: photo[2], height: photo[3]) : nil }
    /// What one datum says in words.
    func words(_ datum: String) -> String? { facts.first { $0.datum == datum }?.words }

    /// A moment the way a card prints it: the time of day when it is less than a day ahead, else the date, by this phone's clock.
    static func clock(_ moment: String, now: Date) -> String? {
        guard let t = date(moment) else { return nil }
        let ahead = t.timeIntervalSince(now), say = DateFormatter()
        say.locale = Locale(identifier: "en_US_POSIX")
        say.dateFormat = ahead > 0 && ahead < 86_400 ? "h:mm a" : "MMM d"
        return say.string(from: t).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// The database writes a fraction of a second when there is one; the reader takes whole seconds.
    static func date(_ moment: String) -> Date? {
        ISO8601DateFormatter().date(from: moment.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression))
    }
}
