import SwiftUI

/// The venue's finished portrait artwork stays whole, including its type and marks.
struct BarryPortrait: View {
    let image: UIImage
    var body: some View {
        Image(uiImage:image).resizable().scaledToFit()
            .accessibilityLabel("Guy Gerber · Barry Club, Gustavia · 26 December")
    }
    static let credit = "Poster courtesy of Barry Saint-Barth"
}

extension GuideEvent {
    var portrait: UIImage? { hasBarryPortrait ? UIImage(named:"BarryGuyGerber.jpg") : nil }

    func calendarReading(_ nights:[VenueNight], now:Date) -> VenueNight? {
        guard programme.offersTables, day == IslandDay.key(now), !finished(now) else { return nil }
        let meal = programme.tags.contains("dinner") ? "dinner" : programme.tags.contains("lunch") ? "lunch":nil
        guard let meal else { return nil }
        let readings = nights.filter { n in
            n.date == day && n.shift?.lowercased() == meal && n.matches(place) && n.readToday(now)
        }
        guard readings.count == 1, readings[0].reading != "Unclear" else { return nil }
        return readings[0]
    }
    func mapTime(at now:Date) -> String {
        if let next = serviceBoundary(now) {
            if programme.basis == "reported", phase(now) == .inWindow { return "Reported to " + next.time }
            return next.label + " " + next.time
        }
        if phase(now) == .started { return "End unconfirmed" }
        if programme.start == nil { return "Time to confirm" }
        if festival { return "Party " + hour }
        return listedStart
    }
}

struct ProgrammeArt: View {
    let event: GuideEvent
    private var colours: (Color,Color) {
        if event.festival {
            return (Color(red:0.21,green:0.02,blue:0.055),Color(red:0.87,green:0.26,blue:0.14))
        } else if event.isParty {
            return (Color(red:0.018,green:0.06,blue:0.18),Color(red:0.15,green:0.32,blue:0.78))
        } else if event.programme.period == "day" {
            return (Color(red:0,green:0.17,blue:0.19),Color(red:0.05,green:0.53,blue:0.58))
        } else if event.programme.tags.contains("culture") {
            return (Color(red:0.19,green:0.09,blue:0.04),Color(red:0.70,green:0.34,blue:0.16))
        }
        return (Color(red:0.038,green:0.035,blue:0.06),Color(red:0.35,green:0.19,blue:0.32))
    }
    var body: some View {
        let duo = colours
        GeometryReader { geo in
            ZStack(alignment:.topTrailing) {
                duo.0
                RadialGradient(colors:[duo.1,duo.1.opacity(0.61),.clear],center:.init(x:0.90,y:0.20),
                               startRadius:0,endRadius:geo.size.width*0.88)
                Text(IslandDay.label(event.day,"dd"))
                    .font(.didot(min(geo.size.width*0.73,geo.size.height*1.1)))
                    .tracking(-12).foregroundStyle(.white.opacity(0.15)).lineLimit(1)
                    .offset(x:8,y:-32)
                LinearGradient(colors:[.clear,.black.opacity(0.27)],startPoint:.top,endPoint:.bottom)
            }.frame(width:geo.size.width,height:geo.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

/// A first-party wordmark for the named room. Preserve the supplied colours
/// and give narrow artwork a larger white field on the date poster.
struct PosterMark: View {
    let place: IslandEdition.Place
    var body: some View {
        if VenueMark.hasArtwork(place) {
            Image("Venue-" + place.id).renderingMode(.original).resizable().scaledToFit()
                .frame(width:101,height:57)
                .frame(width:112,height:68)
                .background(place.id == "tropical" ? .black:.white)
                .clipShape(.rect(cornerRadius:19))
                .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(.white.opacity(0.28)))
                .accessibilityHidden(true)
        }
    }
}

struct VenueSources: View {
    let event:GuideEvent
    @Environment(GuideStore.self) private var store

    var body: some View {
        let p = event.programme
        if let reading = event.calendarReading(IslandLive.shared.venues,now:store.now) {
            VStack(alignment:.leading,spacing:4) {
                Text([reading.shift?.capitalized,reading.reading].compactMap{$0}.joined(separator:" · "))
                    .font(.subheadline.weight(.semibold))
                Text([reading.platform,reading.readTime(store.now)].compactMap{$0}.joined(separator:" · "))
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Check your time and party size with the venue.").font(.footnote).foregroundStyle(.secondary)
            }.padding(.top,13).accessibilityIdentifier("event.calendar")
        }
        if let flyer = event.flyer {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:10) {
                    Link(destination:flyer) { Label("Original flyer",systemImage:"doc.richtext") }
                        .accessibilityIdentifier("event.flyer")
                    if let profile = p.host?.profile {
                        Link("Instagram ↗",destination:profile)
                            .accessibilityIdentifier("event.instagram")
                    }
                }.font(.subheadline.weight(.medium)).buttonStyle(.glass).tint(.primary).controlSize(.large)
                Text("Flyer via St Barth Experience").font(.caption).foregroundStyle(.secondary)
            }.padding(.top,13)
        }
        if let url = event.serviceLink, !event.finished(store.now) {
            let petite = event.place.id == "petite"
            VStack(alignment:.leading,spacing:4) {
                Link(destination:url) {
                    HStack(spacing:6) {
                        Image(systemName:"fork.knife")
                        Text(petite ? "Check tables at La Petite Plage" : "Check tables at La Table du Guanahani")
                            .fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:0)
                        Image(systemName:"arrow.up.right").font(.footnote.weight(.medium))
                    }.frame(minHeight:44)
                }.font(.subheadline.weight(.medium)).accessibilityIdentifier("event.hostTables")
                Text((petite ? "Choose " : "") + IslandDay.label(event.day,"d MMMM yyyy") + " on SevenRooms. Confirm admission separately.")
                    .font(.footnote).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal:false,vertical:true)
            }.padding(.top,petite ? 4:13)
        }
    }
}
