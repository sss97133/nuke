// ChatThreadView.swift: one chat with an agent about a car. What it answered, asked and made stands open; its notes and steps fold. It works on the
// person's own computer, so this screen also says when that computer does not answer.

import QuickLook
import QuickLookThumbnailing
import SwiftUI

struct ChatThreadView: View {
    /// Known before the chat is read, from the row that was tapped. Nil opens a new chat.
    private let row: CarChat?
    private let computer: ChatComputer?

    @State private var model: ChatThreadModel
    @State private var draft = ""
    @State private var preview: URL?
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var atEnd = true
    @FocusState private var writing: Bool
    @Environment(\.scenePhase) private var scene

    init(vehicleId: String, chat: CarChat?, computer: ChatComputer?, wire: ChatWire = .live) {
        row = chat; self.computer = computer
        _model = State(initialValue: ChatThreadModel(vehicleId: vehicleId, chatId: chat?.id, wire: wire))
    }

    /// An earlier chat, opened from the one that goes on from it.
    init(vehicleId: String, before: ChatRead.Before, computer: ChatComputer?) {
        row = nil; self.computer = computer
        _model = State(initialValue: ChatThreadModel(vehicleId: vehicleId, chatId: before.id))
    }

    private var answering: ChatComputer? { model.head?.computer ?? computer }
    private var title: String {
        if let head = model.head { return ChatWords.title(head.title, door: head.door) }
        return row.map { ChatWords.title($0.title, door: $0.door) } ?? "New chat"
    }
    private var subtitle: String {
        guard let door = model.head?.door ?? row?.door else { return answering.map { "Claude on \($0.name)" } ?? "" }
        if door == "nuke-app" { return answering.map { "Claude on \($0.name)" } ?? "Claude" }
        return NukeDisplay.joined([ChatWords.door(door), ChatWords.when(model.head?.last_at ?? row?.last_at)]) ?? ""
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NukeSpace.lg) {
                if model.hasEarlier {
                    Button("Earlier messages") { Task { await model.readEarlier() } }
                        .font(.subheadline).frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
                } else if let before = model.head?.continues {
                    NavigationLink { ChatThreadView(vehicleId: model.vehicleId, before: before, computer: answering) } label: {
                        Label("Goes on from “\(ChatWords.title(before.title, door: before.door))”", systemImage: "arrow.turn.left.up")
                            .font(.footnote).lineLimit(2).frame(minHeight: NukeSize.minTap)
                    }
                }
                ForEach(model.lines) { line in ChatLineView(line: line, model: model, preview: $preview) }
                ForEach(model.outgoing) { ChatOutgoingView(message: $0) { id in Task { await model.sendAgain(id) } } }
                foot
            }
            .padding(.horizontal, NukeSpace.lg)
            .padding(.vertical, NukeSpace.md)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height + $0.contentInsets.bottom - 60 } action: { _, end in atEnd = end }
        .onChange(of: model.lines.count + model.outgoing.count) { if atEnd || !model.outgoing.isEmpty { withAnimation { position.scrollTo(edge: .bottom) } } }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { if answering != nil { bar } }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview)
        .task(id: scene == .active) { if scene == .active { await model.follow() } }
        .onAppear { if row == nil, model.chatId == nil { writing = true } }
    }

    // MARK: What is going on

    @ViewBuilder private var foot: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            switch model.foot {
            case .rest: EmptyView()
            case .working(let words):
                HStack(spacing: NukeSpace.sm) { ProgressView().controlSize(.small); Text(words) }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("chat.working")
            case .paused(let words): Label(words, systemImage: "pause.circle")
            case .bringing(let name): HStack(spacing: NukeSpace.sm) { ProgressView().controlSize(.small); Text("Bringing this chat from \(name)") }
            case .gone: Text("This chat's text is no longer on the computer it was held on.")
            case .away(let name, let since):
                Label("\(name) hasn't answered\(ChatWords.when(since).map { " since \($0)" } ?? ""). This goes on once it is awake.", systemImage: "moon.zzz")
            }
            if let trouble = model.trouble { Label(trouble, systemImage: "exclamationmark.triangle") }
            if let head = model.head, head.state != "elsewhere" {
                if model.works {
                    if head.goes_on { Text("Keeps working while you're away").font(.footnote) }
                } else if head.door != "marble" {
                    Toggle("Keep working while I'm away", isOn: Binding(get: { head.goes_on }, set: { on in Task { await model.keepWorking(on) } }))
                        .foregroundStyle(.primary).padding(.top, NukeSpace.xs)
                        .accessibilityIdentifier("chat.keep-working")
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    // MARK: Writing

    private var stops: Bool { model.works && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var bar: some View {
        GlassEffectContainer {
            HStack(alignment: .bottom, spacing: NukeSpace.sm) {
                TextField(model.head?.state == "elsewhere" ? "Go on from this chat" : "Message", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($writing)
                    .padding(.horizontal, NukeSpace.lg).padding(.vertical, NukeSpace.sm)
                    .frame(minHeight: NukeSize.minTap)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: NukeSize.minTap / 2, style: .continuous)) // glass-control: message field
                    .accessibilityIdentifier("chat.field")
                Button {
                    if stops { Task { await model.keepWorking(false) } } else { let words = draft; draft = ""; Task { await model.send(words) } }
                } label: {
                    Image(systemName: stops ? "stop.fill" : "arrow.up").fontWeight(.semibold).frame(width: 20, height: 30)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .disabled(!stops && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(stops ? "Stop" : "Send")
                .accessibilityIdentifier(stops ? "chat.stop" : "chat.send")
            }
        }
        .padding(.horizontal, NukeSpace.md)
        .padding(.bottom, NukeSpace.sm)
    }
}

// MARK: Lines

private struct ChatLineView: View {
    let line: ChatLine
    let model: ChatThreadModel
    @Binding var preview: URL?

    var body: some View {
        switch line {
        case .day(_, let date):
            Text(Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        case .person(let m): ChatBubble(words: m.body)
        case .answer(let m):
            ChatText(source: m.body)
                .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = m.body }; ShareLink(item: m.body) }
        case .work(let steps): ChatWork(steps: steps)
        case .question(let m, let open): question(m, open: open)
        case .file(let m): ChatFile(message: m, model: model, preview: $preview)
        case .ask(let m): OrbAskRow(id: m.id)
        }
    }

    private func question(_ m: ChatMessage, open: Bool) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            ChatText(source: m.body).fontWeight(.semibold)
            if let why = NukeDisplay.text(m.detail?.why) { Text(why).font(.subheadline).foregroundStyle(.secondary) }
            if m.detail?.photos?.isEmpty == false { ChatPhotos(message: m, open: open, model: model) }
            if open {
                ForEach(Array((m.detail?.choices ?? []).enumerated()), id: \.offset) { i, choice in
                    Button { Task { await model.send(choice, answers: m.id) } } label: { Text(choice).frame(maxWidth: .infinity, minHeight: 28) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("chat.choice.\(i)")
                }
            }
        }
        .padding(NukeSpace.lg)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card, style: .continuous))
    }
}

/// Photos the agent takes for this car's. The person takes out the wrong ones, and one tap puts the rest on the car as their own pick.
/// Nothing goes on the car that was not on the screen first.
private struct ChatPhotos: View {
    let message: ChatMessage
    let open: Bool
    let model: ChatThreadModel
    @State private var out: Set<String> = []
    @State private var seen: Set<String> = []
    @State private var failed: Set<String> = []
    @State private var looked = false
    @State private var busy = false
    @State private var trouble: String?
    @State private var page: Page?
    private struct Page: Identifiable { let id: Int }

    private var ids: [String] { (message.detail?.photos ?? []).map { $0.id.lowercased() } }
    /// Until the rows are in, every photo keeps its place.
    private var cells: [String] { ids.filter { !failed.contains($0) && (model.photos[$0] != nil || !looked) } }
    private var shown: [String] { cells.filter { model.photos[$0] != nil } }
    private var picked: [String] { shown.filter { !out.contains($0) } }
    /// Something is picked, and he has seen every picture he picked.
    private var ready: Bool { !picked.isEmpty && picked.allSatisfy(seen.contains) }
    /// Only on the page of the car the question is about: from another car's page a tap would put them on the wrong one.
    private var picks: Bool { open && message.detail?.car?.lowercased() == model.vehicleId.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NukeSpace.xs), count: open ? 3 : 5), spacing: NukeSpace.xs) {
                ForEach(cells, id: \.self) { cell($0) }
            }
            HStack(alignment: .firstTextBaseline) {
                if let line { Text(line).font(.footnote).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                if looked, shown.isEmpty || (open && !failed.isEmpty) {
                    Button("Try again") { Task { looked = false; failed = []; await look() } }.font(.footnote).accessibilityIdentifier("chat.photos.again")
                }
            }
            if picks, !shown.isEmpty {
                Button { answer(picked) } label: {
                    Text(busy ? "Putting them on the car" : "Put \(picked.count) on this car").frame(maxWidth: .infinity)
                }
                .buttonStyle(NukePrimaryButtonStyle()).disabled(!ready).opacity(ready ? 1 : 0.4)
                .accessibilityIdentifier("chat.photos.put")
                Button { answer([]) } label: { Text(shown.count == 1 ? "Not this car's" : "None of these").frame(maxWidth: .infinity) }
                    .buttonStyle(NukeSecondaryButtonStyle())
                    .accessibilityIdentifier("chat.photos.none")
            }
            if let trouble { Label(trouble, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .task(id: ids) { await look() }
        .sensoryFeedback(.selection, trigger: out)
        .fullScreenCover(item: $page) { FullScreenGalleryView(photos: shown.compactMap { model.photos[$0] }, startIndex: $0.id) }
    }

    private func look() async { await model.show(ids); looked = true }

    /// When they were taken, and how many of them cannot be seen here.
    private var line: String? {
        let gone = ids.count - shown.count
        let missing = !looked || gone == 0 ? nil : shown.isEmpty ? "The photos could not be shown" : "\(gone) more could not be shown"
        return NukeDisplay.joined([ChatWords.taken(shown.map { model.photos[$0]?.taken_at }), missing])
    }

    private func cell(_ id: String) -> some View {
        let photo = model.photos[id]; let on = !out.contains(id); let n = ids.firstIndex(of: id) ?? 0
        return Button { if picks { if out.remove(id) == nil { out.insert(id) } } else { show(id) } } label: {
            Color(.tertiarySystemFill).aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let photo {
                        CachedAsyncImage(url: NukeImage.thumb(photo.image_url, width: 400), maxPixel: 400, onFailure: { failed.insert(id) }) {
                            $0.resizable().scaledToFill().onAppear { seen.insert(id) }
                        } placeholder: { ProgressView() }
                    }
                }
                .opacity(picks && !on ? 0.4 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if picks, photo != nil {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                            .padding(NukeSpace.xs)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
        }
        .buttonStyle(.plain).disabled(photo == nil)
        .contextMenu { Button("Open", systemImage: "arrow.up.left.and.arrow.down.right") { show(id) } } preview: {
            CachedAsyncImage(url: NukeImage.thumb(photo?.image_url, width: 1200), maxPixel: 1200) { $0.resizable().scaledToFit() } placeholder: { ProgressView().frame(width: 240, height: 240) }
        }
        .accessibilityLabel(NukeDisplay.joined(["Photo \(n + 1)", ChatWords.when(photo?.taken_at)]) ?? "")
        .accessibilityAddTraits(picks && on ? .isSelected : [])
        .accessibilityIdentifier("chat.photo.\(n)")
    }

    private func show(_ id: String) { if let i = shown.firstIndex(of: id) { page = Page(id: i) } }

    private func answer(_ ids: [String]) {
        busy = true; trouble = nil
        Task {
            do { try await model.answer(message, picked: ids, of: shown.count) } catch { trouble = "Not put on the car: \(ChatWire.why(error))" }
            busy = false
        }
    }
}

/// The person's own words. Pasted pages stay short until they are opened.
private struct ChatBubble: View {
    let words: String
    @State private var whole = false
    private var long: Bool { words.count > 900 || words.filter(\.isNewline).count > 14 }

    var body: some View {
        VStack(alignment: .trailing, spacing: NukeSpace.xs) {
            Text(words)
                .lineLimit(long && !whole ? 12 : nil)
                .textSelection(.enabled)
                .padding(.horizontal, NukeSpace.lg - 2).padding(.vertical, NukeSpace.sm + 2)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if long { Button(whole ? "Less" : "All of it") { whole.toggle() }.font(.footnote) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, NukeSpace.xxl + NukeSpace.lg)
    }
}

private struct ChatOutgoingView: View {
    let message: ChatThreadModel.Outgoing
    let again: (String) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: NukeSpace.xs) {
            ChatBubble(words: message.words).opacity(message.failed == nil ? 0.6 : 1)
            if let failed = message.failed {
                Text("Not sent: \(failed)").font(.footnote).foregroundStyle(.red)
                Button("Try again") { again(message.id) }.font(.footnote.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// What the agent did and noted on the way, one line until it is opened.
private struct ChatWork: View {
    let steps: [ChatMessage]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Button { withAnimation(.snappy(duration: 0.18)) { open.toggle() } } label: {
                HStack(spacing: NukeSpace.xs) {
                    Text(ChatLine.count(steps))
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0))
                }
                .frame(minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Folds the steps" : "Shows the steps")
            if open {
                ForEach(steps) { s in
                    Text(ChatBlock.inline(s.body)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, NukeSpace.md)
                        .overlay(alignment: .leading) { Capsule().fill(Color(.separator)).frame(width: 2) }
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// A file the agent made: its first page where there is one, and the whole on a tap.
private struct ChatFile: View {
    let message: ChatMessage
    let model: ChatThreadModel
    @Binding var preview: URL?
    @State private var file: URL?
    @State private var page: UIImage?
    @State private var trouble: String?
    @Environment(\.displayScale) private var scale

    private var name: String { NukeDisplay.text(message.detail?.name) ?? message.body }
    private var draws: Bool { ["application/pdf"].contains(message.detail?.type) || message.detail?.type?.hasPrefix("image/") == true }

    var body: some View {
        Button { Task { if let url = await fetch() { preview = url } } } label: {
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                if let page {
                    Image(uiImage: page).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
                }
                HStack(spacing: NukeSpace.md) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.body).font(.body).multilineTextAlignment(.leading)
                        Text(trouble ?? NukeDisplay.joined([name == message.body ? nil : name, message.detail?.size.map { Int64($0).formatted(.byteCount(style: .file)) }]) ?? "")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(NukeSpace.md)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.file")
        .task {
            guard draws, page == nil, (message.detail?.size ?? 0) < 12_000_000, let url = await fetch() else { return }
            let ask = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 360, height: 280), scale: scale, representationTypes: .thumbnail)
            page = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: ask).uiImage
        }
    }

    private var symbol: String {
        switch (message.detail?.type ?? "", name.lowercased()) {
        case (let t, _) where t.hasPrefix("image/"): return "photo"
        case ("application/pdf", _): return "doc.richtext"
        case (_, let n) where n.hasSuffix(".xlsx") || n.hasSuffix(".csv"): return "tablecells"
        default: return "doc"
        }
    }

    /// Kept for this run of the app under the file's own name, which is what the share sheet hands on.
    private func fetch() async -> URL? {
        if let file { return file }
        guard let path = message.detail?.path else { trouble = "The file is missing"; return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "chat-files/\(message.id)", directoryHint: .isDirectory)
        let url = folder.appending(path: (name as NSString).lastPathComponent)
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                let data = try await model.file(path)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch { trouble = "Could not be opened. Tap to try again"; return nil }
        }
        trouble = nil; file = url
        return url
    }
}
