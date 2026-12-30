// PhotoDays.swift — minute 1: a person's photographed days, folded on the phone from each photo's time and place.
//
// Source: PhotoKit metadata only (creationDate + location), read off the main thread. No image bytes, no network,
// no AI, nothing uploaded. The fold is pure (facts, confirmed sites, calendar, now → days) so it is unit-tested.
//
// What it counts, and nothing more:
//   • a photo day = a local calendar day with at least one counted photo;
//   • a stretch = photos with no gap over 90 minutes; its first and last photo are kept, never called hours worked;
//   • with confirmed sites, only photos inside a site's radius count (photos elsewhere are not shown as work);
//   • with no confirmed site, no located photo, or none at a site, every dated photo counts, labelled photo days.
// Dates before 2000 (1970 / 1981 camera defaults, scans) or more than a day ahead of now are set aside as undated.
// A located photo's day and clock are where it was taken (longitude's nearest hour); an unlocated one's are the phone's,
// or those of the zone the caller names for them.

import Foundation
import Photos
import SwiftUI

/// One asset's scan facts. Location is optional: a photo without GPS still has a day.
struct PhotoFact: Sendable, Equatable {
    let id: String
    let date: Date?
    let lat: Double?
    let lon: Double?

    /// A usable coordinate: present, in range, and not the 0,0 a camera writes when it has no fix.
    var located: Bool {
        guard let lat, let lon else { return false }
        return abs(lat) <= 90 && abs(lon) <= 180 && !(lat == 0 && lon == 0)
    }

    /// The clock where the photo was taken, estimated from its place. PhotoKit does not expose the capture zone, and
    /// the phone's zone today is wrong for a library shot elsewhere (a Las Vegas evening read on a phone set to
    /// Atlantic time lands on the next day). Inside the contiguous United States the longitude's hour picks the
    /// daylight-saving zone (Eastern, Central, Mountain, Pacific); elsewhere it is a fixed offset of that hour (the
    /// Caribbean keeps no daylight time). Arizona, zone edges (western Kansas is Central, not Mountain) and other
    /// countries' daylight time stay estimates. Nil without a location: those photos use the phone's calendar.
    var placeZoneKey: String? {
        guard located, let lat, let lon else { return nil }
        let hours = Int((lon / 15).rounded())
        if (24.4...49.5).contains(lat), (-125.0)...(-66.8) ~= lon, let id = Self.contiguousUS[hours] { return id }
        return "fixed:\(hours * 3600)"
    }

    private static let contiguousUS = [-4: "America/New_York", -5: "America/New_York", -6: "America/Chicago",
                                       -7: "America/Denver", -8: "America/Los_Angeles"]

    static func zone(_ key: String) -> TimeZone? {
        key.hasPrefix("fixed:") ? Int(key.dropFirst(6)).flatMap { TimeZone(secondsFromGMT: $0) } : TimeZone(identifier: key)
    }
}

struct PhotoDays: Sendable, Equatable {
    enum Basis: Sendable, Equatable {
        /// Only photos at confirmed sites count.
        case sites
        /// Every dated photo counts; the reason says why sites were not used.
        case time(TimeReason)
    }

    enum TimeReason: Sendable, Equatable {
        case noSites, noLocatedPhotos, noneAtSites
    }

    /// Photos with no gap longer than this, oldest first. Its span is first to last photo, nothing more.
    struct Stretch: Sendable, Equatable {
        let firstID: String
        let lastID: String
        let start: Date
        let end: Date
        let photos: Int
        /// Local epoch days of the first and last photo (a stretch can cross midnight).
        let firstDay: Int
        let lastDay: Int
        /// The first photo's place clock (PhotoFact.placeZoneKey), for printing its times; nil = the phone's zone.
        var zone: TimeZone? = nil
    }

    struct Day: Sendable, Equatable {
        /// Local calendar day as days since 1970-01-01 (BuildBarcode.epochDay of the local Y-M-D).
        let day: Int
        /// Counted photos that day, oldest first.
        let ids: [String]
        var photos: Int { ids.count }
    }

    struct Year: Sendable, Equatable {
        let year: Int
        /// Epoch day of January 1.
        let jan1: Int
        /// Days drawn: the whole year, or through today for the current one.
        let length: Int
        /// Photographed days, oldest first.
        let days: [Day]
    }

    struct Run: Sendable, Equatable {
        let days: Int
        let first: Int
        let last: Int
    }

    let basis: Basis
    /// Years with at least one counted day, newest first.
    let years: [Year]
    let stretches: [Stretch]
    /// One heat scale (DayHeat quartiles of photos per day) across every year.
    let steps: [Int]
    /// Every photo read, the counted ones, the ones with no usable date, and the located ones.
    let scanned: Int
    let counted: Int
    let undated: Int
    let located: Int
    let longestRun: Run?
    let busiestYear: (year: Int, days: Int)?

    var dayCount: Int { years.reduce(0) { $0 + $1.days.count } }
    var firstDay: Int? { years.last?.days.first?.day }
    var lastDay: Int? { years.first?.days.last?.day }

    static func == (a: PhotoDays, b: PhotoDays) -> Bool {
        a.basis == b.basis && a.years == b.years && a.stretches == b.stretches && a.steps == b.steps
            && a.scanned == b.scanned && a.counted == b.counted && a.undated == b.undated && a.located == b.located
            && a.longestRun == b.longestRun && a.busiestYear?.year == b.busiestYear?.year
            && a.busiestYear?.days == b.busiestYear?.days
    }

    static let gap: TimeInterval = 90 * 60

    /// The day's stretches: every stretch that touches it.
    func stretches(on day: Int) -> [Stretch] {
        stretches.filter { $0.firstDay <= day && $0.lastDay >= day }
    }

    func day(_ epochDay: Int) -> Day? {
        for y in years where epochDay >= y.jan1 && epochDay < y.jan1 + y.length {
            return y.days.first { $0.day == epochDay }
        }
        return nil
    }

    // MARK: The fold

    /// Earliest date taken as real: 2000-01-01 in the given calendar. Earlier dates are camera defaults or scans.
    static func floor(_ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 946_684_800)
    }

    static func fold(_ facts: [PhotoFact], sites: [Site], unplaced: TimeZone? = nil, calendar: Calendar = .current,
                     now: Date = Date()) -> PhotoDays {
        let earliest = floor(calendar)
        let latest = now.addingTimeInterval(86_400)
        var dated: [(fact: PhotoFact, date: Date)] = []
        dated.reserveCapacity(facts.count)
        var undated = 0
        var located = 0
        for f in facts {
            if f.located { located += 1 }
            guard let d = f.date, d >= earliest, d <= latest else { undated += 1; continue }
            dated.append((f, d))
        }

        func atSite(_ f: PhotoFact) -> Bool {
            guard f.located, let lat = f.lat, let lon = f.lon else { return false }
            return sites.contains {
                Geo.distanceMeters(lat1: lat, lon1: lon, lat2: $0.latitude, lon2: $0.longitude) <= $0.radiusMeters
            }
        }

        let basis: Basis
        var counted: [(fact: PhotoFact, date: Date)]
        if located == 0 {
            basis = .time(.noLocatedPhotos)
            counted = dated
        } else if sites.isEmpty {
            basis = .time(.noSites)
            counted = dated
        } else {
            let at = dated.filter { atSite($0.fact) }
            if at.isEmpty {
                basis = .time(.noneAtSites)
                counted = dated
            } else {
                basis = .sites
                counted = at
            }
        }
        counted.sort { $0.date != $1.date ? $0.date < $1.date : $0.fact.id < $1.fact.id }

        // Days and stretches in one pass, oldest first.
        var dayKeys: [Int] = []
        var dayIDs: [Int: [String]] = [:]
        var yearOf: [Int: Int] = [:]
        var stretches: [Stretch] = []
        var open: (firstID: String, lastID: String, start: Date, end: Date, photos: Int, firstDay: Int, lastDay: Int,
                   zone: TimeZone?)?
        var zones: [String: TimeZone] = [:]
        for (fact, date) in counted {
            // A located photo's day is the day where it was taken; an unlocated one's is the phone's, or the caller's.
            var zone = unplaced
            if let key = fact.placeZoneKey {
                zone = zones[key] ?? PhotoFact.zone(key)
                zones[key] = zone
            }
            let c: DateComponents
            if let zone {
                c = calendar.dateComponents(in: zone, from: date)
            } else {
                c = calendar.dateComponents([.year, .month, .day], from: date)
            }
            guard let y = c.year, let m = c.month, let d = c.day else { continue }
            let key = BuildBarcode.epochDay(year: y, month: m, day: d)
            if dayIDs[key] == nil { dayKeys.append(key); yearOf[key] = y }
            dayIDs[key, default: []].append(fact.id)

            if let o = open, date.timeIntervalSince(o.end) <= gap {
                open = (o.firstID, fact.id, o.start, date, o.photos + 1, o.firstDay, key, o.zone)
            } else {
                if let o = open {
                    stretches.append(Stretch(firstID: o.firstID, lastID: o.lastID, start: o.start, end: o.end,
                                             photos: o.photos, firstDay: o.firstDay, lastDay: o.lastDay, zone: o.zone))
                }
                open = (fact.id, fact.id, date, date, 1, key, key, zone)
            }
        }
        if let o = open {
            stretches.append(Stretch(firstID: o.firstID, lastID: o.lastID, start: o.start, end: o.end,
                                     photos: o.photos, firstDay: o.firstDay, lastDay: o.lastDay, zone: o.zone))
        }

        // Years, newest first; each year's days oldest first.
        let nowC = calendar.dateComponents([.year, .month, .day], from: now)
        let today = BuildBarcode.epochDay(year: nowC.year ?? 2000, month: nowC.month ?? 1, day: nowC.day ?? 1)
        var byYear: [Int: [Day]] = [:]
        for key in dayKeys {
            byYear[yearOf[key] ?? 0, default: []].append(Day(day: key, ids: dayIDs[key] ?? []))
        }
        let years = byYear.keys.sorted(by: >).map { y -> Year in
            let jan1 = BuildBarcode.epochDay(year: y, month: 1, day: 1)
            let full = BuildBarcode.epochDay(year: y + 1, month: 1, day: 1) - jan1
            // A photo within the day of slack ahead of now still gets its square.
            let lastDrawn = max(today, byYear[y]?.last?.day ?? today)
            return Year(year: y, jan1: jan1, length: max(1, min(full, lastDrawn - jan1 + 1)), days: byYear[y] ?? [])
        }

        // Longest run of consecutive photographed days.
        var best: Run?
        var runStart: Int?
        var prev: Int?
        for key in dayKeys {
            if let p = prev, key == p + 1 {
                // continues
            } else {
                runStart = key
            }
            prev = key
            let run = Run(days: key - (runStart ?? key) + 1, first: runStart ?? key, last: key)
            if best == nil || run.days > best!.days { best = run }
        }

        // Busiest year: most photographed days; a tie goes to the later year.
        let busiest = years.max { a, b in a.days.count != b.days.count ? a.days.count < b.days.count : a.year < b.year }

        return PhotoDays(
            basis: basis, years: years, stretches: stretches,
            steps: DayHeat.steps(dayKeys.map { dayIDs[$0]?.count ?? 0 }),
            scanned: facts.count, counted: counted.count, undated: undated, located: located,
            longestRun: best, busiestYear: busiest.map { ($0.year, $0.days.count) })
    }
}

// MARK: A year's squares

/// One calendar year in the garage card's square: Monday-first week columns, January 1 in its weekday row.
/// 54 columns on every row, so one size fits every year (a leap year that starts on a Sunday, like 2012, needs 54).
struct YearSquares: Equatable {
    static let columns = 54
    static let rows = 7
    let jan1: Int
    let count: Int

    /// January 1's row: 0 = Monday … 6 = Sunday.
    var first: Int { GarageAxis.weekday(jan1) }

    func square(_ day: Int) -> Int? {
        day >= jan1 && day < jan1 + count ? day - jan1 + first : nil
    }

    /// The day under a point in the drawn grid (DaySquares' unit), or nil outside the year.
    func day(at point: CGPoint, width: CGFloat) -> Int? {
        let unit = width / (CGFloat(Self.columns) - 0.16)
        guard unit > 0, point.x >= 0, point.y >= 0 else { return nil }
        let column = Int((point.x / unit).rounded(.down))
        let row = Int((point.y / unit).rounded(.down))
        guard (0..<Self.columns).contains(column), (0..<Self.rows).contains(row) else { return nil }
        let day = jan1 + column * Self.rows + row - first
        return day >= jan1 && day < jan1 + count ? day : nil
    }

    /// The photographed day nearest a tapped day, within three days either side (a square is a few points wide).
    static func nearest(_ day: Int, in days: [PhotoDays.Day]) -> Int? {
        days.map(\.day).filter { abs($0 - day) <= 3 }.min { abs($0 - day) < abs($1 - day) }
    }
}

// MARK: Words

/// Every word the screen says. Plain, few, and never work-claims: no hours, jobs, employers or cars.
enum PhotoDaysWords {
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n.formatted()) \(n == 1 ? one : (many ?? one + "s"))"
    }

    static func headline(_ days: PhotoDays) -> String {
        switch days.basis {
        case .sites: return days.dayCount == 1 ? "day at your sites" : "days at your sites"
        case .time: return days.dayCount == 1 ? "photo day" : "photo days"
        }
    }

    /// Under the counts. The first run says no photo has gone up yet (confirmed sites have); Profile says this
    /// screen sends nothing (site photos may have synced before, so "nothing was uploaded" would be false there).
    /// No-site wording never mentions sites: a person who was never asked about one just sees photo days.
    static func footer(_ days: PhotoDays, firstRun: Bool) -> String {
        let base = "Read on this phone from each photo's date and place. "
            + (firstRun ? "No photos have been uploaded yet." : "This screen sends nothing.")
        switch days.basis {
        case .sites: return base + " Only photos at the sites you confirmed count."
        case .time(.noSites): return base
        case .time(.noLocatedPhotos):
            // With nothing read there are no photos to lack a location (an empty phone, or limited access with none picked).
            return days.scanned == 0 ? base : base + " Your photos have no location, so days are by date only."
        case .time(.noneAtSites): return base + " None of your photos fall inside your sites, so every dated photo counts."
        }
    }

    /// How to give new photos a place, when none has one (first run and Profile).
    static func locationHelp(_ days: PhotoDays) -> String? {
        guard days.scanned > 0, days.basis == .time(.noLocatedPhotos) else { return nil }
        return "To record where new photos are taken: Settings › Privacy & Security › Location Services › Camera › While Using."
    }

    /// Beside the first run's Continue, which calls finishIgnition(): it marks the first run done, sets the sync
    /// watermark at the scan, and hands the confirmed sites' photos to the backfill. From then on SyncEngine.sync()
    /// lands every new photo: its time, and either the photo (at a site, which with no confirmed site is the
    /// Config.shopLocations fallback, or when the on-device check sees a vehicle) or its place to about a kilometre.
    /// The off switch is CaptureSections' "Uploads" toggle (SyncEngine.setPaused stops sync and backfill), reached
    /// from the Work tab's Capture row (WorkConsoleView).
    static func continueNote(sitesConfirmed: Bool) -> String {
        (sitesConfirmed
            ? "Continue uploads the photos from these sites. New photos then send their date and rough place, "
                + "and the photo itself when taken at a site or showing a vehicle. "
            : "Continue turns on sync: new photos send their date and rough place, and the photo itself when it "
                + "shows a vehicle or was taken at a shop listed in the app. ")
            + "Turn it off in Photos › Capture and sync › Uploads."
    }

    static func yearLine(_ year: PhotoDays.Year) -> String { count(year.days.count, "day") }

    static func gapLine(from: Int, to: Int) -> String {
        from == to ? "\(from): none" : "\(from)–\(to): none"
    }

    static func span(_ first: Int?, _ last: Int?) -> String? {
        guard let first, let last else { return nil }
        let a = year(first), b = year(last)
        return a == b ? "\(a)" : "\(a)–\(b)"
    }

    static func run(_ run: PhotoDays.Run) -> String {
        run.days == 1 ? "1 day · \(date(run.first))" : "\(count(run.days, "day")) · \(range(run.first, run.last))"
    }

    /// "Mar 3 – 11, 2021": one date range in the locale's own form.
    static func range(_ first: Int, _ last: Int) -> String {
        let f = DateIntervalFormatter()
        f.calendar = utc
        f.timeZone = utc.timeZone
        f.locale = Locale.current
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: dayDate(first), to: dayDate(last))
    }

    static func busiest(_ b: (year: Int, days: Int)) -> String { "\(b.year) · \(count(b.days, "day"))" }

    static func photos(_ days: PhotoDays) -> String {
        "\(days.counted.formatted()) of \(days.scanned.formatted())"
    }

    /// A stretch is its first and last photo time, never a duration of work.
    static func stretch(_ s: PhotoDays.Stretch, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = s.zone ?? calendar.timeZone
        f.locale = Locale.current
        f.dateStyle = s.firstDay == s.lastDay ? .none : .short
        f.timeStyle = .short
        return s.photos == 1 ? f.string(from: s.start) : "\(f.string(from: s.start)) – \(f.string(from: s.end))"
    }

    // Epoch days are local calendar days; print them as calendar dates with no time zone shift.
    private static var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func dayDate(_ epochDay: Int) -> Date { Date(timeIntervalSince1970: Double(epochDay) * 86_400) }

    static func date(_ epochDay: Int) -> String {
        let f = DateFormatter()
        f.calendar = utc
        f.timeZone = utc.timeZone
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        return f.string(from: dayDate(epochDay))
    }

    static func dayTitle(_ epochDay: Int) -> String {
        let f = DateFormatter()
        f.calendar = utc
        f.timeZone = utc.timeZone
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("EEEMMMdyyyy")
        return f.string(from: dayDate(epochDay))
    }

    static func year(_ epochDay: Int) -> Int { utc.component(.year, from: dayDate(epochDay)) }
}

// MARK: Reading the library

/// The PhotoKit read: every image asset's id, creationDate and location, newest first. Synchronous and
/// nonisolated: call it from a detached task so a 50,000-photo library never blocks the main thread.
enum PhotoDaysReader {
    static func readLibrary(screenshots: Bool = true) -> [PhotoFact] {
        let options = PHFetchOptions()
        options.predicate = screenshots
            ? NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            : NSPredicate(format: "mediaType == %d AND NOT ((mediaSubtypes & %d) != 0)", PHAssetMediaType.image.rawValue,
                          PHAssetMediaSubtype.photoScreenshot.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetch = PHAsset.fetchAssets(with: options)
        var out: [PhotoFact] = []
        out.reserveCapacity(fetch.count)
        fetch.enumerateObjects { asset, _, _ in
            let c = asset.location?.coordinate
            out.append(PhotoFact(id: asset.localIdentifier, date: asset.creationDate, lat: c?.latitude, lon: c?.longitude))
        }
        return out
    }

    /// Read and fold off the main thread.
    static func load(sites: [Site], screenshots: Bool = true, unplaced: TimeZone? = nil, calendar: Calendar = .current,
                     now: Date = Date()) async -> PhotoDays {
        await read(sites: sites, screenshots: screenshots, unplaced: unplaced, calendar: calendar, now: now).days
    }

    /// The facts read and their fold, off the main thread.
    static func read(sites: [Site], screenshots: Bool = true, unplaced: TimeZone? = nil, calendar: Calendar = .current,
                     now: Date = Date()) async -> (facts: [PhotoFact], days: PhotoDays) {
        await Task.detached(priority: .userInitiated) {
            let facts = readLibrary(screenshots: screenshots)
            return (facts, PhotoDays.fold(facts, sites: sites, unplaced: unplaced, calendar: calendar, now: now))
        }.value
    }
}
