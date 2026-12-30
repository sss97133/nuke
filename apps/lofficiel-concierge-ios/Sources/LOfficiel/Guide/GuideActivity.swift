import SwiftUI

/// The two decisions are independent. Neither one changes a bookmark,
/// the reader’s explicit brief, location permissions or a desk request.
@Observable @MainActor
final class GuideActivity {
    private static let localKey = "sbh.guide.local.v1"
    private static let countsKey = "sbh.guide.counts.v1"
    private static let historyKey = "sbh.guide.recent.v1"
    private let defaults: UserDefaults?
    private(set) var learning = false
    private(set) var sharing = false
    private(set) var taste = ReaderTaste()
    private(set) var delivery: String?
    @ObservationIgnored private var visit = GuideVisit()
    @ObservationIgnored private var requests = [UUID:Task<Void,Never>]()
    @ObservationIgnored private var sequence = 0

    init(defaults:UserDefaults) {
        #if DEBUG
        if GuideStore.testing { self.defaults = nil; return }
        #endif
        self.defaults = defaults
        learning = defaults.bool(forKey:Self.localKey)
        sharing = defaults.bool(forKey:Self.countsKey)
        if learning, let data = defaults.data(forKey:Self.historyKey),
           let history = try? JSONDecoder().decode(ReaderTaste.self,from:data) {
            taste = history
            expire(at:Date())
        } else { defaults.removeObject(forKey:Self.historyKey) }
    }

    func setLearning(_ enabled:Bool) {
        learning = enabled
        defaults?.set(enabled,forKey:Self.localKey)
        if !enabled { forget() }
    }

    func setSharing(_ enabled:Bool) {
        guard sharing != enabled else { return }
        sharing = enabled
        defaults?.set(enabled,forKey:Self.countsKey)
        resetVisit()
        delivery = nil
    }

    func forget() {
        taste = ReaderTaste()
        defaults?.removeObject(forKey:Self.historyKey)
    }

    func resetVisit() {
        visit = GuideVisit()
        sequence += 1
        for request in requests.values { request.cancel() }
        requests.removeAll()
    }

    func expire(at now:Date) {
        guard learning, !taste.notes.isEmpty else { return }
        var copy = taste
        copy.expire(at:now)
        if copy != taste { persist(copy) }
    }

    private func persist(_ updated:ReaderTaste) {
        if updated.notes.isEmpty { forget(); return }
        taste = updated
        defaults?.set(try? JSONEncoder().encode(updated),forKey:Self.historyKey)
    }

    /// Ignore unsupported payloads. There is deliberately no offline queue.
    func record(_ action: GuideAction, event:GuideEvent, surface:GuideSurface, edition:String, now:Date) {
        if learning {
            var copy = taste
            copy.accept(action,event,now:now)
            if copy != taste { persist(copy) }
        }
        guard sharing, let count = visit.count(action,listing:event.id,edition:edition,surface:surface,now:now) else { return }
        #if DEBUG
        if GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_COUNT_REHEARSAL"] != "1" {
            delivery = "Preview only · \(action.rawValue) · \(surface.rawValue)"
            return
        }
        #endif
        guard let url = URL(string:MagazineService.webBase+"/api/island/guide/count"),
              let data = try? JSONEncoder().encode(count) else { return }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:6)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        #if targetEnvironment(simulator) || DEBUG
        // Explicit simulator rehearsals must never inflate editorial totals.
        request.setValue("1",forHTTPHeaderField:"X-StBarth-Rehearsal")
        #endif
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = data
        let key = UUID()
        sequence += 1
        let order = sequence
        if requests.count >= 8 { delivery = "Some counts couldn’t be sent."; return }
        requests[key] = Task { [weak self] in
            defer { self?.requests[key] = nil }
            guard !Task.isCancelled, self?.sharing == true else { return }
            let response = try? await Self.transport.data(for:request).1 as? HTTPURLResponse
            guard let self, !Task.isCancelled, sharing, sequence == order else { return }
            delivery = response?.statusCode == 204 ? "Last count received." : "Last count unavailable. Nothing queued."
        }
    }

    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration:config)
    }()
}

extension GuideStore {
    func observe(_ action:GuideAction, _ event:GuideEvent, at surface:GuideSurface = .detail) {
        guard activity.learning || activity.sharing, let edition else { return }
        var date = Date()
        #if DEBUG
        if Self.testing { date = now }
        #endif
        activity.record(action,event:event,surface:surface,edition:String(edition.revision),now:date)
    }

    var suggestedEvent: (event:GuideEvent,reason:String)? {
        guard activity.learning, day >= today else { return nil }
        return activity.taste.suggestion(in:timeline.visible,saved:Set(saved.map(\.id)),brief:currentStay,now:now)
    }

    var planIdeas: (from:GuideEvent,ideas:[GuideEvent])? {
        guard activity.learning, tab == .plans else { return nil }
        return activity.taste.planIdeas(in:events,saved:Set(saved.map(\.id)),brief:currentStay,now:now)
    }
}

/// A listing in a preloaded stack is not necessarily on screen. Require
/// continuous visibility in the foreground with no covering sheet.
private struct ListingExposure: ViewModifier {
    let event: GuideEvent
    let surface: GuideSurface
    let tab: GuideTab
    @Environment(GuideStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    func body(content: Content) -> some View {
        let active = visible && store.activity.sharing && phase == .active && store.tab == tab && store.showsTab
        content
            .onScrollVisibilityChange(threshold:0.65) { visible = $0 }
            .task(id:active ? event.id + "|" + surface.rawValue : "") {
                guard active else { return }
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                guard !Task.isCancelled, store.showsTab, store.tab == tab, store.activity.sharing else { return }
                store.observe(.seen,event,at:surface)
            }
    }
}

extension View {
    @ViewBuilder func guideExposure(_ event:GuideEvent, surface:GuideSurface, enabled:Bool, tab:GuideTab = .guide) -> some View {
        if enabled { modifier(ListingExposure(event:event,surface:surface,tab:tab)) } else { self }
    }
}

struct GuideChoices: View {
    @Environment(GuideStore.self) private var store
    @State private var confirming = false
    var body: some View {
        let activity = store.activity
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text("Your guide").font(.didot(41)).tracking(-1.3)
                Text("Every choice is optional. Explore, save and find matches with all of them off.")
                    .foregroundStyle(Color.roomInkSoft).fixedSize(horizontal:false,vertical:true)
                Divider()
                Eyebrow("On this device")
                Toggle("Personalise my guide",isOn:Binding(get:{activity.learning},set:activity.setLearning))
                    .accessibilityIdentifier("choices.personalise").font(.headline)
                Text("Use listings you open, save or mark, plus taps on maps, menus, music and venue links, to suggest what might suit you. Keep up to 30 days of choices here. Turn off to clear them.")
                    .font(.subheadline).foregroundStyle(Color.roomInkSoft)
                if activity.learning {
                    let themes = activity.taste.themes
                    Text(themes.isEmpty ? "Save an idea or open a few listings to shape your picks." : themes.joined(separator:" · "))
                        .font(.didot(24,relativeTo:.title3)).accessibilityIdentifier("choices.themes")
                    if !activity.taste.notes.isEmpty {
                        Button("Clear taste history",role:.destructive) { confirming = true }
                            .buttonStyle(.glass).accessibilityIdentifier("choices.clear")
                        Text("Your bookmarks and plans stay in place.").font(.footnote).foregroundStyle(Color.roomInkSoft)
                    }
                }
                Divider()
                Eyebrow("With L’Officiel")
                Toggle("Share guide activity",isOn:Binding(get:{activity.sharing},set:activity.setSharing))
                    .accessibilityIdentifier("choices.share").font(.headline)
                Text("Help our editors see which listings are useful. We count views, saves and taps on links such as menus, music and tables. We can’t see what you play or book there.")
                    .font(.subheadline).foregroundStyle(Color.roomInkSoft)
                Text("We keep the listing, screen, action, previous step on that listing and time received for 90 days. We leave out account and device IDs, searches, location and messages. Switch off to stop future sends.")
                    .font(.subheadline).foregroundStyle(Color.roomInkSoft)
                if activity.sharing, let status = activity.delivery {
                    Text(status).font(.footnote).foregroundStyle(Color.roomInkSoft).accessibilityIdentifier("choices.delivery")
                }
                Divider()
                NoticeChoice()
                Divider()
                if let url = URL(string:MagazineService.webBase+"/privacy") {
                    Link("Privacy policy",destination:url).font(.subheadline.weight(.medium)).frame(minHeight:44)
                }
            }.frame(maxWidth:510,alignment:.leading).padding(.horizontal,22).padding(.vertical,14)
        }.background(Color.roomBackground).tint(.roomRed)
            .navigationTitle("Guide preferences").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { GuideClose() } }
            .confirmationDialog("Clear taste history?",isPresented:$confirming) {
                Button("Clear history",role:.destructive) { activity.forget() }
            }
    }
}
