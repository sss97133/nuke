import SwiftUI
import UniformTypeIdentifiers

/// A request is only useful if the house can read and answer it. This asks the
/// site whether it can, without sharing the request or a device ID.
@MainActor enum GuideDeskStatus {
    /// `unknown` means the check itself failed, which says nothing about the house.
    enum Answer { case open, closed, offline, unknown }

    static func ask() async -> Answer {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if GuideStore.testing {
            if environment["LOFFICIEL_TEST_DESK"] == "disconnected" { return .offline }
            return environment["LOFFICIEL_TEST_DESK"] == "online" ? .open : .closed
        }
        if environment["LOFFICIEL_DEBUG_OFFLINE"] != nil { return .offline }
        #endif
        struct Status: Decodable { let available: Bool }
        guard let url = URL(string:MagazineService.webBase + "/api/island/guide/desk") else { return .unknown }
        do {
            let request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:6)
            let (bytes,response) = try await URLSession.shared.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .unknown }
            return try JSONDecoder().decode(Status.self,from:bytes).available ? .open : .closed
        } catch { return noConnection(error) ? .offline : .unknown }
    }

    /// True only when nothing can have left the phone.
    static func noConnection(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return code == .notConnectedToInternet || code == .dataNotAllowed || code == .internationalRoamingOff
    }
}

/// The review sheet is the only path from a local preference to an attributed request.
/// It goes to the house. It never writes to a venue booking system.
struct GuideEnquiry: View {
    let event: GuideEvent?
    @State private var draft: GuideBrief
    @State private var note = ""
    @FocusState private var editing: Bool
    @State private var wantsAlternatives = false
    @State private var reviewed = false
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var size
    @State private var sending = false
    @State private var checking = false
    @State private var sent: UUID?
    @State private var requests = RequestStore.shared
    @Environment(GuideStore.self) private var store

    init(event: GuideEvent?, brief: GuideBrief) {
        self.event = event
        var value = brief
        if let event, event.day < value.from || event.day > value.through {
            value.from = event.day; value.through = event.day
        }
        if event?.programme.offersTables == false { value.table = false }
        _draft = State(initialValue:value)
    }

    private var valid: Bool { (1...40).contains(draft.people) && (draft.maximum.map { (1...999999).contains($0) } ?? true) }
    private var duplicate: IslandRequest? {
        guard let event else { return nil }
        return requests.request(for:event.key)
    }
    private var asked: IslandRequest? { requests.requests.first { $0.id == sent } ?? duplicate }

    private var direct: Bool { event != nil && !wantsAlternatives }
    private var visibleBrief: GuideBrief {
        var b = draft
        if let event, direct {
            b.from = event.day; b.through = event.day
            b.period = "any"; b.area = ""; b.tastes = []
        }
        return b
    }

    private var subject: String {
        if let event { return "\(event.title) · \(event.place.name) · \(IslandDay.label(event.day,"d MMM yyyy"))" }
        return "Island advice · " + visibleBrief.caption
    }

    private var summary: String {
        let b = visibleBrief
        var text = [subject]
        if let event {
            // The day and the guests lead: the house's email shows only the first 120 characters.
            text = [b.caption, direct ? "\(event.title) · \(event.place.name)" : subject, event.programmeTime]
        }
        if !direct {
            if !b.selected.isEmpty { text.append(b.selected.joined(separator:", ")) }
            if b.period != "any" { text.append(b.period == "day" ? "Daytime" : "Evening") }
            if !b.area.isEmpty { text.append(b.area) }
        }
        if let maximum = b.maximum { text.append("Up to €\(maximum) per person") }
        text.append(b.table ? "Table requested." : "Please advise on access.")
        if !direct { text.append("Suggestions welcome for these dates.") }
        if !note.isEmpty { text.append(note) }
        return text.joined(separator:"\n")
    }

    private var changed: Bool {
        guard let event else { return visibleBrief.through < IslandDay.key(store.now) }
        return store.event(event.id) != event || event.finished(store.now)
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if let request = asked {
                    Eyebrow("Your request")
                    RequestSummary(request:request)
                    if request.status == "requested" { Text("A booking still needs confirmation.").font(.avenir(14)) }
                    Button("View requests") { store.sheet = .inbox }.buttonStyle(.glass).controlSize(.large)
                } else if changed {
                    ContentUnavailableView("Check your dates",systemImage:"calendar",
                                           description:Text("This selection has changed or passed. Return to the guide for the current details."))
                } else {
                    Text(reviewed ? "Review your request" : (event?.title ?? "Plan your stay")).font(.didot(34))
                    if requests.saves {
                        Text(requests.promise).font(.avenir(15)).accessibilityIdentifier("enquiry.offline")
                        Button("Check again") {
                            checking = true
                            Task { await requests.askHouse(fresh:true); checking = false }
                        }.buttonStyle(.glass).controlSize(.large).disabled(checking).accessibilityIdentifier("enquiry.recheck")
                        if let event {
                            if let host = event.programme.host, let profile = host.profile {
                                Link(host.name + " on Instagram",destination:profile).font(.subheadline.weight(.medium))
                            }
                            Link("Published listing",destination:event.programme.source).font(.subheadline.weight(.medium))
                        }
                    }
                    if !reviewed {
                        Text(visibleBrief.caption).font(.subheadline)
                        Stepper("Guests   \(draft.people)",value:$draft.people,in:1...40)
                        if event?.programme.offersTables != false {
                            Toggle("Ask for a table",isOn:$draft.table).tint(.roomRed)
                                .accessibilityIdentifier("enquiry.table")
                        }
                        PreviousLimit(maximum:$draft.maximum)
                        if let event { CostLine(event:event,people:draft.people) }
                        if let event {
                            Toggle("Suggest alternatives for this stay",isOn:$wantsAlternatives).tint(.roomRed)
                            let fit = GuideMatch.evaluate(event,visibleBrief,now:store.now)
                            if fit.fit != .suitable {
                                Text(fit.explanation).font(.subheadline).foregroundStyle(.secondary)
                                Text("The house can check options with the host.").font(.subheadline)
                            }
                        }
                        if !direct, !visibleBrief.criteria.isEmpty {
                            Text(visibleBrief.criteria).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Divider()
                        TextField("Anything we should know?",text:$note,axis:.vertical).focused($editing)
                            .lineLimit(3...6).onChange(of:note) { note = String(note.prefix(600)) }
                        Divider()
                        Button("Review your request") { editing = false; reviewed = true }
                            .disabled(!valid)
                            .accessibilityIdentifier("enquiry.review").buttonStyle(.glassProminent).controlSize(.large)
                    } else {
                        Text(summary).font(.body).lineSpacing(5).accessibilityIdentifier("enquiry.summary")
                        Button(copied ? "Copied" : "Copy details",systemImage:copied ? "checkmark":"doc.on.doc") {
                            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:summary]], options:[.localOnly:true])
                            copied = true
                        }
                        .accessibilityIdentifier("enquiry.copy").buttonStyle(.glass)
                        .accessibilityHint("Copy the details and personal note on this device without sending.")
                        if let event {
                            let fit = GuideMatch.evaluate(event,visibleBrief,now:store.now)
                            let caveats = fit.exclusions + fit.checks
                            if !caveats.isEmpty {
                                Label(caveats.joined(separator:" "),systemImage:"info.circle")
                                    .font(.subheadline).accessibilityIdentifier("enquiry.checks")
                            }
                        }
                        if let event { Text("Includes the published link to \(event.place.name).").font(.footnote).foregroundStyle(.secondary) }
                        Divider()
                        Text("The house may take time to reply. Confirm urgent plans with the host. A request doesn’t hold a place.")
                            .font(.subheadline)
                        let stack = size >= .xxxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout())
                        stack {
                            Button("Edit") { copied = false; reviewed = false }.buttonStyle(.glass).accessibilityIdentifier("enquiry.edit")
                            if size < .xxxLarge { Spacer() }
                            sendButton
                        }.controlSize(.large).disabled(sending)
                    }
                    if !requests.saves {
                        Text(requests.promise).font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(21)
        }
            // The editor can finish far down the page. A new review must begin
            // with the proposed details, even when the note fills the screen.
            .id(asked != nil ? "receipt" : reviewed ? "review" : "edit")
            .scrollDismissesKeyboard(.interactively)
            .background(Color.roomBackground).navigationTitle("Ask the house").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Close",systemImage:"xmark") { if store.sheet != nil { store.sheet = nil } else { store.returnTo(store.tab) } }
                        .labelStyle(.iconOnly).accessibilityIdentifier("enquiry.close").disabled(sending)
                }
                ToolbarItemGroup(placement:.keyboard) { Spacer(); Button("Done") { editing = false } }
            }
            .interactiveDismissDisabled(sending)
            .task { await requests.askHouse() }
    }

    private var sendButton: some View {
        let saving = requests.saves
        return Button(sending ? "Sending…" : requests.house == nil ? "Checking…" : requests.sendLabel) {
            #if DEBUG
            if GuideStore.testing { return }
            #endif
            guard !sending, !changed, valid, duplicate == nil else { return }
            sending = true
            Task {
                defer { sending = false }
                var fields = visibleBrief.context(event:event,alternatives:!direct)
                fields["surface"] = "ios_island"
                fields["guide_revision"] = store.edition.map { String($0.revision) }
                if !note.isEmpty { fields["note"] = note }
                sent = await requests.commit(kind:event == nil ? "island_consult" : "island_event",
                                             subject:subject,context:fields,message:summary,saving:saving).id
            }
        }.disabled(requests.house == nil)
            .accessibilityIdentifier(saving ? "enquiry.save" : "enquiry.send").buttonStyle(.glassProminent)
    }
}
