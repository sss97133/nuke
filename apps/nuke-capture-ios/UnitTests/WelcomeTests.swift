// WelcomeTests.swift — the first-launch flag logic, the welcome copy, the photo pick, and the
// handling of the full name Apple provides once.

import AuthenticationServices
import Supabase
import XCTest
@testable import NukeCapture

final class WelcomeGateTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "WelcomeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testFreshSignedOutInstallSeesTheWelcome() {
        XCTAssertTrue(WelcomeGate.shouldShow(seen: false, signedIn: false, exploring: false, skip: false))
    }

    func testSeenFlagHidesTheWelcome() {
        XCTAssertFalse(WelcomeGate.shouldShow(seen: true, signedIn: false, exploring: false, skip: false))
    }

    func testSignedInUserNeverSeesTheWelcomeEvenIfTheFlagWasNeverSet() {
        XCTAssertFalse(WelcomeGate.shouldShow(seen: false, signedIn: true, exploring: false, skip: false))
    }

    func testExploringSignedOutNeverSeesTheWelcome() {
        XCTAssertFalse(WelcomeGate.shouldShow(seen: false, signedIn: false, exploring: true, skip: false))
    }

    func testSkipFlagHidesTheWelcome() {
        XCTAssertFalse(WelcomeGate.shouldShow(seen: false, signedIn: false, exploring: false, skip: true))
    }

    func testFlagPersistsOnceMarked() {
        let defaults = freshDefaults()
        XCTAssertFalse(WelcomeGate.hasSeen(defaults))
        WelcomeGate.markSeen(defaults)
        XCTAssertTrue(WelcomeGate.hasSeen(defaults))
        XCTAssertTrue(defaults.bool(forKey: "welcomeSeen"), "the root view reads this exact key through @AppStorage")
    }

    func testFixtureAndExplicitArgumentLaunchesSkipTheWelcome() {
        XCTAssertTrue(WelcomeGate.launchSkips(arguments: [], fixtureActive: true))
        XCTAssertTrue(WelcomeGate.launchSkips(arguments: ["-NukeSkipWelcome"], fixtureActive: false))
        XCTAssertFalse(WelcomeGate.launchSkips(arguments: ["-other"], fixtureActive: false))
    }

    func testExploreIsTheDefaultTab() {
        XCTAssertEqual(MainTabView.defaultTab, .explore)
    }
}

final class WelcomeCopyTests: XCTestCase {
    private func response(_ results: String) -> UniversalSearchResponse {
        try! JSONDecoder().decode(UniversalSearchResponse.self, from: Data(#"{"success":true,"results":"#.utf8 + Data(results.utf8) + Data("}".utf8)))
    }

    /// The one input opens the first vehicle the search door returns. People and organizations it also matches
    /// are skipped; a VIN hit opens only on an exact VIN; nothing found or a failed read say so in plain words.
    func testLookupOpensTheFirstVehicleAndSaysWhenThereIsNone() {
        let car = "85BF7D0C-46CB-489A-8B27-249153940A53"
        let mixed = response(#"[{"id":"00000000-0000-4000-8000-000000000001","type":"user"},{"id":"\#(car)","type":"vehicle"}]"#)
        XCTAssertEqual(WelcomeLookup.outcome(mixed, query: "https://bringatrailer.com/listing/x"), .vehicle(car.lowercased()))
        XCTAssertNil(WelcomeLookup.outcome(mixed, query: "x").message)
        let vin = response(#"[{"id":"\#(car)","type":"vin_match","metadata":{"vin":"ZHWUP8ZD9NLA10835"}}]"#)
        XCTAssertEqual(WelcomeLookup.outcome(vin, query: "zhwup8zd9nla10835"), .vehicle(car.lowercased()))
        XCTAssertEqual(WelcomeLookup.outcome(vin, query: "10835"), .notFound, "a partial VIN never opens a car")
        XCTAssertEqual(WelcomeLookup.outcome(response("[]"), query: "x").message, "Not on Nuke yet. Sign in and type its year, make and model.")
        XCTAssertEqual(WelcomeLookup.outcome(nil, query: "x"), .failed)
    }

    func testTheLineUnderTheInputSaysWhatItOpensUntilThereIsSomethingToReport() {
        XCTAssertEqual(WelcomeLookup.line(nil, offline: false), "Opens the car's photos, price and past sales.")
        XCTAssertEqual(WelcomeLookup.line(nil, offline: true), "No connection.")
        XCTAssertEqual(WelcomeLookup.line(.offline, offline: false), "No connection.")
        XCTAssertEqual(WelcomeLookup.line(.failed, offline: false), "Couldn't search right now. Try again.")
        XCTAssertEqual(WelcomeLookup.line(.notFound, offline: true), WelcomeLookup.notFound.message, "a search's own answer stays")
    }

    /// The backdrop asks for a full-screen size: a Bring a Trailer thumbnail query is replaced, not kept.
    func testBackdropAsksForAFullScreenPhoto() {
        XCTAssertEqual(WelcomePhotos.fullScreen("https://bringatrailer.com/wp-content/uploads/a.jpg?fit=300%2C200")?.absoluteString,
                       "https://bringatrailer.com/wp-content/uploads/a.jpg?w=1600")
        XCTAssertEqual(WelcomePhotos.fullScreen("https://cdn.example.com/a.jpg")?.absoluteString, "https://cdn.example.com/a.jpg")
        XCTAssertNil(WelcomePhotos.fullScreen(""))
    }

    private func item(_ id: String, make: String?, image: String?, kind: ExploreFeedItem.Kind = .classified,
                      vehicleId: UUID? = nil, band: LiveAuction.Band? = nil) -> ExploreFeedItem {
        ExploreFeedItem(id: id, kind: kind, title: id, image: image, amount: nil, amountLabel: "Asking",
                        endsAt: nil, source: "S", location: nil, facts: nil, seen: nil, vehicleId: vehicleId,
                        year: nil, make: make, model: nil, link: nil, band: band)
    }

    /// The page opens the car it shows, so a listing without a car's page is passed over. A lot with similar sales
    /// comes before one without (a tank, a motorcycle), and any auction before an ad.
    func testThePagePrefersARoadCarAtAuctionThatItCanOpen() {
        let band = LiveAuction.Band(p10: 18_000, p50: 24_000, p90: 32_000, tier: "b", comps: 41)
        let live = [
            item("tank", make: "A", image: "https://x/1.jpg", kind: .live, vehicleId: UUID()),
            item("no page", make: "B", image: "https://x/2.jpg", kind: .live, band: band),
            item("no photo", make: "C", image: nil, kind: .live, vehicleId: UUID(), band: band),
            item("coupe", make: "D", image: "https://x/3.jpg", kind: .live, vehicleId: UUID(), band: band),
            item("wagon", make: "E", image: "https://x/4.jpg", kind: .live, vehicleId: UUID(), band: band),
        ]
        let ads = [item("ad", make: "F", image: "https://x/5.jpg", vehicleId: UUID())]
        XCTAssertEqual(WelcomePhotos.openable(live: live, classified: ads).map(\.id), ["coupe", "wagon", "tank", "ad"])
    }

    /// Opened with no connection, the page says so and fills in by itself when the connection is back.
    @MainActor func testThePageSaysItIsOfflineAndTriesAgain() async {
        let car = item("coupe", make: "D", image: "https://x/3.jpg", kind: .live, vehicleId: UUID())
        let model = WelcomePhotoModel(pages: 1)
        var offline: [Bool] = []
        await model.load(wait: .milliseconds(1)) { _ in
            offline.append(model.offline)
            if offline.count == 1 { throw URLError(.notConnectedToInternet) }
            return [car]
        }
        XCTAssertEqual(offline, [false, true])
        XCTAssertFalse(model.offline)
        XCTAssertEqual(model.items, [car])
    }

    func testOnlyAMissingConnectionReadsAsOffline() {
        XCTAssertTrue(ReadFailure.isOffline(URLError(.notConnectedToInternet)))
        XCTAssertTrue(ReadFailure.isOffline(URLError(.networkConnectionLost)))
        XCTAssertFalse(ReadFailure.isOffline(URLError(.timedOut)))
        XCTAssertFalse(ReadFailure.isOffline(URLError(.badServerResponse)))
        XCTAssertEqual(ReadFailure.plain(URLError(.notConnectedToInternet)), "No connection.")
        XCTAssertEqual(ReadFailure.plain(URLError(.timedOut)), "Nuke took too long to answer. Try again.")
        XCTAssertEqual(ReadFailure.plain(URLError(.badServerResponse)), "Nuke couldn't answer. Try again.", "no code on screen")
    }

    func testPhotoPickSpreadsAcrossMakesAndSkipsMissingOrRepeatedPhotos() {
        let items = [
            item("a", make: "Ford", image: "https://x/1.jpg"),
            item("b", make: "Ford", image: "https://x/2.jpg"),
            item("c", make: "Porsche", image: nil),
            item("d", make: "Porsche", image: "https://x/1.jpg"),   // same photo as a
            item("e", make: "Porsche", image: "https://x/3.jpg"),
            item("f", make: "Honda", image: "https://x/4.jpg"),
        ]
        XCTAssertEqual(WelcomePhotos.pick(from: items, count: 3).map(\.id), ["a", "e", "f"])
        XCTAssertEqual(WelcomePhotos.pick(from: items, count: 4).map(\.id), ["a", "e", "f", "b"])
    }

    func testPhotoPickWithNothingGivesNothing() {
        XCTAssertTrue(WelcomePhotos.pick(from: [], count: 4).isEmpty)
        XCTAssertTrue(WelcomePhotos.pick(from: [item("a", make: nil, image: "")], count: 4).isEmpty)
        XCTAssertTrue(WelcomePhotos.pick(from: [item("a", make: nil, image: "https://x/1.jpg")], count: 0).isEmpty)
    }
}

final class ProfileDisplayNameTests: XCTestCase {
    private func freshStore() -> ProfileDisplayName {
        let name = "ProfileDisplayNameTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return ProfileDisplayName(defaults: defaults)
    }

    func testFullNameJoinsGivenAndFamilyAndTrims() {
        var parts = PersonNameComponents()
        parts.givenName = " Ada "
        parts.familyName = "Lovelace"
        XCTAssertEqual(ProfileDisplayName.fullName(from: parts), "Ada Lovelace")
    }

    func testFullNameWithOnlyOnePartOrNothingIsHandled() {
        var given = PersonNameComponents()
        given.givenName = "Ada"
        XCTAssertEqual(ProfileDisplayName.fullName(from: given), "Ada")
        XCTAssertNil(ProfileDisplayName.fullName(from: PersonNameComponents()))
        XCTAssertNil(ProfileDisplayName.fullName(from: nil), "later Apple sign-ins carry no name")
        var blank = PersonNameComponents()
        blank.givenName = "  "
        XCTAssertNil(ProfileDisplayName.fullName(from: blank))
    }

    func testServerNameWinsWhenItIsReal() {
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: "Sam Rivera", email: "sam@x.com", savedName: "Samuel R"), "Sam Rivera")
    }

    func testSavedNameReplacesBlankOrAutoGeneratedServerNames() {
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: nil, email: nil, savedName: "Ada Lovelace"), "Ada Lovelace")
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: "  ", email: nil, savedName: "Ada Lovelace"), "Ada Lovelace")
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: "User", email: nil, savedName: "Ada Lovelace"), "Ada Lovelace")
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: "ada.l", email: "Ada.L@privaterelay.appleid.com", savedName: "Ada Lovelace"), "Ada Lovelace")
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: "ada@x.com", email: nil, savedName: "Ada Lovelace"), "Ada Lovelace")
    }

    func testNoSavedNameKeepsWhateverTheServerHas() {
        XCTAssertEqual(ProfileDisplayName.resolve(profileName: "User", email: nil, savedName: nil), "User")
        XCTAssertNil(ProfileDisplayName.resolve(profileName: nil, email: nil, savedName: nil), "the header then says Unnamed builder")
    }

    func testSaveAndReadIsPerAccountAndCaseInsensitiveOnTheId() {
        let store = freshStore()
        store.save("Ada Lovelace", for: "ABC-123")
        XCTAssertEqual(store.saved(for: "abc-123"), "Ada Lovelace")
        XCTAssertNil(store.saved(for: "other-user"))
        store.forget(userId: "abc-123")
        XCTAssertNil(store.saved(for: "abc-123"))
    }

    func testCommitFilesAFreshNameUnderTheAccount() {
        let store = freshStore()
        store.commit(appleUser: "apple-1", newName: "Ada Lovelace", userId: "u1")
        XCTAssertEqual(store.saved(for: "u1"), "Ada Lovelace")
    }

    func testCommitWithoutANameKeepsTheExistingOne() {
        let store = freshStore()
        store.save("Ada Lovelace", for: "u1")
        store.commit(appleUser: "apple-1", newName: nil, userId: "u1")
        XCTAssertEqual(store.saved(for: "u1"), "Ada Lovelace", "Apple sends no name after the first time")
    }

    func testPendingNameSurvivesAFailedExchangeAndAttachesOnRetry() {
        let store = freshStore()
        store.stashPending(name: "Ada Lovelace", appleUser: "apple-1")
        // Exchange failed; the retry carries no name.
        store.commit(appleUser: "apple-1", newName: nil, userId: "u1")
        XCTAssertEqual(store.saved(for: "u1"), "Ada Lovelace")
        XCTAssertNil(store.pendingName(appleUser: "apple-1"), "the pending slot clears once filed")
    }

    func testPendingNameNeverAttachesToADifferentAppleUser() {
        let store = freshStore()
        store.stashPending(name: "Ada Lovelace", appleUser: "apple-1")
        store.commit(appleUser: "apple-2", newName: nil, userId: "u2")
        XCTAssertNil(store.saved(for: "u2"))
    }
}

final class AppleSignInMessageTests: XCTestCase {
    func testDismissingAppleSheetIsNotAFailure() {
        XCTAssertNil(AppleSignIn.friendlyMessage(for: ASAuthorizationError(.canceled)))
    }

    func testOfflineErrorsSayTheyAreOffline() {
        for code in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .timedOut] {
            XCTAssertEqual(AppleSignIn.friendlyMessage(for: URLError(code)), AppleSignIn.offlineFailure)
        }
    }

    func testAnyOtherFailureGetsAPlainMessageNotTheRawError() {
        let raw = NSError(domain: "AuthError", code: 7, userInfo: [NSLocalizedDescriptionKey: "jwt malformed: kid mismatch"])
        let message = AppleSignIn.friendlyMessage(for: raw)
        XCTAssertEqual(message, AppleSignIn.genericFailure)
        XCTAssertFalse(message?.contains("jwt") ?? true)
        XCTAssertEqual(AppleSignIn.friendlyMessage(for: ASAuthorizationError(.failed)), AppleSignIn.genericFailure)
    }
}

final class ForgotPasswordTests: XCTestCase {
    func testTheLinkOpensInAnyBrowserNotOnlyOnThisPhone() throws {
        let request = SupabaseService.passwordResetRequest(email: "someone@example.com")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(url.path, "/auth/v1/recover")
        XCTAssertEqual(url.query(percentEncoded: true), "redirect_to=https%3A%2F%2Fnuke.ag%2Freset-password%3Ffrom%3Dapp")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "https://nuke.ag/reset-password?from=app")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), Config.supabaseAnonKey)
        // The address and nothing else: a code challenge would tie the link to this phone.
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["email": "someone@example.com"])
    }

    func testItSaysALinkIsComingOnlyWhenTheServerSaidYes() {
        XCTAssertEqual(SupabaseService.passwordResetNote(status: 200),
                       "If that address has an account, a reset link is on its way.")
        XCTAssertEqual(SupabaseService.passwordResetNote(status: 429),
                       "Too many links were asked for. Try again in an hour.")
        for status in [nil, 204, 400, 403, 422, 500] as [Int?] {
            XCTAssertEqual(SupabaseService.passwordResetNote(status: status),
                           "The link couldn't be sent. Try again, or write to support@nuke.ag.")
        }
    }
}

final class AccountFailureTests: XCTestCase {
    private func refusal(_ code: ErrorCode) throws -> AuthError {
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        return .api(message: "raw server text", errorCode: code, underlyingData: Data(),
                    underlyingResponse: try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)))
    }

    func testEachRefusalSaysWhatToDoNext() throws {
        XCTAssertEqual(AccountFailure.text(try refusal(.invalidCredentials)),
                       "That email and password don't match. Check both and try again.")
        XCTAssertEqual(AccountFailure.text(try refusal(.userAlreadyExists)),
                       "That email already has an account. Choose Sign In above.")
        XCTAssertEqual(AccountFailure.text(try refusal(.userBanned)),
                       "This account is closed. If that's a mistake, write to support@nuke.ag.")
        XCTAssertEqual(AppleSignIn.friendlyMessage(for: try refusal(.userBanned)), AccountFailure.text(try refusal(.userBanned)))
        XCTAssertEqual(AccountFailure.text(AuthError.weakPassword(message: "raw server text", reasons: ["length"])),
                       "Choose a stronger password, at least 6 characters.")
    }

    func testOfflineSaysSoAndNothingElseShowsTheRawError() throws {
        XCTAssertEqual(AccountFailure.text(URLError(.notConnectedToInternet)), AppleSignIn.offlineFailure)
        let raw = NSError(domain: "PostgREST", code: 7, userInfo: [NSLocalizedDescriptionKey: "raw server text"])
        for error in [try refusal(.unknown), raw, URLError(.badServerResponse)] as [Error] {
            XCTAssertEqual(AccountFailure.text(error),
                           "That didn't work. Try again in a moment, or write to support@nuke.ag.")
        }
    }
}
