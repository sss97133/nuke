import Photos
import XCTest
@testable import NukeCapture

final class LibraryGridThumbnailsTests: XCTestCase {
    func testDayOpeningCannotCancelTheSamePhotosNewRead() {
        var tiles = LibraryTileReaders()
        let old = UUID(), new = UUID()
        tiles.add("a", reader: old)
        tiles.add("a", reader: new)
        tiles.add("a", reader: new)
        tiles.add("b", reader: old)
        XCTAssertFalse(tiles.release("a", reader: old))
        XCTAssertFalse(tiles.release("a", reader: old))
        XCTAssertTrue(tiles.release("b", reader: old))
        XCTAssertTrue(tiles.release("a", reader: new))
        XCTAssertFalse(tiles.release("a", reader: new))
    }

    func testShiftedDayOrAlbumIndexCannotPassAsTheExpectedPhoto() {
        let photo = LibraryGridKey(identifier: "A", modified: nil, expectedID: "A")
        XCTAssertNotNil(photo)
        XCTAssertNil(LibraryGridKey(identifier: "B", modified: nil, expectedID: "A"))
        XCTAssertNotEqual(photo, LibraryGridKey(identifier: "B", modified: nil, expectedID: nil))
        XCTAssertNotEqual(photo, LibraryGridKey(identifier: "A", modified: Date(timeIntervalSince1970: 1), expectedID: nil))
    }

    @MainActor
    func testOpeningOrRestoringAGridDoesNotStartPrefetch() {
        let preheater = LibraryGridPreheater()
        let fetch = NSObject()
        var updates: [Int] = []
        for (old, next): (Int?, Int?) in [(nil, 0), (0, 0), (0, nil), (nil, 200)] {
            preheater.follow(from: old, to: next, in: fetch) { updates.append($0) }
        }
        XCTAssertTrue(updates.isEmpty)
        for index in 201...215 {
            preheater.follow(from: index - 1, to: index, in: fetch) { updates.append($0) }
        }
        XCTAssertEqual(updates, [201, 213])
    }

    @MainActor
    func testPreheatCoalescesFastScrollButFollowsReversalJumpAndReplacementFetch() {
        let preheater = LibraryGridPreheater()
        let fetch = NSObject()
        var updates: [Int] = []
        for i in 0..<120 {
            preheater.advance(to: i, in: fetch) { updates.append($0) }
        }
        XCTAssertEqual(updates, Array(stride(from: 0, to: 120, by: 12)))
        for i in [107, 96, 720, 721] {
            preheater.advance(to: i, in: fetch) { updates.append($0) }
        }
        XCTAssertEqual(updates.suffix(2), [96, 720])
        preheater.advance(to: 720, in: NSObject()) { updates.append($0) }
        XCTAssertEqual(updates.suffix(2), [720, 720])
    }

    @MainActor
    func testUnavailableThumbnailCanRecoverAndLateNilCannotEraseThePhoto() async {
        let loader = LibraryThumbLoader()
        var deliver: ((UIImage?) -> Void)?
        loader.load { callback in deliver = callback; callback(nil); return 1 }
        await drainCallbacks()
        XCTAssertTrue(loader.unavailable)
        let actual = UIImage()
        deliver?(actual)
        deliver?(nil)
        await drainCallbacks()
        XCTAssertFalse(loader.unavailable)
        XCTAssertTrue(loader.image === actual)
        loader.cancel { _ in deliver?(nil) }
        await drainCallbacks()
        XCTAssertFalse(loader.unavailable)
        XCTAssertNil(loader.image)
    }

    @MainActor
    func testImmediatePreviewThenRefinementAndOffscreenRelease() async {
        let loader = LibraryThumbLoader()
        let preview = UIImage()
        let sharp = UIImage()
        var deliver: ((UIImage?) -> Void)?
        loader.load { receive in
            receive(preview)
            deliver = receive
            return 7
        }
        await drainCallbacks()
        XCTAssertTrue(loader.image === preview)
        loader.load { _ in XCTFail("Already visible"); return 8 }
        deliver?(sharp)
        deliver?(nil)
        await drainCallbacks()
        XCTAssertTrue(loader.image === sharp)
        var cancelled: [PHImageRequestID] = []
        loader.cancel { cancelled.append($0) }
        loader.cancel { cancelled.append($0) }
        XCTAssertEqual(cancelled, [7])
        XCTAssertNil(loader.image)
    }

    @MainActor
    func testLateCallbacksCannotReplaceNewImageEvenIfRequestIDIsReused() async {
        let loader = LibraryThumbLoader()
        let current = UIImage()
        var old: ((UIImage?) -> Void)?
        loader.load { old = $0; return 42 }
        old?(UIImage()) // Already enqueued when the cell disappears.
        loader.cancel { _ in old?(UIImage()) }
        loader.load { $0(current); return 42 }
        old?(UIImage())
        await drainCallbacks()
        XCTAssertTrue(loader.image === current)
        loader.cancel { _ in }
        old?(UIImage())
        await drainCallbacks()
        XCTAssertNil(loader.image)
    }

    @MainActor
    func testLocalMissStaysEmptyAndCanRetryOnReappearance() async {
        let loader = LibraryThumbLoader()
        loader.load { $0(nil); return 1 }
        await drainCallbacks()
        XCTAssertNil(loader.image)
        loader.cancel { _ in }
        let local = UIImage()
        loader.load { $0(local); return 2 }
        await drainCallbacks()
        XCTAssertTrue(loader.image === local)
    }

    private func drainCallbacks() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
