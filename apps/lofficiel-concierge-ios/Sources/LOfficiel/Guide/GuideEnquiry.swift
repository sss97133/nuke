import SwiftUI
import UniformTypeIdentifiers

/// A successful submission is only useful if staff can retrieve it. This
/// checks the two server readers, without sharing the brief or a device ID.
@MainActor enum GuideDeskStatus {
    static func reachable() async -> Bool {
        #if DEBUG
        if GuideStore.testing { return ProcessInfo.processInfo.environment["LOFFICIEL_TEST_DESK"] == "online" }
        #endif
        struct Status: Decodable { let available: Bool }
        guard let url = URL(string:MagazineService.webBase + "/api/island/guide/desk") else { return false }
        do {
            let (bytes,response) = try await URLSession.shared.data(for: URLRequest(url:url,timeoutInterval:6))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
            return try JSONDecoder().decode(Status.self,from:bytes).available
        } catch { return false }
    }
}

/// The review sheet is the only path from a local preference to an attributed request.
/// It submits to L’Officiel’s existing inbox. It never writes to a venue booking system.
struct GuideEnquiry: View {
    let event: GuideEvent?
    @State private var draft: GuideBrief
    @State private var note = ""
    @State private var budget: String
    @FocusState private var editing: Bool
    @State private var wantsAlternatives = false
    @State private var reviewed = false
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var size
    @State private var sending = false
    @State private var available: Bool?
    @State private var result: IslandRequest?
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
        _budget = State(initialValue:value.maximum.map(String.init) ?? "")
    }

    private var valid: Bool { budget.isEmpty || (1...999999).contains(Int(budget) ?? 0) }
    private var duplicate: IslandRequest? {
        guard let event else { return nil }
        return requests.request(for:event.key)
    }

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
            text.append(event.programmeTime)
            text.append("\(b.people) " + (b.people == 1 ? "guest":"guests"))
        }
        if !direct {
            if event != nil { text.append(b.caption) }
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
                if let request = result ?? duplicate {
                    Eyebrow("Your request")
                    Text(request.subject).font(.didot(30))
                    Text(request.status == "unsent" ? "No receipt yet" : RequestLadder.label(request.status)).font(.headline)
                    if request.status == "unsent" {
                        Text("Open Requests to retry this same enquiry. The details are saved on this phone.")
                    }
                    if request.status == "requested" {
                        Text("The desk has your enquiry. A booking still needs confirmation. Replies will appear in Plans.")
                    }
                    Button("View requests") { store.sheet = .inbox }.buttonStyle(.glass)
                } else if changed {
                    ContentUnavailableView("Check your dates",systemImage:"calendar",
                                           description:Text("This selection has changed or passed. Return to the guide for the current details."))
                } else {
                    Eyebrow("To the L’Officiel desk")
                    Text(reviewed ? "Review enquiry" : (event?.title ?? "Plan my stay")).font(.didot(34))
                    if available == false {
                        Text("The L’Officiel inbox is unavailable. You can prepare and copy the details here. Nothing has been sent.")
                            .font(.subheadline).accessibilityIdentifier("enquiry.offline")
                        if let event {
                            if let host = event.programme.host, let profile = host.profile {
                                Link(host.name + " on Instagram ↗",destination:profile).font(.subheadline.weight(.medium))
                            }
                            Link("Published listing ↗",destination:event.programme.source).font(.subheadline.weight(.medium))
                        }
                    }
                    if !reviewed {
                        Text(visibleBrief.caption).font(.subheadline)
                        Stepper("Guests   \(draft.people)",value:$draft.people,in:1...40)
                        if event?.programme.offersTables != false {
                            Toggle("Ask for a table",isOn:$draft.table).tint(.roomRed)
                                .accessibilityIdentifier("enquiry.table")
                        }
                        GuestBudget(amount:$budget,editing:$editing)
                            .onChange(of:budget) { draft.maximum = Int(budget) }
                        if !valid { Text("Enter a whole amount in euros.").font(.caption).foregroundStyle(Color.roomRed) }
                        if let event {
                            Toggle("Suggest alternatives for this stay",isOn:$wantsAlternatives).tint(.roomRed)
                            let fit = GuideMatch.evaluate(event,visibleBrief,now:store.now)
                            if fit.fit != .suitable {
                                Text(fit.explanation).font(.subheadline).foregroundStyle(.secondary)
                                Text("The desk can check options with the host.").font(.subheadline)
                            }
                        }
                        if !direct, !visibleBrief.criteria.isEmpty {
                            Text(visibleBrief.criteria).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Divider()
                        TextField("Anything we should know?",text:$note,axis:.vertical)
                            .lineLimit(3...6).onChange(of:note) { note = String(note.prefix(600)) }
                        Divider()
                        Button("Review enquiry") { editing = false; reviewed = true }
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
                        if available == true {
                            Text("The L’Officiel desk may take time to reply. Confirm urgent plans with the host. An enquiry doesn’t reserve a place.")
                                .font(.subheadline)
                        }
                        let stack = size >= .xxxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout())
                        stack {
                            Button("Edit") { copied = false; reviewed = false }.buttonStyle(.glass).accessibilityIdentifier("enquiry.edit")
                            if size < .xxxLarge { Spacer() }
                            if available == true {
                                sendButton
                            } else {
                                Button(available == nil ? "Checking desk…" : "Check desk again") {
                                    available = nil
                                    Task { available = await GuideDeskStatus.reachable() }
                                }.buttonStyle(.glass).disabled(available == nil).accessibilityIdentifier("enquiry.recheck")
                            }
                        }.controlSize(.large).disabled(sending)
                    }
                    if available == true {
                        Text("Replies are linked to this phone. Find them in Plans → Requests.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(21)
        }
            // The editor can finish far down the page. A new review must begin
            // with the proposed details, even when the note fills the screen.
            .id((result ?? duplicate) != nil ? "receipt" : reviewed ? "review" : "edit")
            .scrollDismissesKeyboard(.interactively)
            .background(Color.roomBackground).navigationTitle("Concierge").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Close enquiry",systemImage:"xmark") { store.sheet = nil }
                        .labelStyle(.iconOnly).accessibilityIdentifier("enquiry.close").disabled(sending)
                }
                ToolbarItemGroup(placement:.keyboard) { Spacer(); Button("Done") { editing = false } }
            }
            .interactiveDismissDisabled(sending)
            .task { available = await GuideDeskStatus.reachable() }
    }

    private var sendButton: some View {
        Button(sending ? "Sending…" : "Send to L’Officiel") {
            #if DEBUG
            if GuideStore.testing { return }
            #endif
            guard !sending, !changed, valid, duplicate == nil, available == true else { return }
            sending = true
            Task {
                defer { sending = false }
                available = await GuideDeskStatus.reachable()
                guard available == true, !changed, duplicate == nil else { return }
                var fields = visibleBrief.context(event:event,alternatives:!direct)
                fields["surface"] = "ios_island"
                fields["guide_revision"] = store.edition.map { String($0.revision) }
                result = await requests.commit(kind:event == nil ? "island_consult" : "island_event",
                                               subject:subject,context:fields,message:summary)
            }
        }.accessibilityIdentifier("enquiry.send").buttonStyle(.glassProminent)
    }
}
