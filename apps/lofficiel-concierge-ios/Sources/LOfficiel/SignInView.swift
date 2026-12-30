// SignInView.swift — the login constellation (forked from the capture app).
//
// Presented as an OPTIONAL sheet from the brief — sign-in unlocks the live
// promote path (P7), it never gates the darkroom. AccountView and the
// capture-era machinery (sites, sync, contributor mode) are dropped; the
// SIWA nonce dance and the email door are verbatim.

import AuthenticationServices
import CryptoKit
import SwiftUI

struct SignInView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: SessionStore
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var appleNonce: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Spacer()

                Text("L'OFFICIEL")
                    .font(.system(size: 34, weight: .heavy))
                    .kerning(4)
                Text("CONCIERGE")
                    .font(.footnote.weight(.semibold))
                    .kerning(6)
                    .foregroundStyle(.secondary)

                Spacer()

                if session.isSignedIn {
                    Label(ConciergeService.currentUserEmail ?? "Signed in", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.secondary)
                    Button("Sign Out") {
                        run { try await ConciergeService.signOut() }
                    }
                    .buttonStyle(.bordered)
                } else {
                    SignInWithAppleButton(.signIn) { request in
                        let nonce = AppleNonce.random()
                        appleNonce = nonce
                        request.requestedScopes = [.fullName, .email]
                        request.nonce = AppleNonce.sha256(nonce)
                    } onCompletion: { result in
                        handleAppleSignIn(result)
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 50)
                    .disabled(isWorking)

                    NavigationLink {
                        EmailSignInView()
                    } label: {
                        Text("Continue with email")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        Task {
            do { try await action() } catch { errorMessage = error.localizedDescription }
            isWorking = false
        }
    }

    private func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            errorMessage = error.localizedDescription

        case .success(let authorization):
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken,
                let idToken = String(data: tokenData, encoding: .utf8),
                let nonce = appleNonce
            else {
                errorMessage = "Apple returned no identity token — try again."
                return
            }
            appleNonce = nil
            run { try await ConciergeService.signInWithApple(idToken: idToken, nonce: nonce) }
        }
    }
}

// ─── Email door (verbatim contract) ──────────────────────────────────────────

struct EmailSignInView: View {
    private enum Mode: String, CaseIterable {
        case signIn = "Sign In"
        case createAccount = "Create Account"
    }

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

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
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(mode.rawValue).frame(maxWidth: .infinity)
                    }
                }
                .disabled(isWorking || email.isEmpty || password.isEmpty)
            }
        }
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
                    try await ConciergeService.signIn(email: email, password: password)
                case .createAccount:
                    try await ConciergeService.signUp(email: email, password: password)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// ─── A web page over the app, not instead of it ──────────────────────────────

extension OpenURLAction.Result {
    /// What every `Link` does: a web page opens over the app, never in Safari (L1).
    /// An address still opens in Maps and a number in Phone.
    static func overTheApp(_ url: URL) -> Self {
        ["http", "https"].contains(url.scheme) && url.host() != "maps.apple.com"
            ? .systemAction(prefersInApp: true) : .systemAction
    }
}

// ─── Apple nonce helpers (verbatim) ──────────────────────────────────────────

enum AppleNonce {
    static func random(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length
        while remaining > 0 {
            var randoms = [UInt8](repeating: 0, count: 16)
            let status = SecRandomCopyBytes(kSecRandomDefault, randoms.count, &randoms)
            precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
            for random in randoms where remaining > 0 {
                if random < charset.count {
                    result.append(charset[Int(random)])
                    remaining -= 1
                }
            }
        }
        return result
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
