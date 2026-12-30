import XCTest
@testable import NukeCapture

/// The Analyzed screen reads get_user_analyzed_photos a page at a time. Every photo must be reachable, none shown twice, and the
/// count above the grid must be the number a person can scroll to.
final class AnalyzedPhotoPagesTests: XCTestCase {
    private func photos(_ n: Int) throws -> [AnalyzedPhoto] {
        let rows = (0..<n).map { _ in "{\"id\":\"\(UUID().uuidString)\"}" }.joined(separator: ",")
        return try JSONDecoder().decode([AnalyzedPhoto].self, from: Data("[\(rows)]".utf8))
    }

    /// Scrolls to the end: each time the last photo shows, the next page is read from `server` at the current offset.
    private func scroll(_ pages: inout AnalyzedPhotoPages, _ server: (Int) -> [AnalyzedPhoto]) -> Int {
        var reads = 1
        pages.append(server(pages.offset))
        while let last = pages.photos.last, pages.wantsMore(at: last.id), reads < 100 {
            pages.append(server(pages.offset))
            reads += 1
        }
        return reads
    }

    func testEveryPhotoIsReachedAndTheTotalMatches() throws {
        let all = try photos(10_754)
        var pages = AnalyzedPhotoPages()
        let reads = scroll(&pages) { Array(all.dropFirst($0).prefix(AnalyzedPhotoPages.size)) }
        XCTAssertEqual(reads, 22)
        XCTAssertEqual(pages.photos.map(\.id), all.map(\.id))
        XCTAssertEqual(pages.total(10_754), 10_754)
        XCTAssertFalse(pages.more)
    }

    func testTheTotalIsTheServersUntilTheEndThenWhatIsHere() throws {
        let all = try photos(600)
        var pages = AnalyzedPhotoPages()
        pages.append(Array(all.prefix(500)))
        XCTAssertEqual(pages.total(620), 620)
        XCTAssertEqual(pages.total(400), 500, "never less than what is on screen")
        XCTAssertNil(pages.total(nil), "a first page is not a total")
        pages.append(Array(all.dropFirst(500)))
        XCTAssertEqual(pages.total(620), 600)
        XCTAssertEqual(pages.total(nil), 600)
    }

    func testAPhotoThatMovedToTheNextPageIsShownOnce() throws {
        let all = try photos(900), late = try photos(1)
        var pages = AnalyzedPhotoPages()
        // One photo is read by the pipeline between the two pages, so every row moves down by one.
        _ = scroll(&pages) { offset in
            Array((offset == 0 ? all : late + all).dropFirst(offset).prefix(AnalyzedPhotoPages.size))
        }
        XCTAssertEqual(pages.photos.map(\.id), all.map(\.id))
        XCTAssertEqual(pages.offset, 901)
    }

    func testAPageWithNothingNewSaysSo() throws {
        let all = try photos(500)
        var pages = AnalyzedPhotoPages()
        XCTAssertTrue(pages.append(all))
        XCTAssertFalse(pages.append(all))
        XCTAssertTrue(pages.more)
        XCTAssertFalse(pages.append([]))
        XCTAssertFalse(pages.more)
        XCTAssertEqual(pages.total(501), 500)
    }

    func testTheNextPageStartsBeforeTheEndAndNotEarlier() throws {
        let all = try photos(500)
        var pages = AnalyzedPhotoPages()
        pages.append(all)
        XCTAssertFalse(pages.wantsMore(at: all[500 - AnalyzedPhotoPages.lookahead - 1].id))
        XCTAssertTrue(pages.wantsMore(at: all[500 - AnalyzedPhotoPages.lookahead].id))
    }

    func testTheReaderIsAskedForTheOffset() throws {
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            AnalyzedPhotosParams(p_user_id: "u", p_limit: 500, p_offset: 1_000))) as? [String: AnyHashable]
        XCTAssertEqual(sent, ["p_user_id": "u", "p_limit": 500, "p_offset": 1_000])
    }
}
