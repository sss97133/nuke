// InstagramConnect.swift — the Connect Instagram row in Connected accounts and the sheet it ends on.
//
// The server decides everything. `instagram-connect/start?mode=json` (session JWT) picks the one
// organization this account manages (organization_contributors) and answers {authorize_url}; any
// refusal hides the row. The URL opens in the system web authentication session, and the callback
// redirects to ag.nuke.capture://instagram-connected?instagram=connected|denied|error&handle=&posts=
// (the scheme is the one project.yml already registers). The sheet shows only what that query says.
// The web copy is nuke_frontend/src/components/settings/InstagramConnect.tsx and /connected/instagram.

import AuthenticationServices
import SwiftUI

enum InstagramConnect {
    static let returnTo = "ag.nuke.capture://instagram-connected"
    static let callbackScheme = "ag.nuke.capture"
    /// Owner copy, 2026-12-03, shown under the row before the tap.
    static let preTap = "Instagram may ask to switch account type — tap Change, then Creator."

    enum Start { case ready(URL), refused(String) }

    /// One call to /start?mode=json. `.refused` carries the server's message (or a transport line).
    static func start() async -> Start {
        guard let token = await SupabaseService.accessToken() else { return .refused("Sign in to connect Instagram.") }
        var c = URLComponents(url: Config.supabaseURL.appendingPathComponent("functions/v1/instagram-connect/start"),
                              resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "mode", value: "json"), .init(name: "return_to", value: returnTo)]
        var req = URLRequest(url: c.url!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        struct Body: Decodable { let authorize_url: String?; let message: String?; let error: String? }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let body = try? JSONDecoder().decode(Body.self, from: data)
            if (resp as? HTTPURLResponse)?.statusCode == 200, let s = body?.authorize_url, let u = URL(string: s) {
                return .ready(u)
            }
            return .refused(body?.message ?? body?.error ?? "Instagram couldn't start.")
        } catch {
            return .refused("Couldn't reach Nuke. Try again.")
        }
    }

    /// What the callback said, read from the return URL's query.
    struct Outcome: Identifiable {
        let id = UUID()
        let status: String      // connected | denied | error
        let handle: String?
        let posts: Int?

        init(url: URL) {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func v(_ k: String) -> String? { items.first { $0.name == k }?.value.flatMap { $0.isEmpty ? nil : $0 } }
            status = v("instagram") ?? "error"
            handle = v("handle")
            posts = v("posts").flatMap(Int.init)
        }
    }
}

/// The Instagram camera outline, drawn (no logo file is held in the repo).
struct InstagramGlyph: View {
    var size: CGFloat = 22
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .stroke(lineWidth: size * 0.08)
            Circle().stroke(lineWidth: size * 0.08).frame(width: size * 0.44, height: size * 0.44)
            Circle().frame(width: size * 0.1, height: size * 0.1)
                .offset(x: size * 0.24, y: -size * 0.24)
        }
        .frame(width: size * 0.86, height: size * 0.86)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Section for ConnectedAccountsView. Renders nothing until the server says this account can connect.
struct InstagramConnectSection: View {
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var available = false
    @State private var working = false
    @State private var error: String?
    @State private var outcome: InstagramConnect.Outcome?

    var body: some View {
        Group {
            if available {
                Section {
                    Button { Task { await connect() } } label: {
                        HStack(spacing: 12) {
                            InstagramGlyph().foregroundStyle(.primary)
                            Text("Instagram").foregroundStyle(.primary)
                            Spacer()
                            if working { ProgressView() } else { Text("Connect").foregroundStyle(.tint) }
                        }
                    }
                    .disabled(working)
                } header: {
                    Text("Social")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(InstagramConnect.preTap)
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                }
            }
        }
        .task {
            if case .ready = await InstagramConnect.start() { available = true }
        }
        .sheet(item: $outcome) { o in
            InstagramConnectedSheet(outcome: o)
        }
    }

    private func connect() async {
        working = true
        error = nil
        defer { working = false }
        switch await InstagramConnect.start() {
        case .refused(let message):
            error = message
        case .ready(let url):
            do {
                let back = try await webAuth.authenticate(
                    using: url,
                    callbackURLScheme: InstagramConnect.callbackScheme,
                    preferredBrowserSession: .shared)
                outcome = InstagramConnect.Outcome(url: back)
            } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
                // The user closed the web sheet: nothing happened, nothing to say.
            } catch {
                self.error = "Instagram didn't connect. Try again."
            }
        }
    }
}

/// The small sheet the connect flow ends on: glyph, what happened, one line, the first sync's landed
/// count when the callback passed it, and one OK that returns to where they were.
struct InstagramConnectedSheet: View {
    let outcome: InstagramConnect.Outcome
    @Environment(\.dismiss) private var dismiss

    private var connected: Bool { outcome.status == "connected" }
    private var title: String {
        if connected { return outcome.handle.map { "@\($0) connected" } ?? "Instagram connected" }
        return outcome.status == "denied" ? "Instagram not connected" : "Instagram didn’t connect"
    }
    private var line: String {
        if connected { return "Your posts come into Nuke on their own." }
        return outcome.status == "denied" ? "Nothing was shared with Nuke." : "Nothing changed. Try again."
    }

    var body: some View {
        VStack(spacing: 10) {
            InstagramGlyph(size: 44).foregroundStyle(.primary).padding(.bottom, 4)
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(line).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if connected, let n = outcome.posts {
                Text(n == 1 ? "1 post landed" : "\(n.formatted()) posts landed")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button { dismiss() } label: {
                Text("OK").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 12)
        }
        .padding(24)
        .presentationDetents([.height(300)])
    }
}
