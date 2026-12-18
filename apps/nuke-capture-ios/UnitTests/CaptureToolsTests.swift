import XCTest
@testable import NukeCapture

/// The Capture screen's Tools say what leaves the phone for this account, and offer only what does something for it.
final class CaptureToolsTests: XCTestCase {
    func testLibraryAccountSaysWhatIsSentAndCountsPicturesNotSent() {
        let line = CaptureTools.footer(.library, notSent: 12)
        XCTAssertTrue(line.hasPrefix("New photos send their date and rough place; vehicle and site photos send the photo."), line)
        XCTAssertTrue(line.hasSuffix("12 pictures not sent: screenshots, shared photos, other cameras."), line)
        XCTAssertTrue(CaptureTools.footer(.library, notSent: 1).contains("1 picture not sent"))
        XCTAssertEqual(CaptureTools.footer(.library, notSent: 0),
                       "New photos send their date and rough place; vehicle and site photos send the photo.",
                       "no count before sync has set any aside")
        // Their id, time and reason do go to the capture ledger: never claim nothing about them leaves.
        for banned in ["held back", "On-site photos only", "nothing", "never leave", "stay on"] {
            XCTAssertFalse(line.localizedCaseInsensitiveContains(banned), banned)
        }
    }

    func testLibraryAccountKeepsEveryTool() {
        XCTAssertEqual(CaptureTools.controls(.library),
                       [.syncNow, .analyzeToday, .repairDates, .uploads, .filterDecisions, .syncState, .accessBanner])
    }

    func testByHandAccountSaysOnlyPicksAreSentAndHidesTheSwitches() {
        for state in [PhotoSharing.State.byHand, .unknown] {
            XCTAssertEqual(CaptureTools.footer(state, notSent: 7), "Only photos you pick are sent.")
            // No sync controls, no sync log ("Photo filter decisions"), no "Never synced" line and no "Photos access is
            // off" banner: sync never runs, and picking needs no access.
            XCTAssertFalse(CaptureTools.controls(state).contains(.accessBanner))
            XCTAssertEqual(CaptureTools.controls(state), [], "\(state)")
        }
    }
}
