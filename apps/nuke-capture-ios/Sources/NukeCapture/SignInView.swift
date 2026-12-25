// SignInView.swift — the login constellation, plus the account sheet.
//
// First screen: NUKE wordmark above the full provider row —
//
//   Sign in with Apple      (primary — Face ID, zero typing, Guideline 4.8)
//   Continue with Google    (renders only when Config.enableGoogleSignIn —
//                            hidden until the Supabase Google provider is
//                            configured; disabled placeholders risk a 2.1
//                            App Review rejection)
//   Continue with email     (same account as nuke.ag)
//   Look around first       (no auth — read-only Map + profile search;
//                            not-signing-in is not a dead end)
//
// SIWA nonce dance: a fresh random nonce is SHA-256-hashed into the Apple
// request, Apple bakes that hash into the ID token's `nonce` claim, and
// Supabase receives the RAW nonce to verify the hash — replay protection.
//
// Account deletion (AccountView below) is REQUIRED by App Store Review
// Guideline 5.1.1(v) — the `request_account_deletion` RPC is live in prod
// (apps/APP_STORE_LAUNCH.md §2, DONE 2026-06-10).

import AuthenticationServices
import CryptoKit
import Photos
import SwiftUI

// ─── The constellation ───────────────────────────────────────────────────────

struct SignInView: View {
    var onBrowse: (() -> Void)? = nil
    @AppStorage("exploreMode") private var exploreMode = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var isWorking = false
    @State private var errorMessage: String?
    /// Raw nonce for the in-flight Apple request; its SHA-256 hash rides in
    /// the request, the raw value goes to Supabase for verification.
    @State private var appleNonce: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Spacer()

                Text("NUKE")
                    .font(.system(size: 40, weight: .heavy))
                    .kerning(4)

                Spacer()

                SignInWithAppleButton(.signIn) { request in
                    appleNonce = AppleSignIn.prepare(request)
                } onCompletion: { result in
                    handleAppleSignIn(result)
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .id(colorScheme)  // Apple's button keeps the style it was first drawn with
                .frame(height: 50)
                .disabled(isWorking)

                // Google / GitHub: render only when the provider is configured
                // — a visibly disabled button reads as placeholder UI to App
                // Review (Guideline 2.1). Flip the Config flag to bring each
                // back once the matching Supabase OAuth provider exists.
                if Config.enableGoogleSignIn {
                    Button {
                        runOAuth { try await SupabaseService.signInWithGoogle() }
                    } label: {
                        Text("Continue with Google")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                }

                if Config.enableGithubSignIn {
                    Button {
                        runOAuth { try await SupabaseService.signInWithGitHub() }
                    } label: {
                        Text("Continue with GitHub")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                }

                NavigationLink {
                    EmailSignInView()
                } label: {
                    Text("Continue with email")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button(onBrowse == nil ? "Look around first" : "Back to vehicle") {
                    if let onBrowse { onBrowse() } else { exploreMode = true }
                }
                .font(.body)
                .padding(.top, 12)
                .disabled(isWorking)

                LegalLinks()
            }
            .padding(.horizontal, 24)
            .padding(.bottom, NukeSpace.sm)
        }
    }

    /// Shared runner for the ASWebAuthenticationSession OAuth providers
    /// (Google, GitHub). Spinner + a plain sentence on failure; a user-canceled
    /// web sheet is not an error worth showing. SessionStore flips the root
    /// view on the resulting auth change.
    private func runOAuth(_ action: @escaping () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await action()
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                // User dismissed the web sheet — silent, like the Apple cancel.
            } catch {
                errorMessage = AccountFailure.text(error)
            }
            isWorking = false
        }
    }

    private func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        let nonce = appleNonce
        appleNonce = nil
        isWorking = true
        errorMessage = nil
        Task {
            // Shared with the welcome flow: nonce check, Supabase exchange, and keeping the
            // full name Apple only gives once. SessionStore flips the root view on auth change.
            errorMessage = await AppleSignIn.complete(result, nonce: nonce)
            isWorking = false
        }
    }
}

// ─── Email door ──────────────────────────────────────────────────────────────

/// Email/password — the same account as nuke.ag. Pushed from the
/// constellation's "Continue with email".
struct EmailSignInView: View {
    /// Sign in (existing account) vs create (new). The server's
    /// handle_new_user() trigger auto-creates the profile on first auth, so
    /// "create" is just signUp(email,password) — no extra profile step.
    private enum Mode: String, CaseIterable {
        case signIn = "Sign In"
        case createAccount = "Create Account"
    }

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var isSendingReset = false
    @State private var resetNote: String?

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(mode == .createAccount ? .newPassword : .password)
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    submit()
                } label: {
                    if isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text(mode.rawValue)
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(isWorking || address.isEmpty || password.isEmpty)
            } footer: {
                if mode == .createAccount {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("The same login works on nuke.ag.")
                        LegalLinks()
                    }
                }
            }

            if mode == .signIn {
                Section {
                    Button {
                        sendReset()
                    } label: {
                        if isSendingReset {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Forgot password?")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(isWorking || isSendingReset)
                } footer: {
                    if let resetNote { Text(resetNote) }
                }
            }
        }
        .onChange(of: mode) { errorMessage = nil }
        .navigationTitle("Email")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func submit() {
        isWorking = true
        errorMessage = nil
        let mode = mode
        Task {
            do {
                switch mode {
                case .signIn:
                    try await SupabaseService.signIn(email: address, password: password)
                case .createAccount:
                    try await SupabaseService.signUp(email: address, password: password)
                }
                // SessionStore observes authStateChanges — the root view
                // flips on its own; nothing else to do here.
            } catch {
                errorMessage = AccountFailure.text(error)
            }
            isWorking = false
        }
    }

    private func sendReset() {
        guard !address.isEmpty else { resetNote = "Type your email above first."; return }
        isSendingReset = true
        resetNote = nil
        Task {
            resetNote = await SupabaseService.sendPasswordReset(email: address)
            isSendingReset = false
        }
    }
}

// ─── Apple nonce helpers ─────────────────────────────────────────────────────

/// Standard SIWA nonce pair (Apple's documented pattern): a cryptographically
/// random string whose SHA-256 hex digest is what Apple signs into the ID
/// token. Shared by any view that hosts a SignInWithAppleButton.
enum AppleNonce {
    /// Cryptographically secure random nonce (SecRandomCopyBytes).
    static func random(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length
        while remaining > 0 {
            var randoms = [UInt8](repeating: 0, count: 16)
            let status = SecRandomCopyBytes(kSecRandomDefault, randoms.count, &randoms)
            precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
            for random in randoms where remaining > 0 {
                // Rejection sampling (charset.count = 65 < 256) avoids modulo bias.
                if random < charset.count {
                    result.append(charset[Int(random)])
                    remaining -= 1
                }
            }
        }
        return result
    }

    /// Hex-encoded SHA-256 — the form Apple expects in `request.nonce`.
    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

// ─── Account sheet (sign out + delete + sites) ───────────────────────────────

/// Presented from TodayView's and ProfileTab's toolbar. Sign out, full account
/// deletion (5.1.1(v)), and the confirmed work-sites list.
///
/// Destructive actions are separated deliberately — Sign Out is mid-form,
/// Delete Account is the last section with a confirmation alert.
struct AccountView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var photoStatus = MainTabView.currentPhotoStatus()
    @ObservedObject private var siteStore = SiteStore.shared
    @ObservedObject private var sync = SyncEngine.shared
    @ObservedObject private var sharing = PhotoSharing.shared
    @State private var isTechnician = false
    @AppStorage(ExploreSignalLog.uploadFlagKey) private var sharesActivity = true
    @State private var confirmingDeletion = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Signed in as") {
                    Text(SupabaseService.currentUserEmail ?? "—")
                        .foregroundStyle(.secondary)
                }

                Section {
                    if Config.enableWalletAndKeys {
                        NavigationLink {
                            ConnectedAccountsView()
                        } label: {
                            Label("Connected accounts", systemImage: "link")
                        }
                    }
                    if isTechnician {
                        NavigationLink {
                            ProviderLinkView()
                        } label: {
                            Label("Technician profile", systemImage: "wrench.and.screwdriver")
                        }
                        NavigationLink {
                            MyVouchesView()
                        } label: {
                            Label("Vouches you've given", systemImage: "hand.thumbsup")
                        }
                    }
                    NavigationLink {
                        ProviderSetupView()
                    } label: {
                        Label("Set up your technician page", systemImage: "person.text.rectangle")
                    }
                }

                // Contributor mode — the crew safety gate. ON when this device
                // contributes to a shop's SHARED pool: every at-site photo must
                // clear the on-device firewall (affirmative vehicle label AND no
                // prominent face) before it uploads, so a private photo shot at
                // the shop never crosses. OFF = owner mode (your own at-site
                // photos upload ungated). A held photo's pixels stay on the
                // phone; its time and place still land (build 160).
                // Only for an account that shares its library: nobody else's photos go without being picked.
                if sharing.state == .library {
                    Section {
                        Toggle("Contributing to a shop", isOn: Binding(
                            get: { sync.contributorMode },
                            set: { sync.setContributorMode($0) }
                        ))
                        if sync.contributorMode, sync.totalHeldPrivate > 0 {
                            LabeledContent("Kept private (held back)") {
                                Text("\(sync.totalHeldPrivate)").monospacedDigit()
                            }
                        }
                    } footer: {
                        Text("When on, only clear vehicle/work photos upload to the shop. Anything with a face — or not work-related — stays on your phone and is never sent.")
                    }
                }

                // Always explain the grant, including limited access, which
                // permits selected photos but does not expose the Library tab.
                Section {
                    LabeledContent("Photos") {
                        Text(Self.photoAccessLabel(photoStatus))
                            .accessibilityIdentifier("account.photos.status")
                    }
                    Button("Manage Photos access") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .accessibilityIdentifier("account.photos.settings")
                } footer: {
                    Text(Self.photoAccessExplanation(photoStatus))
                        .accessibilityIdentifier("account.photos.explanation")
                }

                // Confirmed work sites — rename in place (optional, never
                // required; ignition confirms with one tap and defaults the
                // name to SITE NN). "Sites" → "Work sites" per owner feedback.
                if !siteStore.sites.isEmpty {
                    Section("Work sites") {
                        ForEach(siteStore.sites.indices, id: \.self) { i in
                            TextField(
                                String(format: "SITE %02d", i + 1),
                                text: Binding(
                                    get: { siteStore.sites[i].name },
                                    set: { siteStore.rename(at: i, to: $0) }
                                )
                            )
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                // Re-arm the first-run flow: clears the ignitionComplete flag
                // and the sync watermark so NukeCaptureApp re-pushes
                // IgnitionView on the next routing pass. The seen-set is kept,
                // so already-uploaded photos aren't re-sent.
                // "Re-run ignition" → "Re-scan my library" (softer label).
                if sharing.state == .library {
                    Section {
                        Button("Re-scan my library") {
                            UserDefaults.standard.set(false, forKey: IgnitionEngine.completeKey)
                            SyncEngine.shared.resetForReignition()
                            dismiss()
                        }
                    } footer: {
                        Text("Re-detects your work sites and re-confirms what uploads. Already-uploaded photos are not sent again.")
                    }
                }

                ExploreActivitySection(isOn: Binding(get: { sharesActivity }, set: { ExploreActivitySection.save($0) }))

                Section {
                    NavigationLink("Card finishes") { FoilGalleryView() }
                } footer: {
                    Text("Every foil a vehicle card can wear, and the fact that earns it.")
                }

                Section { LegalLinks() }

                // ── Sign Out — separated from Delete Account ──────────────────
                Section {
                    Button("Sign Out") {
                        run { try await SupabaseService.signOut() }
                    }
                } footer: {
                    Text("Signs you out on this phone only. Your account and photos stay.")
                }

                // ── Delete Account — last, de-emphasized, behind a confirm ────
                // Deliberately last in the form and behind a confirmation alert
                // so it cannot be tapped by accident.
                Section {
                    Button(role: .destructive) {
                        confirmingDeletion = true
                    } label: {
                        Text("Delete Account")
                            .foregroundStyle(.red.opacity(0.7))
                    }
                } footer: {
                    Text("Takes your name, picture, bio and location off your profile and closes your sign-in. This can't be undone.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Account")
            .onAppear { photoStatus = MainTabView.currentPhotoStatus() }
            .task { if case .loaded(let me) = await JobReaders.myIdentity() { isTechnician = me.isTechnician } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { photoStatus = MainTabView.currentPhotoStatus() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .disabled(isWorking)
            .alert("Delete your account?", isPresented: $confirmingDeletion) {
                // Alert (not confirmationDialog) — shows title + message inline,
                // less alarming than the modal sheet but still requires an
                // explicit tap on the red button to proceed.
                Button("Delete Account", role: .destructive) {
                    run {
                        let userId = SupabaseService.currentUserId
                        try await SupabaseService.requestAccountDeletion()
                        if let userId { ProfileDisplayName().forget(userId: userId) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your name, picture, bio and location come off your profile right away, and your sign-in is closed within about 15 minutes. The cars, photos and work you added stay on Nuke, and we keep the email you signed up with. If you use the L'Officiel St Barth app with this account, it closes there too. This can't be undone.")
            }
        }
    }

    static func photoAccessLabel(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Full access"
        case .limited: return "Limited access"
        case .denied: return "Off"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not requested"
        @unknown default: return "Unknown"
        }
    }

    static func photoAccessExplanation(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized:
            return "Library is available. Garage and Work do not depend on Photos access."
        case .limited:
            return "Only selected photos are accessible. Library requires full Photos access; Garage and Work remain available."
        case .denied:
            return "Photo access is off. Library is unavailable; Garage and Work remain available."
        case .restricted:
            return "Photos access is restricted by device policy. Garage and Work remain available."
        case .notDetermined:
            return "Photos access has not been requested. Garage and Work remain available."
        @unknown default:
            return "Photos access status is unavailable. Garage and Work remain available."
        }
    }

    /// Shared async-action runner: spinner + a plain sentence on failure.
    private func run(_ action: @escaping () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await action()
                dismiss()
            } catch {
                errorMessage = AccountFailure.text(error)
            }
            isWorking = false
        }
    }
}
