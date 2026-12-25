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
        guard readings.count == 1, readings[0].reading != "Not known" else { return nil }
        return readings[0]
    }
    func mapTime(at now:Date) -> String {
        if let next = serviceBoundary(now) {
            if programme.basis == "reported", phase(now) == .inWindow { return "Reported to " + next.time }
            return next.label + " " + next.time
        }
        if phase(now) == .started { return "End unconfirmed" }
        if programme.start == nil { return "Time unconfirmed" }
        if festival { return "Party " + hour }
        return listedStart
    }
}

/// The room mark is printed beside the address. It has a real map target
/// when coordinates exist, without an extra button inside the mark.
struct PosterMark: View {
    let place: IslandEdition.Place
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let wide = ["gyp","guerite","nao","petite","pablo","tropical","casa-coloniale"].contains(place.id)
        let dark = place.id == "tropical"
        let needsPaper = dark || scheme == .dark
        Image("Venue-" + place.id).renderingMode(.original).resizable().scaledToFit()
            .frame(width:wide ? 80:48,height:48)
            .blendMode(needsPaper ? .normal:.multiply)
            .background(needsPaper ? (dark ? Color.black:Color.white):Color.clear)
            .contentShape(Rectangle()).accessibilityHidden(true)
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
                        Link("Instagram",destination:profile)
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
                        Image(systemName:"chevron.right").font(.footnote.weight(.medium)).accessibilityHidden(true)
                    }.frame(minHeight:44)
                }.font(.subheadline.weight(.medium)).accessibilityIdentifier("event.hostTables")
                Text((petite ? "Choose " : "") + IslandDay.label(event.day,"d MMMM yyyy") + " on SevenRooms. Confirm admission separately.")
                    .font(.footnote).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal:false,vertical:true)
            }.padding(.top,petite ? 4:13)
        }
    }
}
