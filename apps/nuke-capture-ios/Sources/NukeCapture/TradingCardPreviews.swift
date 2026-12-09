// TradingCardPreviews.swift — Xcode canvas for the printed trading card (TradingCard, CardPrintKit, CardPrint.metal).
//
// Real rows, copied read-only on 2026-12-03 17:30 UTC as a signed-out reader: market_pulse_live (the lot),
// vehicle_card_face (frame, headline, specs), vehicle_card_foil (set, ink, tier), card_foil_sets and
// card_foil_parallels (the rule rows). The shared card reads the current public artwork and the zone map reads
// card_frame_layers. Photos load from the listing's own URL; offline they draw blank.
// Clocks are re-based to "now plus the hours left at capture" so the cards never print an ended lot.
//
//   creature     1987 Toyota Land Cruiser FJ60 4-Speed: creature frame by rule, Prism set, rare (Ink refractor).
//   battle       1997 Toyota Land Cruiser FZJ80: battle frame by rule, X-Fractor set, rare (Ink refractor).
//   stages       1969 Pontiac Firebird 400: stages frame by rule, Wave set, uncommon (Refractor).
//   tech         1967 Chevrolet Corvette Convertible L68 427/400: tech frame by rule, Wave set, uncommon (Refractor).
//   house        1974 Pontiac Firebird Coupe: house frame by rule, Stripe set, uncommon (Refractor).
//   set_deco     1932 Ford Roadster: tech frame by rule, Deco set, unrated (Base).
//   set_atomic   1957 Chevrolet Bel Air Convertible: battle frame by rule, Atomic set, common (Base).
//   set_speckle  2014 Porsche Panamera: house frame by rule, Speckle set, unrated (Base).
//
// Open this file in Xcode and turn on the canvas (Editor ▸ Canvas, ⌥⌘↩). "Card workbench" is the one to design in:
// pick the car, the frame, the era set, the tier and the zone map, and the card redraws on every save.

#if DEBUG
import SwiftUI

enum TradingCardFixtures {
    struct Car: Identifiable {
        let key: String
        let print: TradingCardPrint
        let photo: URL?
        var id: String { key }
        /// The frame the car's own rule row picks (vehicle_card_face.frame_key).
        var frame: TradingCardFrame { TradingCardFrame(rawValue: print.face?.frameKey ?? "") ?? .house }
    }

    private struct Row: Decodable {
        let key: String, id: String, title: String?, year: Int, make: String, model: String
        let bid: Double, hours_left: Double, no_reserve: Bool, image: String, link: String
        let face: CardFace, foil: CardFoilRecipe
    }

    static let cars: [Car] = {
        let rows: [Row]
        do { rows = try JSONDecoder().decode([Row].self, from: Data(carsJSON.utf8)) } catch {
            Swift.print("TradingCardFixtures: the car rows do not decode: \(error)")
            rows = []
        }
        return rows.map { r in
            let item = ExploreFeedItem(id: "live:" + r.id, kind: .live, title: r.title ?? "\(r.year) \(r.make) \(r.model)", image: r.image, amount: r.bid,
                                       amountLabel: "Current bid", endsAt: Date().addingTimeInterval(r.hours_left * 3600),
                                       source: "Bring a Trailer", location: nil, facts: r.no_reserve ? "No reserve" : nil,
                                       seen: nil, vehicleId: UUID(uuidString: r.id), year: r.year, make: r.make,
                                       model: r.model, link: URL(string: r.link), listingTitle: r.title)
            let print = TradingCardPrint(item: item, face: r.face, foil: r.foil,
                                         rail: ExplorePriceRail.make(item: item, estimate: nil, fresh: false))
            return Car(key: r.key, print: print, photo: NukeImage.thumb(r.image, width: 1080))
        }
    }()

    static func car(_ key: String) -> Car { cars.first { $0.key == key } ?? cars[0] }

    /// The fixture car as another kind of feed row, for the states no open BaT lot covers: "no_reserve", "unknown"
    /// (a refresh omitted the lot), "last_hour" (the bid is stamped with its age) and "ask" (a classified with a
    /// seller and a cylinder count on its face). Any other word is the car as it is.
    static func print(_ car: Car, as state: String) -> TradingCardPrint {
        let o = car.print.item
        let ask = state == "ask"
        var item = ExploreFeedItem(id: ask ? "ask:" + car.key : o.id, kind: ask ? .classified : .live, title: o.title,
                                   image: o.image, amount: o.amount, amountLabel: ask ? "Asking" : o.amountLabel,
                                   endsAt: ask ? nil : (state == "last_hour" ? Date().addingTimeInterval(25 * 60) : o.endsAt),
                                   source: ask ? "Craigslist" : o.source,
                                   location: ask ? "Rancho Santa Margarita, California" : o.location, facts: o.facts,
                                   seen: o.seen, vehicleId: o.vehicleId, year: o.year, make: o.make, model: o.model,
                                   link: o.link, listingTitle: o.listingTitle)
        switch state {
        case "no_reserve": item.noReserve = true
        case "unknown":
            item.liveStatusUnavailable = true
            item.recordUpdatedAt = Date().addingTimeInterval(-12 * 60)
        case "last_hour": item.recordUpdatedAt = Date().addingTimeInterval(-3 * 60)
        case "ask":
            item.postedAt = Date().addingTimeInterval(-3 * 86_400)
            item.postedWord = "posted"
            item.miles = 69_000
        default: item.noReserve = o.noReserve
        }
        return TradingCardPrint(item: item, face: ask ? askFace(car.key) ?? car.print.face : car.print.face,
                                foil: car.print.foil, rail: ask ? nil : car.print.rail)
    }

    /// The car's face with the claims a classified carries: a private seller and eight cylinders.
    private static func askFace(_ key: String) -> CardFace? {
        guard let rows = (try? JSONSerialization.jsonObject(with: Data(carsJSON.utf8))) as? [[String: Any]],
              var face = rows.first(where: { $0["key"] as? String == key })?["face"] as? [String: Any] else { return nil }
        face["seller_type"] = "private"
        face["cylinders"] = 8
        guard let data = try? JSONSerialization.data(withJSONObject: face) else { return nil }
        return try? JSONDecoder().decode(CardFace.self, from: data)
    }

    static let sets: [CardFoilSet] = (try? JSONDecoder().decode([CardFoilSet].self, from: Data(setsJSON.utf8))) ?? []
    static let tiers: [CardFoilParallel] =
        (try? JSONDecoder().decode([CardFoilParallel].self, from: Data(tiersJSON.utf8))) ?? []

    /// The car drawn in another era set and another tier, from the rule rows: what the card would print if its
    /// year or its production count put it there.
    static func print(_ car: Car, set: String? = nil, tier: String? = nil) -> TradingCardPrint {
        var foil = car.print.foil
        if let s = sets.first(where: { $0.key == set }) { foil = foil?.with(pattern: s.pattern, setName: s.name) }
        if let t = tiers.first(where: { $0.tier == tier }) { foil = foil?.retiered(t) }
        return TradingCardPrint(item: car.print.item, face: car.print.face, foil: foil, rail: car.print.rail)
    }

    private static let carsJSON = #"""
[
{"key":"creature","id":"52509e4c-e6f6-4de5-81de-0f808f6eb817","title":null,"year":1987,"make":"TOYOTA","model":"Land Cruiser FJ60 4-Speed","bid":22500,"hours_left":25.4,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/11/20261007_095123-scaled-copy-2026-11-24-5zb-c14d2087f6b32dc8f98b7d170680c66b.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1987-toyota-land-cruiser-fj60-203","face":{"vehicle_id":"52509e4c-e6f6-4de5-81de-0f808f6eb817","frame_key":"creature","frame_name":"Creature","frame_rule":"Name and the headline number (HP is horsepower) across the top, an inset art window with a spec strip under it, two move rows (the price, the clock or what the listing says), a stat bar, a flavour line, the set line and a rarity mark. The field takes the make's ink.","headline_value":"135","headline_label":"HP","headline_basis":"vehicles.horsepower","horsepower":135,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"4.2-Liter 2F Inline-Six"},{"basis":"record","field":"transmission","label":"Trans","value":"4-Speed Manual"},{"basis":"record","field":"drivetrain","label":"Drive","value":"4WD"},{"basis":"record","field":"mileage","label":"Miles","value":"201,000"},{"basis":"record","field":"color","label":"Color","value":"Black"},{"basis":"record","field":"interior_color","label":"Inside","value":"Gray Vinyl"},{"basis":"record","field":"fuel_type","label":"Fuel","value":"Gasoline"},{"basis":"record","field":"body_style","label":"Body","value":"Sport Utility Vehicle [SUV]/Multipurpose Vehicle [MPV]"}],"trim":null,"body":"SUV","photos":146,"seen":1,"vin_present":true,"vin_confidence":100,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":"Gasoline","interior":"Gray Vinyl","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"52509e4c-e6f6-4de5-81de-0f808f6eb817","set_key":"prism","set_name":"Prism","pattern":10,"set_rule":"Eighties and early nineties (1984-1995): a prism refractor of triangular facets.","set_url":"https://en.wikipedia.org/wiki/Radwood","ink":"#BC002D","ink_name":"Red on white","ink_basis":"country","ink_rule":"Japanese racing colours: white with a red sun","ink_url":"https://en.wikipedia.org/wiki/International_motor_racing_colours","cut_deg":203,"cut_x":0.437,"cut_y":0.593,"parallel_key":"ink","parallel_name":"Ink refractor","sat":0.9,"ink_amount":0.75,"gold":0,"strength":0.85,"produced":5008,"tier":"rare","basis":"model_year","production_url":"https://www.coolcruisers.com/lacrsoperyev.html"}},
{"key":"battle","id":"496430ad-73fe-47d2-b9e0-54a61d569a1a","title":"1997 Toyota Land Cruiser FZJ80","year":1997,"make":"Toyota","model":"Land Cruiser FZJ80","bid":17250,"hours_left":25.5,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/08/1Q6A3339-scaled-copy-2026-11-24-w6b-749765550fcd55c6e03dda8574469f5f.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1997-toyota-land-cruiser-fzj80-290","face":{"vehicle_id":"496430ad-73fe-47d2-b9e0-54a61d569a1a","frame_key":"battle","frame_name":"Battle","frame_rule":"A dark angled frame, a cost gem with the headline number, a speed-burst art window, the name in a heavy slanted banner, a skill panel for the price and clock, and the power number at the foot.","headline_value":"230","headline_label":"HP","headline_basis":"vehicles.horsepower","horsepower":230,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"4.7L V8"},{"basis":"record","field":"transmission","label":"Trans","value":"4-Speed Automatic"},{"basis":"record","field":"drivetrain","label":"Drive","value":"4WD/4-Wheel Drive/4x4"},{"basis":"record","field":"mileage","label":"Miles","value":"194,000"},{"basis":"record","field":"title_status","label":"Title","value":"Clean"},{"basis":"record","field":"color","label":"Color","value":"In Black"},{"basis":"record","field":"interior_color","label":"Inside","value":"Gray"},{"basis":"record","field":"fuel_type","label":"Fuel","value":"gasoline"}],"trim":null,"body":"SUV","photos":440,"seen":2,"vin_present":true,"vin_confidence":50,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":"Clean","fuel":"gasoline","interior":"Gray","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"496430ad-73fe-47d2-b9e0-54a61d569a1a","set_key":"xfractor","set_name":"X-Fractor","pattern":11,"set_rule":"Late nineties and noughties (1996-2009): the X-Fractor cross-hatch grid of 1997.","set_url":"https://en.wikipedia.org/wiki/Refractor_card","ink":"#BC002D","ink_name":"Red on white","ink_basis":"country","ink_rule":"Japanese racing colours: white with a red sun","ink_url":"https://en.wikipedia.org/wiki/International_motor_racing_colours","cut_deg":203,"cut_x":0.437,"cut_y":0.593,"parallel_key":"ink","parallel_name":"Ink refractor","sat":0.9,"ink_amount":0.75,"gold":0,"strength":0.85,"produced":4744,"tier":"rare","basis":"model_year","production_url":"https://flexmotor.com/landcruiser-80/landcruiser-80-articles/80-series-land-cruiser-comprehensive-review"}},
{"key":"stages","id":"320b7241-0036-4c45-84de-c8279bce9b79","title":null,"year":1969,"make":"PONTIAC","model":"Firebird 400","bid":42000,"hours_left":96.8,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/11/DSC0976-scaled-copy-2026-11-17-y7d-e25520491c9381a7abf19dee682dbb38.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1969-pontiac-firebird-138","face":{"vehicle_id":"320b7241-0036-4c45-84de-c8279bce9b79","frame_key":"stages","frame_name":"Stages","frame_rule":"A coloured style border, the name and level across the top, the art, and a power-stage ladder down the right edge: the price range rungs the card already has (estimate or similar sales, low to high) with the price marked on it, never a made-up scale.","headline_value":"461","headline_label":"CI","headline_basis":"vehicles.engine_size","horsepower":null,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"461ci V8"},{"basis":"record","field":"transmission","label":"Trans","value":"700R4 Four-Speed Automatic Overdrive"},{"basis":"record","field":"mileage","label":"Miles","value":"19,000"},{"basis":"record","field":"color","label":"Color","value":"Blue"},{"basis":"record","field":"interior_color","label":"Inside","value":"Blue Vinyl"},{"basis":"record","field":"body_style","label":"Body","value":"Convertible"}],"trim":null,"body":"CONVERTIBLE","photos":0,"seen":1,"vin_present":true,"vin_confidence":50,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":null,"interior":"Blue Vinyl","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"320b7241-0036-4c45-84de-c8279bce9b79","set_key":"wave","set_name":"Wave","pattern":8,"set_rule":"Sixties to the muscle-car peak (1960-1972): an op-art wave refractor.","set_url":"https://en.wikipedia.org/wiki/Muscle_car","ink":"#1F4E9C","ink_name":"Racing blue on white","ink_basis":"country","ink_rule":"American racing colours: white with blue","ink_url":"https://en.wikipedia.org/wiki/International_motor_racing_colours","cut_deg":11,"cut_x":0.217,"cut_y":0.077,"parallel_key":"refractor","parallel_name":"Refractor","sat":1,"ink_amount":0.15,"gold":0,"strength":0.75,"produced":87708,"tier":"uncommon","basis":"model_year","production_url":"https://en.wikipedia.org/wiki/Pontiac_Firebird"}},
{"key":"tech","id":"b966bba4-9007-4bad-bbeb-d55818d16d67","title":"1967 Chevrolet Corvette Convertible L68 427/400","year":1967,"make":"CHEVROLET","model":"Corvette Convertible L68 427/400","bid":64500,"hours_left":25.1,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/10/corvette1-scaled-copy-2026-11-13-ni6-3c33679c50209e6d4f81520f6831b4e9.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1967-chevrolet-corvette-convertible-375","face":{"vehicle_id":"b966bba4-9007-4bad-bbeb-d55818d16d67","frame_key":"tech","frame_name":"Tech","frame_rule":"A bevelled metallic frame with cut corners, a type tab, a wide art window, the name on a chamfered plate, the price and clock on a two-cell panel, the stats as a row of hex cells.","headline_value":"1967","headline_label":"YR","headline_basis":"vehicles.year","horsepower":null,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"427ci V8"},{"basis":"record","field":"transmission","label":"Trans","value":"2-Speed Automatic"},{"basis":"record","field":"mileage","label":"Miles","value":"97,000"},{"basis":"record","field":"color","label":"Color","value":"Goodwood Green"},{"basis":"record","field":"interior_color","label":"Inside","value":"Saddle Leather"},{"basis":"record","field":"body_style","label":"Body","value":"Convertible"}],"trim":null,"body":"CONVERTIBLE","photos":112,"seen":1,"vin_present":true,"vin_confidence":50,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":null,"interior":"Saddle Leather","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"b966bba4-9007-4bad-bbeb-d55818d16d67","set_key":"wave","set_name":"Wave","pattern":8,"set_rule":"Sixties to the muscle-car peak (1960-1972): an op-art wave refractor.","set_url":"https://en.wikipedia.org/wiki/Muscle_car","ink":"#D1A33C","ink_name":"Bowtie gold","ink_basis":"make","ink_rule":"Chevrolet: the gold bowtie","ink_url":"https://en.wikipedia.org/wiki/Chevrolet","cut_deg":353,"cut_x":0,"cut_y":0.992,"parallel_key":"refractor","parallel_name":"Refractor","sat":1,"ink_amount":0.15,"gold":0,"strength":0.75,"produced":22940,"tier":"uncommon","basis":"model_year","production_url":"https://www.corvsport.com/1967-corvette-production/"}},
{"key":"house","id":"1f695040-0a02-4bc3-aca9-9d3018d8ea3e","title":"455-Powered 1974 Pontiac Firebird Coupe","year":1974,"make":"PONTIAC","model":"Firebird Coupe","bid":12500,"hours_left":2.0,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/08/IMG_4627-scaled-copy-2026-11-17-3rb-c01d949897f69145cd8a5245df4d411b.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1974-pontiac-firebird-24","face":{"vehicle_id":"1f695040-0a02-4bc3-aca9-9d3018d8ea3e","frame_key":"house","frame_name":"Nuke","frame_rule":"Header strip with the year, name and make, a 6:5 photo, one move (the price and clock), three counts, the set line.","headline_value":"197","headline_label":"HP","headline_basis":"vehicles.horsepower","horsepower":197,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"455ci V8"},{"basis":"record","field":"transmission","label":"Trans","value":"4-Speed Automatic"},{"basis":"record","field":"mileage","label":"Miles","value":"13,000"},{"basis":"record","field":"color","label":"Color","value":"Blue"},{"basis":"record","field":"interior_color","label":"Inside","value":"Blue & Silver"},{"basis":"record","field":"fuel_type","label":"Fuel","value":"Gasoline"},{"basis":"record","field":"body_style","label":"Body","value":"Coupe"}],"trim":"S","body":"COUPE","photos":105,"seen":1,"vin_present":true,"vin_confidence":100,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":"Gasoline","interior":"Blue & Silver","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"1f695040-0a02-4bc3-aca9-9d3018d8ea3e","set_key":"stripe","set_name":"Stripe","pattern":9,"set_rule":"Malaise era (1973-1983): tape-stripe graphics, parallel bands across the card.","set_url":"https://en.wikipedia.org/wiki/Malaise_era","ink":"#1F4E9C","ink_name":"Racing blue on white","ink_basis":"country","ink_rule":"American racing colours: white with blue","ink_url":"https://en.wikipedia.org/wiki/International_motor_racing_colours","cut_deg":11,"cut_x":0.217,"cut_y":0.077,"parallel_key":"refractor","parallel_name":"Refractor","sat":1,"ink_amount":0.15,"gold":0,"strength":0.75,"produced":73729,"tier":"uncommon","basis":"model_year","production_url":"https://en.wikipedia.org/wiki/Pontiac_Firebird_(second_generation)"}},
{"key":"set_deco","id":"e1b0169f-ef85-4bee-8c68-a231fa050d70","title":"383-Powered &#8217;32 Ford Roadster","year":1932,"make":"FORD","model":"Roadster","bid":15450,"hours_left":2.0,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/11/1932_ford_roadster_1932_ford_roadster_eb0d4ceb-5650-4dab-b7c6-0524618ea358-ug3SyX-23db2128ecd16fa9b081837e5949757c-a49601c49678406f0bdd159839d73da9-scaled-17e5ffb9f341c30a1e4aab09d305fb0c.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1932-ford-roadster-295","face":{"vehicle_id":"e1b0169f-ef85-4bee-8c68-a231fa050d70","frame_key":"tech","frame_name":"Tech","frame_rule":"A bevelled metallic frame with cut corners, a type tab, a wide art window, the name on a chamfered plate, the price and clock on a two-cell panel, the stats as a row of hex cells.","headline_value":"383","headline_label":"CI","headline_basis":"vehicles.engine_size","horsepower":null,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"383ci V8"},{"basis":"record","field":"transmission","label":"Trans","value":"4-Speed Automatic"},{"basis":"record","field":"mileage","label":"Miles","value":"2,000"},{"basis":"record","field":"color","label":"Color","value":"Green"},{"basis":"record","field":"interior_color","label":"Inside","value":"Tan Leather"},{"basis":"record","field":"body_style","label":"Body","value":"Roadster"}],"trim":null,"body":"ROADSTER","photos":96,"seen":1,"vin_present":true,"vin_confidence":50,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":null,"interior":"Tan Leather","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"e1b0169f-ef85-4bee-8c68-a231fa050d70","set_key":"deco","set_name":"Deco","pattern":6,"set_rule":"Vintage and pre-war (1919-1945): an Art Deco sunburst, rays from one point.","set_url":"https://en.wikipedia.org/wiki/Art_Deco","ink":"#133A7C","ink_name":"Blue oval","ink_basis":"make","ink_rule":"Ford: the blue oval","ink_url":"https://en.wikipedia.org/wiki/Ford_Motor_Company","cut_deg":133,"cut_x":0.271,"cut_y":0.85,"parallel_key":"base","parallel_name":"Base","sat":0.35,"ink_amount":0.25,"gold":0,"strength":0.55,"produced":null,"tier":"unrated","basis":null,"production_url":null}},
{"key":"set_atomic","id":"24517b91-3c19-4117-b537-a3dddb2c1bbc","title":"1957 Chevrolet Bel Air Convertible","year":1957,"make":"CHEVROLET","model":"Bel Air Convertible","bid":40000,"hours_left":25.0,"no_reserve":false,"image":"https://bringatrailer.com/wp-content/uploads/2026/11/1957_chevrolet_bel-air_IMG_9401-f166089a6b23183af82ed47453522ab2-scaled-1-copy-2026-11-11-6ht-437d9cf00461f0ad02f9569168e874f3.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/1957-chevrolet-bel-air-397","face":{"vehicle_id":"24517b91-3c19-4117-b537-a3dddb2c1bbc","frame_key":"battle","frame_name":"Battle","frame_rule":"A dark angled frame, a cost gem with the headline number, a speed-burst art window, the name in a heavy slanted banner, a skill panel for the price and clock, and the power number at the foot.","headline_value":"283","headline_label":"CI","headline_basis":"vehicles.engine_size","horsepower":null,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"283ci V8"},{"basis":"record","field":"transmission","label":"Trans","value":"2-Speed Automatic"},{"basis":"record","field":"mileage","label":"Miles","value":"186"},{"basis":"record","field":"color","label":"Color","value":"Red"},{"basis":"record","field":"interior_color","label":"Inside","value":"Red & Silver Vinyl"},{"basis":"record","field":"body_style","label":"Body","value":"Convertible"}],"trim":null,"body":"CONVERTIBLE","photos":107,"seen":1,"vin_present":true,"vin_confidence":50,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":null,"interior":"Red & Silver Vinyl","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"24517b91-3c19-4117-b537-a3dddb2c1bbc","set_key":"atomic","set_name":"Atomic","pattern":7,"set_rule":"Post-war (1946-1959): Atomic Age starbursts scattered over the card.","set_url":"https://en.wikipedia.org/wiki/Atomic_Age_(design)","ink":"#D1A33C","ink_name":"Bowtie gold","ink_basis":"make","ink_rule":"Chevrolet: the gold bowtie","ink_url":"https://en.wikipedia.org/wiki/Chevrolet","cut_deg":245,"cut_x":0.759,"cut_y":0.44,"parallel_key":"base","parallel_name":"Base","sat":0.35,"ink_amount":0.25,"gold":0,"strength":0.55,"produced":166426,"tier":"common","basis":"model_year","production_url":"https://chevy.oldcarmanualproject.com/models/production.htm"}},
{"key":"set_speckle","id":"21d6e7ee-9f88-413c-980d-85081baac734","title":"2014 Porsche Panamera","year":2014,"make":"PORSCHE","model":"Panamera","bid":10350,"hours_left":2.0,"no_reserve":true,"image":"https://bringatrailer.com/wp-content/uploads/2026/11/DSC09924-copy-2026-11-25-41t-a68d9adb7a610825cd7695c98220f3c7.jpg?w=470&h=318&crop=1","link":"https://bringatrailer.com/listing/2014-porsche-panamera-20","face":{"vehicle_id":"21d6e7ee-9f88-413c-980d-85081baac734","frame_key":"house","frame_name":"Nuke","frame_rule":"Header strip with the year, name and make, a 6:5 photo, one move (the price and clock), three counts, the set line.","headline_value":"310","headline_label":"HP","headline_basis":"vehicles.horsepower","horsepower":310,"torque":null,"stats":[{"basis":"record","field":"engine_size","label":"Engine","value":"3.6-Liter V6"},{"basis":"record","field":"transmission","label":"Trans","value":"7-Speed PDK"},{"basis":"record","field":"drivetrain","label":"Drive","value":"RWD"},{"basis":"record","field":"mileage","label":"Miles","value":"107,000"},{"basis":"record","field":"color","label":"Color","value":"Carmine Red"},{"basis":"record","field":"interior_color","label":"Inside","value":"Black Leather"},{"basis":"record","field":"fuel_type","label":"Fuel","value":"Gasoline"},{"basis":"record","field":"body_style","label":"Body","value":"Sedan/Saloon"}],"trim":"Base (2WD), 4 (4WD)","body":"SEDAN","photos":0,"seen":1,"vin_present":true,"vin_confidence":100,"card_no":null,"card_total":null,"cylinders":null,"condition":null,"engine_text":null,"title_status":null,"fuel":"Gasoline","interior":"Black Leather","claim_observation_id":null,"claim_url":null,"claim_at":null,"claim_trust":null,"seller_type":null},"foil":{"vehicle_id":"21d6e7ee-9f88-413c-980d-85081baac734","set_key":"speckle","set_name":"Speckle","pattern":12,"set_rule":"Modern (2010 on): a fine speckle refractor.","set_url":"https://en.wikipedia.org/wiki/Refractor_card","ink":"#C9A23F","ink_name":"Crest gold","ink_basis":"make","ink_rule":"Porsche: the Stuttgart crest's gold","ink_url":"https://en.wikipedia.org/wiki/Porsche","cut_deg":355,"cut_x":0.118,"cut_y":0.275,"parallel_key":"base","parallel_name":"Base","sat":0.35,"ink_amount":0.25,"gold":0,"strength":0.55,"produced":null,"tier":"unrated","basis":null,"production_url":null}}
]
"""#

    private static let setsJSON = #"""
[
{"key":"brass","name":"Brass","pattern":5,"rule":"Brass Era (to the end of the First World War): engine-turned guilloche, the jewelled finish on brass-era dashes.","year_min":null,"year_max":1918},
{"key":"deco","name":"Deco","pattern":6,"rule":"Vintage and pre-war (1919-1945): an Art Deco sunburst, rays from one point.","year_min":1919,"year_max":1945},
{"key":"atomic","name":"Atomic","pattern":7,"rule":"Post-war (1946-1959): Atomic Age starbursts scattered over the card.","year_min":1946,"year_max":1959},
{"key":"wave","name":"Wave","pattern":8,"rule":"Sixties to the muscle-car peak (1960-1972): an op-art wave refractor.","year_min":1960,"year_max":1972},
{"key":"stripe","name":"Stripe","pattern":9,"rule":"Malaise era (1973-1983): tape-stripe graphics, parallel bands across the card.","year_min":1973,"year_max":1983},
{"key":"prism","name":"Prism","pattern":10,"rule":"Eighties and early nineties (1984-1995): a prism refractor of triangular facets.","year_min":1984,"year_max":1995},
{"key":"xfractor","name":"X-Fractor","pattern":11,"rule":"Late nineties and noughties (1996-2009): the X-Fractor cross-hatch grid of 1997.","year_min":1996,"year_max":2009},
{"key":"speckle","name":"Speckle","pattern":12,"rule":"Modern (2010 on): a fine speckle refractor.","year_min":2010,"year_max":null}
]
"""#

    private static let tiersJSON = #"""
[
{"tier":"unrated","key":"base","name":"Base","pattern":null,"sat":0.35,"ink_amount":0.25,"gold":0,"strength":0.55,"rule":"No cited production: the set's base foil"},
{"tier":"common","key":"base","name":"Base","pattern":null,"sat":0.35,"ink_amount":0.25,"gold":0,"strength":0.55,"rule":"100,000 or more built: the set's base foil"},
{"tier":"uncommon","key":"refractor","name":"Refractor","pattern":null,"sat":1,"ink_amount":0.15,"gold":0,"strength":0.75,"rule":"10,000 to 99,999 built: full rainbow"},
{"tier":"rare","key":"ink","name":"Ink refractor","pattern":null,"sat":0.9,"ink_amount":0.75,"gold":0,"strength":0.85,"rule":"1,000 to 9,999 built: the rainbow in the make's ink"},
{"tier":"ultra","key":"gold","name":"Gold","pattern":null,"sat":0.7,"ink_amount":0.2,"gold":1,"strength":0.95,"rule":"100 to 999 built: gold"},
{"tier":"grail","key":"superfractor","name":"Superfractor","pattern":4,"sat":1,"ink_amount":0.2,"gold":0.75,"strength":1,"rule":"Under 100 built: the gold spiral"},
{"tier":"one_off","key":"one_of_one","name":"1 of 1","pattern":3,"sat":1,"ink_amount":0.3,"gold":1,"strength":1,"rule":"One built: etched gold"}
]
"""#
}

extension CardFoilRecipe {
    /// This recipe at another tier: the parallel's foil (sat, ink, gold, strength) and the tier the metal and the
    /// set mark read (CardMetal.forTier, CardSetMark).
    func retiered(_ p: CardFoilParallel) -> CardFoilRecipe {
        let w = with(parallel: CardFoilParallel(tier: p.tier, key: p.key, name: p.name, pattern: nil, sat: p.sat,
                                                inkAmount: p.inkAmount, gold: p.gold, strength: p.strength, rule: p.rule))
        return CardFoilRecipe(vehicleId: w.vehicleId, setKey: w.setKey, setName: w.setName, pattern: w.pattern,
                              setRule: w.setRule, setUrl: w.setUrl, ink: w.ink, inkName: w.inkName, inkBasis: w.inkBasis,
                              inkRule: w.inkRule, inkUrl: w.inkUrl, cutDeg: w.cutDeg, cutX: w.cutX, cutY: w.cutY,
                              parallelKey: w.parallelKey, parallelName: w.parallelName, sat: w.sat,
                              inkAmount: w.inkAmount, gold: w.gold, strength: w.strength, produced: w.produced,
                              tier: p.tier, basis: w.basis, productionUrl: w.productionUrl)
    }
}

/// One card as the feed draws it: the frame, the photo with its foil, and the zone map when asked.
struct TradingCardSample: View {
    let frame: TradingCardFrame
    let print: TradingCardPrint
    let photo: URL?
    var zoneMap = false

    var body: some View {
        TradingCard(frame: frame, print: print) {
            NukePhoto(url: photo, maxPixel: 1280).cardFoil(print.foil, sheet: 0)
        }
        .overlay { if zoneMap { CardZoneMapOverlay(frame: frame) } }
    }
}

/// The canvas to design in: one card, every control that changes what it prints.
struct TradingCardWorkbench: View {
    @State private var carKey = TradingCardFixtures.cars.first?.key ?? ""
    /// nil: the frame the car's own rule picks.
    @State private var frame: TradingCardFrame?
    @State private var set = ""
    @State private var tier = ""
    @State private var zoneMap = false
    @State private var layers = false
    /// The era set's emblem (Emblems/emblem-<set>.svg) in Liquid Glass, set on the photo.
    @State private var glassEmblem = true

    var body: some View {
        let car = TradingCardFixtures.car(carKey)
        let shown = frame ?? car.frame
        let print = TradingCardFixtures.print(car, set: set.isEmpty ? nil : set, tier: tier.isEmpty ? nil : tier)
        NavigationStack {
            Form {
                Section {
                    TradingCardSample(frame: shown, print: print, photo: car.photo, zoneMap: zoneMap)
                        .overlay(alignment: .topTrailing) {
                            if glassEmblem, let e = CardEmblem.named(set.isEmpty ? (car.print.foil?.setKey ?? "") : set) {
                                GlassEmblem(emblem: e, tint: print.ink.opacity(0.35), engraving: .white)
                                    .frame(width: 58)
                                    .padding(.top, 64).padding(.trailing, 22)
                            }
                        }
                        .frame(maxWidth: 340)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                Section("Card") {
                    Picker("Car", selection: $carKey) {
                        ForEach(TradingCardFixtures.cars) { c in
                            Text("\(c.print.year ?? "") \(c.print.makeName ?? "") \(c.print.name)").tag(c.key)
                        }
                    }
                    Picker("Frame", selection: $frame) {
                        Text("By rule (\(car.frame.name))").tag(TradingCardFrame?.none)
                        ForEach(TradingCardFrame.allCases) { f in Text(f.name).tag(TradingCardFrame?.some(f)) }
                    }
                    Picker("Era set", selection: $set) {
                        Text("By year (\(car.print.foil?.setName ?? "none"))").tag("")
                        ForEach(TradingCardFixtures.sets) { s in Text(s.name).tag(s.key) }
                    }
                    Picker("Tier", selection: $tier) {
                        Text("By production (\(car.print.foil?.tier ?? "none"))").tag("")
                        ForEach(TradingCardFixtures.tiers) { t in Text("\(t.tier) · \(t.name)").tag(t.tier) }
                    }
                    Toggle("Glass set emblem", isOn: $glassEmblem)
                    Toggle("Zone map", isOn: $zoneMap)
                    Toggle("Layer list", isOn: $layers)
                }
                if layers {
                    Section("\(shown.name) frame, layer by layer") { CardLayerList(frame: shown) }
                }
            }
            .navigationTitle("Card workbench")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct TradingCardPreviewSession: ViewModifier {
    @StateObject private var session = SessionStore()

    func body(content: Content) -> some View {
        content.environmentObject(session)
    }
}

#Preview("Card workbench") {
    TradingCardWorkbench()
        .modifier(TradingCardPreviewSession())
}

/// The eight era-set emblems in Liquid Glass over a real photo, so the glass has something to bend.
struct GlassEmblemSheet: View {
    var body: some View {
        let car = TradingCardFixtures.car("battle")
        ZStack {
            NukePhoto(url: car.photo, maxPixel: 1280).ignoresSafeArea()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NukeSpace.lg), count: 2),
                      spacing: NukeSpace.lg) {
                ForEach(TradingCardFixtures.sets) { s in
                    VStack(spacing: NukeSpace.xs) {
                        if let e = CardEmblem.named(s.key) {
                            GlassEmblem(emblem: e, engraving: .white).frame(width: 110)
                        }
                        Text(s.name).font(.nukeDetail.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, NukeSpace.sm).padding(.vertical, 2)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
            }
            .padding(NukeSpace.lg)
        }
    }
}

#Preview("Glass emblems") {
    GlassEmblemSheet()
}

#Preview("Every frame, one car") {
    let car = TradingCardFixtures.car("creature")
    return NavigationStack { TradingCardGallery(print: car.print, photoURL: car.photo) }
        .modifier(TradingCardPreviewSession())
}

#Preview("Each car in its rule's frame") {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: NukeSpace.md)], spacing: NukeSpace.lg) {
            ForEach(TradingCardFixtures.cars) { c in
                VStack(spacing: NukeSpace.xs) {
                    TradingCardSample(frame: c.frame, print: c.print, photo: c.photo)
                    Text("\(c.frame.name) · \(c.print.foil?.setName ?? "") · \(c.print.foil?.tier ?? "")")
                        .font(.nukeDetail).foregroundStyle(.secondary)
                }
            }
        }
        .padding(NukeSpace.md)
    }
        .modifier(TradingCardPreviewSession())
}

#Preview("Every tier") {
    let car = TradingCardFixtures.car("creature")
    return ScrollView(.horizontal) {
        HStack(spacing: NukeSpace.md) {
            ForEach(TradingCardFixtures.tiers) { t in
                VStack(spacing: NukeSpace.xs) {
                    TradingCardSample(frame: .creature, print: TradingCardFixtures.print(car, tier: t.tier), photo: car.photo)
                        .frame(width: 260)
                    Text("\(t.tier) · \(t.name)").font(.nukeDetail).foregroundStyle(.secondary)
                }
            }
        }
        .padding(NukeSpace.md)
    }
        .modifier(TradingCardPreviewSession())
}

#Preview("Every era set") {
    let car = TradingCardFixtures.car("stages")
    return ScrollView(.horizontal) {
        HStack(spacing: NukeSpace.md) {
            ForEach(TradingCardFixtures.sets) { s in
                VStack(spacing: NukeSpace.xs) {
                    TradingCardSample(frame: car.frame, print: TradingCardFixtures.print(car, set: s.key), photo: car.photo)
                        .frame(width: 260)
                    Text(s.name).font(.nukeDetail).foregroundStyle(.secondary)
                }
            }
        }
        .padding(NukeSpace.md)
    }
        .modifier(TradingCardPreviewSession())
}

#Preview("Creature frame") {
    let car = TradingCardFixtures.car("creature")
    return TradingCardSample(frame: .creature, print: car.print, photo: car.photo).padding(NukeSpace.md)
        .modifier(TradingCardPreviewSession())
}

#Preview("Battle frame") {
    let car = TradingCardFixtures.car("battle")
    return TradingCardSample(frame: .battle, print: car.print, photo: car.photo).padding(NukeSpace.md)
        .modifier(TradingCardPreviewSession())
}

#Preview("Stages frame") {
    let car = TradingCardFixtures.car("stages")
    return TradingCardSample(frame: .stages, print: car.print, photo: car.photo).padding(NukeSpace.md)
        .modifier(TradingCardPreviewSession())
}

#Preview("Tech frame") {
    let car = TradingCardFixtures.car("tech")
    return TradingCardSample(frame: .tech, print: car.print, photo: car.photo).padding(NukeSpace.md)
        .modifier(TradingCardPreviewSession())
}

#Preview("Nuke frame") {
    let car = TradingCardFixtures.car("house")
    return TradingCardSample(frame: .house, print: car.print, photo: car.photo).padding(NukeSpace.md)
        .modifier(TradingCardPreviewSession())
}

#Preview("Arcane frame") {
    let car = TradingCardFixtures.car("creature")
    return TradingCardSample(frame: .arcane, print: car.print, photo: car.photo).padding(NukeSpace.md)
        .modifier(TradingCardPreviewSession())
}

#Preview("Zone map") {
    let car = TradingCardFixtures.car("battle")
    return ScrollView(.horizontal) {
        HStack(spacing: NukeSpace.md) {
            ForEach(TradingCardFrame.allCases) { f in
                TradingCardSample(frame: f, print: car.print, photo: car.photo, zoneMap: true).frame(width: 300)
            }
        }
        .padding(NukeSpace.md)
    }
        .modifier(TradingCardPreviewSession())
}
#endif
