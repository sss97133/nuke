import SwiftUI

/// The first request still uses concierge_request. Follow-ups belong to the
/// same device and thread. No automated answer, phone number or address book.
struct GuideConversation: View {
    let request: IslandRequest
    @State private var store = RequestStore.shared
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var pending: Reply?
    @State private var error: String?
    @State private var busy = false
    @State private var loaded = false

    private struct Message: Decodable, Identifiable {
        let id: UUID
        let sender, body, created_at: String
        var sentAt: Date? {
            (try? Date(created_at, strategy:.iso8601.time(includingFractionalSeconds:true)))
                ?? (try? Date(created_at, strategy:.iso8601))
        }
    }
    private struct Conversation: Decodable { let id: UUID; let messages: [Message] }
    private struct Receipt: Decodable { let id, request: UUID }
    private struct Reply: Codable { let id: UUID; let message: String }

    private var current: IslandRequest { store.requests.first { $0.id == request.id } ?? request }
    private var closed: Bool { RequestLadder.isClosed(current.status) || current.status == "delivered" }
    private var draftKey: String { "sbh.pending.reply." + request.id.uuidString }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text(request.subject).font(.didot(30))
                LadderView(status:current.status)
                if let placement = current.placement {
                    Label(placement,systemImage:"calendar.badge.checkmark").font(.callout)
                }
                if let original = request.guideMessage, !original.isEmpty {
                    bubble(original, from:"Your request", date:request.createdAt, mine:true)
                }
                ForEach(messages) { m in
                    bubble(m.body,from:m.sender == "client" ? "You" : "L’Officiel",date:m.sentAt,mine:m.sender == "client")
                }
                if !loaded && messages.isEmpty, let reply = current.houseReply {
                    bubble(reply,from:"L’Officiel",date:current.houseReplyAt,mine:false)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(Color.roomRed) }
                if !loaded && !busy {
                    Button("Check conversation") { Task { await refresh() } }.buttonStyle(.glass)
                }
                if busy { ProgressView() }
                if !closed {
                    Divider()
                    TextField("Reply to the desk",text:$draft,axis:.vertical)
                        .lineLimit(2...8).disabled(busy || pending != nil)
                        .onChange(of:draft) { draft = String(draft.prefix(1000)) }
                        .accessibilityIdentifier("thread.draft")
                    HStack {
                        if pending != nil {
                            Button("Discard") {
                                pending = nil; draft = ""; UserDefaults.standard.removeObject(forKey:draftKey)
                            }.buttonStyle(.glass).disabled(busy)
                        }
                        Spacer()
                        Button(pending == nil ? "Send reply" : "Retry reply") { Task { await send() } }
                            .buttonStyle(.glassProminent).tint(Color.roomInk).foregroundStyle(Color.roomBackground)
                            .disabled(busy || !loaded || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("thread.send")
                    }
                    Text("This goes to the L’Officiel desk. The host still needs to confirm any change.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(21)
        }.background(Color.roomBackground)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Conversation").navigationBarTitleDisplayMode(.inline)
            .task {
                if let data = UserDefaults.standard.data(forKey:draftKey),
                   let reply = try? JSONDecoder().decode(Reply.self,from:data) {
                    pending = reply; draft = reply.message
                }
                await refresh()
            }.refreshable { await refresh() }
    }

    private func bubble(_ text: String, from: String, date: Date?, mine: Bool) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(from + (date.map { "  ·  " + AsOf.absolute($0) } ?? "")).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.callout).textSelection(.enabled)
        }.frame(maxWidth:.infinity, alignment:.leading).padding(14)
            .background(Color.roomInk.opacity(mine ? 0.045 : 0.085),in:.rect(cornerRadius:18))
            .padding(mine ? .leading:.trailing,16)
    }

    private func call<T: Decodable>(_ type: T.Type, reply: Reply? = nil) async throws -> T {
        guard let url = URL(string:MagazineService.webBase + "/api/island/thread") else { throw URLError(.badURL) }
        var r = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
        r.setValue(request.id.uuidString.lowercased(),forHTTPHeaderField:"x-island-request")
        r.setValue(store.clientId.uuidString.lowercased(),forHTTPHeaderField:"x-island-client")
        if let reply {
            r.httpMethod = "POST"
            r.setValue("application/json",forHTTPHeaderField:"Content-Type")
            r.httpBody = try JSONEncoder().encode(reply)
        }
        let (data,response) = try await URLSession.shared.data(for:r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(type,from:data)
    }

    private func load() async {
        do {
            let result = try await call(Conversation.self)
            guard result.id == request.id else { throw URLError(.badServerResponse) }
            messages = result.messages
            if let pending, messages.contains(where: { $0.id == pending.id }) { clearPending() }
            loaded = true
            error = pending == nil ? nil : "A reply is awaiting a receipt."
        } catch { loaded = false; self.error = "Couldn’t load the conversation. Pull down to retry." }
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        await store.refresh()
        await load()
        busy = false
    }
    private func clearPending() {
        pending = nil; draft = ""
        UserDefaults.standard.removeObject(forKey:draftKey)
    }
    private func send() async {
        guard loaded, !closed, !busy else { return }
        busy = true
        defer { busy = false }
        let value = pending ?? Reply(id:UUID(),message:draft.trimmingCharacters(in:.whitespacesAndNewlines))
        guard !value.message.isEmpty else { return }
        pending = value
        UserDefaults.standard.set(try? JSONEncoder().encode(value),forKey:draftKey)
        do {
            let receipt = try await call(Receipt.self,reply:value)
            guard receipt.id == value.id, receipt.request == request.id else { throw URLError(.badServerResponse) }
            clearPending()
            await load()
        } catch { self.error = "No receipt yet. Refresh or retry this reply." }
    }
}
