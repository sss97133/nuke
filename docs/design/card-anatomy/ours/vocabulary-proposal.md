# Our card: one canonical zone list (a proposal)

This sheet proposes one canonical zone list for our card, in two levels: a zone that every frame shares, and a slot
where one frame prints it. Under it, 17 of today's 22 frame-only keys are slots, or datums inside a zone; five are open. Nothing here is
decided, and nothing here is in the database or the code. Look up which canonical zone each key found today would
belong to, which candidates still need a ruling, and which keyed table each free-text link would point at.
Read: the facts under the proposal were read at the commit, on the date and at the AST times given at the top of
[vocabulary.md](vocabulary.md).

## 12. PROPOSAL: one canonical list

Everything in this section is a proposal. None of it is decided, and none of it is in the database or the code.

The idea is two levels. A **zone** is one of a short list every frame shares. A **slot** is where one frame prints a
zone, under that frame's school name. Of today's 22 frame-only keys, 17 are slots, or datums inside a zone. The
other five are open: `flavor` may be a zone, and `weakness`, `evolves`, `pur` and `anger` print nothing (second table
below). This matches what the rows already say in three gate rows, and it extends that to every key.

### 12.1 Zones, one key each, with the aliases found today

| Canonical zone | Holds (datums) | Aliases found today | What each alias is |
|---|---|---|---|
| `art` | photos | none | – |
| `name` | year, model | `mana` (arcane), `cost` (battle); the keyless door `k.name` | `mana` is a slot for the datum `year`; `cost` is a gem that prints nothing and whose panel gives the year |
| `price` | price | `move` (the phone's price door and title); layers `house.price` and `stages.price` (no zone today), `creature.move` (zoned `move`, driven by "feed price + ExplorePriceRail.phrase") | `move` as a tap target is the price |
| `source` | venue | `credit` | the same route and title today. The doctrine's imprint rule says "Photo credit stays with the photograph", which would put a photo credit with `art`. Undecided |
| `state` | state_mark, clock, no_reserve, days_on_market | `move2` when it prints the clock; layer keys `phase_tab`, `stage_tab`, `state_plate`, `clock` | the clock is a datum of `state` (the doctrine already says so) |
| `analysis` | estimate, band, heat | `move` as the "market move" text and the creature's evidence letters; layer `creature.cost` (zoned `move`, driven by "ExplorePriceRail.basis (C similar sales, E estimate)") | the half of `move` that the gate row calls analysis |
| `engagement` | bids, bidders, comments, views, watchers | none | – |
| `figure` | headline (horsepower); torque (no datum row yet) | `level` (stages), `pt` (arcane), `combo` (battle) | slots for horsepower and torque |
| `make` | make | `type` (arcane); layer keys `house.wordmark`, `creature.type_badge` | slots for the make |
| `location` | location | `move2` in the compact body | a mis-keyed call site |
| `specs` | engine, transmission, drive, mileage, color, interior, title_status, seller_type; cylinders, condition, fuel, body, weight and trim (no datum row yet) | `bar`, `info`, `claims`, `seller`, `title`, `cylinders`; identifiers `card-facts`, `card-claims` | `bar`, `info`, `claims` are slots; `seller`, `title`, `cylinders` are datums |
| `set` | cohort, card_number, production, tier | `dex` (creature); layer keys `set_mark`, `set_line` | `dex` is a slot for `card_number` |
| `imprint` | design_credit, print_copy | none | – |

Candidates that are not doctrine zones today. Each needs a ruling; none has been chosen:

| Candidate | Found as | The question |
|---|---|---|
| the listing's own words | `flavor`: a frame zone, three layers, a requirement (`listing_words`), a readiness literal and four call sites, with no doctrine row and so no rank | make it a zone (a key such as `words` or keep `flavor`), or fold it into `specs` |
| the grade | the slab's grade box, keyed `set`; a draft row `grade` in `supabase/drafts/card-zone-grade/001_card_zone_grade.sql`, marked not applied | apply the draft or keep the grade inside `set` |
| the slab's record id and barcode | keyed `imprint` (`TC:2584`) | part of `imprint`, or part of the grade label |
| the listing's qualifier decals | keyed `source` (`TC:2900`) | they are listing facts; `specs` or `state` fits better than `source` |
| the photo, seen and VIN counts | `counts`: declared by every frame. No frame prints the three counts (the gallery's "How this card reads" list does); on a card the key is reached only on a house card with no specs, where it carries the horsepower | retire the key, or keep the three as datums a panel shows |
| torque | `combo`, and half of `pt` | add a `torque` datum under `figure` |
| `weakness`, `evolves`, `pur`, `anger` | rows that say "Not printed" | retire them, or keep them as named empty slots of their school (`evolves` has a future datum, the model generation) |

Keys the proposal would stop using as zone keys: `move`, `move2`, `bar`, `info`, `claims`, `level`, `pt`, `combo`,
`cost`, `mana`, `type`, `dex`, `credit`, `counts`, `seller`, `title`, `cylinders`. They would remain as slot names or
datum keys.

### 12.2 The other vocabularies

| Vocabulary | Canonical keys (proposal) | Aliases and notes |
|---|---|---|
| frame | the six `card_frames.key` values: creature, battle, stages, tech, house, arcane | "Nuke" is the display name of `house`. `graded` is a holder (the slab), not a frame: `docs/PRODUCT_BRIEF.md` defines the slab as the case drawn around a card. Give it its own key (for example holder `slab`) rather than a seventh frame key. Until then, document `graded` as Swift-only. |
| state | the five `card_state_marks.state_key` values | `final_day` is a modifier of `live` and `live_no_reserve`, not a state. Listing kind: `live` and `ask`; `classified` and `for_sale` are aliases of `ask` in Swift and in the state mark. |
| dress tier | grail, premium, foil, standard, plain | always written with its ladder: "dress tier grail" |
| parallel | the eight `card_foil_parallels.tier` values, shown by `key` and `name` | "parallel tier grail" is the Superfractor; it is not the dress tier |
| production rarity | one_off, grail, ultra, rare, uncommon, common; `unrated` for no cited count | "rarity grail" is 2 to 99 built |
| density step | full, mid, thumb | "cards across" is not density |
| case | `cabinet` 0 to 5 with its label | 0 is "Not shelved yet"; "case", "cabinet" and "shelf" are one thing |

### 12.3 What would make the list hold (shape only; nothing written or applied)

The working language here is SQL, so the list holds only if rows carry it. For each free-text link, the keyed table
it would point at:

| Free-text link today | Keyed table it would point at |
|---|---|
| a frame zone's meaning (`card_frame_zones.zone_key`) | `card_zone_doctrine(zone_key)`, through a new column on the row (the canonical zone, and where it applies the datum from `card_zone_datums`) |
| `card_zone_requirements.zone_key` | `card_zone_doctrine(zone_key)`; the three gate rows become that new column, and six more rows must first move to a doctrine zone or wait for one, because `counts`, `credit`, `cylinders`, `flavor`, `seller` and `title` have no doctrine row |
| `card_zone_doctrine.yields_to` | `card_zone_doctrine(zone_key)` |
| `card_frame_zones.frame_key` | `card_frames(key)`, with the every-frame row expressed without a `*` text value |
| `card_dress_tiers.frames` | `card_frames(key)`, one row per tier and frame |
| `card_zone_palettes.case_key` for the state palette | `card_state_marks(state_key)`, with `final_day` stated as a modifier |
| `vehicle_card_cohort.rarity_tier` | `card_foil_parallels(tier)`, which already holds `unrated` |
| the cohort's case columns and `points` | `card_dress_points(axis, case_key)` |
| `vehicle_card_cohort.cabinet`, `card_cabinet_board.tier_key` | `card_dress_tiers(cabinet)` and `(tier_key)`, with case 0 as a stated row or a NULL |
| the readiness function's zone and missing-input literals | `card_zone_requirements(zone_key, req_key)` |
| the Swift enum and string keys | a generated list, or a test that compares them with the live rows |

The owner's 2026-12-04 words, quoted in `docs/PRODUCT_BRIEF.md`, are that zones are "doctrined and established
concepts before they are used". So the candidates in 12.1 and the `slab` holder are doctrine questions for him, not
naming chores. `AGENTS.md` says to extend the table that exists rather than build a second one, and most rows of
12.3 are a column or a key on an existing table. Three are not: one row per tier and frame needs a small child table,
because `card_dress_tiers` is keyed by `tier_key` with `cabinet` and `min_points` unique; the readiness literals are a
change of the function; and the Swift list is a generated file or a test.
