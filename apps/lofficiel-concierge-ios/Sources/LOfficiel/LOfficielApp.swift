// LOfficielApp.swift — @main + session watching (forked from NukeCaptureApp).
//
// The root is the BRIEF — local-first, no auth gate, no dead end (C2: the
// door asks for nothing it can derive). Sign-in is an OPTIONAL door in the
// toolbar; it unlocks the live promote path (P7), never blocks the darkroom.
// Capture-era machinery (BGTasks, ignition, photo grants) is DROPPED.

import SwiftUI
import Supabase

@main
struct LOfficielApp: App {
    @StateObject private var session = SessionStore()

    var body: some Scene {
        WindowGroup {
            BriefView()
                .environmentObject(session)
                .tint(Color(red: 0.72, green: 0.60, blue: 0.35))   // the gold, on the walls only
        }
    }
}

/// Watches supabase-swift's auth state stream — verbatim contract from the
/// capture app; only the service enum name differs.
@MainActor
final class SessionStore: ObservableObject {
    @Published var isSignedIn: Bool = ConciergeService.currentUserId != nil

    private var watcher: Task<Void, Never>?

    init() {
        watcher = Task { [weak self] in
            _ = try? await ConciergeService.client.auth.session
            self?.isSignedIn = ConciergeService.currentUserId != nil
            for await _ in ConciergeService.client.auth.authStateChanges {
                self?.isSignedIn = ConciergeService.currentUserId != nil
            }
        }
    }

    deinit {
        watcher?.cancel()
    }
}
