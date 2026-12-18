// PhotoDaysView.swift — the photo days (PhotoDays.swift) drawn as years of the garage card's day squares.
//
// One renderer, two doors: the last step of ignition (with Continue, before anything uploads) and Profile →
// Photo days (PhotoDaysScreen re-reads the library's metadata on-device). Every year is one row of DaySquares,
// Monday-first week columns, on one heat scale across all years. A tap opens that day's own photos from the
// phone's library (FloodGrid, local thumbnails, no network). Stock iOS list, few words, no work claims.

import CoreLocation
import Photos
import SwiftUI

struct PhotoDaysView: View {
    let days: PhotoDays
    /// Ignition's Continue; nil on Profile.
    var onContinue: (() -> Void)? = nil
    /// What Continue starts (PhotoDaysWords.continueNote), said beside the button.
    var continueNote: String? = nil
    /// A sentence about what the read could see (limited access), shown under the counts.
    var note: String? = nil
    /// Limited access: an empty read means nothing was picked, not an empty phone.
    var limited = false

    @State private var picked: PickedDay?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility sizes the note would fill the screen above the pinned button, so it moves into the list,
    /// right under the counts; the button stays pinned.
    private var noteInList: Bool { typeSize.isAccessibilitySize }

    struct PickedDay: Identifiable {
        let day: Int
        var id: Int { day }
    }

    private enum Row: Identifiable {
        case year(PhotoDays.Year)
        case gap(from: Int, to: Int)
        var id: String {
            switch self {
            case .year(let y): return "y\(y.year)"
            case .gap(let a, let b): return "g\(a)-\(b)"
            }
        }
    }

    /// Years newest first; a run of years with no counted day is one line, not empty grids.
    private var rows: [Row] {
        var out: [Row] = []
        for (i, y) in days.years.enumerated() {
            if i > 0, days.years[i - 1].year - y.year > 1 {
                out.append(.gap(from: y.year + 1, to: days.years[i - 1].year - 1))
            }
            out.append(.year(y))
        }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
        List {
            Section {
                if days.scanned == 0 {
                    Text(limited ? "No photos picked for Nuke yet." : "No photos on this phone yet.")
                        .font(.title3.weight(.medium))
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(days.dayCount.formatted())
                            .font(.largeTitle.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text(PhotoDaysWords.headline(days))
                            .font(.title3.weight(.medium))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("photodays.total")
                    if let span = PhotoDaysWords.span(days.firstDay, days.lastDay) {
                        LabeledContent("Years") { Text(span).monospacedDigit() }
                    }
                    if let run = days.longestRun, run.days > 1 {
                        LabeledContent("Longest run") { Text(PhotoDaysWords.run(run)).monospacedDigit() }
                    }
                    if let busiest = days.busiestYear, days.years.count > 1 {
                        LabeledContent("Busiest year") { Text(PhotoDaysWords.busiest(busiest)).monospacedDigit() }
                    }
                    LabeledContent("Photos counted") { Text(PhotoDaysWords.photos(days)).monospacedDigit() }
                    if days.undated > 0 {
                        LabeledContent("No usable date") { Text(days.undated.formatted()).monospacedDigit() }
                    }
                }
            } footer: {
                Text([PhotoDaysWords.footer(days, firstRun: onContinue != nil), note].compactMap { $0 }
                    .joined(separator: " "))
            }

            if onContinue != nil, noteInList, let continueNote {
                Section {
                    Text(continueNote)
                        .font(.footnote)
                        .accessibilityIdentifier("photodays.continuenote")
                }
            }

            if let help = PhotoDaysWords.locationHelp(days) {
                Section {
                    Text(help)
                        .font(.footnote)
                        .accessibilityIdentifier("photodays.locationhelp")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }

            ForEach(rows) { row in
                switch row {
                case .year(let year):
                    Section {
                        PhotoDaysYearRow(year: year, steps: days.steps) { picked = PickedDay(day: $0) }
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                            .id(row.id)
                    } header: {
                        HStack {
                            Text(String(year.year))
                            Spacer()
                            Text(PhotoDaysWords.yearLine(year)).monospacedDigit()
                        }
                    }
                case .gap(let from, let to):
                    Section {
                        Text(PhotoDaysWords.gapLine(from: from, to: to))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        // The first run's way in stays on screen however many years there are.
        .safeAreaInset(edge: .bottom) {
            if let onContinue {
                VStack(alignment: .leading, spacing: 8) {
                    if !noteInList, let continueNote {
                        Text(continueNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("photodays.continuenote")
                    }
                    Button(action: onContinue) {
                        Text("Continue")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NukePrimaryButtonStyle())
                    .accessibilityIdentifier("photodays.continue")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
        .sheet(item: $picked) { p in
            PhotoDaySheet(days: days, day: p.day)
                .presentationDetents([.medium, .large])
        }
        #if DEBUG
        .task {
            // Screenshot loop (simctl has no tap or scroll CLI): NUKE_DEBUG_PHOTO_YEAR=yyyy scrolls to that year,
            // NUKE_DEBUG_PHOTO_DAY=yyyy-MM-dd opens that day's sheet.
            if let y = ProcessInfo.processInfo.environment["NUKE_DEBUG_PHOTO_YEAR"] {
                try? await Task.sleep(nanoseconds: 400_000_000)
                proxy.scrollTo("y\(y)", anchor: .top)
            }
            if let s = ProcessInfo.processInfo.environment["NUKE_DEBUG_PHOTO_DAY"], let d = BuildBarcode.epochDay(s),
               days.day(d) != nil {
                try? await Task.sleep(nanoseconds: 600_000_000)
                picked = PickedDay(day: d)
            }
        }
        #endif
        }
    }
}

/// One year of photographed days in the garage card's squares. A tap opens the nearest photographed day.
struct PhotoDaysYearRow: View {
    let year: PhotoDays.Year
    let steps: [Int]
    let open: (Int) -> Void

    @State private var width: CGFloat = 0
    /// VoiceOver's day, an index into year.days.
    @State private var focus: Int?

    var body: some View {
        let grid = YearSquares(jan1: year.jan1, count: year.length)
        var heat: [Int: Int] = [:]
        for d in year.days {
            if let square = grid.square(d.day) { heat[square] = DayHeat.heat(d.photos, steps: steps) }
        }
        let focused = focus.flatMap { year.days.indices.contains($0) ? year.days[$0] : nil }
        return DaySquares(columns: YearSquares.columns, rows: YearSquares.rows, first: grid.first,
                          count: year.length, heat: heat)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard let day = grid.day(at: tap.location, width: width),
                      let hit = YearSquares.nearest(day, in: year.days) else { return }
                open(hit)
            })
            .accessibilityElement()
            .accessibilityLabel("\(year.year): \(PhotoDaysWords.yearLine(year))")
            .accessibilityValue(focused.map { "\(PhotoDaysWords.date($0.day)), \(PhotoDaysWords.count($0.photos, "photo"))" } ?? "")
            .accessibilityHint("Swipe up or down to pick a day. Double-tap to see its photos.")
            .accessibilityAdjustableAction { direction in
                guard !year.days.isEmpty else { return }
                let last = year.days.count - 1
                let next = (focus ?? (direction == .increment ? -1 : last + 1)) + (direction == .increment ? 1 : -1)
                focus = min(max(next, 0), last)
            }
            .accessibilityAction {
                if let d = focused ?? year.days.last { open(d.day) }
            }
            .accessibilityIdentifier("photodays.year.\(year.year)")
    }
}

/// One photographed day: its photo spans (first to last photo, never hours) and its own photos from the library.
struct PhotoDaySheet: View {
    let days: PhotoDays
    let day: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = days.day(day)?.ids ?? []
        let stretches = days.stretches(on: day)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !stretches.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("First to last photo")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            ForEach(Array(stretches.enumerated()), id: \.offset) { _, s in
                                ViewThatFits(in: .horizontal) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(PhotoDaysWords.stretch(s)).monospacedDigit()
                                        Spacer(minLength: 12)
                                        Text(PhotoDaysWords.count(s.photos, "photo"))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(PhotoDaysWords.stretch(s)).monospacedDigit()
                                        Text(PhotoDaysWords.count(s.photos, "photo"))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    if stretches.contains(where: { $0.zone != nil }) {
                        Text("Times are estimated from where each photo was taken.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if stretches.count != 1 || stretches[0].photos != ids.count {
                        Text(PhotoDaysWords.count(ids.count, "photo"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    FloodGrid(assetIDs: ids)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle(PhotoDaysWords.dayTitle(day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// While the library's dates are read and folded.
struct PhotoDaysReading: View {
    var body: some View {
        List {
            HStack(spacing: 12) {
                ProgressView()
                Text("Reading photo dates on this phone…")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Profile → Photo days: the same view, from a fresh on-device read of the library's metadata and the sites
/// stored on this phone. Asks for Photos access only when opened; reads on the phone; starts no request, sync,
/// backfill or upload. Any send added here must first pass `await PhotoSharing.shared.allowsLibrary()`.
struct PhotoDaysScreen: View {
    /// The confirmed sites; nil reads SiteStore (never the upload gate's hardcoded fallback).
    var sites: [Site]? = nil

    private enum Load {
        case reading
        case off
        case loaded(PhotoDays, limited: Bool)
    }
    @State private var load: Load = .reading
    #if DEBUG
    @State private var locatedRead = 0
    @State private var accessRead = "reading"
    @State private var seededRead = 0
    #endif

    var body: some View {
        Group {
            switch load {
            case .reading:
                PhotoDaysReading()
            case .off:
                List {
                    Section {
                        LabeledContent("Photos") { Text("Off") }
                    } footer: {
                        Text("Photo days are read from your library on this phone. Nothing is sent.")
                    }
                    Section {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
            case .loaded(let days, let limited):
                PhotoDaysView(days: days, note: limited ? "Only the photos you picked for Nuke are counted." : nil, limited: limited)
            }
        }
        .navigationTitle("Photo days")
        .navigationBarTitleDisplayMode(.inline)
        .task { await read() }
        // The tabs re-read the Photos grant when this screen closes, not while it is up: a new grant inserts the Library
        // tab, and on iOS 26 that rebuild loads the Work tab's readers (measured: my_signature_queue,
        // get_unread_notification_count, my_identity_read and five more) behind the open screen.
        .onAppear { PhotoDaysPresence.isUp = true }
        .onDisappear {
            PhotoDaysPresence.isUp = false
            NotificationCenter.default.post(name: .photoAccessAnswered, object: nil)
        }
        #if DEBUG
        .onAppear { PhotoDaysWire.screenAppeared() }
        .onDisappear { PhotoDaysWire.screenDisappeared() }
        .background(PhotoDaysWire.LeavingMarker())  // window 1 ends when Back is tapped, before the screen below reloads
        .overlay(alignment: .topLeading) {
            if FixtureBackend.isActive {  // what the Photos grant was, and how many photos the no-send check compares against
                VStack {
                    Text(" ").font(.caption2).frame(width: 1, height: 1)
                        .accessibilityLabel(accessRead).accessibilityIdentifier("photodays.access")
                    Text(" ").font(.caption2).frame(width: 1, height: 1)
                        .accessibilityLabel("\(locatedRead)").accessibilityIdentifier("photodays.located")
                    Text(" ").font(.caption2).frame(width: 1, height: 1)
                        .accessibilityLabel("\(seededRead)").accessibilityIdentifier("photodays.seeded")
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(" ").font(.caption2).frame(width: 1, height: 1)
                            .accessibilityLabel("\(PhotoDaysWire.passed)").accessibilityIdentifier("photodays.passed")
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(" ").font(.caption2).frame(width: 1, height: 1)
                            .accessibilityLabel(PhotoDaysWire.passes).accessibilityIdentifier("photodays.passes")
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(" ").font(.caption2).frame(width: 1, height: 1)
                            .accessibilityLabel(PhotoDaysWire.bound).accessibilityIdentifier("photodays.passbound")
                    }
                }
                .allowsHitTesting(false)
            }
        }
        #endif
    }

    private func read() async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        #if DEBUG
        accessRead = switch status {
        case .authorized: "authorized"
        case .limited: "limited"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
        #endif
        guard status == .authorized || status == .limited else { load = .off; return }
        // Stored sites only: SiteStore.shared would pull server sites and geocode. Nothing here is sent.
        var read = await PhotoDaysReader.read(sites: sites ?? SiteStore.storedSites())
        #if DEBUG
        #if targetEnvironment(simulator)
        // Full access only: under limited access every seeded photo joins the selection, so it would never be enough.
        if status == .authorized {
            seededRead = await DebugPhotoDaysSeed.seedIfNeeded(located: read.facts.filter(\.located).count)
            if seededRead > 0 { read = await PhotoDaysReader.read(sites: sites ?? SiteStore.storedSites()) }
        }
        #endif
        locatedRead = PhotoDaysWire.screenRead(read.facts)
        #endif
        load = .loaded(read.days, limited: status == .limited)
    }
}

#if DEBUG && targetEnvironment(simulator)
/// NUKE_DEBUG_SEED_LOCATED=<n>: a UI test's library with fewer than n photos that have a time and a place gets synthetic
/// ones (a plain colour square, a made-up date and a place in Nevada), so the no-send check always has values to look
/// for, also on a CI runner with an empty library. It writes into the photo library, so it compiles only for the
/// simulator (a debug build on a phone cannot carry it) and runs only against the fixture backend, on full access.
/// Returns how many photos it added.
enum DebugPhotoDaysSeed {
    static func seedIfNeeded(located: Int) async -> Int {
        guard FixtureBackend.isActive,
              let wanted = ProcessInfo.processInfo.environment["NUKE_DEBUG_SEED_LOCATED"].flatMap(Int.init),
              located < wanted else { return 0 }
        let missing = wanted - located
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let start = Date(timeIntervalSince1970: 1_578_301_200)  // 2020-01-06 09:00 UTC
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for i in 0..<missing {
                    let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
                    request.creationDate = start.addingTimeInterval(Double(i) * 3 * 86_400 + Double(i % 9) * 420)
                    request.location = CLLocation(latitude: 36.1 + Double(i % 7) * 0.013, longitude: -115.2 - Double(i % 5) * 0.017)
                }
            }
            NSLog("NukeCapture DEBUG photo days: seeded %d located photos", missing)
            return missing
        } catch {
            NSLog("NukeCapture DEBUG photo days: seeding failed: %@", error.localizedDescription)
            return 0
        }
    }
}
#endif

extension Notification.Name {
    /// Photo days closed. It may have asked for Photos (on iOS 27 a full-access answer never changes scenePhase) or held
    /// back MainTabView's re-read on coming back (`PhotoDaysPresence`); MainTabView re-reads the grant now, so the
    /// Library tab and its album list follow it without a relaunch.
    static let photoAccessAnswered = Notification.Name("NukePhotoAccessAnswered")
}

/// Whether Photo days is on screen: MainTabView holds its grant re-read until it closes.
@MainActor enum PhotoDaysPresence {
    static var isUp = false
}
