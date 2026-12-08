#if DEBUG
import Foundation

/// Two existing public 1993 Mustangs. Face, photo and foil inputs were read on 2026-12-05.
/// The production fields and their fallback material follow the scoped SQL replay. The board
/// is a test placement with no asking price. It makes no claim about the current sale state.
enum CardProductionFixtures {
    static let sample = ProcessInfo.processInfo.environment["NUKE_FIXTURE_PRODUCTION_VEHICLE"]
    private static let lock = NSLock()
    private static var failedOnce = false
    private static let payload = (try? JSONSerialization.jsonObject(with: Data(snapshot.utf8)) as? [String: [[String: Any]]]) ?? [:]

    static func reply(_ name: String, _ args: [String: Any]) -> (Int, Data)? {
        guard let sample, ["gt", "cobra"].contains(sample) else { return nil }
        let vehicle = sample == "cobra" ? "4235b831-9ca2-4c0f-a6d9-320c9abeaead" : "6d143908-4cbf-49f5-bb3b-b93602099892"
        let value: Any
        switch name {
        case "market_pulse_live": value = ["auctions": []]
        case "classified_ask_board": value = ["population": [:], "asks": payload["asks"]?.filter { $0["vehicle_id"] as? String == vehicle } ?? []]
        case "vehicle_card_face", "vehicle_card_foil", "vehicle_card_production_evidence":
            if name == "vehicle_card_production_evidence", ProcessInfo.processInfo.environment["NUKE_FIXTURE_PRODUCTION_RETRY"] == "1" {
                lock.lock()
                let fail = !failedOnce
                failedOnce = true
                lock.unlock()
                if fail { return (400, Data(#"{"message":"Fixture production source unavailable"}"#.utf8)) }
            }
            let ids = Set((args["p_vehicle_ids"] as? [String] ?? []).map { $0.lowercased() })
            let key = name == "vehicle_card_face" ? "faces" : name == "vehicle_card_foil" ? "foils" : "evidence"
            value = payload[key]?.filter { ids.contains($0["vehicle_id"] as? String ?? "") } ?? []
        case "card_frame_zones": value = payload["zones"] ?? []
        default: return nil
        }
        return (200, (try? JSONSerialization.data(withJSONObject: value)) ?? Data("[]".utf8))
    }

    private static let snapshot = #"""
{
  "asks": [
    {
      "event_id": "proof-4235b831-9ca2-4c0f-a6d9-320c9abeaead",
      "vehicle_id": "4235b831-9ca2-4c0f-a6d9-320c9abeaead",
      "year": 1993,
      "make": "Ford",
      "model": "Mustang SVT Cobra R",
      "title": "1993 Ford Mustang SVT Cobra R",
      "image": "https://bringatrailer.com/wp-content/uploads/2026/10/exterior-6410-scaled-copy-2026-10-05-d2a-17383.jpg?w=470&h=318&crop=1",
      "url": "https://www.ebay.com/itm/168903368549",
      "source": "ebay",
      "ask": 0
    },
    {
      "event_id": "proof-6d143908-4cbf-49f5-bb3b-b93602099892",
      "vehicle_id": "6d143908-4cbf-49f5-bb3b-b93602099892",
      "year": 1993,
      "make": "Ford",
      "model": "Mustang",
      "title": "1993 Ford Mustang GT 2dr Convertible",
      "image": "https://i.ebayimg.com/images/g/s5IAAeSwjKBqR2Nh/s-l1600.jpg",
      "url": "https://www.ebay.com/itm/267862067471",
      "source": "ebay",
      "ask": 0
    }
  ],
  "faces": [
    {
      "body": "HATCHBACK",
      "seen": 2,
      "trim": "SVT Cobra R",
      "stats": [{"basis":"record","field":"engine_size","label":"Engine","value":"302ci V8"},{"basis":"record","field":"transmission","label":"Trans","value":"5-Speed Manual"},{"basis":"record","field":"mileage","label":"Miles","value":"2,900"},{"basis":"record","field":"title_status","label":"Title","value":"Clean"},{"basis":"record","field":"color","label":"Color","value":"Vibrant Red"},{"basis":"record","field":"interior_color","label":"Inside","value":"Opal Grey Cloth & Vinyl"},{"basis":"record","field":"body_style","label":"Body","value":"Hatchback"}],
      "photos": 171,
      "claim_at": "2026-12-04T01:03:35.5+00:00",
      "interior": "Opal Grey Cloth & Vinyl",
      "claim_url": "https://www.ebay.com/itm/168903368549",
      "frame_key": "tech",
      "frame_name": "Tech",
      "frame_rule": "A bevelled metallic frame with cut corners, a type tab, a wide art window, the name on a chamfered plate, the price and clock on a two-cell panel, the stats as a row of hex cells.",
      "vehicle_id": "4235b831-9ca2-4c0f-a6d9-320c9abeaead",
      "claim_trust": 0.55,
      "engine_text": "5.0 Liter V8",
      "seller_type": "dealer",
      "vin_present": true,
      "title_status": "Clean",
      "headline_basis": "vehicles.engine_size",
      "headline_label": "CI",
      "headline_value": "302",
      "vin_confidence": 50,
      "claim_observation_id": "3c5aa13c-56fa-46ee-8ec5-590602b447a9"
    },
    {
      "body": "CONVERTIBLE",
      "fuel": "Gasoline",
      "seen": 7,
      "trim": "GT 2dr Convertible",
      "stats": [{"basis":"record","field":"engine_size","label":"Engine","value":"5.0L Gas V8"},{"basis":"record","field":"transmission","label":"Trans","value":"Automatic 4-Speed"},{"basis":"record","field":"drivetrain","label":"Drive","value":"Rear Wheel Drive"},{"basis":"record","field":"mileage","label":"Miles","value":"29,426"},{"basis":"record","field":"title_status","label":"Title","value":"Clean"},{"basis":"record","field":"color","label":"Color","value":"Red"},{"basis":"record","field":"interior_color","label":"Inside","value":"White"},{"basis":"record","field":"fuel_type","label":"Fuel","value":"Gasoline"}],
      "photos": 40,
      "claim_at": "2026-12-03T10:45:48.344+00:00",
      "interior": "White",
      "claim_url": "https://www.ebay.com/itm/267862067471",
      "cylinders": 8,
      "frame_key": "battle",
      "frame_name": "Battle",
      "frame_rule": "A dark angled frame, a cost gem with the headline number, a speed-burst art window, the name in a heavy slanted banner, a skill panel for the price and clock, and the power number at the foot.",
      "vehicle_id": "6d143908-4cbf-49f5-bb3b-b93602099892",
      "claim_trust": 0.55,
      "seller_type": "dealer",
      "vin_present": true,
      "title_status": "Clean",
      "headline_basis": "vehicles.engine_liters",
      "headline_label": "L",
      "headline_value": "5.0",
      "vin_confidence": 100,
      "claim_observation_id": "1b1ce228-6a33-4acc-b4e9-46e9af3ba614"
    }
  ],
  "foils": [
    {
      "ink": "#133A7C",
      "sat": 0.7,
      "gold": 1,
      "tier": "ultra",
      "basis": "trim",
      "cut_x": 0.892,
      "cut_y": 0.908,
      "cut_deg": 17,
      "ink_url": "https://en.wikipedia.org/wiki/Ford_Motor_Company",
      "pattern": 10,
      "set_key": "prism",
      "set_url": "https://en.wikipedia.org/wiki/Radwood",
      "ink_name": "Blue oval",
      "ink_rule": "Ford: the blue oval",
      "produced": 107,
      "set_name": "Prism",
      "set_rule": "Eighties and early nineties (1984-1995): a prism refractor of triangular facets.",
      "strength": 0.95,
      "ink_basis": "make",
      "ink_amount": 0.2,
      "vehicle_id": "4235b831-9ca2-4c0f-a6d9-320c9abeaead",
      "parallel_key": "gold",
      "parallel_name": "Gold",
      "production_url": "https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra"
    },
    {
      "ink": "#133A7C",
      "sat": 0.35,
      "gold": 0,
      "tier": "unrated",
      "basis": null,
      "cut_x": 0.892,
      "cut_y": 0.908,
      "cut_deg": 17,
      "ink_url": "https://en.wikipedia.org/wiki/Ford_Motor_Company",
      "pattern": 10,
      "set_key": "prism",
      "set_url": "https://en.wikipedia.org/wiki/Radwood",
      "ink_name": "Blue oval",
      "ink_rule": "Ford: the blue oval",
      "produced": null,
      "set_name": "Prism",
      "set_rule": "Eighties and early nineties (1984-1995): a prism refractor of triangular facets.",
      "strength": 0.55,
      "ink_basis": "make",
      "ink_amount": 0.25,
      "vehicle_id": "6d143908-4cbf-49f5-bb3b-b93602099892",
      "parallel_key": "base",
      "parallel_name": "Base",
      "production_url": null
    }
  ],
  "evidence": [
    {
      "tier": "ultra",
      "geography": "not_stated",
      "scope_kind": "variant",
      "source_url": "https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra",
      "vehicle_id": "4235b831-9ca2-4c0f-a6d9-320c9abeaead",
      "period_kind": "model_year",
      "scope_label": "scope: SVT Cobra R only, 1993 model year (Fox body, all Vibrant Red)",
      "uncertainty": "reported",
      "scope_status": "selected",
      "reported_count": 107,
      "source_revision": "f95c176e9e116f051791a984e873f23977cd268ee9cfd2819b9e569b61a899e5",
      "production_row_id": "9a01bd81-de78-4caa-88be-36da2519b7b7"
    },
    {
      "tier": null,
      "geography": "not_stated",
      "scope_kind": "variant",
      "source_url": "https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra",
      "vehicle_id": "4235b831-9ca2-4c0f-a6d9-320c9abeaead",
      "period_kind": "model_year",
      "scope_label": "scope: SVT Cobra street hatchback only, 1993 model year (Fox body)",
      "uncertainty": "reported",
      "scope_status": "variant_unconfirmed",
      "reported_count": 4993,
      "source_revision": "f6c29901f5cb90005784a3625eb96a0c7ef3707d8c99b2392bcbed35ab023a87",
      "production_row_id": "3cf3a927-b19e-44d8-9239-bca99527a414"
    },
    {
      "tier": null,
      "geography": "not_stated",
      "scope_kind": "variant",
      "source_url": "https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra",
      "vehicle_id": "6d143908-4cbf-49f5-bb3b-b93602099892",
      "period_kind": "model_year",
      "scope_label": "scope: SVT Cobra street hatchback only, 1993 model year (Fox body)",
      "uncertainty": "reported",
      "scope_status": "variant_unconfirmed",
      "reported_count": 4993,
      "source_revision": "f6c29901f5cb90005784a3625eb96a0c7ef3707d8c99b2392bcbed35ab023a87",
      "production_row_id": "3cf3a927-b19e-44d8-9239-bca99527a414"
    },
    {
      "tier": null,
      "geography": "not_stated",
      "scope_kind": "variant",
      "source_url": "https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra",
      "vehicle_id": "6d143908-4cbf-49f5-bb3b-b93602099892",
      "period_kind": "model_year",
      "scope_label": "scope: SVT Cobra R only, 1993 model year (Fox body, all Vibrant Red)",
      "uncertainty": "reported",
      "scope_status": "variant_unconfirmed",
      "reported_count": 107,
      "source_revision": "f95c176e9e116f051791a984e873f23977cd268ee9cfd2819b9e569b61a899e5",
      "production_row_id": "9a01bd81-de78-4caa-88be-36da2519b7b7"
    }
  ],
  "zones": [
    {
      "frame_key": "*",
      "zone_key": "set",
      "ord": 11,
      "school_element": "Set symbol, number, rarity",
      "conversion": "The catalogue number locates this vehicle among recorded examples of its make and model. The cabinet number comes from the card cohort. The production mark shows a cited vehicle count whose scope matches this car.",
      "reader": "vehicle_card_numbers; vehicle_card_cohort; vehicle_card_production_evidence; card_production_rarity_scale",
      "reasoning": "Open the source to see the model year, trim, body or region it counted. Other figures remain available with their scope. A numbered physical print has its own issuer receipt."
    }
  ]
}
"""#
}
#endif
