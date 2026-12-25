// SignInView.swift — the guest's account: sign in, sign out, delete it.
//
// Opened from the last row of Plans and never a wall: the guide works without
// it. A request sent while signed in is stored with the account. The same
// account opens the Nuke app.

import AuthenticationServices
import CryptoKit
import SafariServices
import SwiftUI

struct SignInView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var session: SessionStore
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var appleNonce: String?
    @State private var usingEmail = false
    @State private var confirmingDelete = false
    @State private var isClosing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Account").font(.didot(41)).tracking(-1.3)
                        .accessibilityAddTraits(.isHeader)

                    if isClosing {
                        Text("Your account is being closed. Your name and profile are already cleared, and sign-in stops within about 15 minutes.")
                            .accessibilityIdentifier("account.closing")
                    } else if session.isSignedIn {
                        signedIn
                    } else {
                        signedOut
                    }

                    if isWorking { ProgressView() }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color.roomRed)
                    }

                    Rectangle().fill(Color.roomHairline).frame(height: 1)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 26) { pages }
                        VStack(alignment: .leading, spacing: 0) { pages }
                    }
                }
                .font(.avenir(16))
                .frame(maxWidth: 510, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 14)
            }
            .background(Color.roomBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { GuideClose() } }
            .navigationDestination(isPresented: $usingEmail) { EmailSignInView() }
        }
        .foregroundStyle(Color.roomInk)
        .tint(.roomInk)
        .onChange(of: session.isSignedIn) { usingEmail = false }
        .alert("Delete your account?", isPresented: $confirmingDelete) {
            Button("Delete account", role: .destructive) { deleteAccount() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This account also opens the Nuke app, so deleting it closes both. Your name and profile are cleared right away, and sign-in stops within about 15 minutes. Requests you’ve sent, and anything you’ve added to Nuke, are kept. You can’t undo this.")
        }
    }

    @ViewBuilder private var signedOut: some View {
        Text("Requests you send while signed in are kept with your account. The guide works without one.")
            .foregroundStyle(Color.roomInkSoft)

        SignInWithAppleButton(.signIn) { request in
            let nonce = AppleNonce.random()
            appleNonce = nonce
            request.requestedScopes = [.email]
            request.nonce = AppleNonce.sha256(nonce)
        } onCompletion: { result in
            handleAppleSignIn(result)
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .id(colorScheme)
        .frame(height: 50)
        .disabled(isWorking)

        Button { usingEmail = true } label: {
            Text("Continue with email").font(.avenir(15, .medium))
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.roomInkSoft)
        .disabled(isWorking)
        .accessibilityIdentifier("account.email")
    }

    @ViewBuilder private var signedIn: some View {
        Text(ConciergeService.currentUserEmail ?? "Signed in")
            .textSelection(.enabled)
            .accessibilityIdentifier("account.signedIn")

        Button {
            errorMessage = nil
            Task { await ConciergeService.signOut() }
        } label: {
            Text("Sign out").font(.avenir(15, .medium)).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.glass)
        .disabled(isWorking)

        Button { confirmingDelete = true } label: {
            Text("Delete account").font(.avenir(15, .medium))
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.roomRed)
        .disabled(isWorking)
        .accessibilityIdentifier("account.delete")
    }

    @ViewBuilder private var pages: some View {
        PageLink("Privacy", MagazineService.webBase + "/privacy")
        PageLink("Terms", MagazineService.webBase + "/terms")
        PageLink("Support", "https://nuke.ag/support")
    }

    private func deleteAccount() {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await ConciergeService.requestAccountDeletion()
                isClosing = true
                await ConciergeService.signOut(everywhere: true)
            } catch {
                errorMessage = "Your account wasn’t deleted. Check your connection, then try again."
            }
            isWorking = false
        }
    }

    private func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        errorMessage = nil
        guard case .success(let authorization) = result else {
            if case .failure(let error) = result,
               (error as? ASAuthorizationError)?.code == .canceled { return }
            errorMessage = "Apple sign-in didn’t go through. Try again, or continue with email."
            return
        }
        guard
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let tokenData = credential.identityToken,
            let idToken = String(data: tokenData, encoding: .utf8),
            let nonce = appleNonce
        else {
            errorMessage = "Apple sign-in didn’t go through. Try again, or continue with email."
            return
        }
        appleNonce = nil
        isWorking = true
        Task {
            do {
                try await ConciergeService.signInWithApple(idToken: idToken, nonce: nonce)
            } catch {
                errorMessage = ConciergeService.plainWords(error)
            }
            isWorking = false
        }
    }
}

// ─── Email, the quieter way in ───────────────────────────────────────────────

private struct EmailSignInView: View {
    private enum Field { case email, password }

    @State private var creating = false
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var message: String?
    @FocusState private var focus: Field?

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(creating ? "Create account" : "Sign in").font(.didot(41)).tracking(-1.3)
                    .accessibilityAddTraits(.isHeader)

                field {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                field {
                    SecureField("Password", text: $password)
                        .textContentType(creating ? .newPassword : .password)
                        .focused($focus, equals: .password)
                }

                if let message {
                    Text(message).textSelection(.enabled).accessibilityIdentifier("account.message")
                }

                Button { submit() } label: {
                    Group {
                        if isWorking { ProgressView() } else { Text(creating ? "Create account" : "Sign in") }
                    }
                    .font(.avenir(16, .semibold)).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent).tint(.roomInk).foregroundStyle(Color.roomBackground)
                .disabled(isWorking || address.isEmpty || password.isEmpty)
                .accessibilityIdentifier("account.submit")

                VStack(alignment: .leading, spacing: 0) {
                    if !creating {
                        quiet("Forgot password?") { sendReset() }.accessibilityIdentifier("account.forgot")
                    }
                    quiet(creating ? "Already have an account? Sign in" : "New here? Create an account") {
                        creating.toggle()
                        message = nil
                    }
                    .accessibilityIdentifier("account.switch")
                }
            }
            .font(.avenir(16))
            .frame(maxWidth: 510, alignment: .leading)
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .background(Color.roomBackground)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func field(@ViewBuilder _ input: () -> some View) -> some View {
        VStack(spacing: 0) {
            input().frame(minHeight: 44)
            Rectangle().fill(Color.roomHairline).frame(height: 1)
        }
    }

    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.avenir(15, .medium)).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.roomInkSoft)
        .disabled(isWorking)
    }

    private func submit() {
        isWorking = true
        message = nil
        Task {
            do {
                if creating {
                    try await ConciergeService.signUp(email: address, password: password)
                } else {
                    try await ConciergeService.signIn(email: address, password: password)
                }
            } catch {
                message = ConciergeService.plainWords(error)
            }
            isWorking = false
        }
    }

    private func sendReset() {
        guard !address.isEmpty else {
            message = "Type your email first."
            focus = .email
            return
        }
        isWorking = true
        message = nil
        Task {
            switch await ConciergeService.requestPasswordReset(email: address) {
            case .sent: message = "If that address has an account, a reset link is on its way."
            case .tooMany: message = "Too many reset links were asked for. Try again in an hour."
            case .failed: message = "The link couldn’t be sent. Check your connection, or write to support@nuke.ag."
            }
            isWorking = false
        }
    }
}

// ─── A web page over the app, not instead of it ──────────────────────────────

struct PageLink: View {
    let title: String
    let address: String
    @State private var isOpen = false

    init(_ title: String, _ address: String) {
        self.title = title
        self.address = address
    }

    var body: some View {
        if let url = URL(string: address) {
            Button { isOpen = true } label: {
                Text(title).font(.avenir(15, .medium)).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $isOpen) { WebPage(url: url).ignoresSafeArea() }
        }
    }
}

private struct WebPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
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
