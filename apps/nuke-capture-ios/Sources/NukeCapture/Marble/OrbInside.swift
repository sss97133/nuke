// OrbInside.swift: what is in the open orb. Four faces in one circle: ask (its own keys, then what was said), tools, what it may do, what was done.
// Laid out on a 380 point circle and scaled with the glass, so every row is as wide as the circle is there.

import MessageUI
import SwiftUI

struct OrbInside: View {
    let signIn: () -> Void
    @Bindable private var orb = Orb.shared
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        ZStack(alignment: .top) {
            bar.padding(.top, 26)
            Group {
                switch orb.face {
                case .ask: OrbAsk()
                case .tools: OrbTools()
                case .may: if session.isSignedIn { OrbMay() } else { door }
                case .done: if session.isSignedIn { OrbDone() } else { door }
                }
            }
            .padding(.top, 76)
        }
        .frame(width: OrbView.canvas, height: OrbView.canvas, alignment: .top)
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
        // The circle has a fixed shape; larger text scrolls where there is text to read.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var bar: some View {
        HStack(spacing: 2) {
            part(.tools, "square.grid.2x2", "Tools"); part(.may, "hand.raised", "What it may do"); part(.done, "clock.arrow.circlepath", "What was done")
            Button { OrbMover.shared.shut() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.circle) }
                .accessibilityLabel("Close").accessibilityIdentifier("orb.close")
        }
        .font(.body.weight(.medium)).buttonStyle(.plain)
    }

    /// The same mark again goes from a car to the app's places, and from there back to asking.
    private func part(_ face: Orb.Face, _ symbol: String, _ label: String) -> some View {
        Button { if face == .tools, orb.face == face, orb.car != nil { orb.car = nil } else { orb.face = orb.face == face ? .ask : face }; MarbleLight.shared.pluck(0.15) } label: {
            Image(systemName: symbol).symbolVariant(orb.face == face ? .fill : .none).frame(width: 44, height: 44).contentShape(.circle)
                .overlay(alignment: .topTrailing) { if face == .done, !orb.waiting.isEmpty { Circle().fill(.orange).frame(width: 8, height: 8).offset(x: -8, y: 9) } }
        }
        .accessibilityLabel(label).accessibilityAddTraits(orb.face == face ? .isSelected : []).accessibilityIdentifier("orb.\(face)")
    }

    private var door: some View {
        VStack(spacing: 14) {
            Text("Sign in, and your orb acts for you. You decide what it may do, and everything it does is written down here.")
                .font(.callout).multilineTextAlignment(.center).frame(width: 270)
            Button("Sign in", action: signIn).buttonStyle(.bordered).accessibilityIdentifier("orb.signIn")
        }
        .padding(.top, 40)
    }
}

// MARK: Ask

private struct OrbAsk: View {
    @Bindable private var orb = Orb.shared
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @FocusState private var phone: Bool
    /// The phone's own keyboard: asked for, or needed by VoiceOver.
    private var usesPhone: Bool { orb.phoneKeys || voiceOver }

    var body: some View {
        if let first = orb.waiting.first {
            OrbAskCard(act: first).frame(width: 290).padding(.top, 14)
        } else if orb.typing {
            VStack(spacing: 0) {
                line.frame(width: 300, height: 74, alignment: .bottom)
                if usesPhone { said.frame(width: 290, height: 190).padding(.top, 16) } else { OrbKeys(words: $orb.words, send: orb.send) { orb.phoneKeys = true; phone = true }.padding(.top, 16) }
            }
        } else {
            VStack(spacing: 6) {
                said.frame(width: 300, height: 222)
                Button { orb.typing = true } label: { Image(systemName: "keyboard").frame(width: 60, height: 44).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("Write").accessibilityIdentifier("orb.write")
            }
        }
    }

    /// What is typed stands on the line of light.
    @ViewBuilder private var line: some View {
        if usesPhone {
            TextField("Ask, or name a car", text: $orb.words).focused($phone).submitLabel(.send).onSubmit(orb.send)
                .font(.title3.weight(.medium)).multilineTextAlignment(.center).accessibilityIdentifier("orb.field")
                .onAppear { phone = orb.phoneKeys }
                .onChange(of: phone) { _, on in if !on { orb.phoneKeys = false } }
        } else if orb.words.isEmpty {
            VStack(spacing: 2) {
                if let car = orb.car { Text(car.name ?? "This car").font(.footnote).lineLimit(1).opacity(0.8) } else { OrbBid() }
                Text("Ask, or name a car").font(.title3.weight(.medium)).opacity(0.85)
            }
        } else {
            Text(orb.words).font(.title3.weight(.medium)).lineLimit(2).truncationMode(.head).multilineTextAlignment(.center)
                .accessibilityIdentifier("orb.words")
        }
    }

    /// The last thing asked and what came back.
    private var said: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(orb.thread.outgoing) { m in
                    Text(m.words).font(.footnote).opacity(0.75)
                    if let why = m.failed { Button("\(why). Try again") { Task { await orb.thread.sendAgain(m.id) } }.font(.footnote.weight(.semibold)) }
                }
                let lines = orb.thread.messages, from = lines.lastIndex { $0.isPerson } ?? 0
                ForEach(lines[min(from, lines.count)...]) { m in
                    if m.isPerson { Text(m.body).font(.footnote).opacity(0.75) } else if m.kind == "text" { ChatText(source: m.body).accessibilityIdentifier("orb.answer") }
                }
                switch orb.thread.foot {
                case .working(let now): HStack(spacing: 8) { ProgressView().controlSize(.small); Text(now).font(.footnote) }
                case .away(let name, _): Text("\(name) is asleep. This goes on once it is awake.").font(.footnote)
                case .paused(let why): Text(why).font(.footnote)
                default: EmptyView()
                }
                if let trouble = orb.thread.trouble { Text(trouble).font(.footnote) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The bid that moved the light last.
private struct OrbBid: View {
    private struct Row: Decodable { let year: Int?, make: String?, model: String? }
    private let bids = MarbleBids.shared
    @State private var car: Orb.Car?

    var body: some View {
        Group {
            if let bid = bids.newest, let car, car.id == bid.vehicleId {
                Button { Orb.shared.car = car; Orb.shared.face = .tools } label: {
                    Text("\(bid.amount, format: .currency(code: bid.currency).precision(.fractionLength(0))) bid \(bid.at, format: .relative(presentation: .named)) · \(car.name ?? "")")
                        .font(.footnote).lineLimit(1).opacity(0.85).frame(minHeight: 28).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("marble.bid")
            }
        }
        .task(id: bids.newest?.vehicleId) {
            guard let id = bids.newest?.vehicleId, let rows: [Row] = try? await SupabaseService.client.from("vehicles").select("year,make,model").eq("id", value: id).limit(1).execute().value,
                  let r = rows.first, let name = NukeDisplay.joined([r.year.map(String.init), r.make, r.model], separator: " ") else { return }
            car = Orb.Car(id: id, name: name)
        }
    }
}

/// The orb's own keys: letters in the glass, without plates. Each one plucks the line.
struct OrbKeys: View {
    @Binding var words: String
    let send: () -> Void
    let phoneKeys: () -> Void
    @State private var numbers = false
    private static let letters = ["qwertyuiop", "asdfghjkl", "zxcvbnm"], signs = ["1234567890", "-/:;()$&@", ".,?!'\"+"]

    var body: some View {
        let rows = numbers ? Self.signs : Self.letters
        VStack(spacing: 2) {
            row(rows[0], 35); row(rows[1], 35)
            HStack(spacing: 0) {
                row(rows[2], 34)
                key("delete.left", "Delete", "orb.key.delete", 44) { if !words.isEmpty { words.removeLast() } }.buttonRepeatBehavior(.enabled)
            }
            HStack(spacing: 2) {
                Button { numbers.toggle() } label: { Text(numbers ? "abc" : "123").font(.footnote.weight(.semibold)).frame(width: 38, height: 42).contentShape(.rect) }
                    .accessibilityIdentifier("orb.key.signs")
                Button { type(" ") } label: { Capsule().fill(.white.opacity(0.35)).frame(width: 46, height: 4).frame(width: 58, height: 42).contentShape(.rect) }
                    .accessibilityLabel("Space").accessibilityIdentifier("orb.key.space")
                key("keyboard", "The phone's keyboard", "orb.key.phone", 38, phoneKeys)
                key("arrow.up.circle.fill", "Send", "orb.send", 44, send).disabled(words.allSatisfy(\.isWhitespace)).font(.title2)
            }
        }
        .buttonStyle(OrbKeyStyle())
    }

    private func row(_ keys: String, _ width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(keys), id: \.self) { c in
                Button { type(String(c)) } label: { Text(String(c)).font(.title2).frame(width: width, height: 42).contentShape(.rect) }
                    .accessibilityIdentifier("orb.key.\(c)")
            }
        }
    }
    private func key(_ symbol: String, _ label: String, _ id: String, _ width: CGFloat, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).frame(width: width, height: 42).contentShape(.rect) }.accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private func type(_ c: String) { guard words.count < 400 else { return }; words += c; MarbleLight.shared.pluck(0.06) }
}

private struct OrbKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 1.45 : 1, anchor: .bottom).animation(.snappy(duration: 0.12), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: configuration.isPressed) { _, down in down }
    }
}

// MARK: Tools

private struct OrbTools: View {
    private let orb = Orb.shared
    @EnvironmentObject private var session: SessionStore
    /// The question to the seller, read before it is taken along.
    @State private var question = false

    var body: some View {
        VStack(spacing: 6) {
            if let car = orb.car {
                HStack(spacing: 4) {
                    Text(car.name ?? orb.known[car.id]?.name ?? "This car").font(.headline).lineLimit(1)
                    Button { orb.car = nil } label: { Image(systemName: "xmark.circle.fill").opacity(0.7).frame(width: 36, height: 36).contentShape(.circle) }.accessibilityLabel("Let go of this car")
                }
                .frame(maxWidth: 290).padding(.top, 4).accessibilityIdentifier("orb.car")
                if question, let read = orb.known[car.id], let words = read.ask_seller, let url = read.url.flatMap(URL.init) { OrbToSeller(words: words, url: url) { question = false } } else {
                    says(car)
                    HStack(spacing: 0) {
                        if OrbCars.page() == nil { tool("Open", "arrow.up.forward") { orb.hand("open_car", car: car) } }
                        else { tool("More like it", "car.2") { orb.hand("show_cars", args: OrbArgs(words: car.name ?? "")) }.disabled(car.name == nil) }
                        if session.isSignedIn { tool("Save", "bookmark") { orb.hand("save_car", car: car, args: OrbArgs(on: true)); orb.face = .done } }
                        if orb.known[car.id]?.ask_seller != nil, orb.known[car.id]?.url != nil { tool("Seller", "bubble") { question = true } }
                        tool("Ask", "keyboard") { orb.typing = true; orb.face = .ask }
                    }
                }
            } else {
                HStack(spacing: 6) { place(.market); place(.cars); if session.isSignedIn { place(.garage) } else { profile } }.padding(.top, 22)
                if session.isSignedIn { HStack(spacing: 6) { place(.photos); place(.inbox); profile } }
                Text("Hold the orb over a car to take that car apart.").font(.footnote).multilineTextAlignment(.center).opacity(0.75).frame(width: 220).padding(.top, 8)
            }
        }
        .task(id: orb.car?.id) { question = false; if let car = orb.car { await orb.learn(car) } }
    }

    private func says(_ car: Orb.Car) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                if let read = orb.known[car.id] {
                    ForEach(Array(read.says.enumerated()), id: \.offset) { n, s in Text(s.says).font(n == 0 ? .subheadline.weight(.semibold) : .subheadline) }
                    if read.says.isEmpty { Text("No price, sale or ad is kept for this car.").font(.subheadline).opacity(0.75) }
                } else if orb.unread == car.id { Text("Nothing could be read on this car.").font(.subheadline).opacity(0.75) } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 20) }
            }
            .frame(width: 284, alignment: .leading)
        }
        .frame(height: 138).scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).accessibilityIdentifier("orb.says")
    }

    private var profile: some View { tool(session.isSignedIn ? "Profile" : "Account", "person.crop.circle", "nuke.profile") { orb.hand("go", args: OrbArgs(place: "profile")) } }
    private func place(_ to: NukeDestination) -> some View { tool(to.title, to.systemImage) { orb.hand("go", args: OrbArgs(place: to.rawValue)) } }
    private func tool(_ title: String, _ symbol: String, _ id: String? = nil, _ act: @escaping () -> Void) -> some View {
        Button { MarbleLight.shared.pluck(0.3); act() } label: {
            VStack(spacing: 6) { Image(systemName: symbol).font(.title2).frame(height: 28); Text(title).font(.caption) }
                .frame(width: orb.car == nil ? 92 : 74, height: 72).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier(id ?? "orb.tool.\(title.lowercased())")
    }
}

/// A question made of what the ad leaves out. Most ads take it only on their own page, so it goes along on the clipboard; the person sends it.
private struct OrbToSeller: View {
    let words: String
    let url: URL
    let done: () -> Void
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(spacing: 10) {
            ScrollView { Text(words).font(.subheadline).frame(width: 280, alignment: .leading).accessibilityIdentifier("orb.question") }.frame(height: 138).scrollIndicators(.hidden)
            Button("Copy and open the ad") { UIPasteboard.general.string = words; done(); openURL(url) }.buttonStyle(.borderedProminent).tint(.accentColor).accessibilityIdentifier("orb.toSeller")
            Button("Back", action: done).font(.subheadline)
        }
    }
}

// MARK: What it may do, and what was done

private struct OrbMay: View {
    private let orb = Orb.shared
    static let words = ["do": "Just does it", "ask": "Asks me first", "never": "Never"]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("What your agent may do").font(.footnote).opacity(0.75).padding(.vertical, 6)
                ForEach(orb.mine?.abilities ?? []) { a in
                    HStack {
                        Label(a.label, systemImage: a.symbol).lineLimit(1)
                        Spacer(minLength: 4)
                        Menu {
                            Picker(a.label, selection: Binding(get: { a.rule }, set: { orb.allow(a.key, $0) })) { ForEach(a.rules, id: \.self) { Text(Self.words[$0] ?? $0).tag($0) } }
                        } label: { Text(Self.words[a.rule] ?? a.rule).font(.footnote.weight(.semibold)).frame(minHeight: 44).contentShape(.rect) }
                            .accessibilityIdentifier("orb.may.\(a.key)")
                    }
                    .font(.subheadline)
                }
                if let trouble = orb.trouble { Text(trouble).font(.footnote).padding(.top, 6) } else if orb.mine == nil { ProgressView().padding() }
            }
            .frame(width: 292)
        }
        .frame(height: 262).scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
    }
}

private struct OrbDone: View {
    private let orb = Orb.shared
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let trouble = orb.trouble { Text(trouble).font(.footnote) }
                ForEach(orb.waiting) { OrbAskCard(act: $0) }
                ForEach((orb.mine?.acts ?? []).filter { $0.state != "asked" }) { act in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) { Text(act.line).font(.subheadline).lineLimit(2); Text(act.note).font(.caption).opacity(0.7) }
                        Spacer(minLength: 6)
                        if act.undo { Button("Undo") { orb.undo(act) }.font(.footnote.weight(.semibold)).accessibilityIdentifier("orb.undo") }
                    }
                }
                if orb.mine?.acts.isEmpty == true { Text("Nothing yet. What you and your agent do with the orb is kept here.").font(.subheadline).opacity(0.75) }
            }
            .frame(width: 280).padding(.vertical, 8)
        }
        .frame(height: 252).scrollIndicators(.hidden)
    }
}

/// Something the agent may not do unasked. Nothing has happened until the person says yes.
struct OrbAskCard: View {
    let act: OrbAct
    private let orb = Orb.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(act.line).font(.headline).lineLimit(2)
            if act.ability == "email" {
                ScrollView { Text(act.args?.body ?? "").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 130)
            }
            HStack(spacing: 10) {
                Button(act.ability == "email" ? "Read and send" : "Yes") { if act.ability == "email" { orb.writing = act } else { orb.settle(act, yes: true) } }
                    .buttonStyle(.borderedProminent).tint(.accentColor).accessibilityIdentifier("orb.yes")
                if act.ability != "email" { Button("Always") { orb.settle(act, yes: true, always: true) }.buttonStyle(.bordered) }
                Button("No") { orb.settle(act, yes: false) }.buttonStyle(.bordered).accessibilityIdentifier("orb.no")
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}

/// The same question inside a car's chat, and what became of it.
struct OrbAskRow: View {
    let id: String
    private let orb = Orb.shared
    private var act: OrbAct? { orb.mine?.acts.first { $0.id == id } }
    var body: some View {
        Group {
            if let act { if act.state == "asked" { OrbAskCard(act: act) } else { Text("\(act.line) · \(act.note)").font(.footnote).foregroundStyle(.secondary) } } else { Text("Waits in your orb").font(.footnote).foregroundStyle(.secondary) }
        }
        .task(id: id) { if act == nil { await orb.read() } }
    }
}

/// The phone's own mail sheet, filled in. The person presses Send; only then is it written down as sent.
struct OrbLetter: View {
    let act: OrbAct
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var body: some View {
        if MFMailComposeViewController.canSendMail() {
            Sheet(act: act) { sent in if sent { Orb.shared.settle(act, yes: true) }; dismiss() }.ignoresSafeArea()
        } else {
            // No account in Apple's Mail: the mail app they do use takes it, and only they know whether it went out.
            VStack(spacing: 16) {
                Text("Open it in your mail app. Come back and say whether you sent it.").multilineTextAlignment(.center)
                Button("Open mail app") { if let url = Self.link(act) { openURL(url) } }.buttonStyle(.borderedProminent)
                Button("I sent it") { Orb.shared.settle(act, yes: true); dismiss() }.buttonStyle(.bordered)
                Button("Not yet") { dismiss() }
            }
            .padding().presentationDetents([.medium])
        }
    }

    static func link(_ act: OrbAct) -> URL? {
        var c = URLComponents(); c.scheme = "mailto"; c.path = act.args?.to ?? ""
        c.queryItems = [URLQueryItem(name: "subject", value: act.args?.subject), URLQueryItem(name: "body", value: act.args?.body)]
        // A mail app reads a plus sign as it stands or as a space, depending on the app.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }

    private struct Sheet: UIViewControllerRepresentable {
        let act: OrbAct
        let done: (Bool) -> Void
        func makeCoordinator() -> End { End(done) }
        func makeUIViewController(context: Context) -> MFMailComposeViewController {
            let v = MFMailComposeViewController(); v.mailComposeDelegate = context.coordinator
            if let to = NukeDisplay.text(act.args?.to) { v.setToRecipients([to]) }
            v.setSubject(act.args?.subject ?? ""); v.setMessageBody(act.args?.body ?? "", isHTML: false)
            return v
        }
        func updateUIViewController(_ v: MFMailComposeViewController, context: Context) {}
        final class End: NSObject, MFMailComposeViewControllerDelegate {
            let done: (Bool) -> Void
            init(_ done: @escaping (Bool) -> Void) { self.done = done }
            func mailComposeController(_ c: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) { done(result == .sent) }
        }
    }
}
