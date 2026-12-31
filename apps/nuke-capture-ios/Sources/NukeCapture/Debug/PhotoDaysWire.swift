// PhotoDaysWire.swift: DEBUG-only watch on the fixture backend's wire for Photo days (PhotoDaysGuestUITests).
//
// Photo days reads the library on the phone and sends nothing. Two windows check that against every request the fixture
// session sees (FixtureURLProtocol.startLoading calls `observe`):
//   1. While the screen is up: no request at all, except the app's own return-to-foreground reads (MainTabView's
//      scenePhase .active pass: the inbox badge, the reactor icon, the capture status; and the profile's list of what is
//      connected to the account, when the screen was opened from there), and those only while the app is away or within
//      `foregroundGrace` of coming back. A Photos prompt or the limited picker sends the app away and back while the
//      screen is up; measured 12-18, that pass sent exactly the first three rpcs listed in `foregroundPass`, and 12-31 the
//      profile's one beside them. They still go through window 2.
//   2. From launch to the end of the process, so it covers the Photos grant wherever it happens: no request may carry a
//      library photo's capture time together with its place, or a coordinate pair, in the forms the app writes them
//      (ISO and epoch times; SyncEngine.coarse() as Swift and JSONEncoder print it, and 4-5 decimal coordinates).
//      Requests before the screen has read the photos wait and are checked once it has. Ordinary reads pass.
// A trip goes to the fixture writer log (`fixture.writes`) as its window and the request path. Values are never logged.
// The photo-id tripwire is LibraryPhotoGuard's, in the same startLoading; this adds what carries no id.
// It sees the fixture session only: not the background upload session, BGTask launches, or other URLSessions.

#if DEBUG
import Foundation
import SwiftUI
import UIKit
import os

enum PhotoDaysWire {
    private struct Photo {
        let times: [String]
        let lats: [String]
        let lons: [String]
    }

    private struct State {
        var screenUp = false
        var photos: [Photo]? = nil
        /// Requests seen before the screen's read finished, checked once it has.
        var waiting: [(path: String, text: String)] = []
        /// Requests that came while `waiting` was full: unchecked, so the read reports them as a trip.
        var unchecked = 0
        var tripped: Set<String> = []
        /// The app resigned active and has not come back.
        var away = false
        /// When it last came back (systemUptime).
        var backAt: TimeInterval? = nil
        /// Requests window 1 let through as the foreground pass, by path.
        var passedByPath: [String: Int] = [:]
        /// Times the app came back (didBecomeActive) while the screen was up.
        var returns = 0
    }

    /// How many requests window 1 let through as the foreground pass (the tests print it as `passed=`).
    static var passed: Int { state.withLock { $0.passedByPath.values.reduce(0, +) } }

    /// `returns=<n>` and each foreground path's count, for the PhotoDaysCI line.
    static var passes: String {
        let (byPath, returns) = state.withLock { ($0.passedByPath, $0.returns) }
        return (["returns=\(returns)"] + foregroundPass.sorted().map { "\(shortName($0))=\(byPath[$0] ?? 0)" })
            .joined(separator: " ")
    }

    /// "ok", or which path went over: each path at most `perReturn` times for every return to the app.
    static var bound: String {
        let (byPath, returns) = state.withLock { ($0.passedByPath, $0.returns) }
        return overBound(byPath: byPath, returns: returns).map { "over: \(shortName($0.path)) \($0.count) > \($0.limit)" } ?? "ok"
    }

    /// How often MainTabView's .active pass sends each path when the app comes back once.
    static let perReturn: [String: Int] = Dictionary(uniqueKeysWithValues: foregroundPass.map { ($0, 1) })

    static func overBound(byPath: [String: Int], returns: Int) -> (path: String, count: Int, limit: Int)? {
        for (path, count) in byPath.sorted(by: { $0.key < $1.key }) {
            let limit = returns * (perReturn[path] ?? 0)
            if count > limit { return (path, count, limit) }
        }
        return nil
    }

    private static func shortName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// The `.onChange(of: scenePhase)` .active reads of MainTabView, and the profile's (the last), by whole request path (no
    /// prefix or substring match).
    static let foregroundPass: Set<String> = [
        "/rest/v1/rpc/get_unread_notification_count", "/rest/v1/rpc/my_signature_queue",
        "/rest/v1/rpc/get_my_reaction_state", "/rest/v1/\(CaptureColumns.table)",
        "/rest/v1/rpc/my_account_paths",
    ]
    static let foregroundGrace: TimeInterval = 3

    /// Window 1's one exception: a foreground-pass read while the app is away or just back.
    static func isForegroundPass(path: String, away: Bool, sinceBack: TimeInterval?) -> Bool {
        guard foregroundPass.contains(path) else { return false }
        if away { return true }
        guard let sinceBack else { return false }
        return sinceBack >= 0 && sinceBack <= foregroundGrace
    }

    private static let lifecycle: [NSObjectProtocol] = {
        let center = NotificationCenter.default
        return [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { _ in
                state.withLock { $0.away = true }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
                state.withLock {
                    if $0.screenUp { $0.returns += 1 }
                    $0.away = false; $0.backAt = ProcessInfo.processInfo.systemUptime
                }
            },
        ]
    }()

    private static let state = OSAllocatedUnfairLock(initialState: State())
    static var isWatching: Bool { FixtureBackend.isActive }

    static func screenAppeared() {
        _ = lifecycle
        state.withLock { $0.screenUp = true }
    }
    static func screenDisappeared() { state.withLock { $0.screenUp = false } }

    /// SwiftUI's onDisappear fires after the pop animation, by which time the screen underneath has already started its
    /// own reads on reappearing. This ends window 1 when the screen starts leaving; a cancelled back swipe reopens it.
    struct LeavingMarker: UIViewControllerRepresentable {
        func makeUIViewController(context: Context) -> Controller { Controller() }
        func updateUIViewController(_ controller: Controller, context: Context) {}
        final class Controller: UIViewController {
            override func viewWillDisappear(_ animated: Bool) {
                super.viewWillDisappear(animated)
                // SwiftUI's navigation sets neither isMovingFromParent nor isBeingDismissed here, so any will-disappear counts.
                // Measured: the day sheet and the Home button do not send one; Back does, 30 ms before Profile's reloads.
                PhotoDaysWire.screenDisappeared()
            }
            override func viewWillAppear(_ animated: Bool) {
                super.viewWillAppear(animated)
                PhotoDaysWire.screenAppeared()
            }
        }
    }

    /// The facts the screen read: what window 2 looks for. Returns how many have both a time and a place.
    @discardableResult
    static func screenRead(_ facts: [PhotoFact]) -> Int {
        let photos = facts.compactMap(photo(_:))
        let (waiting, unchecked) = state.withLock { s -> ([(path: String, text: String)], Int) in
            s.photos = photos
            defer { s.waiting = []; s.unchecked = 0 }
            return (s.waiting, s.unchecked)
        }
        for request in waiting { check(path: request.path, text: request.text, photos: photos) }
        if unchecked > 0 { trip("PHOTO DAYS WINDOW 2: requests before the read went unchecked", path: "\(unchecked) requests") }
        return photos.count
    }

    static func observe(_ request: URLRequest, body: Data?) {
        guard isWatching else { return }
        let path = request.url?.path ?? "?"
        let now = ProcessInfo.processInfo.systemUptime
        let (screenUp, photos, away, backAt) = state.withLock { ($0.screenUp, $0.photos, $0.away, $0.backAt) }
        if screenUp {
            if isForegroundPass(path: path, away: away, sinceBack: backAt.map { now - $0 }) {
                state.withLock { $0.passedByPath[path, default: 0] += 1 }
                NSLog("NukeCapture PhotoDaysWire: foreground pass while the screen is up (%@)", path)
            } else {
                trip("PHOTO DAYS WINDOW 1: a request while the screen is up", path: path)
            }
        }
        let text = (request.url?.absoluteString.removingPercentEncoding ?? "") + " "
            + (body.map { String(decoding: $0, as: UTF8.self) } ?? "")
        if let photos { check(path: path, text: text, photos: photos) }
        else {  // bounded: every fixture session passes here, most never open Photo days
            state.withLock { if $0.waiting.count < 5_000 { $0.waiting.append((path, text)) } else { $0.unchecked += 1 } }
        }
    }

    private static func check(path: String, text: String, photos: [Photo]) {
        let text = text.replacingOccurrences(of: "\\/", with: "/")
        for p in photos {
            let lat = p.lats.contains { hasNumber($0, in: text) }
            guard lat || p.lons.contains(where: { hasNumber($0, in: text) }) else { continue }
            let lon = p.lons.contains { hasNumber($0, in: text) }
            if lat && lon {
                trip("PHOTO DAYS WINDOW 2: a library photo's place", path: path); return
            }
            if p.times.contains(where: { text.contains($0) }) {
                trip("PHOTO DAYS WINDOW 2: a library photo's time and place", path: path); return
            }
        }
    }

    /// `form` as a whole number in `text`: not part of a longer one ("40" is not in "140", "-40" or "40.5") or a clock
    /// ("09:40:00").
    static func hasNumber(_ form: String, in text: String) -> Bool {
        var from = text.startIndex
        while let hit = text.range(of: form, range: from..<text.endIndex) {
            let before = hit.lowerBound > text.startIndex ? text[text.index(before: hit.lowerBound)] : " "
            let after = hit.upperBound < text.endIndex ? text[hit.upperBound] : " "
            let next = hit.upperBound < text.endIndex ? text[text.index(after: hit.upperBound)...].first : nil
            let longer = before.isNumber || before == "." || before == "-" || after.isNumber || after == ":"
                || (after == "." && next?.isNumber == true)
            if !longer { return true }
            from = text.index(after: hit.lowerBound)
        }
        return false
    }

    private static func trip(_ what: String, path: String) {
        let first = state.withLock { $0.tripped.insert(what + path).inserted }
        guard first else { return }
        NSLog("NukeCapture %@ (%@)", what, path)
        FixtureBackend.log.record(rpc: what, args: ["path": path])
    }

    private static let utcFormats: [DateFormatter] = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = $0
        return f
    }
    private static let localFormats: [DateFormatter] = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = $0
        return f
    }

    private static func photo(_ fact: PhotoFact) -> Photo? {
        guard fact.located, let date = fact.date, let lat = fact.lat, let lon = fact.lon else { return nil }
        let times = (utcFormats + localFormats).map { $0.string(from: date) } + [String(Int(date.timeIntervalSince1970))]
        return Photo(times: times, lats: coordinateForms(lat), lons: coordinateForms(lon))
    }

    /// The forms a coordinate is written in: SyncEngine.coarse() as Swift prints it, as JSONEncoder writes it (a whole
    /// degree loses its ".0": 40.0 is sent as 40) and to two decimals, and 4 and 5 decimals.
    private static func coordinateForms(_ degrees: Double) -> [String] {
        var forms = [String(format: "%.4f", degrees), String(format: "%.5f", degrees)]
        if let coarse = SyncEngine.coarse(degrees) {
            forms.append("\(coarse)")
            if coarse == coarse.rounded(), abs(coarse) < 1_000 { forms.append(String(Int(coarse))) }
            forms.append(String(format: "%.2f", coarse))
        }
        return Array(Set(forms))
    }
}
#endif
