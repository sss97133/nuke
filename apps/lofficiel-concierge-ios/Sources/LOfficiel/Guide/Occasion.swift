import SwiftUI

extension EventClock {
    func color(dark:Bool) -> Color {
        switch tone {
        case .later: return .secondary
        case .today,.verify: return dark ? Color(red:1,green:0.76,blue:0.34):Color(red:0.57,green:0.31,blue:0.01)
        case .soon: return dark ? Color(red:1,green:0.41,blue:0.40):Color(red:0.72,green:0.02,blue:0.09)
        case .window: return dark ? .mint:Color(red:0,green:0.40,blue:0.30)
        case .past: return .secondary
        }
    }
}

struct Countdown: View {
    let event: GuideEvent
    var small = false
    @Environment(GuideStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let clock = EventClock.read(event,store.now)
        let neutral = clock.tone == .later || clock.tone == .past
        let ink = neutral && !small ? Color.roomInkSoft : clock.color(dark:scheme == .dark)
        if small {
            Text(clock.short).font(.caption2.weight(.semibold)).foregroundStyle(ink)
                .monospacedDigit().accessibilityLabel(clock.title)
        } else {
            HStack(spacing:6) {
                Image(systemName:clock.tone == .past ? "clock.arrow.circlepath" :
                        clock.tone == .window ? "clock.fill" : "clock")
                    .accessibilityHidden(true)
                Text(clock.title).monospacedDigit().contentTransition(.numericText())
                    .accessibilityIdentifier("event.state")
            }.font(.footnote.weight(.semibold)).foregroundStyle(ink)
                .padding(.horizontal,11).padding(.vertical,7)
                .background(ink.opacity(0.09),in:Capsule())
        }
    }
}

struct CostLine: View {
    let event: GuideEvent
    let people: Int
    var compact = false

    var body: some View {
        if let price = PartyPrice.estimate(event,people:people) {
            VStack(alignment:.leading,spacing:4) {
                Text((price.example ? "Sample · ":"") + price.label)
                    .font(compact ? .subheadline.weight(.semibold):.headline)
                    .accessibilityIdentifier("price." + event.id)
                Text(price.formula + " · " + price.basis)
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if event.place.id == "petite" {
                    Text("Regular menu only. Confirm Festive Week prices, drinks and minimum spend.").font(.footnote).foregroundStyle(.secondary)
                } else if event.place.id == "barry-roof" {
                    Text("The linked menu file is dated Nov 2027. Check today’s price with Barry.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if !compact {
                    Text(price.example ? "Food only. Drinks and extras are separate." :
                         event.programme.tickets == true ? "Check ticket categories and fees." : "Check what is included with the host.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PriceForParty: View {
    let event: GuideEvent
    @Binding var count:Int

    var body: some View {
        if PartyPrice.estimate(event,people:count) != nil {
            VStack(alignment:.leading,spacing:10) {
                Divider()
                Stepper(value:$count,in:1...40) {
                    Text("For your party").font(.didot(24,relativeTo:.title3))
                }.accessibilityIdentifier("price.guests")
                CostLine(event:event,people:count)
            }.padding(.top,16)
        }
    }
}
