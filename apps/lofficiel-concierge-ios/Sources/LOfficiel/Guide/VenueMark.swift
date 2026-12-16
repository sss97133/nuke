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
    private let hitBox: CGRect

    static func layout(_ places: [IslandEdition.Place], projected: [String:CGPoint], focus: String?) -> [Self] {
        let ordered = places.filter { $0.id == focus } + places.filter { $0.id != focus }
        var result = [Self]()
        for place in ordered {
            guard let point = projected[place.id] else {
                result.append(Self(lead:place,members:[place],hitBox:.null))
                continue
            }
            let selected = place.id == focus
            let width: CGFloat = selected ? 250 : 66
            let height: CGFloat = selected ? 72 : 47
            let rect = CGRect(x:point.x-width/2, y:point.y-height, width:width, height:height)
            if let i = result.firstIndex(where:{ $0.hitBox.intersects(rect) }) {
                result[i].members.append(place)
            } else {
                result.append(Self(lead:place,members:[place],hitBox:rect))
            }
        }
        return result
    }
}
