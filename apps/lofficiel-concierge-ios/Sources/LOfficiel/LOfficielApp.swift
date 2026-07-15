// LOfficielApp.swift — @main + session watching (forked from NukeCaptureApp).
//
// The root is the BRIEF — local-first, no auth gate, no dead end (C2: the
// door asks for nothing it can derive). Sign-in is an OPTIONAL door in the
// toolbar; it unlocks the live promote path (P7), never blocks the darkroom.
// Capture-era machinery (BGTasks, ignition, photo grants) is DROPPED.

import SwiftUI
import Supabase

extension Color {
    /// The gold — L'Officiel's ink on Apple's walls (C5). One constant so the
    /// accent never drifts per-view.
    static let lofficielGold = Color(red: 0.72, green: 0.60, blue: 0.35)
}

@main
struct LOfficielApp: App {
    @StateObject private var session = SessionStore()

    init() { Typeface.ensureRegistered() }

    var body: some Scene {
        WindowGroup {
            rootView
                .environmentObject(session)
                .tint(.lofficielGold)   // the gold, on the walls only
        }
    }

    /// DEBUG-only screenshot-loop deep link (never ships): SIMCTL_CHILD_LOFFICIEL_DEBUG_SCREEN=darkroom
    /// roots straight on the darkroom with a fixed brief so the loop needs no taps.
    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "darkroom" {
            NavigationStack {
                DarkroomView(brief: ConciergeService.Brief(
                    needs: ["villa_stay"], guests: 8,
                    arrival: Self.debugDay(30), departure: Self.debugDay(37),
                    budget_weekly: nil, notes: nil))
            }
        } else if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "reader" {
            // Screenshot loop: root straight on the reading room shelf.
            NavigationStack { MagazineShelfView() }
        } else if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "reader_issue" {
            // Screenshot loop: open the reader straight on a slug + page.
            DebugReaderLoader(
                slug: ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SLUG"] ?? "lofficiel-stbarth-01",
                page: Int(ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_PAGE"] ?? "1") ?? 1)
        } else {
            // The island is the front door (Skylar, 2026-07-02: forms get
            // blank stares; the map got asked for). The brief is one tap in.
            NavigationStack { IslandMapView() }
        }
        #else
        NavigationStack { IslandMapView() }
        #endif
    }

    #if DEBUG
    /// DEBUG-only: resolve a slug to its Issue and open the reader on a page.
    struct DebugReaderLoader: View {
        let slug: String
        let page: Int
        @State private var issue: MagazineService.Issue?
        var body: some View {
            Group {
                if let issue { ReaderView(issue: issue, initialPage: page, initialDetent: Self.debugDetent) }
                else { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black) }
            }
            .task {
                issue = (try? await MagazineService.issues())?.first { $0.slug == slug }
            }
        }
        /// Screenshot loop: LOFFICIEL_DEBUG_DETENT=expanded roots the dock open.
        static var debugDetent: PresentationDetent {
            ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_DETENT"] == "expanded"
                ? ReaderView.expandedDetent : ReaderView.peekDetent
        }
    }

    private static func debugDay(_ offset: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
    }
    #endif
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
