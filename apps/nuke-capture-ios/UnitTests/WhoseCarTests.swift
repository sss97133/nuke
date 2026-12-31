import XCTest
@testable import NukeCapture

/// "Whose car was it?": one car, one answer, then the next, on what the contract printed (WhoseCarFixtures).
@MainActor final class WhoseCarTests: XCTestCase {
    private func queue(_ json: String) throws -> SignatureQueue { try JobReaders.decode(SignatureQueue.self, from: Data(json.utf8)) }
    private func reply(_ json: String) throws -> WhoseCarReply { try JobReaders.decode(WhoseCarReply.self, from: Data(json.utf8)) }
    private let me = "00000000-0000-4000-8000-0000000000c1"

    /// Answers like the server, and keeps what was sent.
    private final class Server {
        struct Sent { let answer: WhoseCarAnswer; let id: UUID }
        var sent: [Sent] = []
        var refuses = false
        func file(_ q: WhoseCarQuestion, _ answer: WhoseCarAnswer, _ id: UUID) -> JobLoad<WhoseCarReply> {
            sent.append(Sent(answer: answer, id: id))
            guard !refuses, let json = WhoseCarFixtures.answer(["p_vehicle_id": q.vehicleId, "p_whose": answer.whose]),
                  let reply = try? JobReaders.decode(WhoseCarReply.self, from: Data(json.utf8)) else {
                return .refused(JobRefusal(reader: "answer_whose_car", kind: .failed, title: "Not saved", detail: "No connection."))
            }
            return .loaded(reply)
        }
    }

    private func start(_ server: Server) throws -> WhoseCarAsking {
        let asking = WhoseCarAsking { server.file($0, $1, $2) }
        asking.take(try queue(WhoseCarFixtures.queue()).questions, for: me)
        return asking
    }

    func testWhatIsAskedAndWhatTheRecordAlreadySays() throws {
        let read = try queue(WhoseCarFixtures.queue())
        XCTAssertEqual(read.questions?.cars, 3)
        XCTAssertEqual(read.questions?.items.map(\.name), ["1969 Ford Bronco", "1985 Toyota Pickup", "1932 Ford Roadster"])
        XCTAssertEqual(read.questions?.items.map(\.work), ["54 sessions, Mar 2024 to Apr 2025", "5 sessions in Jan 2023", "1 session in May 2025"])
        XCTAssertEqual(read.questions?.items.map(\.hint), ["On file: Fixture Motors as owner.", "On record as yours later.", nil])
        XCTAssertTrue(read.items.isEmpty, "a question is not a signature")
        XCTAssertEqual(read.coverage?.total, 0)
    }

    func testAnOlderServerAsksNothingAndAnUnknownQuestionIsLeftOut() throws {
        XCTAssertNil(try queue(JobFixtures.signatureQueue).questions)
        let other = #"{"kind": "whose_shop", "ref_id": "x", "from": "2024-01-01", "until": "2024-01-02", "sessions": 3}"#
        let read = try queue(WhoseCarFixtures.queue([other, WhoseCarFixtures.cars[1], #"{"kind": "whose_car"}"#], cars: 1))
        XCTAssertEqual(read.questions?.items.map(\.name), ["1985 Toyota Pickup"])
    }

    func testEveryAnswerBringsTheNextCar() async throws {
        let server = Server(), asking = try start(server)
        XCTAssertEqual(asking.question?.name, "1969 Ford Bronco")
        XCTAssertEqual(asking.carsLeft, 3)
        await asking.answer(.notMine)
        XCTAssertEqual(asking.saved?.text, "1969 Ford Bronco: not yours. 54 sessions settled.")
        XCTAssertEqual(asking.question?.name, "1985 Toyota Pickup")
        XCTAssertEqual(asking.carsLeft, 2)
        await asking.answer(.becameMine("2023-01-15"))
        XCTAssertEqual(asking.saved?.text, "1985 Toyota Pickup: yours from about Jan 2023. 5 sessions settled.")
        await asking.answer(.unknown)
        XCTAssertEqual(asking.saved?.text, "1932 Ford Roadster: you don't know.")
        XCTAssertNil(asking.question)
        XCTAssertEqual(asking.carsLeft, 0)
        XCTAssertEqual(server.sent.map(\.answer.whose), ["other", "own", "unknown"])
        XCTAssertEqual(server.sent.map(\.answer.changedOn), [nil, "2023-01-15", nil])
        XCTAssertEqual(Set(server.sent.map(\.id)).count, 3)
    }

    func testTakingAnAnswerBackAsksAgain() async throws {
        let server = Server(), asking = try start(server)
        await asking.answer(.mine)
        await asking.takeBack()
        XCTAssertEqual(asking.question?.name, "1969 Ford Bronco")
        XCTAssertNil(asking.saved)
        XCTAssertEqual(asking.carsLeft, 3)
        XCTAssertEqual(server.sent.map(\.answer.whose), ["own", "take_back"])
    }

    /// The question stays, says why, and the second tap is the same answer to the server.
    func testAnAnswerThatDidNotGoThroughIsSentAgainUnderItsOwnId() async throws {
        let server = Server(), asking = try start(server)
        server.refuses = true
        await asking.answer(.mine)
        XCTAssertEqual(asking.question?.name, "1969 Ford Bronco")
        XCTAssertEqual(asking.refusal?.text, "Not saved. No connection.")
        XCTAssertFalse(asking.busy)
        server.refuses = false
        await asking.answer(.mine)
        XCTAssertNil(asking.refusal)
        XCTAssertEqual(server.sent[0].id, server.sent[1].id)
        await asking.answer(.mine)
        XCTAssertNotEqual(server.sent[1].id, server.sent[2].id, "another car is another answer")
    }

    func testAListReadBeforeTheAnswerDoesNotBringTheQuestionBack() async throws {
        let asking = try start(Server())
        await asking.answer(.mine)
        asking.take(try queue(WhoseCarFixtures.queue()).questions, for: me)
        XCTAssertEqual(asking.question?.name, "1985 Toyota Pickup")
        XCTAssertEqual(asking.carsLeft, 2)
        XCTAssertNotNil(asking.saved, "the last answer can still be taken back")
    }

    func testAnotherAccountSeesNothingOfThis() async throws {
        let asking = try start(Server())
        await asking.answer(.mine)
        asking.take(nil, for: "00000000-0000-4000-8000-0000000000c2")
        XCTAssertNil(asking.question)
        XCTAssertNil(asking.saved)
        XCTAssertEqual(asking.carsLeft, 0)
        asking.take(try queue(WhoseCarFixtures.queue()).questions, for: nil)
        XCTAssertNil(asking.question, "nobody is signed in")
    }

    func testAReplyWhileTheJobIsAtItSaysSo() throws {
        let late = try reply(#"{"next": null, "settled": null, "sessions": 5, "cars_left": 0}"#)
        XCTAssertNil(late.settled)
        let car = try XCTUnwrap(queue(WhoseCarFixtures.queue()).questions?.items.first)
        XCTAssertEqual(WhoseCarAsking.Saved(question: car, answer: .mine, settled: late.settled).text, "1969 Ford Bronco: yours. Your record follows within the hour.")
    }
}
