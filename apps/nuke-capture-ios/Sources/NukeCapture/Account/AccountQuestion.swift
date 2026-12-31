// AccountQuestion.swift: the one question an account is asked next, on its own profile, and the control that answers each.
// The same controls stand on the account sheet's page for that way (AccountWays.swift). An answer is a row on the server;
// the list is then read again and the next question follows from it.

import SwiftUI

/// Where an answer leads that this screen can't show in a row.
struct AccountSteps {
    /// Pick photos for this car.
    let addPhotos: (StartCarView.Car) -> Void
    let openCar: (String) -> Void
    /// Typing began: what is found stands under the field, so the question goes up where the keyboard doesn't cover it.
    var typing: () -> Void = {}
}

struct AccountQuestionSection: View {
    let way: AccountWay
    let cars: [AccountWay.Held]
    /// The profile's own read of the assistants.
    let agents: MyAgents?
    let steps: AccountSteps
    /// The question's own row, for a list that scrolls to it.
    static let rowID = "account.question"
    @ObservedObject private var setup = AccountSetup.shared
    @State private var skipping = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(way.asks ?? way.title).font(.headline).accessibilityIdentifier("account.question")
                    Spacer(minLength: NukeSpace.md)
                    Button("Skip") { Task { await skip() } }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .disabled(skipping)
                        .accessibilityIdentifier("account.skip")
                }
                if let gives = way.gives { Text(gives).font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 2)
            .id(Self.rowID)
            AccountControl(way: way, cars: Array(cars.prefix(5)), agents: agents, steps: steps)
        } footer: {
            // A skip or a claim that didn't go through: the question is still there, and this says why.
            if let refusal = setup.refusal { Text("\(refusal.title). \(refusal.detail)") }
        }
    }

    private func skip() async {
        guard !skipping else { return }
        skipping = true
        defer { skipping = false }
        await setup.skip(way)
    }
}

/// The rows that answer one way.
struct AccountControl: View {
    let way: AccountWay
    let cars: [AccountWay.Held]
    let agents: MyAgents?
    let steps: AccountSteps

    var body: some View {
        switch way.kind {
        case .car:
            StartCarLine(openPage: steps.openCar, typing: steps.typing) { car in
                steps.addPhotos(car)
                Task { await AccountSetup.shared.load() }
            }
        case .auctionName:
            AuctionNameFinder(typing: steps.typing)
        // Photos go onto a car, so without one this starts with the car.
        case .photos where cars.isEmpty:
            StartCarLine(openPage: steps.openCar, typing: steps.typing, onCar: steps.addPhotos)
        case .photos:
            ForEach(cars) { car in
                Button { steps.addPhotos(.init(id: car.id, title: car.name ?? "Your car", page: car.detail)) } label: {
                    HStack {
                        Text(car.name ?? "Your car").foregroundStyle(Color.primary)
                        Spacer()
                        Image(systemName: "photo.badge.plus")
                    }
                }
                .accessibilityIdentifier("account.photos.\(car.id)")
            }
        case .assistant:
            let offered = way.offered(agents)
            if !offered.isEmpty {
                HStack(spacing: NukeSpace.sm) {
                    ForEach(offered) { AgentConnectButton(agent: $0, serverURL: agents?.serverURL, title: $0.name) }
                }
            }
        case nil: EmptyView()
        }
    }
}

/// Finds a name at the auction houses as it is typed, and says it is theirs after a confirmation.
struct AuctionNameFinder: View {
    var typing: () -> Void = {}
    @FocusState private var focused: Bool
    @State private var text = ""
    /// What was asked and what came back; nil before the first answer.
    @State private var answer: (term: String, read: JobLoad<AuctionNames>)?
    @State private var claiming = false
    @State private var refused: JobRefusal?

    private var term: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack {
            TextField("Username or profile link", text: $text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($focused)
                .onChange(of: focused) { if focused { typing() } }
                .accessibilityIdentifier("auctionName.input")
            if term.count > 1, answer?.term != term { ProgressView() }
        }
        .task(id: term) { await find() }
        if term.count > 1, let answer {
            switch answer.read {
            case .loaded(let names):
                if names.found.isEmpty {
                    Text("No name like that yet.").foregroundStyle(.secondary).accessibilityIdentifier("auctionName.none")
                }
                ForEach(names.found) { name in
                    AuctionNameRow(name: name, busy: claiming) { Task { await claim(name) } }
                }
            case .refused(let why): JobRefusalRow(refusal: why)
            case .loading: EmptyView()
            }
        }
        if let refused { JobRefusalRow(refusal: refused) }
    }

    /// A read per pause in the typing. The answer on screen stays until the next one is there.
    private func find() async {
        let asked = term
        guard asked.count > 1 else { answer = nil; return }
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        let read = await AccountPathReaders.names(asked)
        guard !Task.isCancelled else { return }
        answer = (asked, read)
    }

    private func claim(_ name: AuctionName) async {
        guard !claiming else { return }
        claiming = true; refused = nil
        defer { claiming = false }
        if case .refused(let why) = await AccountPathReaders.claim(name) { refused = why; return }
        text = ""; focused = false
        await AccountSetup.shared.load()
    }
}

/// A name with what stands under it. The row opens its page; the button says it is theirs, after asking once.
struct AuctionNameRow: View {
    let name: AuctionName
    let busy: Bool
    let claim: () -> Void
    @State private var asking = false

    var body: some View {
        NavigationLink {
            ActorProfileView(route: ActorRoute(kind: "identity", id: name.id, name: name.handle))
        } label: {
            HStack(spacing: NukeSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.handle)
                    Text(name.record).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let word = name.word {
                    Text(word).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button("This is me") { asking = true }
                        .buttonStyle(NukeQuietButtonStyle(inset: NukeSpace.md))
                        .disabled(busy)
                        .confirmationDialog("Is \(name.handle) you?", isPresented: $asking, titleVisibility: .visible) {
                            Button("Yes, it's me", action: claim)
                        } message: {
                            Text("It waits on your account until it's proven. You can take it back.")
                        }
                        .accessibilityLabel("\(name.handle) is me")
                        .accessibilityIdentifier("auctionName.claim.\(name.id)")
                }
            }
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityIdentifier("auctionName.row.\(name.id)")
    }
}
