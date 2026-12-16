import SwiftUI

/// The visitor chooses the perspective. No location data, account or check-in.
struct PulseControls: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size

    var overPhoto = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    private var glass: Glass {
        (overPhoto && !reduceTransparency ? Glass.clear : Glass.regular).interactive()
    }

    private var mode: some View {
        Menu {
            ForEach(GuestView.allCases,id:\.rawValue) { option in
                Button {
                    store.setView(option)
                } label: {
                    if option == store.view { Label(option.title,systemImage:"checkmark") }
                    else { Text(option.title) }
                }.accessibilityIdentifier("view." + option.rawValue)
            }
            Divider()
            Button { store.sheet = .preferences } label: {
                Label("Guide preferences",systemImage:"slider.horizontal.3")
            }.accessibilityIdentifier("guide.preferences")
        } label: {
            HStack(spacing:5) {
                Text(store.view.title).lineLimit(1).minimumScaleFactor(0.82)
                Image(systemName:"chevron.down").font(.caption2.weight(.bold))
            }.font(.footnote.weight(.semibold)).padding(.horizontal,14).frame(minHeight:46)
        }.buttonStyle(.plain).glassEffect(glass,in:Capsule()).accessibilityIdentifier("guide.view")
    }

    private var summary: some View {
        let board = store.timeline
        let live = store.day == store.today
        let listed = board.active.filter { $0.programme.basis != "reported" }.count
        return Button {
            if live { store.sheet = .pulse }
            else if store.view == .planning && store.day >= store.today { store.sheet = .consult }
            else { store.select(store.today) }
        } label: {
            HStack(spacing:6) {
                if live {
                    if listed > 0 {
                        Circle().fill(Color.roomRed).frame(width:8,height:8)
                            .overlay(Circle().stroke(.white.opacity(0.5),lineWidth:1))
                    }
                    Text(store.time).monospacedDigit()
                    Text("·")
                    if listed > 0 { Text("\(listed) listed now") }
                    else if let time = board.nextTime { Text("Next " + time) }
                    else { Text("Island time") }
                } else if store.view == .planning && store.day >= store.today {
                    Text("My dates")
                } else {
                    Text("Back to today")
                }
                Image(systemName:"chevron.right").font(.caption2.weight(.bold))
            }.font(.footnote.weight(.semibold)).lineLimit(size.isAccessibilitySize ? nil:1)
                .minimumScaleFactor(0.85).padding(.horizontal,14).frame(minHeight:46).contentShape(Capsule())
        }.buttonStyle(.plain).glassEffect(glass,in:Capsule()).accessibilityIdentifier("guide.pulse")
    }

    var body: some View {
        GlassEffectContainer(spacing:8) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:10) { mode; Spacer(minLength:0); summary }
                VStack(alignment:.leading,spacing:10) { mode; summary }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.foregroundStyle(overPhoto ? Color.white:Color.primary)
            .environment(\.colorScheme,overPhoto ? .dark:scheme)
    }
}

struct IslandPulseView: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        let board = store.timeline
        ScrollView {
            VStack(alignment:.leading,spacing:10) {
                Eyebrow(IslandDay.label(store.day,"EEEE, d MMM") + " · Island time")
                Text("St Barth, " + store.time).font(.didot(41)).monospacedDigit()
                Text("From the published programme. Check with the host for entry, set times and changes.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !store.area.isEmpty || store.eveningOnly {
                    Text([store.area,store.eveningOnly ? "Evening starts":""].filter{ !$0.isEmpty }.joined(separator:" · "))
                        .font(.subheadline.weight(.medium))
                }
                if let event = board.next, let time = board.nextTime {
                    Eyebrow((event.phase(store.now) == .intermission ? "Reopens at " : "Next at ") + time).padding(.top,12)
                    GuideList(events:[event],scope:"pulse.row.")
                }
                if board.active.isEmpty {
                    Text("No published hours cover this moment.").font(.body).padding(.top,16)
                }
                ForEach(board.sections.filter { $0.events.first?.phase(store.now) == .inWindow }) { section in
                    Eyebrow(section.title).padding(.top,12)
                    GuideList(events:section.events,scope:"pulse.row.")
                }
                if store.view == .following {
                    Button { store.sheet = nil; store.tab = .magazine } label: {
                        Label("Read L’Officiel",systemImage:"book")
                    }.buttonStyle(.glass).padding(.top,14)
                } else {
                    Button("Match me") { store.sheet = store.consultation }.buttonStyle(.glass).padding(.top,14)
                }
                if let date = store.edition?.checked {
                    Text("Edition checked " + IslandDay.label(date,"d MMM yyyy") + (store.checkedOnline ? "" : " · On device"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,21).padding(.vertical,14)
        }.background(Color.roomBackground).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { GuideClose() } }
    }
}
