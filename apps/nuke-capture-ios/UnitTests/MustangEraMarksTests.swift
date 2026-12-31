import XCTest
@testable import NukeCapture

/// Duo step 4: a 1965 Ford Mustang and a 2025 Ford Mustang do not draw the same marks. The fixtures are
/// shaped like the live answers of `resolve_vehicle_identity_marks` and `vehicle_identity_artwork` for
/// public cars 8bbf3338-… (1965) and 2bb65459-… (2025, EcoBoost), read 2026-12-16 (svg_markup trimmed).
final class MustangEraMarksTests: XCTestCase {
    // resolve_vehicle_identity_marks('Ford','Mustang',1965,…): the 1964–73 model script and the one Ford row.
    private let live1965 = #"""
    [{"id":"7fa6b07a-ce21-42fb-95c8-efa60970ed63","brand":"Ford","family":"Mustang","vetted":true,"rpo_code":null,
      "year_end":1973,"mark_kind":"model_wordmark","sub_label":"1964½–1973 Running Pony Tri-Bar Crest","body_style":null,
      "svg_markup":"<svg/>","year_start":1964,"series_code":null,"trim_package":null,"display_label":"MUSTANG",
      "provenance_note":"1st Gen Ford Mustang Red/White/Blue tri-bar crest and serif block fender script.",
      "reference_state":null,"source_asset_id":null,"fender_placement":"Grille Corral & Fender","public_reference":false},
     {"id":"90137a35-a373-48f3-9fd1-1344550c2921","brand":"Ford","family":null,"vetted":true,"rpo_code":null,
      "year_end":2035,"mark_kind":"marque_emblem","sub_label":"Centennial Blue Oval Script Crest","body_style":null,
      "svg_markup":"<svg/>","year_start":1903,"series_code":null,"trim_package":null,"display_label":"FORD",
      "provenance_note":"Ford Blue Oval with chrome bezel.","reference_state":null,"source_asset_id":null,
      "fender_placement":"Grille / Decklid","public_reference":false}]
    """#
    // resolve_vehicle_identity_marks('Ford','Mustang',2025,…,'EcoBoost',…): the same Ford row only.
    private let live2025 = #"""
    [{"id":"90137a35-a373-48f3-9fd1-1344550c2921","brand":"Ford","family":null,"vetted":true,"rpo_code":null,
      "year_end":2035,"mark_kind":"marque_emblem","sub_label":"Centennial Blue Oval Script Crest","body_style":null,
      "svg_markup":"<svg/>","year_start":1903,"series_code":null,"trim_package":null,"display_label":"FORD",
      "provenance_note":"Ford Blue Oval with chrome bezel.","reference_state":null,"source_asset_id":null,
      "fender_placement":"Grille / Decklid","public_reference":false}]
    """#
    // vehicle_identity_artwork for either car today: no per-vehicle bindings, no asset rows.
    private func liveArtwork(year: Int) -> String {
        #"{"marks":[],"vehicle_id":"v","presentation":{"roles":[{"role":"make","status":"missing","selected":null,"binding_ids":[],"eligible_bindings":0},{"role":"model","status":"missing","selected":null,"binding_ids":[],"eligible_bindings":0},{"role":"year","status":"missing","selected":null,"binding_ids":[],"eligible_bindings":0}],"managed":false,"version":1,"identity_snapshot":{"make":"Ford","year":\#(year),"model":"Mustang"}}}"#
    }

    private func marks(_ json: String) throws -> [VehicleIdentityMark] {
        try JSONDecoder().decode([VehicleIdentityMark].self, from: Data(json.utf8))
    }
    private func artwork(_ json: String) throws -> IdentityArtworkRead {
        try JSONDecoder().decode(IdentityArtworkRead.self, from: Data(json.utf8))
    }
    private func chip(_ m: VehicleIdentityMark) -> ProfileHeaderHUDChip {
        ProfileHeaderHUDChip(id: "mark:\(m.id)", kind: .identityMark, prefix: nil, label: m.displayLabel,
                             subLabel: m.eraShortLabel, rpoCode: m.rpoCode, mark: m)
    }
    /// What each identity chip draws, by chip label.
    private func faces(_ rows: [VehicleIdentityMark], art: IdentityArtworkRead?, year: Int) -> [String: VehicleEraLettering] {
        let candidates = VehicleEraMarks.candidates(marks: rows, artwork: art)
        var out: [String: VehicleEraLettering] = [:]
        for m in rows {
            out[m.displayLabel] = ProfileHeaderBlock.chipLettering(chip: chip(m), make: "Ford", year: year, candidates: candidates)
        }
        return out
    }

    // MARK: Live data

    func testTheResolverMatchesYearsButFordHasOneRowForEveryEra() throws {
        let a = try marks(live1965), b = try marks(live2025)
        XCTAssertEqual(a.map(\.markKind).sorted(), ["marque_emblem", "model_wordmark"])
        XCTAssertEqual(b.map(\.markKind), ["marque_emblem"], "the 1964–73 script is not returned for 2025: years are matched")
        let make65 = try XCTUnwrap(a.first { $0.markKind == "marque_emblem" })
        let make25 = try XCTUnwrap(b.first)
        XCTAssertEqual(make65.id, make25.id, "root cause: one 1903–2035 Ford row answers for both cars")
        XCTAssertFalse(VehicleEraMarks.mayDraw(make65, year: 1965, hasAssetRow: false), "hand-typed, no source: never drawn")
    }

    func testThe1965And2025MustangsDrawDifferentMakeMarksToday() throws {
        let f65 = faces(try marks(live1965), art: try artwork(liveArtwork(year: 1965)), year: 1965)
        let f25 = faces(try marks(live2025), art: try artwork(liveArtwork(year: 2025)), year: 2025)
        // 1965: no sourced period mark exists and the bundled script is dated from 1976, so the make is its name.
        XCTAssertEqual(f65["FORD"], .text("Ford"))
        // 2025: the bundled current wordmark.
        XCTAssertEqual(f25["FORD"], .bundled("Ford"))
        XCTAssertNotEqual(f65["FORD"], f25["FORD"])
        // The 1965 model chip is its word until the 1964–73 script has a source; the 2025 car has no such chip.
        XCTAssertEqual(f65["MUSTANG"], .text("MUSTANG"))
        XCTAssertNil(f25["MUSTANG"])
    }

    // MARK: When era rows have sources

    private let cut65 = URL(string: "https://nuke.ag/stacks/makes/emblems/ford-mustang-1964-1973-fixture.png")!
    private let cut25 = URL(string: "https://nuke.ag/stacks/makes/emblems/ford-mustang-2024-fixture.png")!

    /// The live 1964–73 row as it would read with a retained source, and a 2024+ row of the same shape.
    private func sourcedModelRows() throws -> [VehicleIdentityMark] {
        let early = live1965.replacingOccurrences(of: #""source_asset_id":null,"fender_placement":"Grille Corral & Fender","public_reference":false"#,
                                                  with: #""source_asset_id":"a-1965","fender_placement":"Grille Corral & Fender","public_reference":true"#)
        let rows = try marks(early)
        XCTAssertTrue(rows.contains { $0.publicReference && $0.sourceAssetId == "a-1965" }, "fixture edit applied")
        let late = #"[{"id":"fixture-mustang-2024","brand":"Ford","family":"Mustang","vetted":true,"year_start":2024,"year_end":2035,"mark_kind":"model_wordmark","display_label":"MUSTANG","svg_markup":"","provenance_note":"","source_asset_id":"a-2025","public_reference":true}]"#
        return rows + (try marks(late))
    }

    private func art(with assets: [(mark: String, path: String)]) throws -> IdentityArtworkRead {
        let marks = assets.map { #"{"identity_mark_id":"\#($0.mark)","assets":[{"id":"\#($0.mark)-cut","asset_kind":"raster","label":"cut-out","asset_path":"\#($0.path)","mime_type":"image/png"}]}"# }
        return try artwork(#"{"marks":[\#(marks.joined(separator: ","))],"presentation":{"roles":[]}}"#)
    }

    func testSourcedEraRowsGiveEachMustangItsOwnModelMark() throws {
        let rows = try sourcedModelRows()
        let early = try XCTUnwrap(rows.first { $0.yearStart == 1964 })
        let late = try XCTUnwrap(rows.first { $0.yearStart == 2024 })
        let read = try art(with: [(early.id, cut65.path), (late.id, cut25.path)])
        let candidates = VehicleEraMarks.candidates(marks: rows, artwork: read)
        let l65 = VehicleEraMarks.chipLettering(mark: early, label: "MUSTANG", year: 1965, candidates: candidates)
        let l25 = VehicleEraMarks.chipLettering(mark: late, label: "MUSTANG", year: 2025, candidates: candidates)
        XCTAssertEqual(l65, .ledger(early, image: cut65))
        XCTAssertEqual(l25, .ledger(late, image: cut25))
        XCTAssertNotEqual(l65, l25)
        // The 1964–73 script never reaches a 2025 car, even as a kin mark of the same kind.
        XCTAssertEqual(VehicleEraMarks.chipLettering(mark: early, label: "MUSTANG", year: 2025,
                                                     candidates: candidates.filter { $0.mark.id == early.id }), .text("MUSTANG"))
    }

    func testAnEraRowBeatsTheAllYearsRowSoTheCarsDoNotShareIt() throws {
        let wide = try marks(live2025)[0]
        let wideSourced = try JSONDecoder().decode(VehicleIdentityMark.self, from: Data(
            #"{"id":"\#(wide.id)","brand":"Ford","year_start":1903,"year_end":2035,"mark_kind":"marque_emblem","display_label":"FORD","public_reference":true,"source_asset_id":"a-wide"}"#.utf8))
        let block = try JSONDecoder().decode(VehicleIdentityMark.self, from: Data(
            #"{"id":"fixture-ford-block-1964","brand":"Ford","year_start":1964,"year_end":1975,"mark_kind":"marque_emblem","display_label":"FORD","public_reference":true,"source_asset_id":"a-block"}"#.utf8))
        let wideCut = URL(string: "https://nuke.ag/stacks/makes/emblems/ford-wide-fixture.png")!
        let blockCut = URL(string: "https://nuke.ag/stacks/makes/emblems/ford-block-fixture.png")!
        let candidates = [VehicleEraMarks.Candidate(mark: wideSourced, image: wideCut),
                          VehicleEraMarks.Candidate(mark: block, image: blockCut)]
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Ford", year: 1965, candidates: candidates), .ledger(block, image: blockCut))
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Ford", year: 2025, candidates: candidates), .ledger(wideSourced, image: wideCut))
    }

    // MARK: The make and model chips take the era path

    func testTheMakeChipDrawsADatedMarkWhenNoBindingNamesIt() {
        let ledger = VehicleEraLettering.ledger(try! marks(live2025)[0], image: cut65)
        XCTAssertEqual(IdentityChipFace.resolve(isMakeChip: true, isModelWordmark: false, boundMakeNamesIt: false,
                                                boundModelNamesIt: false, model: "Mustang", allowsBundledMake: true,
                                                lettering: ledger), .lettering(ledger),
                       "a dated mark from the resolver reaches the make chip")
        XCTAssertEqual(IdentityChipFace.resolve(isMakeChip: true, isModelWordmark: false, boundMakeNamesIt: true,
                                                boundModelNamesIt: false, model: "Mustang", allowsBundledMake: true,
                                                lettering: ledger), .boundMake, "this car's own binding still comes first")
        XCTAssertEqual(IdentityChipFace.resolve(isMakeChip: true, isModelWordmark: false, boundMakeNamesIt: false,
                                                boundModelNamesIt: false, model: nil, allowsBundledMake: false,
                                                lettering: .bundled("Ford")), .lettering(.text("Ford")),
                       "a managed car draws no bundled stand-in")
    }

    func testTheModelChipDrawsADatedMarkWhenNoBindingNamesIt() {
        let ledger = VehicleEraLettering.ledger(try! marks(live1965)[0], image: cut65)
        XCTAssertEqual(IdentityChipFace.resolve(isMakeChip: false, isModelWordmark: true, boundMakeNamesIt: false,
                                                boundModelNamesIt: false, model: "Mustang", allowsBundledMake: true,
                                                lettering: ledger), .lettering(ledger))
        XCTAssertEqual(IdentityChipFace.resolve(isMakeChip: false, isModelWordmark: true, boundMakeNamesIt: false,
                                                boundModelNamesIt: true, model: "Mustang", allowsBundledMake: true,
                                                lettering: ledger), .boundModel("Mustang"))
        XCTAssertEqual(IdentityChipFace.resolve(isMakeChip: false, isModelWordmark: false, boundMakeNamesIt: true,
                                                boundModelNamesIt: true, model: "Mustang", allowsBundledMake: true,
                                                lettering: .text("COUPE")), .lettering(.text("COUPE")))
    }
}
