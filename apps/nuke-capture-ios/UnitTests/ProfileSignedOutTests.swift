// ProfileSignedOutTests.swift — signed out, the Profile tab opens on no one: no real account stands in as a
// sample. A visitor sees the public view of whichever profile they search for and open.

import XCTest
@testable import NukeCapture

final class ProfileSignedOutTests: XCTestCase {
    func testSignedOutOpensOnNoProfile() {
        XCTAssertNil(ProfileTab.rootUserId(signedInAs: nil))
        XCTAssertNil(ProfileTab.rootUserId(signedInAs: ""))
        XCTAssertNil(ProfileTab.rootUserId(signedInAs: "  "))
    }

    func testSignedInOpensOnYourOwnProfile() {
        let me = "00000000-0000-4000-8000-0000000000c1"
        XCTAssertEqual(ProfileTab.rootUserId(signedInAs: me), me)
    }

    func testSearchReadsTheNameAsWellAsTheUsername() {
        XCTAssertEqual(ProfileTab.searchFilter("ann"), #"username.ilike."%ann%",full_name.ilike."%ann%""#)
    }

    func testPunctuationInANameStaysInsideTheSearch() {
        XCTAssertEqual(ProfileTab.searchFilter(#"o"b, (c)\"#),
                       #"username.ilike."%o\"b, (c)\\%",full_name.ilike."%o\"b, (c)\\%""#)
    }

    func testAListCallsAPersonByUsernameThenNameAndNeverAnId() throws {
        let json = #"""
        [{"id":"00000000-0000-4000-8000-0000000000c1","username":"torque","full_name":"Pat Example"},
         {"id":"00000000-0000-4000-8000-0000000000c2","username":null,"full_name":"Pat Example"},
         {"id":"00000000-0000-4000-8000-0000000000c3","username":null,"full_name":null}]
        """#
        let rows = try JSONDecoder().decode([ProfileRow].self, from: Data(json.utf8))
        XCTAssertEqual(rows.map(\.listName), ["torque", "Pat Example", "No name"])
    }
}
