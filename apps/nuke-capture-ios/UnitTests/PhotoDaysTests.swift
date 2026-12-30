// PhotoDaysTests.swift — the minute-1 fold over scan facts (PhotoDays.swift). Synthetic fixtures only:
// made-up ids, round-number coordinates in the ocean-free middle of nowhere, dates chosen for the rule under test.

import XCTest
@testable import NukeCapture

final class PhotoDaysTests: XCTestCase {
    /// A local calendar that is not UTC, so day bucketing is tested against the device's zone.
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Denver")!
        return c
    }()
    private lazy var now = at(2026, 12, 17, 12, 0)

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let site = Site(name: "SITE 01", latitude: 40.0, longitude: -100.0, radiusMeters: 100)

    private func fact(_ id: String, _ date: Date?, atSite: Bool? = true) -> PhotoFact {
        switch atSite {
        case true?: return PhotoFact(id: id, date: date, lat: 40.0002, lon: -100.0002)
        case false?: return PhotoFact(id: id, date: date, lat: 41.0, lon: -101.0)
        case nil: return PhotoFact(id: id, date: date, lat: nil, lon: nil)
        }
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Int { BuildBarcode.epochDay(year: y, month: m, day: d) }

    // MARK: Edges

    func testEmptyLibrary() {
        let r = PhotoDays.fold([], sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.scanned, 0)
        XCTAssertEqual(r.dayCount, 0)
        XCTAssertTrue(r.years.isEmpty)
        XCTAssertTrue(r.stretches.isEmpty)
        XCTAssertNil(r.longestRun)
        XCTAssertNil(r.busiestYear)
        XCTAssertEqual(r.basis, .time(.noLocatedPhotos))
    }

    func testOnePhoto() {
        let r = PhotoDays.fold([fact("a", at(2024, 5, 6))], sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.basis, .sites)
        XCTAssertEqual(r.dayCount, 1)
        XCTAssertEqual(r.stretches, [PhotoDays.Stretch(firstID: "a", lastID: "a", start: at(2024, 5, 6), end: at(2024, 5, 6),
                                                       photos: 1, firstDay: day(2024, 5, 6), lastDay: day(2024, 5, 6),
                                                       zone: TimeZone(identifier: "America/Denver"))])
        XCTAssertEqual(r.longestRun, PhotoDays.Run(days: 1, first: day(2024, 5, 6), last: day(2024, 5, 6)))
        XCTAssertEqual(r.busiestYear?.year, 2024)
        XCTAssertEqual(r.years.map(\.year), [2024])
        XCTAssertEqual(r.years[0].length, 366, "2024 is a leap year and fully past")
    }

    func testBadDatesAreSetAsideAsUndated() {
        let facts = [
            fact("nil", nil),
            fact("epoch", Date(timeIntervalSince1970: 0)),
            fact("1981", at(1981, 6, 1)),
            fact("1999", at(1999, 12, 31, 12)),
            fact("future", now.addingTimeInterval(3 * 86_400)),
            fact("ok", at(2020, 1, 2)),
        ]
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.undated, 5)
        XCTAssertEqual(r.counted, 1)
        XCTAssertEqual(r.years.map(\.year), [2020])
    }

    func testZeroZeroIsNotALocation() {
        XCTAssertFalse(PhotoFact(id: "z", date: now, lat: 0, lon: 0).located)
        XCTAssertFalse(PhotoFact(id: "n", date: now, lat: nil, lon: 5).located)
        XCTAssertFalse(PhotoFact(id: "r", date: now, lat: 91, lon: 5).located)
        XCTAssertTrue(PhotoFact(id: "ok", date: now, lat: 0, lon: 5).located)
    }

    // MARK: Stretches and days

    func testNinetyMinuteGapStartsANewStretch() {
        let facts = [
            fact("p1", at(2025, 3, 3, 8, 0)),
            fact("p2", at(2025, 3, 3, 9, 30)),   // exactly 90 min: same stretch
            fact("p3", at(2025, 3, 3, 11, 1)),   // 91 min: new stretch
            fact("p4", at(2025, 3, 3, 11, 20)),
        ]
        let r = PhotoDays.fold(facts.shuffled(), sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.stretches.count, 2)
        XCTAssertEqual(r.stretches[0].firstID, "p1")
        XCTAssertEqual(r.stretches[0].lastID, "p2")
        XCTAssertEqual(r.stretches[0].photos, 2)
        XCTAssertEqual(r.stretches[1].firstID, "p3")
        XCTAssertEqual(r.stretches[1].lastID, "p4")
        XCTAssertEqual(r.dayCount, 1)
        XCTAssertEqual(r.day(day(2025, 3, 3))?.ids, ["p1", "p2", "p3", "p4"])
    }

    func testUnlocatedPhotosUseThePhonesCalendarDay() {
        // 23:30 in Denver is the next day in UTC; with no location it belongs to the phone's local day.
        let r = PhotoDays.fold([fact("late", at(2025, 7, 4, 23, 30), atSite: nil)], sites: [], calendar: cal, now: now)
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2025, 7, 4)])
    }

    func testLocatedPhotosUseTheClockWhereTheyWereTaken() {
        // A phone now on Atlantic time reading a Las Vegas library: 21:30 Pacific is 01:30 the next day in AST.
        var atlantic = Calendar(identifier: .gregorian)
        atlantic.timeZone = TimeZone(identifier: "America/St_Barthelemy")!
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let evening = pacific.date(from: DateComponents(year: 2024, month: 1, day: 10, hour: 21, minute: 30))!
        let shop = Site(name: "SITE 01", latitude: 36.17, longitude: -115.14, radiusMeters: 100)
        let located = PhotoFact(id: "v", date: evening, lat: 36.1701, lon: -115.1401)
        let r = PhotoDays.fold([located], sites: [shop], calendar: atlantic, now: now)
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2024, 1, 10)])
        XCTAssertEqual(r.stretches[0].zone?.identifier, "America/Los_Angeles")
        XCTAssertTrue(PhotoDaysWords.stretch(r.stretches[0], calendar: atlantic).contains("9:30"),
                      PhotoDaysWords.stretch(r.stretches[0], calendar: atlantic))
        // The same instant with no location is the phone's day: the 11th in Atlantic time.
        let unlocated = PhotoDays.fold([PhotoFact(id: "u", date: evening, lat: nil, lon: nil)], sites: [], calendar: atlantic, now: now)
        XCTAssertEqual(unlocated.years[0].days.map(\.day), [day(2024, 1, 11)])
        // Unless the caller knows where they were taken.
        let known = PhotoDays.fold([PhotoFact(id: "u", date: evening, lat: nil, lon: nil)], sites: [], unplaced: pacific.timeZone,
                                   calendar: atlantic, now: now)
        XCTAssertEqual(known.years[0].days.map(\.day), [day(2024, 1, 10)])
        XCTAssertTrue(PhotoDaysWords.stretch(known.stretches[0], calendar: atlantic).contains("9:30"))
    }

    func testStretchAcrossMidnightShowsOnBothDays() {
        let facts = [fact("a", at(2025, 7, 4, 23, 30), atSite: nil), fact("b", at(2025, 7, 5, 0, 40), atSite: nil)]
        let r = PhotoDays.fold(facts, sites: [], calendar: cal, now: now)
        XCTAssertEqual(r.stretches.count, 1)
        XCTAssertEqual(r.dayCount, 2)
        XCTAssertEqual(r.stretches(on: day(2025, 7, 4)).count, 1)
        XCTAssertEqual(r.stretches(on: day(2025, 7, 5)).count, 1)
        XCTAssertEqual(r.stretches(on: day(2025, 7, 6)).count, 0)
    }

    // MARK: Sites decide what counts

    func testOnlyConfirmedSitePhotosCount() {
        let facts = [fact("s1", at(2024, 1, 2)), fact("s2", at(2024, 1, 3)),
                     fact("away", at(2024, 1, 4), atSite: false), fact("nogps", at(2024, 1, 5), atSite: nil)]
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.basis, .sites)
        XCTAssertEqual(r.counted, 2)
        XCTAssertEqual(r.located, 3)
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2024, 1, 2), day(2024, 1, 3)])
        XCTAssertFalse(r.years.flatMap(\.days).flatMap(\.ids).contains("away"))
    }

    func testNoSitesCountsEveryDatedPhotoByTime() {
        let facts = [fact("s1", at(2024, 1, 2)), fact("away", at(2024, 1, 4), atSite: false),
                     fact("nogps", at(2024, 1, 5), atSite: nil)]
        let r = PhotoDays.fold(facts, sites: [], calendar: cal, now: now)
        XCTAssertEqual(r.basis, .time(.noSites))
        XCTAssertEqual(r.dayCount, 3)
    }

    func testNoLocatedPhotosFallsBackToTime() {
        let facts = [fact("a", at(2024, 1, 2), atSite: nil), fact("b", at(2024, 2, 2), atSite: nil)]
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.basis, .time(.noLocatedPhotos))
        XCTAssertEqual(r.dayCount, 2)
    }

    func testNoneAtSitesFallsBackToTime() {
        let facts = [fact("a", at(2024, 1, 2), atSite: false), fact("b", at(2024, 2, 2), atSite: nil)]
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.basis, .time(.noneAtSites))
        XCTAssertEqual(r.dayCount, 2)
    }

    // MARK: Runs and years

    func testLongestRunAndBusiestYear() {
        var facts: [PhotoFact] = []
        for d in 3...11 { facts.append(fact("r\(d)", at(2021, 3, d))) }        // 9-day run in 2021
        for d in [1, 3, 5, 7, 9, 11, 13, 15, 17] { facts.append(fact("y\(d)", at(2023, 6, d))) } // 9 days, no run
        facts.append(fact("lone", at(2019, 8, 8)))
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.longestRun, PhotoDays.Run(days: 9, first: day(2021, 3, 3), last: day(2021, 3, 11)))
        XCTAssertEqual(r.busiestYear?.year, 2023, "a tie in days goes to the later year")
        XCTAssertEqual(r.busiestYear?.days, 9)
        XCTAssertEqual(r.years.map(\.year), [2023, 2021, 2019], "newest first, empty years skipped")
        XCTAssertEqual(r.firstDay, day(2019, 8, 8))
        XCTAssertEqual(r.lastDay, day(2023, 6, 17))
    }

    func testCurrentYearIsDrawnThroughToday() {
        let r = PhotoDays.fold([fact("a", at(2026, 2, 1))], sites: [site], calendar: cal, now: now)
        XCTAssertEqual(r.years[0].length, day(2026, 12, 17) - day(2026, 1, 1) + 1)
    }

    func testOneHeatScaleAcrossYears() {
        var facts: [PhotoFact] = []
        for i in 0..<10 { facts.append(fact("big\(i)", at(2022, 4, 4, 8, i))) }
        facts.append(fact("small", at(2024, 4, 4)))
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        let big = r.day(day(2022, 4, 4))!.photos, small = r.day(day(2024, 4, 4))!.photos
        XCTAssertGreaterThan(DayHeat.heat(big, steps: r.steps), DayHeat.heat(small, steps: r.steps))
    }

    func testFiftyThousandPhotosFoldOffTheMainThreadInTime() {
        var facts: [PhotoFact] = []
        facts.reserveCapacity(60_000)
        let start = at(2017, 1, 1, 7)
        for i in 0..<60_000 {
            let date = start.addingTimeInterval(Double(i) * 3_100)   // ~52 minutes apart, about 5.9 years
            facts.append(i % 4 == 0 ? fact("n\(i)", date, atSite: nil) : fact("s\(i)", date))
        }
        let t0 = Date()
        let r = PhotoDays.fold(facts, sites: [site], calendar: cal, now: now)
        let elapsed = Date().timeIntervalSince(t0)
        XCTAssertEqual(r.scanned, 60_000)
        XCTAssertEqual(r.counted, 45_000)
        XCTAssertEqual(r.located, 45_000)
        XCTAssertGreaterThan(r.dayCount, 2_000)
        XCTAssertLessThan(elapsed, 10, "fold took \(elapsed)s")
    }

    // MARK: Squares

    func testYearSquaresFitALeapYearStartingSunday() {
        // 2012-01-01 was a Sunday and 2012 a leap year: Dec 31 lands in the 54th column.
        let g = YearSquares(jan1: day(2012, 1, 1), count: 366)
        XCTAssertEqual(g.first, 6)
        XCTAssertEqual(g.square(day(2012, 12, 31)), 6 + 365)
        XCTAssertEqual((6 + 365) / YearSquares.rows, YearSquares.columns - 1)
        XCTAssertNil(g.square(day(2013, 1, 1)))
        XCTAssertNil(g.square(day(2011, 12, 31)))
    }

    func testTapMapsBackToTheDay() {
        let g = YearSquares(jan1: day(2025, 1, 1), count: 365)   // 2025-01-01 was a Wednesday
        XCTAssertEqual(g.first, 2)
        let width: CGFloat = 360
        let unit = width / (CGFloat(YearSquares.columns) - 0.16)
        for d in [day(2025, 1, 1), day(2025, 3, 17), day(2025, 12, 31)] {
            let sq = g.square(d)!
            let p = CGPoint(x: (CGFloat(sq / 7) + 0.4) * unit, y: (CGFloat(sq % 7) + 0.4) * unit)
            XCTAssertEqual(g.day(at: p, width: width), d)
        }
        // Monday and Tuesday before Jan 1 are blank, not days.
        XCTAssertNil(g.day(at: CGPoint(x: 0.4 * unit, y: 0.4 * unit), width: width))
        XCTAssertNil(g.day(at: CGPoint(x: -1, y: 1), width: width))
    }

    func testNearestPhotographedDay() {
        let days = [PhotoDays.Day(day: 100, ids: ["a"]), PhotoDays.Day(day: 110, ids: ["b"])]
        XCTAssertEqual(YearSquares.nearest(102, in: days), 100)
        XCTAssertEqual(YearSquares.nearest(108, in: days), 110)
        XCTAssertNil(YearSquares.nearest(105, in: days))
    }

    // MARK: Words

    func testWordsNeverClaimWork() {
        let banned = ["hour", "work", "job", "shift", "employer", "labor", "wage", "paid", "car", "vehicle"]
        var facts: [PhotoFact] = []
        for d in 1...5 { facts.append(fact("a\(d)", at(2021, 3, d, 8))); facts.append(fact("b\(d)", at(2021, 3, d, 16))) }
        facts.append(fact("x", at(2010, 3, 1), atSite: false))
        let results = [
            PhotoDays.fold(facts, sites: [site], calendar: cal, now: now),
            PhotoDays.fold(facts, sites: [], calendar: cal, now: now),
            PhotoDays.fold(facts.map { PhotoFact(id: $0.id, date: $0.date, lat: nil, lon: nil) }, sites: [site], calendar: cal, now: now),
            PhotoDays.fold([fact("x", at(2010, 3, 1), atSite: false)], sites: [site], calendar: cal, now: now),
        ]
        var lines: [String] = []
        for r in results {
            lines += [PhotoDaysWords.headline(r), PhotoDaysWords.footer(r, firstRun: true),
                      PhotoDaysWords.footer(r, firstRun: false), PhotoDaysWords.photos(r)]
            if let help = PhotoDaysWords.locationHelp(r) { lines.append(help) }
            lines += r.years.map(PhotoDaysWords.yearLine)
            lines += r.stretches.map { PhotoDaysWords.stretch($0, calendar: cal) }
            if let run = r.longestRun { lines.append(PhotoDaysWords.run(run)) }
            if let b = r.busiestYear { lines.append(PhotoDaysWords.busiest(b)) }
            if let s = PhotoDaysWords.span(r.firstDay, r.lastDay) { lines.append(s) }
        }
        lines.append(PhotoDaysWords.gapLine(from: 2011, to: 2020))
        for line in lines {
            for word in banned {
                XCTAssertFalse(line.lowercased().contains(word), "\"\(line)\" says \(word)")
            }
        }
        XCTAssertEqual(PhotoDaysWords.headline(results[0]), "days at your sites")
        XCTAssertEqual(PhotoDaysWords.headline(results[1]), "photo days")
    }

    // MARK: Place clocks

    private let vegas = (lat: 36.1701, lon: -115.1401)
    private var pacific: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }
    private var atlantic: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/St_Barthelemy")!
        return c
    }

    private func vegasFold(_ comps: [DateComponents]) -> PhotoDays {
        let facts = comps.enumerated().map { i, c in
            PhotoFact(id: "v\(i)", date: pacific.date(from: c)!, lat: vegas.lat, lon: vegas.lon)
        }
        return PhotoDays.fold(facts, sites: [], calendar: atlantic, now: now)
    }

    func testLasVegasInJulyKeepsDaylightTime() {
        let r = vegasFold([DateComponents(year: 2025, month: 7, day: 4, hour: 21, minute: 30)])
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2025, 7, 4)])
        let words = PhotoDaysWords.stretch(r.stretches[0], calendar: atlantic)
        XCTAssertTrue(words.contains("9:30"), words)
    }

    func testLasVegasInJanuaryIsPacificStandard() {
        let r = vegasFold([DateComponents(year: 2025, month: 1, day: 10, hour: 21, minute: 30)])
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2025, 1, 10)])
        let words = PhotoDaysWords.stretch(r.stretches[0], calendar: atlantic)
        XCTAssertTrue(words.contains("9:30"), words)
    }

    func testLasVegasJustBeforeAndAfterMidnightInJuly() {
        // A fixed Pacific-standard offset would put 00:20 PDT on the 4th; daylight time keeps it on the 5th.
        let r = vegasFold([DateComponents(year: 2025, month: 7, day: 4, hour: 23, minute: 50),
                           DateComponents(year: 2025, month: 7, day: 5, hour: 0, minute: 20)])
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2025, 7, 4), day(2025, 7, 5)])
        XCTAssertEqual(r.stretches.count, 1)
        XCTAssertEqual(r.stretches(on: day(2025, 7, 5)).count, 1)
    }

    func testStBarthIsAFixedAtlanticClock() {
        // 21:30 in St Barth (no daylight time), read on a phone set to Denver: still the 4th, printed 9:30 PM.
        let taken = atlantic.date(from: DateComponents(year: 2025, month: 7, day: 4, hour: 21, minute: 30))!
        let r = PhotoDays.fold([PhotoFact(id: "sb", date: taken, lat: 17.8962, lon: -62.8498)], sites: [], calendar: cal, now: now)
        XCTAssertEqual(r.years[0].days.map(\.day), [day(2025, 7, 4)])
        XCTAssertEqual(r.stretches[0].zone?.secondsFromGMT(for: taken), -4 * 3600)
        let words = PhotoDaysWords.stretch(r.stretches[0], calendar: cal)
        XCTAssertTrue(words.contains("9:30"), words)
    }

    // MARK: First run and Profile words

    func testNoSiteWordsNeverMentionSites() {
        let r = PhotoDays.fold([fact("a", at(2024, 1, 2), atSite: false)], sites: [], calendar: cal, now: now)
        XCTAssertEqual(r.basis, .time(.noSites))
        for line in [PhotoDaysWords.headline(r), PhotoDaysWords.footer(r, firstRun: true), PhotoDaysWords.footer(r, firstRun: false)] {
            XCTAssertFalse(line.lowercased().contains("site"), line)
        }
    }

    func testProfileNeverClaimsNothingWasUploaded() {
        let r = PhotoDays.fold([fact("a", at(2024, 1, 2))], sites: [site], calendar: cal, now: now)
        XCTAssertTrue(PhotoDaysWords.footer(r, firstRun: false).contains("This screen sends nothing."))
        XCTAssertFalse(PhotoDaysWords.footer(r, firstRun: false).lowercased().contains("uploaded"))
        XCTAssertTrue(PhotoDaysWords.footer(r, firstRun: true).contains("No photos have been uploaded yet."))
    }

    func testLocationHelpWhenNoPhotoHasAPlaceWithOrWithoutSites() {
        let unlocated = [fact("a", at(2024, 1, 2), atSite: nil)]
        for sites in [[site], []] {
            let r = PhotoDays.fold(unlocated, sites: sites, calendar: cal, now: now)
            XCTAssertEqual(r.basis, .time(.noLocatedPhotos))
            XCTAssertNotNil(PhotoDaysWords.locationHelp(r))
        }
        XCTAssertNil(PhotoDaysWords.locationHelp(PhotoDays.fold([fact("a", at(2024, 1, 2))], sites: [site], calendar: cal, now: now)))
        XCTAssertNil(PhotoDaysWords.locationHelp(PhotoDays.fold([], sites: [], calendar: cal, now: now)))
        // Nothing read (an empty phone, or limited access with nothing picked): no claim about the photos' locations.
        let none = PhotoDays.fold([], sites: [], calendar: cal, now: now)
        XCTAssertFalse(PhotoDaysWords.footer(none, firstRun: false).contains("location"), PhotoDaysWords.footer(none, firstRun: false))
        XCTAssertTrue(PhotoDaysWords.footer(PhotoDays.fold(unlocated, sites: [], calendar: cal, now: now), firstRun: false)
            .contains("Your photos have no location"))
    }

    func testContinueNoteSaysWhatContinueStarts() {
        let withSites = PhotoDaysWords.continueNote(sitesConfirmed: true)
        let none = PhotoDaysWords.continueNote(sitesConfirmed: false)
        XCTAssertTrue(withSites.contains("uploads the photos from these sites"), withSites)
        XCTAssertFalse(none.contains("these sites"), none)
        for note in [withSites, none] {
            XCTAssertTrue(note.contains("rough place"), note)
            XCTAssertTrue(note.hasSuffix("Turn it off in Photos › Capture and sync › Uploads."), note)
            XCTAssertFalse(note.contains("Today"), note)
        }
    }

    func testStoredSitesReadsWithoutTheStore() {
        let defaults = UserDefaults(suiteName: "photodays.storedsites.test")!
        defaults.removePersistentDomain(forName: "photodays.storedsites.test")
        XCTAssertEqual(SiteStore.storedSites(defaults), [])
        defaults.set(try! JSONEncoder().encode([site]), forKey: "confirmedSites")
        XCTAssertEqual(SiteStore.storedSites(defaults), [site])
        defaults.removePersistentDomain(forName: "photodays.storedsites.test")
    }

    func testStretchWordsAreFirstAndLastPhotoTimes() {
        let r = PhotoDays.fold([fact("a", at(2025, 3, 3, 8)), fact("b", at(2025, 3, 3, 9, 15))],
                               sites: [site], calendar: cal, now: now)
        let s = PhotoDaysWords.stretch(r.stretches[0], calendar: cal)
        XCTAssertTrue(s.contains("–"), s)
        XCTAssertEqual(PhotoDaysWords.gapLine(from: 2011, to: 2011), "2011: none")
        XCTAssertEqual(PhotoDaysWords.span(day(2017, 2, 1), day(2026, 1, 1)), "2017–2026")
    }
}
