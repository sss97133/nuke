# Our card: frame, state, tier, density and case keys, and what ties them

The names of our card's frames, states, tiers and cases do not line up one to one: the database has six frames and
Swift has seven, and `grail` names three different things (dress tier, rarity tier and parallel tier). Most links
between the vocabularies are free text; section 11 lists the foreign keys, the checks and the one trigger that do hold.
Look up a frame, state, tier, parallel, density step or case key here to see each place that defines it, the words used
for it, and where the places disagree. The evidence labels (`TC:n`, [live fn] and the others) are explained in
[vocabulary.md](vocabulary.md), section 0.

Read: at the commit and on the date given at the top of [vocabulary.md](vocabulary.md); constraints at 22:57 AST, rows
at 23:01 and again at 23:43 AST.

## 6. Frame keys

| Key | `card_frames` [row 23:01]: name, weight, school | Own `card_frame_zones` rows | `card_design_imprints` | Named by `card_dress_tiers.frames` | Swift case, menu name, struct |
|---|---|---|---|---|---|
| `creature` | "Creature", 2, "Monster TCG, 1999 base-set grammar" | state, figure, info, move, set, weakness, evolves, dex | yes | `standard` (case 4) | `.creature`, "Creature", `CreatureFrame` (`TC:1068`) |
| `battle` | "Battle", 2, "Anime battle cards, 1990s prism-sticker and 2017 battle-card grammar" | cost, figure, combo, move, claims | yes | `foil` (case 3) | `.battle`, "Battle", `BattleFrame` (`TC:1336`) |
| `stages` | "Stages", 2, "Anime battle CCG, 2000 main-personality grammar" | level, move, pur, anger | yes | `foil` (case 3) | `.stages`, "Stages", `StagesFrame` (`TC:1592`) |
| `tech` | "Tech", 2, "Anime battle CCG, 2014 revival grammar" | bar, claims | yes | `grail` (case 1), `premium` (case 2) | `.tech`, "Tech", `TechFrame` (`TC:1857`) |
| `house` | "Nuke", 1, "The house frame: the working group's skeleton B (63 x 88, 2 mm frame, 6:5 photo)" | claims | yes | `standard` (case 4), `plain` (case 5) | `.house`, "Nuke", `HouseFrame` (`TC:2172`) |
| `arcane` | "Arcane", 0, "Fantasy TCG, 2014 creature-frame grammar" | mana, type, pt | yes | none | `.arcane`, "Arcane", `ArcaneFrame` (`TC:2329`) |
| `graded` | no row | none | no | none | `.graded`, "Slab preview", `GradedFrame` (`TC:2497`) |
| `*` | no row | 20 rows | no | – | the literal `"*"` (`TC:3010`, `TC:3149`, `CZM:45`) |

The Swift enum is `enum TradingCardFrame: String, CaseIterable, Identifiable { case creature, battle, stages, tech,
house, arcane, graded }` (`TC:318-319`); the display names are at `TC:333-343`. None of the six `card_frames` rows is
retired. `card_design_imprints` holds the six keys under design key `nuke-frame-2026-v1`, issuer mark "NUKE", rights
holder "NUKE LTD" [row 23:01]; Swift names the design key at `CardPrintImprint.swift:8`.

The person's menu (`ExplorePagerCard.swift:1054-1062`): a button "Every card frame" (it opens the gallery, whose title
is "Card frames", `TC:2983`) and a picker labelled "Card frame" with "By rule", then every Swift case by its display
name ("Creature", "Battle", "Stages", "Tech", "Nuke", "Arcane", "Slab preview"), then "Classic 4:3". The pin is stored
under the key `nuke.card.frame.v2` with the values `rule`, `classic` or a frame's raw value (`TC:348-352`); the DEBUG
override is `NUKE_DEBUG_CARD_FRAME` (`TC:356`). Identifiers: `trading-card-<frame>` (`TC:716`), `card-box-<frame>`
(`Debug/DebugCardHost.swift:44`).

How a frame is chosen:
- with a current cohort row (section 8): `t.frames[1 + hash(make | first word of model) % cardinality(t.frames)]` of the dress tier
  (`card_cohort_fold_run.sql:208-212` [live fn]);
- with no current cohort row: a weighted hash of the vehicle id over `card_frames` rows with `weight > 0`
  (`vehicle_card_face.sql:12-16`, `29-33`, `40-44` [live fn]);
- on the phone: `classic` draws the 4:3 card; a pinned frame wins; `rule` with a showcase gives `.graded`; else the
  reader's `frame_key`, never `graded`; else `.house` (`TC:355-361`).

Disagreements:
1. The database has six frames and Swift has seven. `graded` has no row in `card_frames`, `card_frame_zones`,
   `card_frame_layers`, `card_design_imprints` or any dress tier [row 23:43, 23:43:33]. `vehicle_card_cohort.frame_key`
   and `private.research_card_panels.frame_key` are foreign keys to `card_frames`, so neither can hold `graded`
   [constraint 22:57]. The phone sends `frame.rawValue` with a panel-open signal (`ExploreSignals.swift:81`), and the
   admission in the migration joins `card_frames` on that key
   (`supabase/migrations/20261205023128_personal_research_card_panel.sql:79` [migration]), so a panel opened on the
   slab is not recorded. The live body of that function was not read.
2. The key `house` is displayed as "Nuke" in both the table and Swift. The key and the name differ.
3. `arcane` has weight 0 and no dress tier names it, so neither chooser can return it. On a feed card only a
   pin reaches it. The "Card frames" gallery draws the same car in all seven frames, `arcane` and `graded` included
   (`TC:2959-2965`, opened at `ExplorePagerCard.swift:478-480`).
4. `card_dress_tiers.frames` is a `text[]` with no foreign key. The fold indexes into it by position.
5. The showcase test compares literals: frame `"tech"`, `(1, "grail")`, `(2, "premium")`, and the point cases
   `"resolved"`, `"top_quartile"`, `"witnessed_bottom"` (`CardShowcase.swift:25-44`).
6. The frame rows describe a frame by its school (`card_frames.school`, `card_frame_zones.school_element`), and the
   frame keys are school nicknames. Nothing keys a school.

## 7. State keys

| Key | `card_state_marks` [row 23:01]: ord, label, symbol | `card_zone_palettes` state case [row 23:01] | Swift constant (`CM:99-104`) | Picked when (`CM:108-116`) |
|---|---|---|---|---|
| `status_unknown` | 1, "Status unknown", `questionmark.circle` | fill `#3A3A3C`, accent `#FFD60A` | `statusUnknown` | `item.liveStatusUnavailable` |
| `live_no_reserve` | 2, "No reserve", `bolt.fill` | fill `#B3261E`, accent `#FFE066` | `liveNoReserve` | a live lot, not past its end, `noReserve` |
| `live` | 3, "Live", `dot.radiowaves.left.and.right` | fill `#B3261E`, accent `#FFB4A9` | `live` | a live lot, not past its end |
| `ended` | 4, "Ended", `flag.checkered` | fill `#3A3A3C`, accent `#AEAEB2` | `ended` | a live lot whose `endsAt` is not after now |
| `for_sale` | 5, "For sale", `tag` | fill `venue_ink`, accent `#FFFFFF` | `forSale` | `item.kind == .classified` |
| `final_day` | no row | fill `#E8590C`, accent `#FFE066` | the literal in `stateCase` (`CD:150-155`) | `live` or `live_no_reserve` with under 24 hours left: a palette case only |

The five Swift keys equal the five table keys, and the built-in copy holds the same five rows (`CM:139-160`).
`card_state_marks.reader` names the source: "market_pulse_live (ends_at)" for live and ended, "market_pulse_live
(no_reserve, ends_at)", "classified_ask_board", and "the feed row (ExploreFeedItem.liveStatusUnavailable)".

The palette columns are `fill_hex`, `ink_hex` and `accent_hex`; every live row has ink `#FFFFFF`, and the state rows
have gradient `bevel`. The other palettes [row 23:01]: `band` has cases above_high, below_low, cold, high_half, hot,
low_half, no_band; `cell` has the case stock (fill `stock`, accent `make_ink`). Swift's `CardAnalysis.Position` has
below_low, low_half, high_half, above_high (`CD:170`), and `no_band` is a literal (`TC:2039`, `TC:2821`). No card
code names the band cases `hot` or `cold` (grep, not found). The doctrine names them in its analysis rule (section
3.5 ([vocabulary.md](vocabulary.md))) and holds the datum `heat`. The doctrine's state rule names
`final_day` the same way.

Listing kinds, which sit under the state:

| Place | Values |
|---|---|
| `vehicle_card_cohort.listing_kind` [constraint 22:57] | check `'live'`, `'ask'`; the fold writes them at `card_cohort_fold_run.sql:44` and `:77` |
| Swift `ExploreFeedItem.Kind` (`ExploreFeed.swift:22`) | `.live`, `.classified` |
| state mark | `live`, `live_no_reserve`, `ended` or `status_unknown` for a lot; `for_sale` for an ask |
| words on the face | the state mark's label: "Live", "No reserve", "Ended", "For sale" or "Status unknown" (`CM:275-286`). `phase` ("Live" or "For sale", `TC:495`) is the fallback behind it and is never reached. The drill sheet says "Auction lot" or "Classified listing" (`ExploreCardDrill.swift:213`) |
| `card_cabinets` columns | `live`, `asks` |
| `vehicles.listing_kind` | a different vocabulary. The fold uses `'non_vehicle_item'` only to skip the production read (`card_cohort_fold_run.sql:139`): the row is still scored, and `card_cohorts_with_current_production.sql:10` leaves it out when it is read |
| doctrine datums of `state` [row 23:01] | `clock`, `days_on_market`, `no_reserve`, `state_mark` |

Disagreements: one thing has four words (`ask`, `classified`, `for_sale`, "For sale"). `final_day` is a state in the
palette and not in the marks table. `card_zone_palettes.case_key` has no foreign key to `card_state_marks`. `live` is
at once a state key, a listing kind, a palette case and a count column.

## 8. Tier and parallel keys

Three ladders use overlapping words.

**Ladder A, the dress tier** (`card_dress_tiers` [row 23:01]): earned by points; it sets the case, the frames and the
foil.

| `tier_key` | `cabinet` | `cabinet_label` | `min_points` | `frames` | `parallel_tier` | `ornament` |
|---|---|---|---|---|---|---|
| `grail` | 1 | "Top case" | 8 | [tech] | ultra | gold |
| `premium` | 2 | "Premium case" | 6 | [tech] | rare | bevel_metal |
| `foil` | 3 | "Foil case" | 4 | [stages, battle] | uncommon | bevel |
| `standard` | 4 | "Open shelf" | 2 | [house, creature] | common | keyline |
| `plain` | 5 | "Commons" | −99 | [house] | plain | none |

**Ladder B, the parallel** (`card_foil_parallels` [row 23:01]; primary key `tier`):

| `tier` | `key` | `name` | `gold` | `strength` |
|---|---|---|---|---|
| `plain` | `none` | "None" | 0 | 0 |
| `common` | `base` | "Base" | 0 | 0.55 |
| `unrated` | `base` | "Base" | 0 | 0.55 |
| `uncommon` | `refractor` | "Refractor" | 0 | 0.75 |
| `rare` | `ink` | "Ink refractor" | 0 | 0.85 |
| `ultra` | `gold` | "Gold" | 1 | 0.95 |
| `grail` | `superfractor` | "Superfractor" | 0.75 | 1 |
| `one_off` | `one_of_one` | "1 of 1" | 1 | 1 |

**Ladder C, the production rarity** (`card_production_rarity_scale` [row 23:01]; `tier` is a foreign key to ladder B):

| `tier` | `production_range` | `mark_key` | `mark_description` | Swift `CardProductionTier` (`CardProductionEvidence.swift:5-8`) | `tierLabel` (`CardFoil.swift:69-79`) |
|---|---|---|---|---|---|
| `one_off` | [1,2) | `gold_rosette_one` | "Single 1 in a gold rosette" | `.oneOff = "one_off"`, title "One-off" | "One-off" |
| `grail` | [2,100) | `three_gold_stars` | "Three gold stars" | `.grail`, "Grail" | "Grail" |
| `ultra` | [100,1000) | `two_silver_stars` | "Two silver stars" | `.ultra`, "Ultra" | "Ultra" |
| `rare` | [1000,10000) | `star` | "One star" | `.rare`, "Rare" | "Rare" |
| `uncommon` | [10000,100000) | `diamond` | "One diamond" | `.uncommon`, "Uncommon" | "Uncommon" |
| `common` | [100000,) | `dot` | "One dot" | `.common`, "Common" | "Common" |
| `unrated` | not a scale row | – | – | no case | "Unrated" (the default) |

How the ladders meet [live fn]:
- `vehicle_card_scarcity` returns `tier` from the production evidence rows whose `scope_status = 'selected'`, with
  `basis` `'trim'`, `'body'` or `'model_year'` (`vehicle_card_scarcity.sql:8-17`).
- `card_cohort_fold_run` writes `rarity_tier = coalesce(rarity, 'unrated')` (`:173`, `:229`, `:236`) and scores it on
  the rarity axis of `card_dress_points`.
- `vehicle_card_foil` returns `tier = coalesce(s.tier, 'unrated')`, the production rarity (`vehicle_card_foil.sql:39`),
  and picks the parallel row with `fp.tier = coalesce(d.parallel_tier, s.tier, 'unrated')` (`:50`): the dress tier's
  parallel when a current cohort row exists, else the production rarity, else unrated.
- "Current" has a definition. `card_cohort` and the `dress` step of `vehicle_card_foil` (`:22-27`) both read
  `card_cohorts_with_current_production`, which returns a car's newest cohort row only while that row's `produced`,
  `rarity_tier` and `production_url` equal the present `vehicle_card_scarcity` read, and only for a public,
  undeleted, unmerged vehicle whose `listing_kind` is not `'non_vehicle_item'` (`card_cohorts_with_current_production.sql:6-27`). When the production claim has
  changed since the last fold, the car reads as having no cohort row: no case, no dress parallel.
- On the phone the foil is drawn only when the parallel key is neither `base` nor `none` (`CardFoil.swift:347`), and
  the production mark needs `produced > 0` and a valid production link (`TC:502-506`).

`card_dress_points` case keys [row 23:01] (26 rows; `axis` is an enumerated check, `case_key` has a regex only):
- price: below_p50 0, no_price 0, p50_p75 1, p75_p90 2, p90_p97 3, p97_p99 4, p99_plus 5
- age: under_25 0, classic_25 1, pre_1975 2
- rarity: common 0, unrated 0, uncommon 1, rare 2, ultra 3, grail 4, one_off 5
- engagement: bottom_quartile −1, middle 0, none 0, top_quartile 1
- condition: witnessed_bottom −2, not_witnessed 0, witnessed_top 1
- identity: unresolved −1, resolved 0

The fold writes the same words as literals (`card_cohort_fold_run.sql:70-72`, `166-177`, `183-185`), and the cohort
row's `points` jsonb holds `{case, points, basis}` per axis (`:190-197`); the rarity axis also holds `url` (`:193`). Swift reads `points["identity"]?.key` through a
coding key `key = "case"` (`CD:415-434`).

Disagreements:
1. `grail` names three different things: dress tier `grail` (case 1), rarity tier `grail` (2 to 99 built) and parallel
   tier `grail` (key `superfractor`). Dress tier `grail` maps to parallel tier `ultra`, key `gold`. `plain` is a dress
   tier and a parallel tier. `foil` is a dress tier, a layer material and the everyday word for ladder B.
2. In the rows read, no dress tier names the parallel tier `grail` or `one_off`. So on a feed card the keys
   `superfractor` and `one_of_one` can be reached only by a car with no current cohort row and a cited production
   under 100 (this follows from the rows and the join above; such cars were not counted). The "Card finishes" gallery
   and the DEBUG variable `NUKE_DEBUG_CARD_TIER` (`Debug/DebugCardHost.swift:96-107`) draw any parallel.
3. The parallel `key` is not unique: `base` serves `common` and `unrated`. `card_foil_parallels.key` has no check.
4. `unrated` is a parallel tier, a dress-point case and a cohort value, and it is not a rarity scale row or a Swift
   case. `vehicle_card_cohort.rarity_tier` is free text.
5. `card_dress_tiers.ornament` (gold, bevel_metal, bevel, keyline, none) is free text. No Swift source names
   `ornament` (grep, not found) and `card_cohort` does not return it.
6. The word "set" names five things: the `set` zone; the cohort (`cohort_key`, built as `bucket_key|decade|body`
   with fallbacks `no_price`, `no_year`, `no_body`, `card_cohort_fold_run.sql:215`); the eight foil era sets
   (`card_foil_sets.key`: brass, deco, atomic, wave, stripe, prism, xfractor, speckle, named "Brass", "Deco",
   "Atomic", "Wave", "Stripe", "Prism", "X-Fractor", "Speckle" [row 23:01]); a print edition's `set_code` (named in
   `docs/PRODUCT_BRIEF.md`; the private table's rows were not read); and the DEBUG variable
   `NUKE_DEBUG_CARD_SET`.
7. The phone's own words describe an earlier rule. The header of `CardFoil.swift` says "parallel the cited scarcity
   tier (card_foil_parallels over vehicle_card_scarcity) … Price never enters it." (`CardFoil.swift:12-13`), and the
   "Card finishes" screen says "the cited production count picks the parallel" (`CardFoil.swift:415`). The live
   function takes the parallel from the dress tier when a cohort row exists (`vehicle_card_foil.sql:48-50`
   [live fn]), and the dress tier is earned partly by price points.

## 9. Density step keys

| `step_key` | `min_pt_per_mm` | `max_density_rank` | `compact_analysis` | `proven_min_pt_per_mm` | Swift built-in |
|---|---|---|---|---|---|
| `full` | 4.60 | 9 | false | NULL | `CD:366` |
| `mid` | 3.60 | 5 | false | NULL | `CD:367` |
| `thumb` | 0 | 2 | true | 2.86 | `CD:368`; `ExploreBrowseFloor.builtIn = 2.86` (`ExploreBrowseGrid.swift:96`) |

[row 23:01]. The step for a card is the largest step whose floor the card's points per millimetre meet (`CD:357-361`);
points per millimetre is the face's width in points divided by 63. On the six ordinary frames the face is narrower
than the card, because the imprint strip under it takes 17 to 24 pt of the card's height (`TC:611-614`,
`CardPrintImprint.swift:65-66`): a card must be about 302 pt wide to reach `full` and about 239 pt to reach `mid`. So
the "Card frames" gallery, 300 pt wide (`TC:2965`), draws those six frames at `mid`. On the slab it is the card's own
width.

Which doctrine zones each step admits, worked from the ranks in table 3.1 ([vocabulary.md](vocabulary.md)):
- `thumb` (rank 2 and under): art, name, price, source, state, analysis.
- `mid` (rank 5 and under): those, plus engagement, figure, make, location.
- `full` (rank 9 and under): those, plus specs, set, imprint, and every key with no rank (for example `flavor` and
  `info`).

These are what a step admits by rank, not all that prints. The imprint strip (`TC:662`) and the set zone's rarity
mark (`CC:448`, `TC:1926-1927`) print at every step. The slab has no gate on its make mark (`TC:2695`) or its
engagement cells (`TC:2664-2678`). At `mid` only tech and the slab print engagement, because the other five frames
draw the compact body there (`TC:643-644`, `CC:20-26`, `CC:71`).

Disagreements: `step_key` has only a primary key. The table and the Swift copy agree on the three steps. The word
"density" also names the count of cards across in the browse grid, a separate setting: key `exploreBrowseColumns`
(`ExploreBrowseGrid.swift:19`), accessibility label "Cards across" (`:409`). The other card, `NukeVehicleCard`, has
its own size names (feed, board, tile, row and two for search, per `docs/PRODUCT_BRIEF.md`); they are not density
steps.

## 10. Case and cabinet keys and labels

| `cabinet` | `card_dress_tiers` [row 23:01] | `card_cabinet_board` [row 23:01, 23:01:31] | Swift |
|---|---|---|---|
| 0 | not a row (the check allows 1 to 9) | "Not shelved yet", `tier_key` NULL | last in `CardCabinets.walk = [1, 2, 3, 4, 5, 0]` (`CardCabinets.swift:64`); the mark prints "–" (`:158`) |
| 1 | `grail`, "Top case" | "Top case", `grail` | the showcase's `(1, "grail")` (`CardShowcase.swift:42`) |
| 2 | `premium`, "Premium case" | "Premium case", `premium` | the showcase's `(2, "premium")` (`:43`) |
| 3 | `foil`, "Foil case" | "Foil case", `foil` | – |
| 4 | `standard`, "Open shelf" | "Open shelf", `standard` | – |
| 5 | `plain`, "Commons" | "Commons", `plain` | – |

- Case 0 and its label exist only as a literal in the live function: `SELECT 0::smallint, 'Not shelved yet', NULL`
  (`card_cabinets_count.sql:35` [live fn]). A listed car lands in case 0 when it has no cohort row: the function
  takes each car's newest `vehicle_card_cohort.cabinet` and writes `coalesce(s.cabinet, 0)` (`:8-11`, `:29-31`).
  `card_cohort` takes the label by joining `card_dress_tiers` on the tier key (`card_cohort.sql:21`).
  Called with no live ids and a 720-hour window, as the phone calls it (`ExploreFeed.swift:270`, `949`, `1142`),
  `card_cabinets` serves the stored board if it is under 50 minutes old; otherwise it counts live. Case 0 is ordered
  last (`card_cabinets.sql:9-16`).
- The two case readers can disagree about one car. The count reads the newest `vehicle_card_cohort` row as it is
  (`card_cabinets_count.sql:8-11`). `card_cohort` returns a row only while it is current (section 8). So a car
  whose production claim changed since the last fold is counted in its old case while its face shows no case.
- No case label is written in Swift; labels come from the reader (`CardCabinets.swift`, whole file read). The face
  prints the number (`String(cohort.cabinet)`, `CardPrintKit.swift:243`) with the label as its accessibility label
  (`:248`). The slab's label prints `showcase?.cabinet.uppercased() ?? "FRAME PREVIEW"` (`TC:2573`).
- Words in use for the same thing: "cabinet" (the column, the Swift type `CardCabinet`, the identifiers
  `cabinet-<n>`, `cabinet-plate-<n>`, `cabinet-plate-any`, `CardCabinets.swift:198-211`), "case" (the labels and the
  screen words "Browse cases", "Change case, <label>", "All cases before filters", `:187-221`), "shelf" ("Open
  shelf", "Not shelved yet"), "dress tier" (`tier_key`) and "Commons".
- `vehicle_card_cohort.cabinet` is a `smallint` with no foreign key; `card_cabinet_board.tier_key` and
  `cabinet_label` are free text [constraint 22:57].
- An unmerged branch would rename the five labels. Read in git, not in production: branch
  `origin/fix/db-guest-safety-1225`, head `ba02259df` (committed 2026-12-25 03:01 AST), file
  `supabase/migrations/20261225090510_plain_shelf_names.sql`, updates `card_dress_tiers.cabinet_label` to "Top cars",
  "High-end cars", "Collector cars", "Enthusiast cars", "Everyday cars" by case number. The file is not on main
  (`git grep 'Everyday cars'` over `supabase` and `apps` at the commit above finds nothing), and the live rows at
  23:01 hold the old labels. Its header says "The app stores a picked shelf by number, never by name."

## 11. What ties the vocabularies together, and what is free text

### 11.1 Foreign keys [constraint 22:57]

| From | To | What it ties |
|---|---|---|
| `card_zone_datums.zone_key` | `card_zone_doctrine(zone_key)` | a datum to its doctrine zone |
| `card_zone_doctrine.label_role`, `.value_role` | `card_type_roles(role_key)` | a zone to its type roles |
| `card_dress_tiers.parallel_tier` | `card_foil_parallels(tier)` | a dress tier to its foil |
| `card_production_rarity_scale.tier` | `card_foil_parallels(tier)` | a rarity tier to a parallel tier |
| `vehicle_card_cohort.dress_tier` | `card_dress_tiers(tier_key)` | a scored car to its dress tier |
| `vehicle_card_cohort.frame_key` | `card_frames(key)` | a scored car to its frame |
| `vehicle_card_cohort.parallel_tier` | `card_foil_parallels(tier)` | a scored car to its foil |
| `vehicle_card_cohort.price_bucket` | `card_price_points(bucket_key)` | a scored car to its price point |
| `vehicle_card_cohort.market_quantiles` | `card_market_price_quantiles(as_of)` | the quantile set used |
| `card_design_imprints.frame_key` | `card_frames(key)` | a design credit to a frame |
| `private.card_print_editions(design_key, frame_key)` | `card_design_imprints(design_key, frame_key)` | a print edition to a design and frame |
| `private.research_card_panels.frame_key` | `card_frames(key)` | an opened panel to a frame |
| `private.research_card_panels(rule_frame_key, zone_key)` | `card_frame_zones(frame_key, zone_key)` | an opened panel to a frame-zone rule |
| `private.research_card_panels.datum_key` | `card_zone_datums(datum_key)` | an opened panel to a datum |
| `film_cartoon_idioms.set_key` | `card_foil_sets(key)` | the only tie from film to cards |

### 11.2 Checks and the one trigger [constraint 22:57]

- Trigger `trg_card_frame_layers_zone_check`, before insert or update on `card_frame_layers`
  (`card_frame_layers_zone_check.sql` [live fn]): a non-null `zone_key` must exist in `card_frame_zones` for
  `frame_key IN (NEW.frame_key, '*')` with `retired_at IS NULL`; a `frame_key` other than `'*'` must exist in
  `card_frames`. This ties a layer to a frame zone, not to a doctrine zone.
- `card_zone_doctrine`: `absence` in (omit, yield, print_unknown); `yields_to` is set exactly when `absence =
  'yield'`; `overflow` in (wrap, wrap_then_scale, scale, to_panel), and the `name` zone may only `wrap`
  or `wrap_then_scale` (its live value);
  `photo_fit` in (fit, fill) and only on `art`; `purpose_class` in (identity, state, market, engagement, spec,
  provenance, set, art); `shape` in (window, hex, plate, tab, cell_row, bar, line, mark); `density_rank` 1 to 9;
  `capacity_lines` 0 to 4; `capacity_figures` 0 to 8; `zone_key` matches `^[a-z0-9_]+$`.
- `card_frame_zones`: primary key `(frame_key, zone_key)`; `zone_key` regex. Nothing on `frame_key`.
- `card_frame_layers`: primary key `(frame_key, layer_key)`; `material` in (board, ink, field, metal, plate, window,
  type, mark, foil, varnish); `ord` 0 to 99; the box inside 63 by 88; a regex on `layer_key` and on `zone_key`;
  nothing on `frame_key` beyond the trigger.
- `card_frames`: `key` matches `^[a-z]+$` (letters only); `weight >= 0`.
- `card_zone_requirements`: primary key `(zone_key, req_key)`; `req_kind` in (datum, asset, gate). Nothing on
  `zone_key`.
- `card_zone_datums`: primary key `(zone_key, datum_key)`; `datum_key` unique; regex.
- `card_zone_palettes`: primary key `(palette_key, case_key)`; `gradient` in (none, radial_ink, linear_fade, bevel);
  `texture` in (none, mottle, tooth, foil); `fill_hex` is a hex or one of `make_ink`, `venue_ink`, `stock`; `ink_hex`
  and `accent_hex` are a hex or `make_ink`; a regex on both keys.
- `card_state_marks`: primary key `state_key`; regex.
- `card_density_steps`: primary key `step_key`; `max_density_rank` 1 to 9; `min_pt_per_mm` unique and not negative;
  a proven size may not be under the step's floor.
- `card_dress_tiers`: primary key `tier_key` with a regex; `cabinet` 1 to 9 and unique; `min_points` unique;
  `frames` not empty; `parallel_tier` is the foreign key above.
- `card_dress_points`: primary key `(axis, case_key)`; `axis` in (price, age, rarity, engagement, condition,
  identity); `points` −3 to 5; a regex on `case_key`.
- `card_foil_parallels`: primary key `tier` only. `card_foil_sets`: primary key `key`; year range check.
- `card_production_rarity_scale`: primary key `tier`; `mark_key` unique; ranges may not overlap (an exclusion
  constraint) and start at 1 or more.
- `vehicle_card_cohort`: primary key `(vehicle_id, as_of)`; `listing_kind` in (live, ask).
- `card_cabinet_board`: primary key `cabinet`. `vehicle_card_face_fold`: primary key `vehicle_id` and nothing else.
- `private.research_card_panels` [migration, lines 14-27]: `zone_key IN ('seller','title','cylinders','set',
  'imprint')`; `datum_key` is NULL or one of the pairs (seller, seller_type), (title, title_status), (imprint,
  design_credit); `rule_frame_key IN (frame_key, '*')`.

### 11.3 Free text

| Column | What it holds | What checks it |
|---|---|---|
| `card_frame_zones.frame_key` | a frame key or `*` | nothing |
| `card_frame_zones.zone_key` | a zone key | a regex |
| `card_frame_layers.zone_key` | a zone key | the trigger to `card_frame_zones` |
| `card_zone_requirements.zone_key` | a zone key from either vocabulary | nothing |
| `card_zone_doctrine.palette_key` | `state`, `band` or `cell` | nothing (the palette table's key is two columns) |
| `card_zone_doctrine.yields_to` | a zone key | only that it is set when `absence = 'yield'` |
| `card_zone_doctrine.tap` | words such as "why sheet" | nothing; Swift's `CardZoneRoute` is separate |
| `card_zone_palettes.case_key` | state keys, band cases, `stock` | a regex |
| `card_dress_tiers.frames` | frame keys in a `text[]` | not empty |
| `card_dress_tiers.cabinet_label`, `.ornament` | words | nothing |
| `card_foil_parallels.key`, `.name` | the parallel's key and name | nothing; `base` repeats |
| `card_density_steps.step_key`, `card_state_marks.state_key` | keys | primary key (and a regex on `state_key`); no other table points at either |
| `vehicle_card_cohort.rarity_tier`, `.engagement_case`, `.condition_case`, `.identity_case` | case words | nothing |
| `vehicle_card_cohort.cabinet` | the case number | nothing |
| `vehicle_card_cohort.points` | jsonb of `{case, points, basis}` per axis, with `url` on the rarity axis | nothing |
| `card_cabinet_board.tier_key`, `.cabinet_label` | the dress tier and label | nothing |
| the literals in `card_zone_readiness`, `card_cohort_fold_run`, `card_cabinets_count` | zone keys, case words, case 0 | nothing |
| the Swift enum, its string keys and the three sets of titles | zone, frame, state and tier words | the compiler, a DEBUG assert and unit tests; nothing ties them to a live row |
