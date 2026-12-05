#if DEBUG
import Foundation

// Frozen public source records from December 5, 2026. The Camaro is an archived Cars & Bids
// episode, presented in a test feed using its actual end date. No sample is written to the server.
enum CardListingVenueFixture: String, CaseIterable {
    case bat, carsAndBids, gr

    // Freeze the board at a point inside the retained episode. The actual close and
    // original link stay intact as time advances on the developer or CI machine.
    static let replayTime: Date? = {
        guard FixtureBackend.isActive, FixtureBackend.scenario == "listing-venue",
              let key = ProcessInfo.processInfo.environment["NUKE_FIXTURE_LISTING_VENUE"],
              let fixture = Self(rawValue: key) else { return nil }
        return ProfileClock.date(fixture == .carsAndBids ? "2026-10-21T18:30:00Z" : "2026-12-05T03:40:00Z")
    }()

    var row: String {
        switch self {
        case .bat:
            #"""
            [
                "e935e88c-c0d5-4a85-b155-3f3bf799338b", 2014, "ASTON MARTIN", "Vanquish Coupe",
                76000, "2026-12-05T18:00:00+00:00", "2026-12-04T23:50:00.504902+00:00", "2026-11-28T13:32:23.925906+00:00",
                "https://bringatrailer.com/wp-content/uploads/2026/11/VKB8530-scaled-copy-2026-11-19-ztd-815723b1f0b17b6ea4795392e65618d1.jpg?w=470&h=318&crop=1", false,
                "https://bringatrailer.com/listing/2014-aston-martin-vanquish-coupe-11", "21k-Mile 2014 Aston Martin Vanquish Coupe",
                80007, 97500, 135000, "c", 33
            ]
            """#
        case .carsAndBids:
            #"""
            [
                "7e46ca6c-f8c2-456d-83b8-55e2348a52e9", 2020, "Chevrolet", "Camaro ZL1 Coupe Hertz/Hendrick Motorsports Edition",
                null, "2026-10-21T18:54:00+00:00", null, null,
                "https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=70/4615f7df60f9e7da8f33568c1727091ab1eb1c0d/photos/exterior/rGML2yqo-5ub9PNv/edit/KThMq.jpg", null,
                "https://carsandbids.com/auctions/KPAo0MXL/2020-chevrolet-camaro-zl1-coupe-hertz-hendrick-motorsports-edition", null,
                null, null, null, null, null
            ]
            """#
        case .gr:
            #"""
            {
              "vehicle_id": "3d10334e-c219-45f9-97d2-9e737d1cd54b",
              "event_id": "e763f518-680d-4d86-8a5d-280014596977",
              "source": "GR Auto Gallery",
              "url": "https://www.grautogallery.com/vehicles/b6786-k/1958-chevrolet-bel-air",
              "year": 1958,
              "make": "Chevrolet",
              "model": "Bel Air",
              "image": "https://cdn.dealeraccelerate.com/ag/1/18434/1975164/1920x1440/1958-chevrolet-bel-air",
              "first_seen_at": "2026-12-05T02:59:14.205569+00:00",
              "listed_at": "2026-12-05T02:59:14.205569+00:00"
            }
            """#
        }
    }

    var face: String {
        switch self {
        case .bat:
            #"""
            {
              "vehicle_id": "e935e88c-c0d5-4a85-b155-3f3bf799338b",
              "frame_key": "house",
              "frame_name": "Nuke",
              "frame_rule": "Header strip with the year, name and make, a 6:5 photo, one move (the price and clock), three counts, the set line.",
              "headline_value": "5.9",
              "headline_label": "L",
              "headline_basis": "vehicles.engine_liters",
              "stats": [
                {
                  "basis": "record",
                  "field": "engine_size",
                  "label": "Engine",
                  "value": "5.9-Liter AM29 V12"
                },
                {
                  "basis": "record",
                  "field": "transmission",
                  "label": "Trans",
                  "value": "6-Speed Automatic"
                },
                {
                  "basis": "record",
                  "field": "mileage",
                  "label": "Miles",
                  "value": "21,000"
                },
                {
                  "basis": "record",
                  "field": "color",
                  "label": "Color",
                  "value": "Carbon Black"
                },
                {
                  "basis": "record",
                  "field": "interior_color",
                  "label": "Inside",
                  "value": "All Pure Black Leather"
                },
                {
                  "basis": "record",
                  "field": "fuel_type",
                  "label": "Fuel",
                  "value": "Gasoline"
                },
                {
                  "basis": "record",
                  "field": "body_style",
                  "label": "Body",
                  "value": "Coupe"
                }
              ],
              "body": "COUPE",
              "photos": 97,
              "seen": 1,
              "vin_present": true,
              "vin_confidence": 100,
              "fuel": "Gasoline",
              "interior": "All Pure Black Leather"
            }
            """#
        case .carsAndBids:
            #"""
            {
              "vehicle_id": "7e46ca6c-f8c2-456d-83b8-55e2348a52e9",
              "frame_key": "creature",
              "frame_name": "Creature",
              "frame_rule": "Name and the headline number (HP is horsepower) across the top, an inset art window with a spec strip under it, two move rows (the price, the clock or what the listing says), a stat bar, a flavour line, the set line and a rarity mark. The field takes the make's ink.",
              "headline_value": "2020",
              "headline_label": "YR",
              "headline_basis": "vehicles.year",
              "stats": [
                {
                  "basis": "record",
                  "field": "engine_size",
                  "label": "Engine",
                  "value": "Supercharged 6.2-Liter V8"
                },
                {
                  "basis": "record",
                  "field": "transmission",
                  "label": "Trans",
                  "value": "Automatic (10-Speed)"
                },
                {
                  "basis": "record",
                  "field": "drivetrain",
                  "label": "Drive",
                  "value": "RWD"
                },
                {
                  "basis": "record",
                  "field": "mileage",
                  "label": "Miles",
                  "value": "14,300"
                },
                {
                  "basis": "record",
                  "field": "title_status",
                  "label": "Title",
                  "value": "Clean (CA)"
                },
                {
                  "basis": "record",
                  "field": "color",
                  "label": "Color",
                  "value": "Black"
                },
                {
                  "basis": "record",
                  "field": "interior_color",
                  "label": "Inside",
                  "value": "Jet Black"
                },
                {
                  "basis": "record",
                  "field": "body_style",
                  "label": "Body",
                  "value": "Coupe"
                }
              ],
              "trim": "ZL1",
              "body": "COUPE",
              "photos": 144,
              "seen": 2,
              "vin_present": true,
              "vin_confidence": 50,
              "title_status": "Clean (CA)",
              "interior": "Jet Black"
            }
            """#
        case .gr:
            #"""
            {
              "vehicle_id": "3d10334e-c219-45f9-97d2-9e737d1cd54b",
              "frame_key": "creature",
              "frame_name": "Creature",
              "frame_rule": "Name and the headline number (HP is horsepower) across the top, an inset art window with a spec strip under it, two move rows (the price, the clock or what the listing says), a stat bar, a flavour line, the set line and a rarity mark. The field takes the make's ink.",
              "headline_value": "1958",
              "headline_label": "YR",
              "headline_basis": "vehicles.year",
              "stats": [
                {
                  "basis": "record",
                  "field": "transmission",
                  "label": "Trans",
                  "value": "Automatic"
                }
              ],
              "photos": 1,
              "seen": 1,
              "vin_present": true,
              "vin_confidence": 50
            }
            """#
        }
    }

    func response(path: String) -> (Int, Data)? {
        let result: String
        switch path {
        case "/rest/v1/rpc/market_pulse_live":
            result = "{\"auctions\":[" + (self == .gr ? "" : row) + "]}"
        case "/rest/v1/rpc/classified_ask_board":
            result = "{\"population\":{},\"asks\":[" + (self == .gr ? row : "") + "]}"
        case "/rest/v1/rpc/vehicle_card_face":
            result = "[" + face + "]"
        default: return nil
        }
        return (200, Data(result.utf8))
    }
}
#endif
