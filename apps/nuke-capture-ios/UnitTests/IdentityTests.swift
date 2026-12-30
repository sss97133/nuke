// IdentityTests.swift — the masthead title follows the web's identity rule (utils/vehicleIdentity.ts).
// Its own file so it never collides with other suites' insertions in DecodeTests.swift.

import XCTest
@testable import NukeCapture

final class IdentityTests: XCTestCase {
    func testVehicleIdentityTokensFollowTheWebRule() throws {
        // The K5: normalized model over model, series inside the model dropped, trim kept, an automatic Chevrolet gets no transmission token.
        let k5 = VehicleIdentity.tokens(year: 1977, make: "Chevrolet", model: "Blazer", normalizedModel: "K5 Blazer", series: "K5",
                                        trim: "Cheyenne", transmission: "Automatic", transmissionModel: "6L90")
        XCTAssertEqual(k5.all, ["1977", "Chevrolet", "K5 Blazer", "Cheyenne"])
        // A Porsche with a manual: the transmission is a differentiator, as on the web.
        let p = VehicleIdentity.tokens(year: 1989, make: "Porsche", model: "911", normalizedModel: nil, series: nil,
                                       trim: "Carrera", transmission: "5-speed manual", transmissionModel: nil)
        XCTAssertEqual(p.all, ["1989", "Porsche", "911", "Carrera", "5-speed manual"])
        // A listing-polluted model is sanitized: leading year and make, the site name, the lot number.
        XCTAssertEqual(VehicleIdentity.sanitize("1977 Chevrolet K5 Blazer (Lot #12345) | Bring a Trailer", year: 1977, make: "Chevrolet"), "K5 Blazer")
        XCTAssertEqual(VehicleIdentity.sanitize("42k-Mile 911 Carrera - $85,000 (Torrance)", year: nil, make: ""), "911 Carrera")
        // The title drops differentiators past 55 characters, never primary tokens.
        let long = VehicleIdentity.Tokens(primary: ["1969", "Chevrolet", "Camaro"], differentiators: ["Z/28 Rally Sport Package", "Hugger Orange Special", "4-speed manual"])
        XCTAssertEqual(VehicleIdentity.title(long), "1969 Chevrolet Camaro Z/28 Rally Sport Package")
        // Filed under another car's name, the title still says what this car is.
        XCTAssertEqual(VehicleIdentity.tokens(year: 1967, make: "Shelby", model: "Mustang GT500 Fastback", normalizedModel: "Cobra",
                                              series: nil, trim: nil, transmission: nil, transmissionModel: nil).all,
                       ["1967", "Shelby", "Mustang GT500 Fastback"])
        // Nothing known: no tokens, so the chips fall back to the row.
        XCTAssertEqual(VehicleIdentity.tokens(year: nil, make: nil, model: nil, normalizedModel: nil, series: nil, trim: nil, transmission: nil, transmissionModel: nil).all, [])
    }

    /// The family groups cars. It names one only when it says the car's own name in full, or when nothing is recorded.
    func testACarIsCalledByItsOwnModel() {
        func name(_ recorded: String?, _ family: String?) -> String { VehicleIdentity.modelName(recorded: recorded, family: family) }
        XCTAssertEqual(name("Mustang GT500 Fastback", "Cobra"), "Mustang GT500 Fastback")
        XCTAssertEqual(name("Pickup", "Corvette"), "Pickup")
        XCTAssertEqual(name("X3 xDrive28i", "5 Series"), "X3 xDrive28i")
        XCTAssertEqual(name("135i", "1 Series"), "135i")
        // Part of a word is not the name: an XK is not an XK8.
        XCTAssertEqual(name("XK", "XK8"), "XK")
        // The family is the fuller form of the same name.
        XCTAssertEqual(name("Blazer", "K5 Blazer"), "K5 Blazer")
        XCTAssertEqual(name("MX-5", "MX-5 Miata"), "MX-5 Miata")
        // The same name keeps the family's spelling and the car's own tail.
        XCTAssertEqual(name("corvette", "Corvette"), "Corvette")
        XCTAssertEqual(name("k10 SWB", "K10"), "K10 SWB")
        // Nothing recorded, or only a noun.
        XCTAssertEqual(name(nil, "Impala"), "Impala")
        XCTAssertEqual(name("truck", "C10"), "C10")
        XCTAssertEqual(name("Roadster", nil), "Roadster")
        XCTAssertEqual(name(nil, nil), "")
    }
}
