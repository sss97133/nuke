import SwiftUI

/// The identity belongs to the room, not necessarily its parent organisation.
/// Two restaurants can have the same org ID. See Checks/VenueMarks.md.
struct VenueMark: View {
    let place: IslandEdition.Place
    private static let names = [
        "beefbar": "Beefbar at Fouquet’s",
        "bonito": "Bonito",
        "bagatelle": "Bagatelle",
        "ti": "Le Ti St Barth",
        "gyp": "Gyp Sea Beach",
        "hotel": "Gyp Sea Hotel",
        "nikki": "Nikki Beach",
        "pres": "Bar des Prés",
        "petite": "La Petite Plage",
        "pablo": "Pablo",
        "guerite": "La Guérite Beach",
        "nao": "NAŌ Beach",
        "pearl": "Pearl Beach",
        "toiny": "Le Toiny",
        "lecafe": "Le Café",
        "sail": "Saint Barth Yacht Club",
        "tropical": "Tropical Hôtel",
        "langosteria": "Langosteria",
        "casa-coloniale": "Casa Coloniale",
    ]
    static func hasArtwork(_ place: IslandEdition.Place) -> Bool {
        names[place.id] == place.name
    }

    var body: some View {
        if Self.hasArtwork(place) {
            let square = ["beefbar","pres","lecafe"].contains(place.id)
            let wide = ["gyp","guerite","nao","petite","pablo","tropical","casa-coloniale"].contains(place.id)
            let dark = place.id == "tropical"
            Image("Venue-" + place.id).renderingMode(.original).resizable().scaledToFit()
                .padding(square ? 0 : (place.id == "casa-coloniale" ? 0:4))
                .frame(width:wide ? 60:36,height:36)
                .background(dark ? Color.black : Color.white,in:Capsule())
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(.black.opacity(0.08)))
                .accessibilityHidden(true)
        }
    }
}

/// Work in projected map points so zooming or rotating can separate nearby
/// rooms. Members are kept in programme order and every one stays selectable.
struct GuidePinGroup: Identifiable {
    var id: String { lead.id }
    let lead: IslandEdition.Place
    var members: [IslandEdition.Place]
    /// Whether a venue's own mark fits here without covering a neighbour.
    private(set) var roomy = true
    private let point: CGPoint?
    private let hitBox: CGRect

    /// Whether a small dot here would take taps meant for this mark.
    func covers(_ dot: CGPoint) -> Bool { hitBox.insetBy(dx:-13,dy:-13).contains(dot) }

    static func layout(_ places: [IslandEdition.Place], projected: [String:CGPoint], focus: String?) -> [Self] {
        let ordered = places.filter { $0.id == focus } + places.filter { $0.id != focus }
        var result = [Self]()
        for place in ordered {
            guard let point = projected[place.id] else {
                result.append(Self(lead:place,members:[place],point:nil,hitBox:.null))
                continue
            }
            let selected = place.id == focus
            // A dot or a number is 36 points across; a chosen place carries its name.
            let width: CGFloat = selected ? 250 : 40
            let height: CGFloat = selected ? 72 : 40
            let rect = CGRect(x:point.x-width/2, y:point.y-height, width:width, height:height)
            if let i = result.firstIndex(where:{ $0.hitBox.intersects(rect) }) {
                result[i].members.append(place)
            } else {
                result.append(Self(lead:place,members:[place],point:point,hitBox:rect))
            }
        }
        for i in result.indices {
            guard let point = result[i].point else { continue }
            let mark = CGRect(x:point.x-33,y:point.y-47,width:66,height:47)
            result[i].roomy = !result.indices.contains { $0 != i && result[$0].hitBox.intersects(mark) }
        }
        return result
    }
}
