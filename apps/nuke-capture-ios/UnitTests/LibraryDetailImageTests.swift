import Photos
import XCTest
@testable import NukeCapture

@MainActor
final class LibraryDetailImageTests: XCTestCase {
    typealias Pass = LibraryDetailImage.Pass
    typealias Frame = LibraryDetailImage.Frame

    func testViewerStartsLocallyAndOriginalsStayLocal() async {
        let local = Pass.local.options(localOnly: false)
        XCTAssertFalse(local.isNetworkAccessAllowed)
        XCTAssertEqual(local.deliveryMode, .opportunistic)
        XCTAssertEqual(local.version, .current)
        XCTAssertTrue(Pass.refine.options(localOnly: false).isNetworkAccessAllowed)
        for pass in [Pass.local, .refine] {
            let options = pass.options(localOnly: true)
            XCTAssertFalse(options.isNetworkAccessAllowed)
            XCTAssertEqual(options.version, .original)
        }
    }

    func testEarlyPreviewStaysUntilTheSettledPageGetsASharperPhoto() async throws {
        let pixels = LibraryDetailImage()
        let preview = UIImage(), sharp = UIImage()
        var passes: [Pass] = []
        var callbacks: [LibraryDetailImage.Receive] = []
        var cancelled: [PHImageRequestID] = []
        pixels.start(id: "a", localOnly: false, selected: true, delay: .zero, request: { pass, receive in
            passes.append(pass)
            callbacks.append(receive)
            return PHImageRequestID(callbacks.count)
        }, cancel: { cancelled.append($0) })
        callbacks[0](Frame(image: preview, preview: true, cloud: false))
        callbacks[0](Frame(image: nil, preview: false, cloud: false))
        XCTAssertTrue(pixels.image === preview)
        XCTAssertEqual(passes, [.local])
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(pixels.refining)
        XCTAssertEqual(cancelled, [1])
        XCTAssertEqual(passes, [.local, .refine])
        callbacks[0](Frame(image: sharp, preview: false, cloud: false))
        XCTAssertTrue(pixels.image === preview)
        try XCTUnwrap(callbacks.last)(Frame(image: sharp, preview: false, cloud: false))
        XCTAssertTrue(pixels.image === sharp)
        XCTAssertFalse(pixels.refining)
    }

    func testCloudMissIsRetriedOnlyOnSelectedPageAndLateAnswersAreDiscarded() async throws {
        let pixels = LibraryDetailImage()
        var passes: [Pass] = []
        var late: LibraryDetailImage.Receive?
        var cancelled: [PHImageRequestID] = []
        let request: LibraryDetailImage.Request = { pass, receive in
            passes.append(pass)
            if pass == .local { receive(Frame(image: nil, preview: false, cloud: true)) }
            else { late = receive }
            return 7
        }
        for (original, current) in [(true, true), (false, false), (false, true)] {
            pixels.start(id: "a", localOnly: original, selected: current,
                         delay: .zero, request: request, cancel: { cancelled.append($0) })
            try await Task.sleep(for: .milliseconds(25))
            XCTAssertEqual(pixels.unavailable, original || !current)
        }
        XCTAssertEqual(passes, [.local, .local, .local, .refine])
        pixels.stop()
        try XCTUnwrap(late)(Frame(image: UIImage(), preview: false, cloud: false))
        XCTAssertNil(pixels.image)
        XCTAssertEqual(cancelled, [7, 7], "Retire the local request before refinement, then retire the refinement on swipe")
    }

    func testQuickSwipeAndSynchronousHitsDoNotFetchAgain() async throws {
        let pixels = LibraryDetailImage()
        let sharp = UIImage()
        var passes: [Pass] = []
        for id in ["one", "two", "two"] {
            pixels.start(id: id, localOnly: false, selected: true, delay: .zero, request: { pass, receive in
                passes.append(pass)
                XCTAssertNil(pixels.image)
                receive(Frame(image: UIImage(), preview: true, cloud: false))
                if id == "two" { receive(Frame(image: sharp, preview: false, cloud: false)) }
                return 3
            }, cancel: { _ in })
        }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(passes, [.local, .local])
        XCTAssertTrue(pixels.image === sharp)
        pixels.stop()
        XCTAssertNil(pixels.image)
    }

    func testLargeLibraryNeighborsAndScopedNavigation() {
        let all = LibraryPageOrder(count: 83_200, indices: nil)
        XCTAssertNil(all.neighbor(of: 0, step: -1))
        XCTAssertEqual(all.neighbor(of: 82_700, step: 1), 82_701)
        XCTAssertNil(all.neighbor(of: 83_199, step: 1))
        let day = LibraryPageOrder(count: 60, indices: [4, 17, 26, 99])
        XCTAssertEqual(day.neighbor(of: 17, step: -1), 4)
        XCTAssertEqual(day.neighbor(of: 17, step: 1), 26)
        XCTAssertNil(day.neighbor(of: 26, step: 1))
        XCTAssertNil(day.neighbor(of: 14, step: 1))
    }
}
