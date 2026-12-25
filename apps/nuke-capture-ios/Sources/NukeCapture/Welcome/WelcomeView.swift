// WelcomeView.swift — the first-launch opener: one page, one input (Skylar, 2026-11-06: a new account gets "one
// input and one page"; 2026-12-04: the four-page carousel was rejected). Shown once, before sign-in (WelcomeGate).
//
// Behind it is a real lot from the same public reads Explore uses (WelcomePhotos), with its own record on glass:
// source mark, clock, title, bid. The input takes a listing link or a VIN through the search door the web uses
// (universal-search detects both) and opens that car's page. Below: Sign in with Apple, Look around (Explore
// signed out) and email. No marketing copy, no scrim: Apple's glass carries the text over the photo.

import AuthenticationServices
import SwiftUI

/// What the one input resolved to, kept apart from the view so the plain-word outcomes are testable.
enum WelcomeLookup: Equatable {
    case vehicle(String)
    case notFound
    case failed

    /// The first vehicle the search door returned (it detects VINs and listing URLs itself), by the same rule
    /// Explore's search uses: a vehicle hit, or a VIN hit whose recorded VIN is exactly what was entered.
    static func outcome(_ response: UniversalSearchResponse?, query: String) -> WelcomeLookup {
        guard let response else { return .failed }
        guard let row = response.vehicleRows(for: query).first else { return .notFound }
        return .vehicle(row.id.uuidString.lowercased())
    }

    var message: String? {
        switch self {
        case .vehicle: return nil
        case .notFound: return "Not on Nuke yet. Sign in and type its year, make and model."
        case .failed: return "Couldn't search right now. Try again."
        }
    }
}

struct WelcomeView: View {
    @AppStorage("exploreMode") private var exploreMode = false
    @AppStorage(WelcomeGate.seenKey) private var welcomeSeen = false
    /// One real lot behind the page: the open auction ending soonest, else the newest ask.
    @StateObject private var photos = WelcomePhotoModel(pages: 1)
    @State private var isWorking = false
    @State private var errorMessage: String?
    /// Raw nonce for the in-flight Apple request (its hash rides in the request).
    @State private var appleNonce: String?
    @State private var query = ""
    @State private var looking = false
    @State private var lookupMessage: String?
    @State private var openVehicle: WelcomeVehicle?
    @FocusState private var inputFocused: Bool

    private var lot: ExploreFeedItem? { photos.items.first ?? nil }

    var body: some View {
        NavigationStack {
            ZStack {
                backdrop
                VStack(alignment: .leading, spacing: 12) {
                    wordmark
                    Spacer(minLength: 0)
                    if let lot { lotStrip(lot) }
                    input
                    signIn
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .background(Color.black)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $openVehicle) { v in
                VehicleDetailView(vehicleId: v.id, embedInNavigationStack: false)
            }
        }
        .preferredColorScheme(.dark)
        .task { await photos.load() }
    }

    // ─── The lot behind the page ─────────────────────────────────────────────

    private var backdrop: some View {
        Color.black
            .overlay {
                if let url = WelcomePhotos.fullScreen(lot?.image) {
                    CachedAsyncImage(url: url, maxPixel: 2400) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.black
                    }
                }
            }
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    private var wordmark: some View {
        Text("NUKE")
            .font(.title3.weight(.heavy))
            .kerning(3)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .glassEffect(.regular, in: .capsule)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }

    /// The photo's own record: where it is listed, how long is left, what it is, where the money stands.
    private func lotStrip(_ lot: ExploreFeedItem) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if let url = lot.sourceLogoURL { NukeSourceLogo(url: url, name: lot.source) } else { NukePill(text: lot.source) }
                    if lot.kind == .live, let left = lot.timeLeft(now: context.date) {
                        Label(left, systemImage: "clock")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    Spacer(minLength: 0)
                }
                Text(lot.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let money = NukeDisplay.money(lot.amount) {
                    Text("\(lot.amountLabel)  \(money)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("welcome.lot")
    }

    // ─── The one input ───────────────────────────────────────────────────────

    private var input: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .foregroundStyle(.white.opacity(0.8))
                TextField("", text: $query, prompt: Text("Paste a listing link or VIN").foregroundStyle(.white.opacity(0.7)))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($inputFocused)
                    .foregroundStyle(.white)
                    .onSubmit { Task { await look() } }
                    .accessibilityIdentifier("welcome.input")
                if looking {
                    ProgressView()
                } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button {
                        Task { await look() }
                    } label: {
                        Image(systemName: "arrow.right")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap)
                    }
                    .accessibilityLabel("Open")
                    .accessibilityIdentifier("welcome.go")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .glassEffect(.regular.interactive(), in: .capsule)
            if let lookupMessage {
                Text(lookupMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("welcome.lookupMessage")
            }
        }
    }

    private func look() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !looking else { return }
        looking = true
        lookupMessage = nil
        let response = try? await UniversalSearch.vehicles(query: text, limit: 5)
        looking = false
        let outcome = WelcomeLookup.outcome(response, query: text)
        lookupMessage = outcome.message
        if outcome == .notFound { UserDefaults.standard.set(StartCar.carried(text), forKey: StartCar.pendingTextKey) }
        if case .vehicle(let id) = outcome {
            inputFocused = false
            openVehicle = WelcomeVehicle(id: id)
        }
    }

    // ─── The way in ──────────────────────────────────────────────────────────

    private var signIn: some View {
        VStack(spacing: 8) {
            if let errorMessage {
                // Stays on the page, in plain words, until the next attempt.
                Text(errorMessage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .glassEffect(.regular.tint(.red), in: .rect)
                    .accessibilityIdentifier("welcome.error")
            }

            // Apple's own button (its label is fixed by Apple's guidelines): Face ID or a passkey,
            // no browser hop, no password to type.
            SignInWithAppleButton(.signIn) { request in
                appleNonce = AppleSignIn.prepare(request)
            } onCompletion: { result in
                let nonce = appleNonce
                appleNonce = nil
                isWorking = true
                errorMessage = nil
                Task {
                    errorMessage = await AppleSignIn.complete(result, nonce: nonce)
                    isWorking = false
                }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 54)
            .disabled(isWorking)
            .accessibilityIdentifier("welcome.apple")

            HStack {
                Button {
                    welcomeSeen = true
                    exploreMode = true
                } label: {
                    Text("Look around")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 48)
                }
                .glassEffect(.regular.interactive(), in: .capsule)
                .disabled(isWorking)
                .accessibilityIdentifier("welcome.lookAround")
                Spacer()
                NavigationLink {
                    EmailSignInView()
                } label: {
                    Text("Use email")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 48)
                }
                .glassEffect(.regular.interactive(), in: .capsule)
                .disabled(isWorking)
                .accessibilityIdentifier("welcome.email")
            }

            LegalLinks()
                .tint(.white)
                .padding(.horizontal, 14)
                .glassEffect(.regular, in: .capsule)
        }
    }
}

/// The vehicle the one input opened (a navigation value).
struct WelcomeVehicle: Identifiable, Hashable {
    let id: String
}
