# Our card: the vocabulary, reconciled

Our card has two zone vocabularies and no key between them: `card_zone_doctrine` has 13 zones, `card_frame_zones` has
33 zone keys, and 11 keys are in both. 35 distinct keys exist across the five zone tables, and the Swift enum
`CardZoneKey` has 28 cases, all of them among the 35. Look up a zone key here to see every place that names it, what
draws it, the words a person reads for it, and where two places disagree.

Read: code at commit `2f3c49a7102269718cc067559d28fb061944f43a`; live rows and definitions on 2026-12-30, from about
22:57 to 23:43 AST.

This family covers the names used for the printed card: zones, frames, states, tiers and parallels, density steps and
cases. The names were read in the Swift, in the live rule rows, in the live function bodies and in the database
catalog, and then compared place by place. The database is Supabase project `qkgaybvrernstplzjaam`, read with SELECT
only, rule tables and the catalog only. All times are AST (UTC-4), all on 2026-12-30.

Every `file:line` below also holds at commit `db650482099089d62414e36fdf1784a3061a906f` (committed 2026-12-30 23:45
AST), eight commits later: no card file, test, migration or draft cited here changed between the two. Under
`apps/nuke-capture-ios` only `MarketSlice.swift`, `MarketSoldView.swift` and their fixtures and tests changed.
`docs/PRODUCT_BRIEF.md` did change: the brief's words quoted here are in the newer commit only.

| Sections | File |
|---|---|
| 0 to 5: labels, the places that name a zone, the zone-key matrix, the readers, the disagreements | this file |
| 6 to 11: frame, state, tier, density and case keys, and what ties them | [vocabulary-keys.md](vocabulary-keys.md) |
| 12: one canonical zone list, a proposal | [vocabulary-proposal.md](vocabulary-proposal.md) |
| 13 and 14: what is not covered, and the sources | [vocabulary-not-covered.md](vocabulary-not-covered.md) |

## 0. How each fact is labelled

| Label | Meaning |
|---|---|
| `TC:n` | read in code: `apps/nuke-capture-ios/Sources/NukeCapture/TradingCard.swift`, line n, at the commit above |
| `CM:n` `CD:n` `CC:n` `CZM:n` | the same folder: `CardMarks.swift`, `CardDoctrine.swift`, `CardCompact.swift`, `CardZoneMap.swift` |
| other code | full file name and line, same commit |
| [row 23:01] | a live row, from the registry dump `docs/design/card-anatomy/backend/live/rows/<table>.json`. Its `read_ast` field says 23:01:15 for the zone, frame, layer, state, density, type-role, palette, requirement, datum and imprint tables, 23:01:25 for dress points, dress tiers, foil parallels, foil sets, rarity scale and price points, and 23:01:31 for the cabinet board |
| [row 23:43] | a live row read directly from production for this study, with a SELECT, between 23:42:55 and 23:43:33. These reads matched the dump |
| [live fn] | the function body running in production, dumped to `docs/design/card-anatomy/backend/live/functions/<name>.sql` at about 22:58. This is not the migration file on main |
| [constraint 22:57] | constraints read from production at 22:57:25 (`docs/design/card-anatomy/backend/live/tables.json`); foreign keys from other tables into the card tables at 23:02:42 (`dependencies.json`); triggers at 22:58:43 (`triggers.json`) |
| [migration] | read in a migration file on main. The live object was not compared unless the line says so |
| not found | a grep at this commit returned nothing |
| unknown | not established. No guess is given |

Nothing in this family comes from memory or from a scan. It holds no fact about a reference (Pokémon) card: the
`school_element` texts quoted below are our own rows describing the school a frame copies. Section 12
([vocabulary-proposal.md](vocabulary-proposal.md)) is a proposal; every other section is as found.

## 1. What a writer must not miss

1. There are two zone vocabularies and no key between them. `card_zone_doctrine` has 13 zones. `card_frame_zones` has
   33 zone keys. 11 keys are in both. 35 distinct keys exist across the five zone tables. The Swift enum `CardZoneKey`
   has 28 cases, all of them among the 35.
2. No foreign key joins a frame zone to a doctrine zone. Three things come near one. Three `gate` rows in
   `card_zone_requirements` say in words that `bar` is specs, `move` is analysis and `move2` is the state clock.
   `private.research_card_panels` points an opened panel at a frame-zone rule by one foreign key and at a datum, and so
   at a doctrine zone, by another, for three pairs (`seller` to `seller_type`, `title` to `title_status`, `imprint` to
   `design_credit`). And 11 keys are spelled the same in both. The trigger on `card_frame_layers` ties a layer to a
   frame zone only.
3. The price zone has two keys and they disagree across layers: the doctrine and the density ranks call it `price`,
   the phone taps and titles it as `move`, and the requirement gate says `move` is the analysis zone.
4. `move2` is one key for three things: the auction clock (on the full frames and in the compact body, through
   `k.clock`), the location (compact body only) and "what the listing says" (the rule row).
5. The slab's grade box is keyed `set`. A `grade` zone exists only as an unapplied draft.
6. Five zones are drawn with no zone key on their main door: name, price (when the price sheet is wired), the clock
   (when it can open), the source text (when the sheet is wired) and the art window of the six ordinary frames. Two more
   pieces of the analysis have no key: tech's bar and its range numbers, and the phrase that stands in for a missing band
   on creature, battle and stages (section 5.5).
7. The seventh frame, `graded`, exists only in Swift. No table has a row for it.
8. Three ladders share tier words. `grail` is a dress tier (case 1), a production rarity tier (2 to 99 built) and a
   parallel tier (Superfractor). A card in dress tier `grail` gets the Gold foil, not the Superfractor.
9. The phone never reads `card_zone_requirements`, `card_zone_datums`, `card_type_roles` or the readiness function.
   The words a readiness row uses for a missing input match the requirement keys only in part: 18 of the 28 keys that are
   not gates (section 5.1, item 6).
10. A feed card's foil comes from its dress tier whenever a current cohort row exists, and no dress tier names the
    parallel tiers `grail` or `one_off`. So Superfractor and 1 of 1 are out of reach for a scored car. A cohort row
    counts as current only while its production fields match the present scarcity read (section 8
    ([vocabulary-keys.md](vocabulary-keys.md))).
11. Keys that exist in one layer only: case 0 "Not shelved yet" is a literal in a function; `final_day` is a palette
    case with no state row; `arcane` has weight 0 and no dress tier, so on a feed card only a pin reaches it; `counts` is declared by
    every frame and, where it is reached at all, carries the horsepower (section 5.4).
12. Free text holds most of the links: a frame zone's frame and zone, a requirement's zone, a dress tier's frames,
    a palette's case, the cohort's rarity and case words, the case number, and every Swift key (section 11.3
    ([vocabulary-keys.md](vocabulary-keys.md))). The foreign keys that exist tie the cohort row to
    its tier, frame, parallel, price point and price quantiles, a datum to its doctrine zone, a doctrine zone to its type
    roles, a dress tier and a rarity tier to a parallel tier, a design credit and an opened panel to a frame, an opened
    panel to a frame-zone rule and to a datum, a print edition to a design credit, and a film idiom to a foil set
    (section 11.1).

## 2. The places that name a zone

| # | Place | What it holds | Distinct zone keys | Tied by |
|---|---|---|---|---|
| 1 | `card_zone_doctrine` [row 23:01] | one row per doctrine zone: rank, purpose, shape, palette, absence, overflow, tap | 13 | PK `zone_key`; checks on the enumerated columns; FKs to `card_type_roles` |
| 2 | `card_frame_zones` [row 23:01] | 43 rows, PK `(frame_key, zone_key)`; `frame_key = '*'` is every frame; `school_element`, `conversion`, `reader`, `reasoning` | 33 | regex check on `zone_key` only |
| 3 | `card_frame_layers` [row 23:01] | 105 rows, 97 live and 8 retired; 66 live rows carry a `zone_key`, 31 do not | 22 | trigger `trg_card_frame_layers_zone_check` to place 2 |
| 4 | `card_zone_requirements` [row 23:01] | 31 rows: what a zone needs before it may print (`datum`, `asset`, `gate`) | 22 | none on `zone_key` |
| 5 | `card_zone_datums` [row 23:01] | 34 rows: which zone owns a datum | 13 | FK `zone_key` to place 1; `datum_key` unique |
| 6 | `private.research_card_panels` [constraint 22:57] | one row per zone panel a signed-in person opened | 5 allowed by check [migration] | FK `(rule_frame_key, zone_key)` to place 2; FK `datum_key` to place 5; FK `frame_key` to `card_frames` |
| 7 | `card_zone_readiness(uuid[])` [live fn] | returns `(vehicle_id, zone_key, status, absence_action, missing text[])` | 19 literals | none (literals in the body) |
| 8 | `card_zone_palettes.palette_key`, `card_zone_doctrine.palette_key` [row 23:01] | `state`, `band`, `cell`: one palette key is also a zone key | 1 shared word | none |
| 9 | `card_type_roles.role_key` [row 23:01] | type roles; three share a word with a zone key (`figure`, `name`, `state`) | 3 shared words | FK from place 1 |
| 10 | `vehicle_card_face(uuid[])` [live fn] | the face reader: 29 columns, no zone key | 0 | none |
| 11 | `enum CardZoneKey` (`CM:21-26`) | the tap-route vocabulary | 28 | compile-time only |
| 12 | Swift string keys: `zone("…")`, `prints("…")`, `zoneValue`, `CardZoneSource`, `CardCompactOrder`, `CardCompactZones`, `figureZone` | what a frame actually prints and gates | 22 literal `zone("…")` keys, 10 `prints("…")` keys | a DEBUG assert and unit tests |
| 13 | accessibility identifier `card-zone-<key>` (`TC:814`, `TC:3179`) | set only when the zone has an action | same as place 12 | none |
| 14 | panel titles: `CardZonePresentation.title` (`TC:3083-3108`), `ResearchActivity.swift:372-380`, `nuke_frontend/src/pages/settings/ResearchActivityPage.tsx:49-50` | the words a person reads. The doctrine's `tap` words are rule text no screen prints: the phone reads three other columns of that table (`CD:331-332`) and the web reads none | n/a | none |

Catalog check [row 23:43, 23:42:55]: among card relations, a column named `zone_key` exists in exactly six:
`card_frame_layers`, `card_frame_zones`, `card_zone_datums`, `card_zone_doctrine`, `card_zone_requirements` and
`private.research_card_panels`. A sibling vocabulary exists for film: `film_zone_doctrine.zone_key` holds 8 keys
(caption, credit, figure, label, mark, series, source, stage) [row 23:43, 23:43:07], with `film_zone_assets.zone_key`
(FK to it) and `film_footage_leads.zone_key` (check `= 'stage'`). No foreign key joins film zones to card zones. The
one tie from film to cards is `film_cartoon_idioms.set_key` to `card_foil_sets(key)` [constraint 22:57]. Three film
keys repeat card words: `credit`, `figure`, `source`.

Callers: the phone reads `card_frame_zones` (`TC:3133`), `card_frame_layers` (`CZM:24`), `card_zone_doctrine`
(`CD:331`, three columns only: `zone_key, density_rank, photo_fit`), `card_zone_palettes` (`CD:120`),
`card_density_steps` (`CD:319`) and `card_state_marks` (`CM:124`). `card_zone_requirements`, `card_zone_datums`,
`card_type_roles`, `card_zone_readiness` and `card_zone_coverage` have no caller in `apps`, `nuke_frontend/src` or
`supabase/functions`. Outside SQL files a grep finds them only in four code comments (`TC:410`, `TC:1304`, `CD:8`,
`UnitTests/CardDoctrineTests.swift:157`), one line of `scripts/ci/function-drift-accepted.tsv` and one line of
`docs/features/nuke-grade/HANDOFF.md`. In the database, `private.record_my_research_batch` joins `card_zone_datums`
when it admits an opened panel, and `card_zone_coverage` calls `card_zone_readiness`. The web app and the edge functions name none of the zone tables (grep of
`.ts` and `.tsx`, not found).

## 3. The zone-key matrix

One row per key, in the same order in each table. Order: the 13 doctrine zones by rank, then the frame-zone keys a
frame prints, then keys that are declared and never drawn, then keys with no Swift case. A dash means the place does
not name the key.

### 3.1 Database places

Columns: **doctrine** = `card_zone_doctrine` as `rank · purpose_class · shape · palette_key · absence · overflow`.
**frame zones** = `card_frame_zones` as `frame:ord`. **layers** = live `card_frame_layers` rows as `frame.layer_key`.
**requirements** = `card_zone_requirements` as `req_key(kind)`. **datums** = `card_zone_datums.datum_key`.
**readiness** = whether the live `card_zone_readiness` body emits the key. **research** = whether
`private.research_card_panels` allows the key. All rows [row 23:01], readiness [live fn], research [constraint 22:57].

| Key | doctrine | frame zones | layers | requirements | datums | readiness | research |
|---|---|---|---|---|---|---|---|
| `art` | 1 · art · window · cell · print_unknown · scale; `photo_fit` fit | `*`:4 | arcane.art, arcane.art_foil, battle.art, battle.art_foil, creature.art, creature.art_foil, house.art, house.art_foil, stages.art, stages.art_foil, tech.art_v2, tech.art_foil_v2 | gated_photo(asset) | photos | yes | – |
| `name` | 1 · identity · plate · cell · print_unknown · wrap_then_scale | `*`:2 | arcane.title_bar, battle.name_banner, creature.name, house.name, house.wordmark, stages.name_bar, tech.name_plate_v2 | model_line(datum), model_provenance(datum), period_model_lettering(asset), year(datum) | model, year | yes | – |
| `price` | 1 · market · plate · band · print_unknown · scale | – | – (layers `house.price` and `stages.price` exist with a NULL `zone_key`) | band_palette(asset), price(datum) | price | yes | – |
| `source` | 1 · provenance · mark · cell · print_unknown · scale | `*`:19 | – | venue_mark(asset) | venue | yes | – |
| `state` | 1 · state · tab · state · print_unknown · scale | `*`:1, creature:1 | battle.phase_tab, creature.stage_tab, tech.state_plate | clock(datum), listing_status(datum), state_mark(asset) | clock, days_on_market, no_reserve, state_mark | yes | – |
| `analysis` | 2 · market · bar · band · print_unknown · wrap_then_scale | `*`:20 | tech.market_panel | estimate_or_band(datum) | band, estimate, heat | yes | – |
| `engagement` | 3 · engagement · cell_row · cell · yield (`yields_to` specs) · to_panel | `*`:22 | tech.engagement_row | thread_or_page_counts(datum) | bidders, bids, comments, views, watchers | yes | – |
| `figure` | 3 · identity · hex · band · omit · scale | `*`:3, battle:3, creature:3 | battle.figure, creature.figure, tech.level | horsepower(datum) | headline | yes | – |
| `make` | 4 · identity · mark · cell · omit · scale | `*`:21 | – | canonical_make(datum), period_make_mark(asset) | make | yes | – |
| `location` | 5 · provenance · line · cell · omit · scale | – | – | location(datum) | location | yes | – |
| `specs` | 6 · spec · line · cell · omit · to_panel | `*`:23 | tech.spec_row | specs(datum) | color, drive, engine, interior, mileage, seller_type, title_status, transmission | yes | – |
| `set` | 7 · set · line · cell · omit · to_panel | `*`:11, creature:11 | arcane.set_mark, arcane.set_line, battle.set_mark, battle.set_line, creature.set_line, creature.set_mark, house.set_line, house.set_mark, stages.set_line, stages.set_mark, tech.set_mark, tech.set_line | card_number(datum), cited_production(datum), rarity_tier_mark(asset) | card_number, cohort, production, tier | yes | allowed, no datum |
| `imprint` | 8 · provenance · mark · cell · omit · to_panel | `*`:25 | `*`.publisher_imprint | design_imprint(asset) | design_credit, print_copy | yes | allowed, datum `design_credit` |
| `move` | – | `*`:6, battle:6, creature:6, stages:6 | arcane.rules_box, battle.skill_panel, creature.cost, creature.move, stages.ladder | same_as_analysis(gate) | – | no | – |
| `move2` | – | `*`:7 | creature.move2, house.clock | same_as_state_clock(gate) | – | no | – |
| `bar` | – | `*`:8, tech:8 | arcane.specs, battle.specs, creature.stat_band, stages.specs | same_as_specs(gate) | – | no | – |
| `info` | – | creature:4 | creature.info_strip | – | – | no | – |
| `flavor` | – | `*`:10 | arcane.flavor, creature.flavor_box, stages.flavor | listing_words(datum) | – | yes | – |
| `level` | – | stages:3 | stages.level | – | – | no | – |
| `pt` | – | arcane:7 | arcane.pt | – | – | no | – |
| `combo` | – | battle:4 | battle.combo | – | – | no | – |
| `cost` | – | battle:2 | battle.cost_gem | – | – | no | – |
| `mana` | – | arcane:2 | arcane.year_pip | – | – | no | – |
| `type` | – | arcane:5 | arcane.type_line | – | – | no | – |
| `seller` | – | `*`:15 | – | seller_type(datum) | – (`seller_type` is a datum of `specs`) | yes | allowed, datum `seller_type` |
| `title` | – | `*`:16 | – | title_status(datum) | – (`title_status` is a datum of `specs`) | yes | allowed, datum `title_status` |
| `cylinders` | – | `*`:17 | – | cylinders(datum) | – (no datum row anywhere) | yes | allowed, no datum |
| `credit` | – | `*`:5 | battle.credit, creature.credit, house.credit | photo_source(datum) | – | yes | – |
| `counts` | – | `*`:9 | house.counts | photos_seen_vin(datum) | – | yes | – |
| `claims` | – | battle:18, house:18, tech:18 | – | – | – | no | – |
| `dex` | – | creature:14 | – | – | – | no | – |
| `weakness` | – | creature:12 | – | – | – | no | – |
| `evolves` | – | creature:13 | – | – | – | no | – |
| `pur` | – | stages:9 | – | – | – | no | – |
| `anger` | – | stages:10 | – | – | – | no | – |

Counts from the same rows: doctrine 13; frame zones 33; live layers with a zone 22; requirements 22; datums 13; union
35. In both doctrine and frame zones (11): analysis, art, engagement, figure, imprint, make, name, set, source, specs,
state. Doctrine only (2): `location`, `price`. Frame zones only (22): anger, bar, claims, combo, cost, counts, credit,
cylinders, dex, evolves, flavor, info, level, mana, move, move2, pt, pur, seller, title, type, weakness.

Other doctrine columns [row 23:01]: `label_role` and `value_role` are analysis label/verdict; engagement
label/figure_small; figure label/figure; imprint label/spec; location –/micro; name name_sub/name; price label/figure;
set –/micro; source –/micro; specs label/spec; state –/state; art –/–; make –/–. `run_id` is
`card-zone-doctrine-20261204` for eleven rows, `card-listing-source-marks-20261205` for `source` and
`card-print-imprints-20261205` for `imprint`.

Live layers with no zone key (31) [row 23:01]: `*`.board, `*`.varnish; arcane.border, arcane.frame,
arcane.window_frame; battle.ground, battle.burst, battle.band, battle.band_foil; creature.border, creature.field,
creature.type_badge, creature.window_frame, creature.move_rule; house.border, house.paper, house.keyline,
house.header_rule, house.price, house.counts_rule; stages.border, stages.keyline, stages.night, stages.text_panel,
stages.price; tech.ground, tech.fade_v2, tech.frame, tech.frame_foil, tech.ink_keyline, tech.ink_name. Four of them
carry content and no zone: `house.price` (material type, driven by "feed price + ExplorePriceRail.phrase"),
`stages.price` (type, "feed price + clock"), `creature.type_badge` (mark, "vehicles.make (initial);
vehicle_card_foil.ink") and `tech.ink_name` (type, "vehicle_card_foil.ink_name", which no Swift code draws).
Retired layers (8, all tech, retired 2026-12-04): art, art_foil, clock_cell (zone move2), fade, hex_cells (zone bar),
name_plate (zone name), phase_tab (zone state), price_cell (no zone).

### 3.2 Swift places

Columns: **case** = the `CardZoneKey` case (`CM:21-26`). **declared by** = the frames whose `printedZones` hold it
(`CM:68-81`); "all 7" includes `graded`. **route** = `CardZoneKey.route` (`CM:50-62`). **literal calls** = every
`zone("<key>" …)` call, by grep over `Sources`. **other door** = a kit door that draws the zone without that key.
**gate** = `prints("<key>")` call sites. **identifier** = whether `card-zone-<key>` can appear.

| Key | case | declared by | route | literal calls | other door | gate | identifier |
|---|---|---|---|---|---|---|---|
| `art` | `.art` | all 7 | profile | `TC:2712` (slab only) | house lays the window through `k.window` (`TC:2216`); creature, stages and arcane through `k.flexWindow` (`TC:1134`, `1618`, `2366`); battle (`TC:1366-1381`), tech (`TC:1890-1891`) and the compact body (`CC:313-321`) draw the art view directly. None makes a zone call | none | slab only |
| `name` | `.name` | all 7 | profile | none | `k.name` (`TC:881-888`): a tap gesture and the accessibility action "Open vehicle" | none | never |
| `price` | no case | – | – | none | `k.price` (`TC:891-904`): a keyless button when a price sheet is wired, a plain label when the lot's status is unavailable, else `zone("move")` | none; `price` is a rank key in the built-in ranks (`CD:370`) and in `CardCompactZones.printable` (`CC:72`) | never |
| `source` | `.source` | all 7 | source | `CM:298` (the venue mark), `TC:936` (source text when no sheet is wired), `TC:2900` (the listing's qualifier decals) | `k.source` with a sheet: keyless button (`TC:928-934`) | `TC:2528`, `CC:441` | yes |
| `state` | `.state` | all 7 | panel | `CM:277` (the state mark) | `CardStatePlate` (`TC:2743-2788`) prints the mark through `k.stateMark` and the clock through `k.clock` | none | yes |
| `analysis` | `.analysis` | 6 (not graded) | why | `CM:333`; `TC:667` ("Low ask" on the imprint strip), `TC:1708`, `1801`, `2083`, `2088`, `2834`, `2862`; `CC:378`, `387` | – | `TC:2538` (gates the slab's small grade box), `CC:375` | yes |
| `engagement` | `.engagement` | creature, battle, stages, tech, arcane, graded (not house) | panel | `TC:2447` (arcane, one line of words), `TC:2668` (slab cells); `CD:235` through `CardZoneWrap(key: "engagement")` | – | `TC:1913`, `2814` | yes |
| `figure` | `.figure` | creature, battle, tech | panel | `TC:1117`, `1431`, `1954`; `CC:271` through `figureZone` | – | `TC:1116`, `1345`, `1604`, `1876`, `2388`, `2411`; `CC:270` | yes |
| `make` | `.make` | all 7 | panel | `CM:314` (the make mark), `TC:1471` (battle: the make's name in capitals) | – | `TC:1125`, `1471`, `1682`, `1991`, `2201`, `2202`, `2371`; `CC:279` | yes |
| `location` | `.location` | 6 (not graded) | county | `TC:1160`, `1549`, `1839`, `1900`, `2271`, `2275`, `2475` | the compact body prints the location under `move2` (`CC:392`) | `TC:1083`, `1548`, `1783`, `1899`, `2211`, `2270`, `2426`; `CC:391` | yes at the `full` step, and on tech at `mid` too |
| `specs` | `.specs` | tech only | panel | `TC:2125` (each spec), `TC:2133` ("+n") | – | 13 sites: `TC:1079`, `1080`, `1493`, `1602`, `1780`, `1897`, `1916`, `1918`, `2210`, `2212`, `2423`, `2721`; `CC:397` | yes on tech |
| `set` | `.set` | all 7 | panel | `TC:943` (`k.built`), `TC:1926` (tech footer), `TC:2551` and `TC:2630` (the slab's grade boxes) | – | `TC:1203`, `1388`, `1636`, `1928`, `2298`, `2403`; `CC:444` | yes |
| `imprint` | `.imprint` | all 7 | panel | `TC:662` (the strip under the six frames), `TC:2584` (slab: "ID <cert>" and a barcode) | – | none | yes |
| `move` | `.move` | all 7 | price | `TC:902` (inside `k.price`), `TC:1232` (creature evidence letters, `panel: true`) | – | none | yes on the creature's evidence letters; on the price label only when no price sheet is wired |
| `move2` | `.move2` | all 7 | clock | `TC:922` (inside `k.clock`), `CC:392` (compact body: the location label) | – | none of its own; the compact call sits under `prints("location")` | yes |
| `bar` | `.bar` | all 7 | panel | `TC:2926` ("+n"), `TC:2932` ("n specs"); the default of `CardFace.zone(of:)` (`TC:170`) for every spec other than the three listing facts | – | none of its own; callers gate on `prints("specs")` | yes |
| `info` | `.info` | creature | panel | `TC:1142` | – | `TC:1141` | yes |
| `flavor` | `.flavor` | 6 (not graded) | panel | `TC:1186`, `1545`, `1835`, `2482` | – | `TC:1081`, `1082`, `1494`, `1781`, `1782`, `2424`, `2425` | yes |
| `level` | `.level` | stages | panel | `TC:1651`; `CC:271` through `figureZone` | – | gated by `prints("figure")` (`TC:1604`) | yes |
| `pt` | `.pt` | arcane | panel | `TC:2389` | – | gated by `prints("figure")` (`TC:2388`) | yes |
| `combo` | `.combo` | battle | panel | `TC:1424` | – | inside the figure block | yes |
| `cost` | `.cost` | battle | panel | `TC:1417`: `k.zone("cost", Color.clear)` laid over the gem | – | gated by `prints("figure")` (`TC:1345`, `1403`) | never: the call sits inside the gem, which is hidden from accessibility (`TC:1417-1418`) |
| `mana` | `.mana` | arcane | panel | `TC:2354` | – | none | yes |
| `type` | `.type` | arcane | panel | `TC:2372` | – | gated by `prints("make")` (`TC:2371`) | yes |
| `seller` | `.seller` | all 7 | panel | none; reached through `CardFace.zone(of:)` (`TC:166`) | – | – | yes |
| `title` | `.title` | all 7 | panel | none; through `zone(of:)` (`TC:167`) | – | – | yes |
| `cylinders` | `.cylinders` | all 7 | panel | none; through `zone(of:)` (`TC:168`) | – | – | yes |
| `credit` | `.credit` | creature only | source | none | – | – | never |
| `counts` | `.counts` | all 7 | panel | none; `zone(of:)` returns it only for a spec with no `field` (`TC:169`) | – | – | in one case, on the house frame, where it carries the horsepower (section 5.4) |
| `claims`, `dex`, `weakness`, `evolves`, `pur`, `anger` | no case | – | – | none | – | – | never |

How a zone call behaves (`TC:803-818`): `zone(_ key: String, …)` takes any string. In DEBUG it asserts the key is a
`CardZoneKey` the frame declares (`TC:822-826`). If an action exists it wraps the label in a button with the hint
"Shows where this comes from." (panel route) or "Opens this." and the identifier `card-zone-<key>`. If no action
exists it draws the bare label with no identifier. A key that is not a `CardZoneKey` opens the panel (`TC:777`).

The spec-to-zone map (`TC:164-172`), exact: field `seller_type` gives `"seller"`, `title_status` gives `"title"`,
`cylinders` gives `"cylinders"`, a nil field gives `"counts"`, anything else gives `"bar"`. Variable-key call sites:
`TC:842`, `851`, `1258`, `1529`, `1759`, `1819`, `2146`, `2459`, `2725`, `2919`; `CC:409`; identifier at `TC:3179`.

The density gate (`CD:379`), exact: `func prints(_ zone: String) -> Bool { (density.ranks[zone] ?? 9) <=
densityStep.max_density_rank }`. Ranks are `card_zone_doctrine.density_rank` by `zone_key` (`CD:350-354`). The ten
keys ever passed to `prints` are analysis, engagement, figure, flavor, info, location, make, set, source and specs.
`flavor` and `info` are not doctrine zones, so they resolve to rank 9 and print only at step `full`. The built-in
fallback ranks (`CD:370-371`) list twelve keys and lack `imprint`, which is rank 8 in the live table.

Other Swift string keys:
- `figureZone` (`CC:30-36`): creature, battle and tech give `"figure"`; stages gives `"level"`; house, arcane and
  graded give nil.
- `CardCompactOrder` (`CC:41-44`): blocks `name`, `art`, `price`, `foot`; the block-to-zone map is
  `[(.name, "name"), (.art, "art"), (.price, "move")]`.
- `CardCompactZones.printable` (`CC:72-73`): `["art", "state", "name", "price", "analysis", "source", "figure",
  "make", "location", "specs", "set"]`.
- `CardZoneSource.of` (`TC:3207-3229`) switches on `"figure", "level"`, `"state"`, `"cost", "mana"`, `"combo"`, `"pt"`,
  `"seller", "title", "cylinders"`.
- `zoneValue` (`TC:3236-3269`) has a case for state, name, figure, level, art, credit, move, move2, bar, info, counts,
  seller, title, cylinders, flavor, location, imprint, set, cost, mana, combo, pt, type, make, source and analysis. It
  has none for engagement or specs. Two of its fallbacks cross zones: `"move2"` returns the location when the item has
  no end time (`TC:3246`), and `"flavor"` returns `note ?? item.location` (`TC:3254`).
- The panel checks literals `"engagement"` (`TC:3329`), `"set"` with frame graded (`TC:3332-3336`), `"make"`
  (`TC:3340`, `3404`, `3502`, `3639`), `"imprint"` (`TC:3397`) and `"set"` (`TC:3404`, `3496`). The card host checks
  `"imprint"`, `"engagement"`, `"state"` and `"set"` (`TC:689-697`).
- The research signal (`ExploreSignals.swift:70-84`) records a panel only for `("seller","seller_type")`,
  `("title","title_status")`, `("cylinders","cylinders")`, `("set", nil)` and `("imprint", nil)`; every other zone
  returns nil.
- DEBUG: `NUKE_DEBUG_CARD_ZONE=<zone>` opens that zone's panel on every card (`TC:733-738`).

Other accessibility identifiers on the card: `trading-card-<frame>` (`TC:716`), `card-facts` (`TC:866`),
`card-claims` (`TC:3184`), `card-zone-panel` (`TC:3373`), `card-sales-clock` (`TC:3580`), `card-make-model`
(`TC:3594`, `3619`), `card-gallery-zone-map` (`TC:2980`), `card-art-photo` (`CardPrintImprint.swift:396`),
`card-box-<frame>` (`Debug/DebugCardHost.swift:44`). UI tests use `card-zone-seller`, `card-zone-title`,
`card-zone-imprint`, `card-zone-source`, `card-zone-set` and `card-zone-panel` (`UITests/CardClaimsUITests.swift`,
`CardImprintUITests.swift`, `CardListingSourceUITests.swift`, `CardProductionEvidenceUITests.swift`,
`PopupVisualConsistencyUITests.swift:12`). `UITests/CardDensityUITests.swift:64-69` reads every element with the
`card-zone-` prefix and asserts that 14 keys (lines 15-16) and the claims line `card-facts` do not print at 250 pt, and
that the same 14 and four more (line 18) do not print at 189 pt.

`card-claims` belongs to the other card. `NukeCardClaims` (`TC:3159`) is the claims line of `NukeVehicleCard`
(`DesignSystem.swift:858`). It prints the seller, the title and the cylinder count, sets the identifier
`card-zone-<key>` on each (`TC:3179`) and opens the same zone panel. So the zone keys `seller`, `title` and
`cylinders` are used by both cards.

### 3.3 The words a person or a rule row uses

Columns: **school element** = `card_frame_zones.school_element` [row 23:01]. **doctrine tap** =
`card_zone_doctrine.tap` [row 23:01]. **panel title** = `CardZonePresentation.title` (`TC:3083-3108`). **panel
source line** = `CardZonePresentation.source` (`TC:3110-3120`); "default" is "This vehicle's record". **research
title** = `Profile/ResearchActivity.swift:372-380` and `ResearchActivityPage.tsx:49-50`, which agree.

| Key | school element | doctrine tap | panel title | panel source line | research title |
|---|---|---|---|---|---|
| `art` | "Art window" | "gallery" | "Vehicle photos" | default | – |
| `name` | "Name bar" | "profile" | "Vehicle identity" | default | – |
| `price` | – | "price sheet" | none (no case; an unknown key reads "Vehicle detail") | – | – |
| `source` | "Set symbol of the publisher" | "source sheet" | "Listing source" | default | – |
| `state` | "Stage tag / card-type tab"; creature: "\"Basic\" stage tag above the name" | "state panel" | "Listing status" | "Recorded listing status" | – |
| `analysis` | "Ability line" | "why sheet" | "Market comparison" | "Comparable market records" | – |
| `engagement` | "Attack energy row" | "activity panel" | "Activity" | "Activity in this vehicle's record" | – |
| `figure` | "HP / power / level"; battle: "Power number, upper right"; creature: "HP top right, red" | "field panel" | "Performance" | default | – |
| `make` | "Card series badge" | "make panel" | "Make" | "Recorded make and market activity" | – |
| `location` | – | "county map" | "Location" | "Recorded listing location" | – |
| `specs` | "Retreat cost row" | "specs panel" | "Configuration" | default | – |
| `set` | "Set symbol, number, rarity"; creature: "Set number \"58/102\" and rarity symbol, bottom right" | "set panel" | "Model and production" | "Model and production references" | "Catalogue & production" |
| `imprint` | "Publisher imprint" | "imprint panel" | "Card design" | default | "Publisher & edition" |
| `move` | "Attack: energy cost, name, damage"; battle: "Skill panel"; creature: "Attack row with energy circles and damage"; stages: "Power-stage ladder down the right edge" | – | "Recorded price" | default | – |
| `move2` | "Second attack" | – | "Auction timing" | default | – |
| `bar` | "Weakness / resistance / retreat"; tech: "Hex stat cells" | – | "Configuration" | default | – |
| `info` | "Info strip under the art (\"Length… Weight…\")" | – | "Configuration" | default | – |
| `flavor` | "Flavour text" | – | "Vehicle context" | default | – |
| `level` | "Personality level badge" | – | "Performance" | default | – |
| `pt` | "Power / toughness" | – | "Performance" | default | – |
| `combo` | "Combo power (\"+5000\")" | – | "Torque" | default | – |
| `cost` | "Energy cost gem, top left" | – | "Model year" | default | – |
| `mana` | "Mana cost, top right" | – | "Model year" | default | – |
| `type` | "Type line (\"Creature — Elf Warrior\")" | – | "Vehicle identity" | default | – |
| `seller` | "Trainer / owner line" | – | "Seller" | default | "Seller" (from `zone_key.capitalized` on iOS) |
| `title` | "Status condition marker" | – | "Title status" | default | "Title status" |
| `cylinders` | "Energy type symbol" | – | "Engine" | default | "Engine cylinders" |
| `credit` | "Illustrator line" | – | "Listing source" | default | – |
| `counts` | "Three counts (house)" | – | "Record coverage" | "Activity in this vehicle's record" | – |
| `claims` | battle: "Skill panel spec grid"; house: "Right corner of the price row"; tech: "Last hex cells" | – | none | – | – |
| `dex` | "Species number (\"No. 025\")" | – | none | – | – |
| `weakness` | "Weakness / resistance / retreat cost" | – | none | – | – |
| `evolves` | "Stage 1 / Stage 2, \"evolves from\"" | – | none | – | – |
| `pur` | "Power-up rating (PUR)" | – | none | – | – |
| `anger` | "Anger counter" | – | none | – | – |

The panel prints `tap.stat?.label ?? CardZonePresentation.title(tap.zone)` as its header (`TC:3316`), so a spec cell's
panel is titled by the spec's own label ("Engine", "Miles", "Seller"), not by the zone. For `seller`, `title`,
`cylinders` and `counts` a tap on the card always carries its stat, so the panel is headed "Seller", "Title", "Cyl"
(or "Engine", when the Engine entry is keyed `cylinders`) and "HP". The panel titles "Title status", "Engine" and
"Record coverage" reach a person only in the "How this card reads" list of the "Card frames" gallery (`TC:3013`).
`art` and `name` open the vehicle, never a panel (`TC:780`), and nothing draws `credit`, so their titles appear only in
that list too.

The panel source line prints only in a panel whose source is the reader itself (`TC:3494-3511`), and not for `make`, nor
for `set` when the card has a vehicle id: those print their own blocks. A zone with a field behind it (a spec, `figure`,
`level`, `cost`, `mana`, `combo`, `pt`, `seller`, `title`, `cylinders`) shows that field's provenance or the claim
block, and `imprint` shows the design credit (`TC:3397-3398`). So "Recorded make and market activity" never prints, and
"Model and production references" prints only for a card with no vehicle id.

### 3.4 What each frame-zone row says the zone becomes on a car

`card_frame_zones.conversion` [row 23:01], quoted where the words matter to the reconciliation:

- `*`.figure: "Horsepower; else engine litres; else the displacement the row's engine text names; else the
  displacement the listing's text names, then the cylinder count it states (the seller's claims); else the model year.
  Labelled with what it is (HP, L, CI, CYL, YR)."
- `*`.move: "The market move: the price against the median of similar sales, as a multiple … cost circles are the
  evidence it rests on (C cohort, B bid, S sold). No range: the price and its label only."
- `*`.move2: "The clock on a live lot; otherwise what the listing says. The bid count joins when anon has a reader
  for it."
- `*`.bar: "Up to eight specs, each under its own name and with its basis: engine …, transmission, drive, miles,
  title …, colour, condition …, interior, fuel, body, weight. Each frame prints as many as it has room for, in that
  order."
- `*`.specs: "The record's specs as whole label and value pairs, in card_frame_zones.bar order; the ones that do not
  fit go to the panel with a count."
- `*`.set: "The era set and parallel; the card number n / N …; the cited production and its tier mark."
- `*`.counts: "Photos on Nuke · times seen on the market · VIN identity confidence."
- `*`.credit: "Where the photo came from: \"Photo · Bring a Trailer\"."
- `*`.flavor: "The listing's own words."
- `*`.seller, `*`.title, `*`.cylinders: each "Printed on the claims line …".
- arcane.mana: "The year pip." arcane.type: "\"Vehicle — <Make> <year>\", the set mark coloured by tier."
  arcane.pt: "Horsepower / torque, only when both are known."
- battle.cost: "The model year, short (\"'77\"); the make's initial when the headline is already the year."
  battle.combo: "Torque, beside horsepower, only when both are on the row." battle.move: "Market move and the clock
  in the skill panel." battle.claims and tech.claims: "Up to two claims (seller, title, cylinders) take …".
- creature.info: "Make, body and weight or engine, as a sentence." creature.dex: "The card number n / N in the set
  line." creature.weakness: "Not printed. The bar holds specs under their own names." creature.evolves: "Not printed
  until generations exist …".
- house.claims: "On an ask (no clock) the corner the clock takes on a live lot prints seller, title and cylinders …".
- stages.level: "The headline: horsepower, else litres, else the year." stages.move: "The range's real rungs (high,
  the price, low), else the specs." stages.pur and stages.anger: "Not printed."
- tech.bar: "Specs in hex cells."

`card_frame_zones.reader` names the source for the same rows; for example `*`.move reads "classified_ask_board ask
position (ratio, p50, sales); live_finish_estimates", `*`.move2 "the feed clock", `*`.flavor "the feed row's facts",
`*`.figure "vehicle_card_face.headline_*; vehicles.engine_size; vehicle_card_claims.engine_text, cylinders",
creature.evolves "canonical_models.generation", creature.weakness, stages.pur and stages.anger "none".

### 3.5 What the doctrine rows say about themselves

`card_zone_doctrine.purpose` and `.rule` [row 23:01], quoted where the words bear on the vocabulary:

- `price`, purpose: "The bid or the ask, with its label." Rule: "Label beside the amount; a stale bid says so in its
  label."
- `state`, rule: "The mark (card_state_marks) and the running clock print together; the clock never prints in a
  second zone. Under 24 hours the palette case is final_day. A stale status prints the unknown mark and no clock."
- `analysis`, rule: "Model 32's estimate and its 80% range when the board has one; else the similar-sales band with
  its sale count; within 120 hours of the close the board's bid curve adds hot or cold. No band prints \"No
  similar-sales band\" in the no_band case, never an empty panel."
- `engagement`, rule: "Four cells: bids (+ last 24 h), bidders, comments (questions), watching (share of views). A
  lot with no thread and no page counts yields the row to the specs."
- `figure`, purpose: "The level: the car's measured output in horsepower." Rule: "Horsepower only. Displacement and
  cylinders are the engine spec's datum … Never the year: the year is the name zone's datum … With no measured
  figure the hex is not printed."
- `make`, rule: "The wordmark at the name plate's right edge."
- `location`, rule: "A tap opens a small map of the county with that county's market (map_zip_counts,
  map_zip_activity) for the make."
- `specs`, rule: "Whole specs only, in card_frame_zones.bar order; the ones that do not fit go to the panel and the
  row ends with their count (+2). …"
- `set`, purpose: "The cohort the data places this car in (price point first, then condition, engagement and
  production), its number in that cohort and its tier. A card changes set when its data moves it." Rule: "Rarity
  always prints and always opens: the tier mark with the cited production count …" `Never a name an agent chose.`
  "Printed only as the cohort's own definition (\"$15-20k · 2010s · 4x4\"), from the cohort fold; until that fold
  lands it prints the card number and tier. Era set names drive the foil pattern only."
- `imprint`, rule: "Keep an original NUKE imprint. At small sizes the panel carries the full credit. Print edition
  and serial require an exact receipt. Photo credit stays with the photograph."
- `source`, rule: "Print the venue mark at every size. With no known artwork, print the source name."
- `name`, rule: "The model line prints whole: two lines, then down to the role's 0.85 floor. It is never cut with an
  ellipsis."
- `art`, rule, last sentence: "The window gives up height to data zones before any data zone is cut; it never drops
  below 45 mm on a 63x88 face."

Two points for the reconciliation. The doctrine's own text leans on the frame vocabulary ("the level",
"card_frame_zones.bar order"). And it names the cases `final_day`, hot, cold and `no_band` in prose only.

`capacity_lines` / `capacity_figures` per zone [row 23:01]: art 0/0, name 2/0, price 1/1, source 1/0, state 1/1,
analysis 2/3, engagement 2/4, figure 2/1, make 1/0, location 1/0, specs 1/4, set 1/2, imprint 1/1.

## 4. What the readers return

`vehicle_card_face(p_vehicle_ids uuid[])` [live fn] returns 29 columns and none of them is a zone key:
`vehicle_id, frame_key, frame_name, frame_rule, headline_value, headline_label, headline_basis, horsepower, torque,
stats, "trim", body, photos, seen, vin_present, vin_confidence, card_no, card_total, cylinders, condition,
engine_text, title_status, fuel, interior, claim_observation_id, claim_url, claim_at, claim_trust, seller_type`.
The zone a column lands in is decided in Swift.

| Reader column | What Swift does with it | Zone key it prints under |
|---|---|---|
| `frame_key` | picks the frame when the pin is `rule` (`TC:348-362`); the showcase test needs it to be `"tech"` (`CardShowcase.swift:25`). In the function it is the current cohort row's `frame_key` when one exists (section 8), else a weighted hash pick over `card_frames` rows with `weight > 0` (`vehicle_card_face.sql:12-16`, `29-33`, `40-54`) | not a zone |
| `frame_name`, `frame_rule` | decoded (`TC:42-43`, `91-92`); no other reference in `Sources` (grep) | none |
| `headline_value`, `headline_label`, `headline_basis` | `headline` exists only when the label is `"HP"` (`TC:411-414`); the basis feeds `CardZoneSource` (`TC:3213`). The fold can emit labels `HP`, `L`, `CI`, `CYL`, `YR` (`vehicle_card_face_fold_compute.sql:86-160` [live fn]) | `figure` (creature, battle, tech), `level` (stages), and `counts` in one case (section 5.4) |
| `horsepower`, `torque` | arcane prints "hp/tq" (`TC:2388-2389`); battle prints "TQ n" (`TC:1423-1424`) | `pt`, `combo` |
| `stats` (jsonb array; each object has `label, value, field, basis, source`) | spec cells. The fold builds, in order (label, field): Engine (engine_size, engine_type, engine_text, cylinders or engine), Trans (transmission), Drive (drivetrain), Miles (mileage), Title (title_status), Color (color), Cond (condition), Inside (interior_color), Fuel (fuel_type), Body (body_style), Weight (weight_lbs); at most 8 [live fn] | `bar` by default; `specs` on tech's row; `info` on the creature strip; `title` when the field is `title_status`; `cylinders` when the Engine entry comes only from the listing's cylinder count |
| `trim`, `body` | `kindLine` (`TC:127-130`, the comment calls it "Z1") is the state panel's printed value (`TC:694`, `TC:3240`). `kindWords` (`TC:2939-2942`) joins the same two columns, and creature prints it on its strip (`TC:1141-1142`, `1305-1307`). `trim` is also in the set panel's value (`TC:3259`) | `info` on creature, at the `full` step |
| `photos`, `seen`, `vin_present`, `vin_confidence` | `CardFace.counts` (`TC:175-181`, comment "Z8"), which no frame prints; `photos` also gives `zoneValue("art")`, "n photos" (`TC:3243`), which a person sees only in the gallery's list: a tap on the art opens the vehicle, never a panel | none on the face |
| `card_no`, `card_total` | "Catalogue #n" (`TC:2870-2873`) on the face at the `full` step; "n/N" in the set panel (`TC:3257-3259`; comment "Z10"). The compact foot holds "n/N" in code (`CC:444`), but no current step prints it: the compact body draws only at `mid` (rank 5) and `thumb` (rank 2), and `set` is rank 7 | `set` |
| `cylinders`, `title_status`, `seller_type` | `cylinders` and `seller_type` feed `listingFacts` (`TC:135-148`, labels "Cyl", "Seller"). Its "Title" fact is built from the `stats` entry whose field is `title_status` (`TC:140-142`); the column `title_status` is decoded (`TC:110`) and used nowhere | `cylinders`, `title`, `seller` |
| `condition`, `engine_text`, `fuel`, `interior` | decoded; not referenced by name elsewhere in `Sources` (grep). Their values reach the face through `stats` | through `stats` |
| `claim_observation_id`, `claim_url`, `claim_at`, `claim_trust` | `claim_url`, `claim_at` and `claim_trust` feed the panel's "Seller's claim" block (`TC:3427-3449`); `claim_observation_id` is decoded (`TC:113`) and used nowhere | none on the face |

Other readers that return card vocabulary [live fn]:
- `card_cohort`: `vehicle_id, as_of, cohort_key, cohort_label, price, price_basis, cabinet, cabinet_label,
  dress_tier, frame_key, parallel_key, points_total, points, rarity_tier, produced, production_url, set_since`. The
  phone decodes `vehicle_id, cohort_key, cohort_label, cabinet, as_of, points, cabinet_label, dress_tier,
  points_total` (`CD:415-434`) and not `price`, `price_basis`, `frame_key`, `parallel_key`, `rarity_tier`, `produced`,
  `production_url` or `set_since`.
- `vehicle_card_foil`: among others `set_key, set_name, parallel_key, parallel_name, tier, basis, production_url,
  produced` (decoded at `CardFoil.swift:45-51`).
- `vehicle_card_scarcity`: `vehicle_id, produced, tier, basis, production_row_id, source_url`.
- `card_cabinets`: `cabinet, cabinet_label, tier_key, live, asks, live_ids`.
- `card_zone_readiness`: `vehicle_id, zone_key, status, absence_action, missing text[]`; `status` is `'ready'` or
  `'absent'` (`card_zone_readiness.sql:158-162`).

## 5. Disagreements

### 5.1 A key present in one place and missing in another

1. **`location` and `price` are doctrine zones with no `card_frame_zones` row** [row 23:01]. Three things follow from
   the code and the constraints:
   - the zone panel finds its "How this is shown" text with `CardZoneRules.rule` (`TC:3147-3150`), which reads only
     `card_frame_zones`. For `location` it finds nothing. A tap on the location normally opens the county sheet; the
     panel opens only when no sheet host is wired or the item has no vehicle id (`TC:791-793`), and then it prints
     "The display explanation is unavailable." (`TC:3419`);
   - the trigger `trg_card_frame_layers_zone_check` accepts a layer's `zone_key` only when a live `card_frame_zones`
     row holds it for that frame or `*` [constraint 22:57], so no layer row can be zoned `location` or `price` today;
   - `private.research_card_panels` can never hold them (its foreign key is to `card_frame_zones`).
2. **22 frame-zone keys have no doctrine row.** They have no density rank (the phone gives an unknown key rank 9), no
   absence rule (the readiness function falls back to `'omit'`, `card_zone_readiness.sql:160`), no palette, no type
   roles, and they cannot own a datum (the datum table's foreign key is to the doctrine).
3. **Four doctrine zones have no layer on any frame**: `location`, `make`, `price`, `source`. Three more have a layer
   on tech only: `analysis`, `engagement`, `specs` [row 23:01].
4. **The Swift enum** lacks the doctrine key `price` and the frame-zone keys `claims`, `dex`, `weakness`, `evolves`,
   `pur`, `anger`. It holds `location`, which `card_frame_zones` lacks, although its comment reads "Every zone a
   printed card can carry (card_frame_zones.zone_key)" (`CM:20`).
5. **Requirements** cover 22 keys: the 13 doctrine keys plus bar, counts, credit, cylinders, flavor, move, move2,
   seller and title. They have nothing for info, level, pt, combo, cost, mana, type, claims, dex, weakness, evolves,
   pur or anger [row 23:01].
6. **The readiness function** emits 19 keys: the 13 doctrine keys plus credit, counts, seller, title, cylinders and
   flavor (`card_zone_readiness.sql:103-155` [live fn]). It never emits the three gate keys bar, move and move2. Its
   words for a missing input differ from `card_zone_requirements.req_key`:

   | Zone | Requirement key [row 23:01] | Readiness `missing` string [live fn] |
   |---|---|---|
   | name | `model_line` | `'model'` and `'model_line_in_taxonomy_for_year'` |
   | art | `gated_photo` | `'art_frame_not_read'` or `'whole_vehicle_photo_without_people'` |
   | state | `clock` | `'clock_ends_at'` |
   | state | `listing_status` (freshness 48 hours) | `'listing_status'` and `'status_stale_48h'` |
   | state | `state_mark` | never checked |
   | price | `price` (freshness 7 days) | `'current_bid'`, `'ask_price'`, `'price'`, `'price_stale_7d'` |
   | price | `band_palette` | never checked |
   | analysis | `estimate_or_band` | `'estimate_or_similar_sales_band'` |
   | specs | `specs` | `'face_fold'` or `'specs'` |
   | source | `venue_mark` | `'source_label'` or `'venue_mark:<key>'` |
   | make | `period_make_mark` | `'period_make_mark:<make> <decade>s'` |
   | counts | `photos_seen_vin` | `'photos_seen_vin_confidence'` |
   | flavor | `listing_words` | `'listing_claim_observation'` |
   | credit | `photo_source` | `'gated_photo'` and `'photo_source'` |

   The strings that do match a requirement key are year, canonical_make (also emitted under `name`), model_provenance,
   period_model_lettering, listing_status, price, thread_or_page_counts, horsepower, specs, card_number,
   cited_production, rarity_tier_mark, location, design_imprint, photo_source, seller_type, title_status and cylinders:
   18 of the 28 that are not gates.
7. **Datums.** `cylinders` is a frame zone, a requirement, a Swift case and an allowed research-panel zone, and it has
   no datum row. `seller_type` and `title_status` are datums of `specs`, while `seller` and `title` are zones of their
   own in the frame zones, the requirements, Swift and the research panels. The engagement datum `views` has no cell
   on the phone: `CardLotEngagement.cells` holds bids, bidders, comments and watchers, labelled "Bids", "Bidders",
   "Comments", "Watching" (`CD:61-67`).
8. **Declarations against use.** `house` declares neither `.figure` nor `.engagement`. `graded` declares none of
   `.analysis`, `.location`, `.flavor` (`CM:68-81`), yet the slab's small grade box prints only when
   `prints("analysis")` holds (`TC:2538`). A gate key is not a zone call, so the DEBUG assert does not see it.
9. **Built-in fallbacks lag the tables.** The built-in palettes have 11 rows (`CD:134-146`) and the live table 14:
   the built-in copy lacks `band/hot`, `band/cold` and `cell/stock`. The built-in ranks lack `imprint` (`CD:370-371`).
10. **The figure rule says two things.** The doctrine's `figure` rule and Swift print horsepower only (`TC:409-414`).
    The `*`.figure and creature.figure conversions, the battle and stages rows, and the fold still describe and emit
    litres, cubic inches, cylinders and the year (section 3.4; `vehicle_card_face_fold_compute.sql:86-160`).
11. **What the `set` zone prints is stated three ways.** The doctrine's rule: "Printed only as the cohort's own
    definition … Era set names drive the foil pattern only." The `*`.set conversion: "The era set and parallel; the
    card number n / N …; the cited production and its tier mark." The phone prints "Catalogue #n" and the production
    line (`TC:2870-2873`), with the case number and the production mark (`CardPrintKit.swift:235-261`). The compact
    foot holds "n/N" and that line in code (`CC:444`), but no current step prints them; there the foot shows the case
    number and the production mark alone. It decodes `cohort_label` and never prints it (`CD:418`; grep
    finds no other use).

### 5.2 Two keys for one zone

| The zone | Keys in use | Evidence |
|---|---|---|
| The price | `price`; `move`; layer key `price` with no zone | `price`: doctrine rank 1, requirements `price.price` and `price.band_palette`, datum `price`, readiness literal, Swift rank key (`CD:370`, `CC:72`). `move`: route `.price` (`CM:53`), `k.price` falls back to `zone("move")` (`TC:902`), panel title "Recorded price" (`TC:3090`), compact block map `(.price, "move")` (`CC:44`), `zoneValue("move")` is the amount and its phrase (`TC:3245`), layers creature.move, creature.cost, battle.skill_panel, stages.ladder, arcane.rules_box. Layers `house.price` and `stages.price` carry no zone. |
| The analysis | `analysis`; `move` | The gate row `move.same_as_analysis` says "Frame zone move is the analysis zone on the older frames" [row 23:01]. Swift treats `move` as the price (row above). The database and the phone disagree on what `move` is. |
| The auction clock | datum `clock` of `state`; `move2` | The doctrine's state rule says the clock never prints in a second zone [row 23:01]. `move2`: route `.clock` (`CM:55`), `k.clock` falls back to `zone("move2")` (`TC:922`), title "Auction timing" (`TC:3091`), gate row `move2.same_as_state_clock`, layers creature.move2 and house.clock. |
| The location | `location`; `move2`; the word `flavor` | `location`: doctrine rank 5, seven call sites, route `.county`. `move2`: the compact body, `if k.prints("location"), let loc = p.item.location { k.zone("move2", …` (`CC:391-392`). `flavor`: the house frame holds the location in a variable named `flavor` (`TC:2211`, `2274`), and `zoneValue("flavor")` falls back to the location (`TC:3254`). |
| The specs | `specs`; `bar`; `info`; `claims`; `seller`, `title`, `cylinders` | `specs` is the doctrine zone and tech's row. `bar` is the default key of every spec cell on every frame (`TC:170`) and the gate row `bar.same_as_specs`. `info` is the creature strip. `claims` is the frame-zone name for the seller, title and cylinder cells, which Swift keys one by one. `bar`, `info` and `specs` share the panel title "Configuration" (`TC:3092`). |
| The horsepower figure | `figure`; `level`; `pt` | `figure` on creature, battle and tech; `level` on stages (`TC:1651`, `CC:33`); `pt` on arcane as "hp/tq" (`TC:2389`). All three are titled "Performance" (`TC:3087`). The layer `tech.level` is zoned `figure`; the layer `stages.level` is zoned `level`. |
| The model year | datum `year` of `name`; `mana`; `cost` | `mana` is arcane's year pip (`TC:2354`). `cost` is battle's gem, which prints no year (`TC:1404-1405`); only its panel's value is the year (`TC:3260`), although its rule row says the gem carries the short year. Both are titled "Model year" (`TC:3102`). |
| The make | `make`; `type`; layers with other zones | `type` prints "Vehicle — <make>" and is gated by `prints("make")` (`TC:2371-2372`), titled "Vehicle identity". The layer `house.wordmark` is zoned `name`. The layer `creature.type_badge` (the make's initial) has no zone. |
| The card number | datum `card_number` of `set`; `dex` | creature.dex: "The card number n / N in the set line." |
| The source | `source`; `credit` | Same route `.source` (`CM:56`), same title "Listing source" (`TC:3089`). The `credit` conversion is the photo's source line. |
| The torque | `combo`; inside `pt` | No doctrine zone and no datum row holds torque. |

### 5.3 One key for two or more things

| Key | The things it names | Evidence |
|---|---|---|
| `move` | the price; the analysis; "the market move … as a multiple"; the creature's evidence letters | Section 5.2; the `*`.move conversion; `k.zone("move", panel: true, costDots(evidence))` (`TC:1232`). |
| `move2` | the clock; the location; "what the listing says" | `TC:922`; `CC:392`; the `*`.move2 conversion. The compact body keys the location `move2`, at the `mid` step only, and the tap follows the clock's route (`TC:785-787`): on a lot with an end time it opens the auction clock sheet, on an ask the `move2` panel, titled "Auction timing". In a browse grid cell the whole card is one door and the tap opens the vehicle (`ExploreBrowseGrid.swift:347-350`). |
| `set` | the set line; the card number; the production tier mark; the case number badge; the slab's grade | `k.built` (`TC:942-944`); `CardSetMark` prints `String(cohort.cabinet)` (`CardPrintKit.swift:235-261`); the slab's grade boxes are `k.zone("set", …)` (`TC:2551`, `TC:2630`) and their panel reads "Why this frame" and "Ungraded. The holder does not certify identity, originality or condition." (`TC:3332-3336`). |
| `analysis` | the band or verdict line; the "Low ask" marker on the imprint strip; as a gate, whether the slab's small grade box prints | `TC:667`; `TC:2538`. |
| `source` | the venue mark; the "Posted …" or "First seen …" text; the listing's qualifier decals | `CM:298`; `TC:2291`, `TC:2293`; `qualifierStrip` (`TC:2899-2900`). |
| `imprint` | the design credit strip; on the slab, the vehicle record id and its barcode | `TC:662`; `TC:2584`. |
| `bar` | one spec cell; the overflow counters "+n" and "n specs" | `TC:2926`, `TC:2932`. |
| `counts` | the photo, seen and VIN counts (never drawn); the horsepower on the house frame (section 5.4) | `TC:175-181`; `TC:2315`. |
| `cost` | battle's gem, whose panel gives the model year but which prints none (zone key); a creature layer key zoned `move` | [row 23:01] battle.cost_gem, creature.cost. |
| layer keys | `level` is zone `level` on stages and zone `figure` on tech; layer `specs` (arcane, battle, stages) is zone `bar` while `tech.spec_row` is zone `specs`; layers `price` have no zone; `creature.move2` and `house.clock` are both zone `move2` | [row 23:01] |
| shared words across vocabularies | `state`, `figure`, `name` are zone keys and `card_type_roles.role_key` values; `state` is also a `palette_key`; `credit`, `figure`, `source` are also film zone keys; `type` is a zone key and a layer `material`; `foil` is a dress tier and a layer `material`; `live` is a state key, a cohort listing kind, a palette case and a column of `card_cabinets` | [row 23:01], [row 23:43] |

### 5.4 Keys nothing draws

- `weakness`, `evolves`, `pur`, `anger`: frame-zone rows whose conversion says "Not printed". No Swift case, no layer,
  no requirement.
- `dex`: a frame-zone row. Its content prints inside `set`. No Swift case.
- `claims`: frame-zone rows for battle, house and tech. The claims print under `seller`, `title` and `cylinders`, except
  on tech's spec row, which keys every cell `specs` (`TC:2120-2125`). House, creature, stages and arcane print them on a
  claims line with the identifier `card-facts` (`TC:866`); battle and tech put them in their spec cells (`TC:1493`,
  `TC:2145`), which have no such identifier. No Swift case.
- `credit`: a Swift case, declared by creature, with a route, a panel title, three layers, a requirement and a
  readiness literal. No `zone("credit")` call exists in `Sources` (grep). The house frame's comment reads "The venue's
  mark (no "Photo" before it: the mark is the source)" (`TC:2284`).
- `counts`: a Swift case declared by all seven frames, with a panel title, a layer (`house.counts`), a requirement and
  a readiness literal. No frame prints the three counts. Two comments record why: `TC:2311` quotes the owner on
  2026-12-04 ("photos 1 seen 1 is not good data"); `TC:1309` says only that the counts "are not the car's data". The key is reached in one case only, and then it draws something else. When the house frame
  has no specs and the car has a horsepower headline, `HouseFrame.specs` appends a spec with no field (`TC:2315`).
  The frame hands it to `k.specLine` (`TC:2210`, `TC:2280`), which keys each cell with `CardFace.zone(of:)`
  (`TC:2919`), and that gives a spec with no field the key `counts` (`TC:169`). So the cell prints "HP n" under
  the key `counts` (identifier `card-zone-counts` when the panel is wired), and its panel is titled by the spec's
  label. The layer row agrees in its own words:
  `house.counts` is driven by "vehicle_card_face.photos, seen, vin_confidence; else the specs" [row 23:01]. Read in
  code; not observed on a device.
- `cost` on battle: the call is `k.zone("cost", Color.clear)` over a gem hidden from accessibility (`TC:1417-1418`).
  It is a tap target with no words of its own, and it never has an identifier.
- `price`: never passed to `zone(…)`. It is a density rank key and a member of `CardCompactZones.printable` only.

### 5.5 Zones drawn with no key

| What is drawn | Door | Key and identifier |
|---|---|---|
| The name | `k.name` (`TC:881-888`) | no zone call; a tap gesture and the accessibility action "Open vehicle"; `card-zone-name` never appears |
| The price, when a price sheet is wired | `k.price` (`TC:892-898`) | a button with the hint "Shows the evidence behind this price."; no key, no identifier |
| The price, when the lot's status is unavailable | `k.price` (`TC:899-900`) | a plain label |
| The clock, when it can open the clock sheet | `k.clock` (`TC:908-920`) | a button labelled by `ExploreCardDrill`; no key, no identifier |
| The source text, when a sheet is wired | `k.source` (`TC:928-934`) | a button; no key, no identifier |
| The art window on the six ordinary frames | `k.window` on house, `k.flexWindow` on creature, stages and arcane, and the art view laid directly on battle (`TC:1366-1381`), on tech (`TC:1890-1891`) and in the compact body (`CC:313-321`) | no zone call; only the slab calls `zone("art")` (`TC:2712`) |
| The analysis bar and its three numbers on tech | `CardAnalysisBar` in `marketPanel` (`TC:2095-2111`; at `thumb`, `TC:2060-2065`) | no zone call; the `analysis` key covers the verdict only (`TC:2083`) |
| The phrase that stands in for a missing band | creature and battle: the last branch of `bandBlock` (`TC:2854-2856`); stages: `Text(phrase)` (`TC:1804-1806`) | no zone call. House and arcane print it inside the price door (`TC:2229-2237`, `2434`); the compact body and tech key the same words `analysis` (`CC:387`, `TC:2088`) |
| The case's name on the slab's label ("FRAME PREVIEW" without a showcase) | `Text` in `fullLabel` (`TC:2573`) | no zone call |
| Every zone of a card in a browse grid cell | a clear view over the whole card takes the tap and opens the vehicle, and the cell is one accessibility element, `browse-grid-card` (`ExploreBrowseGrid.swift:347-350`, `375-379`) | the zone buttons under it can be neither tapped nor read |
| Any zone whose action is nil | `zone(…)` (`TC:815-817`) | the bare label; no identifier |
| The case number and the production mark | `CardSetMark` (`CardPrintKit.swift:235-261`) | inside the `set` zone; no key of its own |
| The whole slab | `GradedFrame` (`TC:2497-2737`) | frame key `graded`, which no table holds (section 6 ([vocabulary-keys.md](vocabulary-keys.md))) |

The unit test that guards the doors maps each door to a key (`UnitTests/CardMarksTests.swift:236-243`): `"k.name("`
to `.name`, `"k.price("` to `.move`, `"k.clock("` to `.move2`, `"k.source("` and `"k.sourceMark("` to `.source`,
`"k.built("` to `.set`, `"k.stateMark("` and `"CardStatePlate("` to `.state`, `"k.analysis("`, `"k.bandBlock("` and
`"k.compactBar("` to `.analysis`, `"k.makeMark("` to `.make`, `"k.window("` and `"k.flexWindow("` to `.art`,
`"CardFace.zone(of:"` to `.bar`, `"k.facts("` to `.seller`. So the test counts a door as its zone even where the door
makes no zone call.

### 5.6 Three sets of words for the same panel

The same key has different words in the phone's panel, in the research history (iOS and web) and in the doctrine's
`tap` column (table 3.3): `set` is "Model and production", "Catalogue & production" and "set panel"; `imprint` is
"Card design", "Publisher & edition" and "imprint panel"; `cylinders` is "Cyl" on the card's panel (the spec's own label), "Engine" in the gallery's list
and "Engine cylinders" in the research history; `analysis`
is "Market comparison" and "why sheet"; `location` is "Location" and "county map". The research history prints the
raw key in "Opened <zone_key> panel · <Frame>" (`Profile/ResearchActivity.swift:427`,
`ResearchActivityPage.tsx:40-43`). The comments in `TradingCard.swift` use a fourth, numbered naming: "Z1" (the kind
line at `TC:126`, and creature's stage tab at `TC:1100`), "Z8" (the counts, `TC:174`), "Z10" (the card number, `TC:57`).
