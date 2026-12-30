// LOfficielApp.swift — the guest's app. No account: a request belongs to the phone it was made on.
// The house works from Nuke, so no staff screen is in here.

import SwiftUI

@main
struct LOfficielApp: App {
    @UIApplicationDelegateAdaptor(LOfficielDelegate.self) private var delegate

    init() {
        Typeface.ensureRegistered()
        PhoneNotices.startForGuest()
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(\.openURL, OpenURLAction { .overTheApp($0) })
                .tint(Color.lofficielRed)   // the house's one accent (Theme.swift:25)
        }
    }

    /// The guide. A debug build can open straight on the reader for screenshots.
    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "reader" {
            // Screenshot loop: root straight on the reading room shelf.
            NavigationStack { MagazineShelfView() }
        } else if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "reader_issue" {
            // Screenshot loop: open the reader straight on a slug + page.
            DebugReaderLoader(
                slug: ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SLUG"] ?? "lofficiel-stbarth-01",
                page: Int(ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_PAGE"] ?? "1") ?? 1)
        } else { GuideRoot() }
        #else
        GuideRoot()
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
                if let issue { ReaderView(issue: issue, initialPage: page) }
                else { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black) }
            }
            .task {
                issue = (try? await MagazineService.issues())?.first { $0.slug == slug }
            }
        }
    }
    #endif
}
