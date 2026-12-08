import XCTest
@testable import NukeCapture

/// The price headline's sold form (`vehicle_sale_read`): lenient decoding and the lines built from it. Every
/// value here is invented for the test.
final class VehicleSaleReadTests: XCTestCase {
    private func read(_ json: String) throws -> VehicleSaleRead {
        try JSONDecoder().decode(VehicleSaleRead.self, from: Data(json.utf8))
    }

    /// A sold car with a verdict, a range, three rungs and two remarks. `worth` and `extra` are spliced in.
    private func sold(price: String = "30700", verdict: String = #"{"n":19,"pct":78.9,"label":"over","rule_id":"quartile_v1_over","rung_key":"year_variant","condition":"unmeasured","condition_adjusted":false}"#,
                      worth: String = #"{"low":27300,"mid":35900,"high":51400,"as_of":"2026-11-20T10:00:00+00:00","index":"change_only","index_held":null,"index_held_reason":"no_series","index_12m":{"change":0.031,"low":-0.02,"high":0.08,"verdict":"too few to tell","repeat_sale_pairs":3},"method":"rank_held","rungs_used":["year_variant","year"],"mid_rung_key":"year_variant","newest_sale_on":"2026-09-12"}"#,
                      unknowns: String = #"["condition","knowledge_as_of","index_held"]"#) -> String {
        """
        {"sale":{"price":\(price),"venue":"Example Auctions","source":"vehicle_price_facts","sold_on":"2022-06-14","currency":"USD",
                 "event_id":"00000000-0000-4000-8000-0000000000e1","venue_slug":"example","page":"https://example.org/lots/7",
                 "fold_usd":\(price),"fold_sold_on":"2022-06-14","sold_basis":"status"},
         "verdict_then":\(verdict),
         "worth_now":\(worth),
         "rungs":[
          {"rank":1,"label":"1968 Example · manual","min_n":10,"n_now":4,"decides":false,"in_range":true,"n_before":6,"pct_then":62.9,
           "rung_key":"year_variant_gearbox","eligible_now":false,"eligible_then":false,"rank_held_now":null,"p50_before":21100,"a_new_key":{"x":1}},
          {"rank":2,"label":"1968 Example","min_n":10,"n_now":21,"decides":true,"in_range":true,"n_before":19,"pct_then":78.9,
           "rung_key":"year_variant","eligible_now":true,"eligible_then":true,"rank_held_now":35900},
          {"label":"a rung with no key"},
          {"rank":8,"label":"all years Example","min_n":10,"n_now":617,"decides":false,"in_range":false,"n_before":323,"pct_then":53.4,
           "rung_key":"family","eligible_now":true,"eligible_then":true,"rank_held_now":28400}],
         "remarks":{"n_comments":96,"n_analysed":41,"n_items":3,"n_bids":27,"method":"phrase_rule","bound_by":"source_url",
                    "closed_at":"2022-06-14T20:00:00+00:00","close_basis":"event_end_timestamp","n_on_other_pages":0,
                    "episode_page":"example.org/lots/7","items":[
          {"low":24500,"high":29500,"kind":"guess","stance":"fair","excerpt":"My guess is 24 to 29","is_seller":false,
           "posted_at":"2022-06-09T15:10:00+00:00","comment_id":"00000000-0000-4000-8000-0000000000c1","after_close":false,"standing_bid":20750},
          {"low":null,"high":null,"kind":"remark","stance":"low","excerpt":"This one should bring a good deal more","is_seller":true,
           "posted_at":"2022-06-11T09:30:00+00:00","comment_id":"00000000-0000-4000-8000-0000000000c2","after_close":null},
          {"kind":"remark","stance":"high","excerpt":"Plenty paid for a driver","posted_at":"2022-06-15T12:00:00+00:00","after_close":true}]},
         "subject":{"brand":"Example"},"windows":{"clock":"event_time"},
         "unknowns":\(unknowns)}
        """
    }

    // MARK: Decoding

    func testTheDocumentDecodesWithUnknownKeysIgnoredAndMissingKeysNil() throws {
        let r = try read(sold())
        XCTAssertEqual(r.sale?.price, 30700)
        XCTAssertEqual(r.sale?.soldOn, "2022-06-14")
        XCTAssertEqual(r.sale?.venue, "Example Auctions")
        XCTAssertEqual(r.verdict?.label, "over")
        XCTAssertEqual(r.verdict?.pct, 78.9)
        XCTAssertEqual(r.verdict?.n, 19)
        XCTAssertEqual(r.verdict?.rungKey, "year_variant")
        XCTAssertEqual(r.verdict?.conditionAdjusted, false)
        XCTAssertEqual(r.worthNow?.low, 27300)
        XCTAssertEqual(r.worthNow?.mid, 35900)
        XCTAssertEqual(r.worthNow?.high, 51400)
        XCTAssertEqual(r.worthNow?.index, "change_only")
        XCTAssertEqual(r.worthNow?.indexHeldReason, "no_series")
        XCTAssertEqual(r.worthNow?.rungsUsed, ["year_variant", "year"])
        XCTAssertEqual(r.worthNow?.newestSaleOn, "2026-09-12")
        // No index-held figure in this read: nil, and nothing is made up for it.
        XCTAssertNil(r.worthNow?.indexHeld)
        XCTAssertNil(VehicleSaleRules.indexHeldLine(r.worthNow?.indexHeld))
        // A rung with no key is left out; the others stand, in the reader's order, with the deciding one marked.
        XCTAssertEqual(r.rungs.map(\.rungKey), ["year_variant_gearbox", "year_variant", "family"])
        XCTAssertEqual(r.rungs.filter(\.decides).map(\.rungKey), ["year_variant"])
        XCTAssertNil(r.rungs[0].rankHeldNow)
        XCTAssertEqual(r.rungs[1].rankHeldNow, 35900)
        XCTAssertEqual(r.rungs[2].nNow, 617)
        // Remarks: after_close is true, false or not known; a missing is_seller is not the seller.
        XCTAssertEqual(r.remarks?.nComments, 96)
        XCTAssertEqual(r.remarks?.nAnalysed, 41)
        XCTAssertEqual(r.remarks?.items.map(\.afterClose), [false, nil, true])
        XCTAssertEqual(r.remarks?.items.map(\.isSeller), [false, true, false])
        XCTAssertEqual(r.remarks?.items.first?.low, 24500)
        XCTAssertEqual(r.unknowns, ["condition", "knowledge_as_of", "index_held"])
        XCTAssertEqual(r.rungs.map(\.inRange), [true, true, false])
        XCTAssertEqual(r.remarks?.items.map(\.standingBid), [20750, nil, nil])
    }

    func testTheIndexHeldFigureIsOptionalAndKeptApartFromTheRange() throws {
        let worth = #"{"low":27300,"mid":35900,"high":51400,"method":"rank_held","index":{"state":"built"},"index_held":{"mid":33700,"low":30900,"high":36100,"method":"hedonic_v1","change":0.0391,"n":38,"n_then":57,"verdict":"too few to tell","reader":"family_price_index_read","interval":"low = now low over then high","fitted_at":"2026-11-19T08:00:00+00:00","period_now":"2026-07-01","period_then":"2022-04-01","period_kind":"quarter"}}"#
        let r = try read(sold(worth: worth))
        XCTAssertEqual(r.worthNow?.indexHeld?.mid, 33700)
        XCTAssertEqual(r.worthNow?.indexHeld?.n, 38)
        XCTAssertEqual(r.worthNow?.indexHeld?.verdict, "too few to tell")
        // An index that is no longer a word is left unread; the rest of the range still decodes.
        XCTAssertNil(r.worthNow?.index)
        // Two lines, two names: the index figure never changes the rank-held line.
        XCTAssertEqual(VehicleSaleRules.worthLine(r.worthNow), "Worth now $27.3k–$51.4k · $35.9k at the same rank")
        // The index's own verdict is printed as worded unless it is a plain direction.
        XCTAssertEqual(VehicleSaleRules.indexHeldLine(r.worthNow?.indexHeld), "Index-held $30.9k–$36.1k · $33.7k · too few to tell")
        for direction in ["up", "down", "flat"] {
            let plain = try read(sold(worth: "{\"low\":1000,\"mid\":1000,\"high\":1000,\"index_held\":{\"low\":30900,\"mid\":33700,\"high\":36100,\"verdict\":\"\(direction)\"}}"))
            XCTAssertEqual(VehicleSaleRules.indexHeldLine(plain.worthNow?.indexHeld), "Index-held $30.9k–$36.1k · $33.7k", direction)
        }
        // A null or empty index_held is no figure.
        XCTAssertNil(try read(sold(worth: #"{"low":1000,"mid":1000,"high":1000,"index_held":null}"#)).worthNow?.indexHeld)
        XCTAssertNil(try read(sold(worth: #"{"low":1000,"mid":1000,"high":1000,"index_held":{"method":"hedonic_v1"}}"#)).worthNow?.indexHeld)
        let one = try read(sold(worth: #"{"low":1000,"mid":1000,"high":1000,"index_held":{"mid":41700}}"#))
        XCTAssertEqual(VehicleSaleRules.indexHeldLine(one.worthNow?.indexHeld), "Index-held $41.7k")
    }

    func testACarWithNoRecordedSaleDrawsNothing() throws {
        // What the reader answers for an unsold car: an unknown verdict with no sale. That is not "too few to judge".
        let unsold = try read(#"{"sale":null,"rungs":[],"remarks":null,"unknowns":["sale"],"worth_now":null,"verdict_then":{"n":null,"pct":null,"label":"unknown","rule_id":null,"rung_key":null,"condition":"unmeasured"}}"#)
        XCTAssertNil(unsold.sale)
        XCTAssertEqual(unsold.verdict?.label, "unknown")
        XCTAssertFalse(VehicleSaleRules.draws(unsold, headlinePrice: 30700))
        XCTAssertFalse(VehicleSaleRules.draws(nil, headlinePrice: 30700))
        // A sale whose amount is withheld: the reader names the sale and gives no price. Nothing is drawn under the
        // headline, and nothing is said about thin sales.
        let withheld = try read(#"{"sale":{"page":"https://example.org/lots/9","price":null,"venue":"Example Auctions","source":"vehicle_price_facts","sold_on":"2021-08-17","currency":null,"event_id":null,"fold_usd":11850,"sold_basis":"status","venue_slug":"example","fold_sold_on":"2021-08-17"},"rungs":[],"remarks":null,"unknowns":["sale","sale_amount_withheld"],"worth_now":{"low":null,"mid":null,"high":null,"index_held":null},"verdict_then":{"n":null,"pct":null,"label":"unknown","rule_id":null,"rung_key":null,"condition":"unmeasured","condition_adjusted":false}}"#)
        XCTAssertNotNil(withheld.sale)
        XCTAssertNil(withheld.sale?.price)
        XCTAssertFalse(VehicleSaleRules.draws(withheld, headlinePrice: 11850))
        XCTAssertFalse(VehicleSaleRules.draws(withheld, headlinePrice: nil))
        XCTAssertEqual(VehicleSaleRules.unknownLines(withheld), ["No sale is recorded.", "The sale amount is withheld."])
        // A sold car draws under its own sale price, and not under another price (an ask, a later estimate).
        let r = try read(sold())
        XCTAssertTrue(VehicleSaleRules.draws(r, headlinePrice: 30700))
        XCTAssertFalse(VehicleSaleRules.draws(r, headlinePrice: 34200))
        XCTAssertFalse(VehicleSaleRules.draws(r, headlinePrice: nil))
        // A body that is not the document (null, a list, a string) decodes to an empty read and draws nothing.
        for body in ["null", "[1,2]", "\"x\"", "{}"] {
            let empty = try read(body)
            XCTAssertNil(empty.sale, body)
            XCTAssertEqual(empty.rungs, [], body)
            XCTAssertFalse(VehicleSaleRules.draws(empty, headlinePrice: 30700), body)
        }
    }

    // MARK: The lines

    func testTheVerdictLineIsHisWordsThenTheCounts() throws {
        let r = try read(sold())
        XCTAssertEqual(VehicleSaleRules.verdictLine(r), "Oversold · 79th percentile · 19 like sales then")
        func line(_ label: String, pct: String = "50.0", n: String = "12") throws -> String {
            VehicleSaleRules.verdictLine(try read(sold(verdict: "{\"label\":\"\(label)\",\"pct\":\(pct),\"n\":\(n)}")))
        }
        XCTAssertEqual(try line("under", pct: "13.3", n: "16"), "Undersold · 13th percentile · 16 like sales then")
        XCTAssertEqual(try line("on_the_money", pct: "58.6", n: "29"), "Right on the money · 59th percentile · 29 like sales then")
        XCTAssertEqual(try line("over", pct: "100.0", n: "17"), "Oversold · 100th percentile · 17 like sales then")
        XCTAssertEqual(try line("over", pct: "92", n: "1"), "Oversold · 92nd percentile · 1 like sale then")
        // Ordinals: 11th to 13th are not 11st, 12nd, 13rd.
        XCTAssertEqual([1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 62.9, 78.9, 0].map { VehicleSaleRules.ordinal($0) },
                       ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "63rd", "79th", "0th"])
    }

    func testAnUnknownVerdictOnASoldCarIsStillALineAndADoor() throws {
        let r = try read(sold(verdict: #"{"n":null,"pct":null,"label":"unknown","rule_id":null,"rung_key":null,"condition":"unmeasured","condition_adjusted":false}"#,
                              worth: "null", unknowns: #"["condition","knowledge_as_of","verdict","index_held","worth_now"]"#))
        XCTAssertTrue(VehicleSaleRules.draws(r, headlinePrice: 30700), "the sale is recorded, so the line and its door are drawn")
        XCTAssertEqual(VehicleSaleRules.verdictLine(r), "Too few like sales to judge")
        XCTAssertNil(VehicleSaleRules.verdictBasis(r.verdict))
        // No range was returned: no caption and no spectrum, and none is invented.
        XCTAssertNil(r.worthNow)
        XCTAssertNil(VehicleSaleRules.worthLine(r.worthNow))
        XCTAssertNil(VehicleSaleRules.spectrum(sale: r.sale?.price, worth: r.worthNow))
        XCTAssertEqual(VehicleSaleRules.unknownLines(r), [
            "Condition is not measured. This compares price only.",
            "The newest sale in the data is not stated.",
            "No group has enough like sales to judge the sale.",
            "No price index series is fitted for this model family, so there is no index-held figure.",
            "No group has enough recent like sales to hold a rank today.",
        ])
        // The reader's own answer for this case keeps the range object with every figure null, and rungs that
        // counted nothing: still no caption, no spectrum, and the rungs say what they counted.
        let live = try read(sold(verdict: #"{"n":null,"pct":null,"label":"unknown"}"#,
                                 worth: #"{"low":null,"mid":null,"high":null,"as_of":"2026-11-20T10:00:00+00:00","index":"unbuilt","method":"rank_held","rungs_used":[],"mid_rung_key":null,"newest_sale_on":null}"#))
        XCTAssertNotNil(live.worthNow)
        XCTAssertNil(VehicleSaleRules.worthLine(live.worthNow))
        XCTAssertNil(VehicleSaleRules.spectrum(sale: live.sale?.price, worth: live.worthNow))
        let empty = try JSONDecoder().decode(VehicleSaleRead.Rung.self, from: Data(#"{"rung_key":"year","label":"1941 Example","min_n":10,"n_before":0,"pct_then":null,"n_now":0,"eligible_then":false,"eligible_now":false,"rank_held_now":null,"decides":false}"#.utf8))
        XCTAssertEqual(VehicleSaleRules.rungThen(empty), "Then: no like sales")
        XCTAssertEqual(VehicleSaleRules.rungNow(empty), "Now: no like sales")
        let thin = try JSONDecoder().decode(VehicleSaleRead.Rung.self, from: Data(#"{"rung_key":"family","label":"all years Example","min_n":10,"n_before":5,"pct_then":20.0,"n_now":7,"eligible_then":false,"eligible_now":false,"rank_held_now":null}"#.utf8))
        XCTAssertEqual(VehicleSaleRules.rungThen(thin), "Then: 20th percentile · 5 sales · under 10, not read")
        XCTAssertEqual(VehicleSaleRules.rungNow(thin), "Now: 7 sales · under 10, not read")
        XCTAssertFalse(thin.decides)
        // A label this build does not know reads as unknown, never as a verdict.
        XCTAssertEqual(VehicleSaleRules.verdictWords(try read(sold(verdict: #"{"label":"something_new","pct":50,"n":12}"#))),
                       "Too few like sales to judge")
        XCTAssertNil(VehicleSaleRules.verdictName("something_new"))
        XCTAssertNil(VehicleSaleRules.verdictName(nil))
        // Unknown for another cause is not called thin: the reader's unknowns say which.
        let unranked = try read(sold(verdict: #"{"label":"unknown"}"#, worth: "null", unknowns: #"["condition","knowledge_as_of","currency","verdict","index_held","worth_now"]"#))
        XCTAssertEqual(VehicleSaleRules.verdictLine(unranked), "Not judged: sale currency not confirmed")
        let unfiled = try read(sold(verdict: #"{"label":"unknown"}"#, worth: "null", unknowns: #"["condition","knowledge_as_of","family","verdict"]"#))
        XCTAssertEqual(VehicleSaleRules.verdictLine(unfiled), "Not judged: model family not resolved")
    }

    func testFiguresArePrintedWithoutDroppingADigit() {
        XCTAssertEqual([46500, 81000, 35900, 118300, 16250, 9611, 7300, 940, 175000, 1350000, 0].map { VehicleSaleRules.money($0) },
                       ["$46.5k", "$81k", "$35.9k", "$118.3k", "$16,250", "$9,611", "$7.3k", "$940", "$175k", "$1,350,000", "$0"])
    }

    func testTheWorthLineSaysTheRangeAndTheSameRank() throws {
        XCTAssertEqual(VehicleSaleRules.worthLine(try read(sold()).worthNow), "Worth now $27.3k–$51.4k · $35.9k at the same rank")
        func worth(_ json: String) throws -> String? { VehicleSaleRules.worthLine(try read(sold(worth: json)).worthNow) }
        // A range that is one figure is said as one figure.
        XCTAssertEqual(try worth(#"{"low":7300,"mid":7300,"high":7300}"#), "Worth now $7.3k at the same rank")
        // The middle may sit on an end; it is still the reader's middle.
        XCTAssertEqual(try worth(#"{"low":29900,"mid":37100,"high":37200}"#), "Worth now $29.9k–$37.2k · $37.1k at the same rank")
        XCTAssertEqual(try worth(#"{"low":35900,"mid":35900,"high":44100}"#), "Worth now $35.9k–$44.1k · $35.9k at the same rank")
        // Missing members are left out, not filled in.
        XCTAssertEqual(try worth(#"{"low":27300,"high":51400}"#), "Worth now $27.3k–$51.4k")
        XCTAssertEqual(try worth(#"{"mid":35900}"#), "Worth now $35.9k at the same rank")
        XCTAssertNil(try worth(#"{"method":"rank_held"}"#))
        // The longest live shape (six figures, not round) is one line of text.
        XCTAssertEqual(try worth(#"{"low":118350,"mid":122475,"high":126725}"#), "Worth now $118,350–$126,725 · $122,475 at the same rank")
    }

    func testTheSaleMarkSitsOnTheRangeOrIsPinnedWithItsPrice() throws {
        let r = try read(sold())
        // Inside the range: a mark between the ends, no price printed beside it.
        let inside = try XCTUnwrap(VehicleSaleRules.spectrum(sale: 30700, worth: r.worthNow))
        XCTAssertEqual(inside.pin, .inside)
        XCTAssertFalse(inside.point)
        XCTAssertNil(inside.pinnedValue)
        XCTAssertEqual(inside.sale, 3400.0 / 24100.0, accuracy: 0.0001, "a place along the line, not a figure")
        XCTAssertGreaterThan(try XCTUnwrap(inside.mid), inside.sale)
        // On an end is inside.
        XCTAssertEqual(VehicleSaleRules.spectrum(sale: 27300, worth: r.worthNow)?.pin, .inside)
        XCTAssertEqual(VehicleSaleRules.spectrum(sale: 51400, worth: r.worthNow)?.pin, .inside)
        // Above the range: pinned at the high end, the sale price printed.
        let above = try XCTUnwrap(VehicleSaleRules.spectrum(sale: 60200, worth: r.worthNow))
        XCTAssertEqual(above.pin, .above)
        XCTAssertEqual(above.sale, 1)
        XCTAssertEqual(above.pinnedValue, "$60.2k")
        // Below the range: pinned at the low end.
        let below = try XCTUnwrap(VehicleSaleRules.spectrum(sale: 16250, worth: r.worthNow))
        XCTAssertEqual(below.pin, .below)
        XCTAssertEqual(below.sale, 0)
        XCTAssertEqual(below.pinnedValue, "$16,250")
        // A range that is one figure: a point with no division, the sale on it or pinned beside it.
        let point = try read(sold(worth: #"{"low":7300,"mid":7300,"high":7300}"#)).worthNow
        let over = try XCTUnwrap(VehicleSaleRules.spectrum(sale: 9611, worth: point))
        XCTAssertTrue(over.point)
        XCTAssertEqual(over.pin, .above)
        XCTAssertEqual(over.sale, 1)
        XCTAssertEqual(over.mid, 0.5)
        XCTAssertEqual(over.pinnedValue, "$9,611")
        XCTAssertEqual(VehicleSaleRules.spectrum(sale: 7300, worth: point)?.sale, 0.5)
        XCTAssertEqual(VehicleSaleRules.spectrum(sale: 7300, worth: point)?.pin, .inside)
        XCTAssertEqual(VehicleSaleRules.spectrum(sale: 5150, worth: point)?.sale, 0)
        // No range, no sale, or a range the wrong way round: no spectrum.
        XCTAssertNil(VehicleSaleRules.spectrum(sale: nil, worth: r.worthNow))
        XCTAssertNil(VehicleSaleRules.spectrum(sale: 30700, worth: nil))
        XCTAssertNil(VehicleSaleRules.spectrum(sale: 30700, worth: try read(sold(worth: #"{"low":51400,"high":27300}"#)).worthNow))
        XCTAssertNil(VehicleSaleRules.spectrum(sale: 30700, worth: try read(sold(worth: #"{"mid":35900}"#)).worthNow))
    }

    func testTheDoorsRowsStateEachRungTheRemarksTheUnknownsAndTheRule() throws {
        let zone = ProfileClock.timeZone
        ProfileClock.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        defer { ProfileClock.timeZone = zone }
        let r = try read(sold())
        XCTAssertEqual(VehicleSaleRules.saleLine(r.sale), "$30,700 · Jun 14, 2022 · Example Auctions")
        // A rung too thin to be read says so with the reader's own minimum; an eligible one gives the same rank.
        XCTAssertEqual(VehicleSaleRules.rungThen(r.rungs[0]), "Then: 63rd percentile · 6 sales · under 10, not read")
        XCTAssertEqual(VehicleSaleRules.rungNow(r.rungs[0]), "Now: 4 sales · under 10, not read")
        XCTAssertEqual(VehicleSaleRules.rungThen(r.rungs[1]), "Then: 79th percentile · 19 sales")
        XCTAssertEqual(VehicleSaleRules.rungNow(r.rungs[1]), "Now: 21 sales · $35,900 at the same rank")
        XCTAssertEqual(VehicleSaleRules.rungNow(r.rungs[2]), "Now: 617 sales · $28,400 at the same rank · outside the range")
        // Remarks: the seller marked, before or after close when known, a guess with the reader's own bounds.
        let items = try XCTUnwrap(r.remarks?.items)
        XCTAssertEqual(VehicleSaleRules.remarkLine(items[0]), "before close · guessed $24,500 to $29,500 · at $20,750 bid · Jun 9, 2022")
        XCTAssertEqual(VehicleSaleRules.remarkLine(items[1]), "Seller · Jun 11, 2022")
        XCTAssertEqual(VehicleSaleRules.remarkLine(items[2]), "after close · Jun 15, 2022")
        // Unknowns in plain words, the newest sale by its date; a key with no words is printed as spelled.
        XCTAssertEqual(VehicleSaleRules.unknownLines(r), [
            "Condition is not measured. This compares price only.",
            "Newest sale in the data: Sep 12, 2026.",
            "No price index series is fitted for this model family, so there is no index-held figure.",
        ])
        // A key this build has no words for prints nothing; the closing time and the index's reason have their own.
        XCTAssertEqual(VehicleSaleRules.unknownLines(try read(sold(unknowns: #"["label_variant","some_new_gap",7,"close_instant","remark_episode"]"#))), [
            "The model label carries no variant word to match on.",
            "The closing time is not recorded, only the day. A remark is marked before or after close only where that is certain.",
            "The remarks are matched to the sale by date, not by its listing page.",
        ])
        let short = try read(sold(worth: #"{"low":1000,"mid":1000,"high":1000,"index_held":null,"index_held_reason":"series_does_not_cover_sale"}"#))
        XCTAssertEqual(VehicleSaleRules.unknownLines(short).last, "The price index does not reach back to the sale, so there is no index-held figure.")
        // Comments read with no price remark among them: said with the reader's two counts, and nothing when none were read.
        let quiet = try JSONDecoder().decode(VehicleSaleRead.Remarks.self, from: Data(#"{"n_comments":52,"n_analysed":19,"n_items":0,"items":[]}"#.utf8))
        XCTAssertEqual(VehicleSaleRules.noRemarksLine(quiet), "No price remarks among the 19 of 52 comments read.")
        XCTAssertNil(VehicleSaleRules.noRemarksLine(try XCTUnwrap(r.remarks)))
        XCTAssertNil(VehicleSaleRules.noRemarksLine(try JSONDecoder().decode(VehicleSaleRead.Remarks.self, from: Data(#"{"n_comments":0,"n_analysed":0,"items":[]}"#.utf8))))
        // The rule: the deciding rung's minimum from the read, each range in the rules table's words.
        let rules = try JSONDecoder().decode(LossyList<SaleVerdictRule>.self, from: Data(#"""
        [{"rule_id":"quartile_v1_under","label":"under","pct_range":"[0,25)","active":true,"note":"below the rung's 25th percentile"},
         {"rule_id":"quartile_v1_on","label":"on_the_money","pct_range":"[25,75]","active":true,"note":"inside the middle half"},
         {"rule_id":"quartile_v1_over","label":"over","pct_range":"(75,100]","active":true,"note":"above the rung's 75th percentile"},
         {"rule_id":"x","label":"sideways","note":"not a verdict this build knows"}]
        """#.utf8)).items
        XCTAssertEqual(VehicleSaleRules.ruleLines(r, rules: rules), [
            "The nearest group with at least 10 like sales before the sale decides.",
            "Undersold: below the rung's 25th percentile.",
            "Right on the money: inside the middle half.",
            "Oversold: above the rung's 75th percentile.",
        ])
        // The cited identifier is retained for the technical details disclosure.
        XCTAssertEqual(VehicleSaleRules.ruleLines(r, rules: []),
                       ["The nearest group with at least 10 like sales before the sale decides.", "The verdict's detailed ranges are unavailable."])
        XCTAssertEqual(VehicleSaleRules.ruleIdentifier(r), "quartile_v1_over")
    }

    func testComparisonGroupTitlePreservesRecordedLabelsAndExplainsFallbacks() throws {
        let rungs = try JSONDecoder().decode([VehicleSaleRead.Rung].self, from: Data(#"""
        [{"rung_key":"year","label":"1968 Example"},
         {"rung_key":"year_variant_gearbox"},
         {"rung_key":"span","label":"span"},
         {"rung_key":"a_new_rule","rank":9},
         {"rung_key":"another_new_rule"}]
        """#.utf8))
        XCTAssertEqual(rungs.map(VehicleSaleRules.rungTitle), [
            "1968 Example", "Same model year, variant and gearbox", "Nearby model years",
            "Comparison group 9", "Comparison group",
        ])
    }

    func testARungsSalesAreAskedForInFullOrTheShortfallIsSaid() throws {
        XCTAssertEqual(VehicleSaleRules.membersLimit(expected: 9), 9)
        XCTAssertEqual(VehicleSaleRules.membersLimit(expected: 617), 500, "the members reader returns at most 500")
        XCTAssertEqual(VehicleSaleRules.membersLimit(expected: 0), 1)
        XCTAssertEqual(VehicleSaleRules.membersLimit(expected: nil), 200)
        XCTAssertNil(VehicleSaleRules.membersShortfall(shown: 9, expected: 9))
        XCTAssertEqual(VehicleSaleRules.membersShortfall(shown: 500, expected: 617), "Showing the newest 500 of 617.")
        XCTAssertNil(VehicleSaleRules.membersShortfall(shown: 3, expected: nil))
        // A member row decodes leniently: a string price or a missing vehicle is nil, not a failed list.
        let rows = try JSONDecoder().decode(LossyList<VehicleSaleMember>.self, from: Data(#"""
        [{"vehicle_id":"00000000-0000-4000-8000-0000000000a1","year":1968,"model":"Example","sold_on":"2021-08-17","price":23400,"venue":"Example Auctions","page":"https://example.org/lots/1"},
         {"year":"1968","model":"Example","price":"n/a"}]
        """#.utf8)).items
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].price, 23400)
        XCTAssertEqual(rows[0].year, 1968)
        XCTAssertNil(rows[1].vehicleId); XCTAssertNil(rows[1].price); XCTAssertNil(rows[1].year)
    }
}
