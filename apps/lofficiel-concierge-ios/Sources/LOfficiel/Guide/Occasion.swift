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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let clock = EventClock.read(event,store.now)
        let neutral = clock.tone == .later || clock.tone == .past
        let ink:Color = neutral && !small ? Color.roomInkSoft : clock.color(dark:scheme == .dark)
        if small {
            Text(clock.short).font(.caption2.weight(.semibold)).foregroundStyle(ink)
                .monospacedDigit().accessibilityLabel(clock.title)
        } else {
            HStack(spacing:6) {
                Image(systemName:clock.tone == .past ? "clock.arrow.circlepath" :
                        clock.tone == .window ? "clock.fill" : "clock")
                    .accessibilityHidden(true)
                Text(clock.title).monospacedDigit().contentTransition(reduceMotion ? .identity:.numericText())
                    .animation(reduceMotion ? nil:.smooth(duration:0.35),value:clock.title)
                    .accessibilityIdentifier("event.state")
            }.font(.footnote.weight(.semibold)).foregroundStyle(ink)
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
                    .monospacedDigit().contentTransition(.numericText(value:Double(price.total)))
                    .accessibilityIdentifier("price." + event.id)
                Text(price.formula + " · " + price.basis)
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if let note = event.programme.priceNote {
                    Text(note).font(.footnote).foregroundStyle(Color.roomInkSoft)
                        .fixedSize(horizontal:false,vertical:true)
                } else if event.place.id == "petite" {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size

    private func adjust(_ amount:Int) {
        guard (1...40).contains(count+amount) else { return }
        withAnimation(reduceMotion ? nil:.smooth(duration:0.3)) { count += amount }
    }

    private func step(_ amount:Int) -> some View {
        let add = amount > 0
        return Button { adjust(amount) } label: {
            Image(systemName:add ? "plus":"minus").font(.body.weight(.medium))
                .frame(width:44,height:44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!(1...40).contains(count+amount))
        .opacity((1...40).contains(count+amount) ? 1:0.38)
        .accessibilityLabel(add ? "Add a guest":"Remove a guest")
        .accessibilityValue(count == 1 ? "1 guest":"\(count) guests")
        .accessibilityIdentifier("price.guests-" + (add ? "Increment":"Decrement"))
    }

    private var guests: some View {
        HStack(spacing:0) {
            step(-1)
            Text("\(count)").font(.headline).monospacedDigit()
                .frame(minWidth:32).contentTransition(.numericText(value:Double(count)))
                .accessibilityHidden(true)
            step(1)
        }
        .foregroundStyle(Color.roomInk)
        .glassEffect(.regular.interactive(),in:Capsule())
        .sensoryFeedback(.selection,trigger:count)
    }

    var body: some View {
        if PartyPrice.estimate(event,people:count) != nil {
            VStack(alignment:.leading,spacing:10) {
                Divider()
                let layout = size >= .xxxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:9)) : AnyLayout(HStackLayout())
                layout {
                    Text("For your party").font(.didot(24,relativeTo:.title3))
                    if size < .xxxLarge { Spacer() }
                    guests
                }
                CostLine(event:event,people:count)
            }.padding(.top,16)
        }
    }
}
