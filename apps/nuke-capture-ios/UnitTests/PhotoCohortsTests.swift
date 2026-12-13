import XCTest
import CoreLocation
@testable import NukeCapture

final class PhotoCohortsTests: XCTestCase {
    private let me = "0b9f107a-d124-49de-9ded-94698f63c1c4"

    func testPhotoReadingVocabularyPreservesUnknownProvenance() {
        XCTAssertEqual(PhotoReadingField.scene.words(for: "engine_bay"), "Engine bay")
        XCTAssertEqual(PhotoReadingField.phase.words(for: "paint_prep"), "Paint preparation")
        XCTAssertEqual(PhotoReadingField.intent.words(for: "parts_sourcing"), "Finding parts")
        XCTAssertEqual(PhotoReadingField.paint.words(for: "bare_metal"), "Bare metal")
        XCTAssertEqual(PhotoReadingField.phase.words(for: "unknown"), "Undetermined")
        XCTAssertNil(PhotoReadingField.scene.words(for: "paint_prep"))
        XCTAssertNil(PhotoReadingField.intent.words(for: "future_method_v2"))
    }

    func testMustangPhotoReachesEveryGroupItHas() {
        let read = PhotoCohortRead(onRecord: true, imageId: "img", uploaderId: me,
            vehicle: .init(id: "veh", year: 1967, make: "Ford", model: "Mustang"),
            orgs: [.init(id: "org", name: "Viva", role: "service_provider")], privateOrgCount: 1,
            latitude: 34.05, longitude: -118.24, sets: [.init(id: "s", name: nil, sessionKind: "work_session")])
        let edges = PhotoCohorts.edges(read, viewerId: me)
        XCTAssertEqual(edges.map(\.kind), [.vehicle, .uploader, .organization, .organization, .make, .model, .cohort, .place, .session])
        XCTAssertEqual(edges[0].target, .vehicle("veh"))
        XCTAssertEqual(edges[0].title, "1967 Ford Mustang")
        XCTAssertEqual(edges[1].title, "Uploaded by you")
        XCTAssertEqual(edges[1].target, .profile(me))
        XCTAssertEqual(edges[2].target, .organization(id: "org", name: "Viva"))
        XCTAssertNil(edges[3].target, "a private organization is counted, never named or opened")
        XCTAssertEqual(edges[4].target, .vehicles(filters: ["make": "Ford"], title: "Ford"))
        XCTAssertEqual(edges[5].target, .vehicles(filters: ["make": "Ford", "model": "Mustang"], title: "Ford Mustang"))
        XCTAssertEqual(edges[6].target, .cohort(make: "Ford", model: "Mustang", year: 1967))
        XCTAssertEqual(edges[7].target, .place(latitude: 34.05, longitude: -118.24))
        XCTAssertFalse(edges.contains { $0.missing })
    }

    func testUnfiledPhotoNamesTheGapsInsteadOfGuessing() {
        let read = PhotoCohortRead(onRecord: true, imageId: "img", uploaderId: me)
        let edges = PhotoCohorts.edges(read, viewerId: me)
        XCTAssertEqual(edges.first?.title, "Not filed to a vehicle")
        XCTAssertEqual(edges.first?.missing, true)
        XCTAssertFalse(edges.contains { $0.kind == .make || $0.kind == .model || $0.kind == .cohort || $0.kind == .organization })
        XCTAssertEqual(edges.first { $0.kind == .place }?.title, "No GPS")
        XCTAssertEqual(edges.first { $0.kind == .session }?.missing, true)
    }

    func testPhotoNotOnRecordUsesOnlyThePhonesOwnFacts() {
        let edges = PhotoCohorts.edges(PhotoCohortRead(onRecord: false), viewerId: me,
                                       deviceLocation: CLLocationCoordinate2D(latitude: 1, longitude: 2))
        XCTAssertEqual(edges.map(\.kind), [.vehicle, .place])
        XCTAssertEqual(edges[0].title, "Not on your Nuke record yet")
        XCTAssertEqual(edges[1].target, .place(latitude: 1, longitude: 2))
    }

    func testMakeWithoutModelDoesNotInventACohort() {
        let read = PhotoCohortRead(onRecord: true, imageId: "img", uploaderId: me,
                                   vehicle: .init(id: "veh", year: 1967, make: "Ford", model: nil))
        let edges = PhotoCohorts.edges(read, viewerId: me)
        XCTAssertEqual(edges.first { $0.kind == .model }?.title, "Model unknown")
        XCTAssertFalse(edges.contains { $0.kind == .cohort })
    }

    func testOnePhotoScopesWorkAndTwoOrganizationsWithOneName() throws {
        let reply = """
        {"account":"\(me)", "state":"filed", "imageId":"00000000-0000-4000-8000-000000000033",
        "vehicle":{"id":"00000000-0000-4000-8000-000000000034","year":1966,"make":"Ford","model":"Mustang"},
        "orgs":[
         {"id":"00000000-0000-4000-8000-000000000035","name":"Garage","on_event":true,"roles":["service_provider","work_location"]},
         {"id":"00000000-0000-4000-8000-000000000036","name":"Garage","on_event":false,"roles":["work_location"]}
        ],"workSessionId":"00000000-0000-4000-8000-000000000037",
        "unavailableOrgs":0,"moreOrgs":false,"sets":[],"moreSets":false}
        """
        let data = Data(reply.utf8)
        XCTAssertNil(try PhotoCohorts.decode(data, viewer: UUID()))
        let read = try XCTUnwrap(PhotoCohorts.decode(data, viewer: XCTUnwrap(UUID(uuidString: me))))
        let edges = PhotoCohorts.edges(read, viewerId: me)
        XCTAssertEqual(edges.first?.title, "1966 Ford Mustang")
        let businesses = edges.filter { $0.kind == .organization }
        XCTAssertEqual(businesses.count, 2)
        XCTAssertNotEqual(businesses[0].id, businesses[1].id)
        XCTAssertEqual(businesses[0].title, "Garage · On vehicle · service provider, work location · Also on event")
        XCTAssertEqual(businesses[0].connection, "On vehicle · service provider, work location · Also on event")
        XCTAssertEqual(businesses[1].connection, "On vehicle · work location")
        XCTAssertEqual(businesses[1].title, "Garage · On vehicle · work location")
        XCTAssertTrue(edges.contains { $0.title == "Linked to your work session" })
        XCTAssertFalse(edges.contains { $0.title == "No capture session" })
        for state in ["unavailable", "retired", "ambiguous", "unverified", "withheld", "metadata"] {
            let withheld = try PhotoCohorts.decode(Data(reply.replacingOccurrences(of: "filed", with: state).utf8),
                                                  viewer: XCTUnwrap(UUID(uuidString: me)))
            XCTAssertNil(withheld?.vehicle)
            let stopped = PhotoCohorts.edges(withheld, viewerId: me, deviceLocation: .init(latitude: 1, longitude: 2))
            XCTAssertEqual(stopped.count, 1)
            XCTAssertNil(stopped.first?.target)
        }
    }

    func testInfoDestinationMatchesTheActiveAssetAndAccount() {
        let link = LibraryPhotoLink(asset: "A", account: me, vehicle: "car")
        XCTAssertEqual(link.destination(id: "A", viewer: me, account: me), "car")
        XCTAssertNil(link.destination(id: "B", viewer: me, account: me))
        XCTAssertNil(link.destination(id: "A", viewer: me, account: nil))
        XCTAssertNil(link.destination(id: "A", viewer: "other", account: me))
        XCTAssertNil(link.destination(id: "A", viewer: me, account: "other"))
    }

    func testCoveredPhotosWithholdTheirMapAndGroupsUntilRevealed() {
        for mode in [PersonalMode.blur, .black] {
            for reason in [LibraryPixelVerdict.unchecked, .blocked(reason: "Personal photo")] {
                XCTAssertEqual(LibraryPhotoLink.cover(id: "A", revealed: nil, mode: mode, verdict: reason), reason)
                XCTAssertEqual(LibraryPhotoLink.cover(id: "A", revealed: "B", mode: mode, verdict: reason), reason)
                XCTAssertNil(LibraryPhotoLink.cover(id: "A", revealed: "A", mode: mode, verdict: reason))
            }
            XCTAssertNil(LibraryPhotoLink.cover(id: "A", revealed: nil, mode: mode, verdict: .clear))
        }
        XCTAssertNil(LibraryPhotoLink.cover(id: "A", revealed: nil, mode: .show, verdict: .unchecked))
    }

    func testMapNeverMixesCoordinatesAcrossEvidence() {
        let photo = PhotoCohortRead(onRecord: true, latitude: 31)
        let edges = PhotoCohorts.edges(photo, viewerId: me, deviceLocation: .init(latitude: 12, longitude: 28))
        XCTAssertEqual(edges.first { $0.kind == .place }?.target, .place(latitude: 12, longitude: 28))
    }
}
