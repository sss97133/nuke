# Nuke product brief

Read this first, every session. It says why the work exists. Rules for how to work are in `AGENTS.md`.
Version 1, seeded 2026-12-01 from Skylar's call that day and the work of the week before. Last curated:
2026-12-01, after the iOS card consolidation (#4196) and the iOS UI audit (#4195). New learnings land in [`docs/brief/learnings.md`](brief/learnings.md) (see "How this brief stays
current" at the end).

This brief is the short version and does not replace the longer documents. Read them for depth:
[`VISION.md`](VISION.md) (the long-range direction, first written February 2026),
[`POSITIONING.md`](POSITIONING.md), [`ledger/theory/data-machine.md`](ledger/theory/data-machine.md) (the data
model), [`design/CONSTRAINTS.md`](design/CONSTRAINTS.md) and
[`design/NUKE_DESIGN_CODEX.md`](design/NUKE_DESIGN_CODEX.md) (design law). If one of them disagrees with this
brief, the newer dated owner statement wins. Write the conflict into the learnings log.

## 1. What Nuke is

- Nuke is a ledger of real-world asset events. Honesty comes from citations and confidence scores. Cars come
  first, then art and other valuables. These are assets whose value depends on their provenance. Real-world data
  is the moat because it cannot be made up.
- The only proven fact is where a piece of data came from: which device, which file, the capture time and the
  uploader. Everything else is an inference with a confidence score that cites those origin records. That
  includes a VIN, what a photo shows, which car a photo belongs to and a price.
- Every contributor earns trust field by field, from how often its claims are corroborated. Contributors include
  a source, an organization, a user and our own agents and backfill jobs. A copy of a claim is not an
  independent confirmation.
- Never ask users for what we can read. Roles, intent and facts are inferred from evidence. Skylar rejected
  persona onboarding on 2026-11-03.
- A surface shows a time-boxed position the user can act on within a window. It does not show research prose.
  The outcome later resolves on the ledger. The game is to find the deal and act before anyone else.
- Free comes first. Apple's on-device Vision tags (labels, text, faces) are written to the database per image
  before any paid vision pass runs.
- iOS privacy: on-device filtering keeps the owner's sensitive photos on the phone. They are never ingested.
  Photos with people come in only through Skylar's blur or hide tools.
- Nuke is pre-launch, and production is the test environment. Spend nothing new: no paid compute, no plan
  changes and no re-scraping of data Nuke already holds.

## 2. The vehicle card

What Skylar has said, with dates:
- 2026-11-30: "a trading card like pokemon makes a ton of use of every millimeter of its card. we need to do the
  same".
- 2026-11-30: "the vehicle cards need to be a lot more ios liquid glass native." This means Apple's own glass
  sitting on the photo, with no faked depth (no black scrim, no drop shadow). The concept is PR #4151, behind a
  flag that is off, in `docs/design/LIQUID_GLASS_CARD.md`. Superseded for the printed card's face on 2026-12-30
  (ruling 2 below).
- 2026-11-30, his notes on design pass 2: too much text, graphs that looked convincing but were not good, not
  enough Liquid Glass, and the origin logo missing. Pass 3 cut the face to year, make wordmark, model, phase
  glyph (live or for sale), price, one phrase of five words or fewer, and a range bar. Everything else moved
  to sheets.
- 2026-12-01 call: there were about 10 card variants, about 5 in use, and none was good. The target is one
  canonical card. Dead variants get deleted, not left behind.
- 2026-12-01, the iOS agent in PR #4196: every vehicle surface now uses one `NukeVehicleCard` with four sizes
  (feed, board, tile, row). That cut 20 variants down to 4. A price is always small and sits next to its
  label (`Label  $amount` at subheadline size), never as a large number on the photo. `GarageCard`,
  `BuildStoryHero` and `ShareCard` were kept as specialized surfaces. Since 2026-12-02 (PR #4291) a second
  card, the printed card, is in the app beside it (see "The printed card" below).
- 2026-12-01, iOS UI audit PR #4195 item #1: on a 393×852 screen, the Explore top chrome measures 207 pt. The
  target is one 44 pt bar, with content taking 77% of the screen or more.
- 2026-12-03: "i envision them as the liquid glass versions of trading card classic design as well as the vector
  assets being refined in xcode. like a vector file of an emblem in liquid glass." (recorded in
  `docs/design/LIQUID_GLASS_CARD.md`, which plans to move the printed parts to glass one at a time). Ruling 2
  below runs against it, and it was not put to him on 2026-12-30.
- 2026-12-04: "the zones are supposed to be doctrined and established concepts before they are used. their
  shape, design, purpose, variations in color, gradients, textures, fonts, typo, asset capacity ... must be
  established before throwing in the data. the data must be respected and coherent it cant be cut up" (recorded
  in the header of migration `20261204131500`).
- 2026-12-04, on a make's mark: "it should be liquid metal or chrome metal and should reflect and be
  accelerometer run" (recorded in `MarkFinish.swift`).
- 2026-12-04: "we never should name our sets. our sets should actually be the segment or cohort this one is best
  established into based on its data ... the card can change sets as its data increases", and "a card shop
  doesnt display ultra rares in the same cabinets as commons" (both recorded in the header of migration
  `20261204143000`).
- 2026-12-08: "I hate the designs. I hate the zone layout nothing is compelling" and "I hate the cases. They
  aren't slabs." (recorded in the message of commit `848be167a`, which put every card in a graded slab the next
  day).
- 2026-12-30, his decision as recorded in `docs/design/NATIVE_FIRST.md`, rule 3: "Follow Apple. Solid rows for
  content; glass only on buttons and bars."
- 2026-12-31, on what decides a card: "the visuals are dicatated by the postgrest" (about 9:15 AM AST); "the zones
  everything you build today is supposed to be dicated by data algorithms and postgres combinations otherwise how else the
  rarity or nature of the vehicle in questions supposed to be defined", and the cards are "the visual amalgamation of all the
  data underneath so its like the icing on top of the cake" (9:54 AM); "its nto one document deciding the cars card its
  postgres" (12:43 PM).
- 2026-12-31, 9:51 AM AST, on the car itself: "the embossing should follow the lines of the cars and their details which is why
  images must actually by analysed and postgrest before used in a card design". What a photo shows lands in the tables, folds,
  edges and keys that exist, never in a system of its own.
- 2026-12-31, about 10:35 AM AST: the year, make and model need a better display, and an organization is shown by its own mark:
  "bring a trailer should be represented in its accurate assets not plain text. this is supposed to be part of design rules".
- 2026-12-31, 12:43 PM AST, on the artwork: "every vehicle starts at the drawing room at the company of its origin. the eras have
  design and dna for every vehicle. every vehicle should have its complete provenance attached to it to pull from creativel to
  represent it", studied model by model the way the reference cards were taken apart (12:46 PM), films and racing included, with
  "our system of provenance" as "the long term home so data can land continuously" (about 1:10 PM).
- 2026-12-31, 1:33 PM AST, on the glass cards of twelve live cars: "these cards we have are good enough to push to production they
  are beautiful enough", and at 1:36 PM: "we have to keep developing them but like this i want to have on my phone".
- 2026-12-30, on what comes next for the printed card: "we need to basically have super detailed anatomy design
  documentation first, and its backend documentation as to what triggers each state". The order he gave: "first
  full discection and labeling of cards", then a generative structure built from the source data. His reference
  is "modern card sets like the 30th" (read as the Pokémon TCG: 30th Celebration set), because it holds "famous
  card styles that are all quite different yet carry the same zones".

Rules that already bind the card: every pixel must answer "what data called you into existence?". An empty
field shows the honest absence. A price is a claim that opens its source, always small and next to its label.
Motion uses one curve everywhere: 180 ms `cubic-bezier(0.16, 1, 0.3, 1)`, with no springs or bounce (Codex,
2026-06-10). The Codex says zero radius, shadow or gradient on anything Nuke draws. Apple's glass is Apple's
material, so it does not break that rule. The printed card is the one exception (ruling 5 below). Today's garage
card (`GarageCard.swift`) is a 4:3 photo pager with title, price claim, relationship lane, a 53-week activity
grid and the VIN.

### The printed card: where it stands and what is ruled (2026-12-30, AST)

Words used here: a frame is one layout of the card's face, a foil is the reflective finish over it, the slab is
the hard graded case drawn around a card, a lot is one car at one auction, and to dress a card is to choose its
frame and foil. The Cars tab is the screen that the code and older lines of this brief call Explore.

Two card systems are in the iOS app on main. The printed card (`TradingCard.swift`: a 63 × 88 mm face in six
frames and a graded slab, with foil) is drawn only in the Cars tab: as one card across the screen, at real size
where the screen is wide enough and the largest whole card where it is not, and as a grid whose column count a
pinch changes. `NukeVehicleCard` is drawn on the other surfaces and, in the Cars tab, in the search results, in
the long-press preview, and in place of the printed card when "Classic 4:3" is picked in the card's "Card frame"
menu (31 call sites in 22 files, five of them previews). Since 2026-12-28 the app opens on Market, whose first
screen draws no card.

Postgres dresses the printed card. `card_dress_points` (26 rows) scores a car on six axes, and
`card_dress_tiers` (5 rows) turns the total into a case, a group of frames and a foil (`card_foil_parallels`, 8
rows). The points, the thresholds, the frames and the foils are rows. The tests that place a car on each axis
(before 1975, 25 model years, the watcher quartiles, five similar sales) are written in the scoring job,
`card_cohort_fold_run`, which does not read a row's rule text. The job that runs is not the one in this
repository: the newest full definition here is in migration `20261204203500`, and the live body has changed
since. It runs hourly and scores Bring a Trailer lots and classified asks only.

The two tables are a copy read on 2026-12-30 at 11:38 PM AST. The live rows and job, not this copy, are the
rule. The tables count the 2,008 live auction lots in the Cars tab's two live reads (`market_pulse_live()`, 499
Bring a Trailer lots, and `market_pulse_live_houses()`, 1,516 lots from four other houses, 7 of them in both),
each by its newest `vehicle_card_cohort` row. 498 of the Bring a Trailer lots had a score, and the last column
of the first table counts those whose points on the axis were not zero. "Asks" is the count the tab's case
plates read (`card_cabinet_board`, as of 11:32 PM AST): classified asks seen in the last 720 hours.

| Axis | Points | Reads | Lots it moved, of 498 |
|---|---|---|---|
| Price | 0 to +5 | a live lot's similar-sales median when five or more sales stand behind it, else its bid; an ask's asking price; set against every sold car on Nuke, by quantile | 281 |
| Age | 0 to +2 | 25 model years, then before 1975 | 243 |
| Engagement | −1 to +1 | a live lot's watchers against open lots at the same price point; an ask always scores 0 | 125 up, 129 down |
| Rarity | 0 to +5 | a cited production count | 13 (480 have no cited count) |
| Condition | −2 to +1 | a condition score in the top or bottom quarter for its year, make and model (`vehicle_condition_scores`). The rule row says photo readings only; the job does not check how a score was made | 0 (no lot has a score; 3 of the table's 1,577 rows carry the percentile the job reads) |
| Identity | −1 to 0 | whether a classified ask is placed in a market family; an auction lot always scores 0 | 0 |

| Case | Points | Frames | Foil | Live lots | Asks |
|---|---|---|---|---|---|
| 1 Top case | 8 and up | tech | gold | 0 | 8 |
| 2 Premium case | 6 to 7 | tech | ink refractor | 5 | 312 |
| 3 Foil case | 4 to 5 | stages or battle | refractor | 60 | 4,473 |
| 4 Open shelf | 2 to 3 | house or creature | base, which the phone draws as no foil | 208 | 17,002 |
| 5 Commons | under 2 | house | none | 225 | 58,680 |
| No case | | one of five, by a hash of the car's id | by cited production count, else base | 1,510 | 600 |

Where a case has two frames, a hash of the make and the model's first word picks one. The highest live-lot score
was 6, and the top case held asks only. Of the 1,012 points the 498 lots gained, price gave 536, age 337,
watchers 125 and rarity 14; watchers also took 129 away. Price points followed the similar-sales median on 469
lots and the bid on 27, and 2 lots had no price. The 1,510 live lots without a case are one Bring a Trailer lot
and 1,509 from the other houses (eBay Motors 1,213, Purple Wave 204, Collecting Cars 74, PCarMarket 18), which
the job does not score. A lot without a case still gets a frame, tech included: the hash gave tech to 321 of
them (the reader `vehicle_card_face` agreed on 200 of 200 sampled), while a case gave it to 5 scored lots. So a
frame alone does not show that a lot earned anything.

Ruled on 2026-12-30 at 10:43 PM AST: Skylar approved these five readings in one reply. The wording is the
agent's. Where his words are quoted, the place they are recorded is given. Readings 4 and 5 read this brief's
price rule and the Codex, not words of his.

1. **Sets.** A car's set is the cohort its data places it in, and it moves as the data grows
   (`vehicle_card_cohort` keeps every re-score: the job adds a row whenever the cohort, the dress, the price,
   the score or an input behind it, such as the watcher count, changes). A named release is a printing, fixed on
   the day it is minted (`private.card_print_editions`, `card_print_runs` and `card_print_copies`, 0 rows each
   at the read above). The cohort and the printing are separate tables. The reading rests on his 2026-12-04
   words above, which an agent recorded in a migration header, and on his asking the same day, in the card
   session, for named releases, which this repository does not record.
2. **Glass.** The newer statement wins. The printed card's face is print, and the controls around it are Apple's
   glass. The "Liquid Glass cards" switch (`ExploreFilterBar.swift`, key `explore.glassCard`) goes. Since 2026-12-31
   glass cards are a set of their own beside the printed one (below).
3. **Slab.** The slab is earned. It is not the default card. The app has worked that way since 2026-12-13
   (`586d8bc33`); from 2026-12-09 (`848be167a`) until then every card sat in a slab. The reading rests on his
   2026-12-04 words above about a card shop's cabinets. The 2026-12-13 change cites no statement of his. A card
   with no real grade reads UNGRADED and never prints a made-up or placeholder number (his 2026-12-08 decision,
   recorded in `docs/features/nuke-grade/HANDOFF.md`). On who can be graded, the same file quotes him and
   concludes "No venue whitelist". The reading applies that to the slab: a lot earns it by evidence at a date,
   whatever the venue.
4. **Price.** The rule above stands: a price is small and sits next to its label. The frames change to meet it.
5. **Depth.** The printed card is a print, not a screen surface. It is the one exception to the Codex's zero
   radius, shadow and gradient. The exception is written here once.

Where the code stands against the rulings (read 2026-12-30 at commit `3837cfc9d`; line numbers move with the
files). Each gap is its own later change:
- Slab: the phone decides which lot earns it (`CardShowcase.swift`: one guard of 38 conditions, then a check of
  the case and tier), against "the phone reads and displays; it does not decide" in section 3. Only a live
  auction lot can pass, and today only a Bring a Trailer lot, because the guard needs top-quartile watchers and
  no other house's lots are scored: a venue gate in practice. At the read above no live lot met the conditions
  its cohort row holds (case 1, or case 2 with a cited production under 10,000, and top-quartile watchers). The
  card's long-press menu ("Card frame") puts any car in the slab by hand. The only grade formula is a draft
  (`nuke_grade_formulas`, `nuke_grade/v1-draft`) and the phone reads no grade (`TradingCardPrint.grade` is never
  set), so every slab prints UNGRADED.
- Price: at full size the frames print the amount at 2.0 to 4.0 mm with a label of 1.3 to 2.4 mm: beside it in
  creature, battle, arcane and the slab, over it in stages and house, and either way in tech
  (`TradingCard.swift`, lines 1236 to 2619). In a grid cell five frames share one body that prints the amount at
  4.4 mm beside a 1.5 mm label (`CardCompact.swift`, lines 357 to 359), and the slab's small label prints the
  amount with no label (`TradingCard.swift`, line 2532). Sizes are in card millimetres and scale with the card:
  one across on a 393 pt wide screen (a 361 pt card) the house frame's 4.0 mm amount is set at about 22 pt,
  against the rule's subheadline size (15 pt at the default text size).
- Depth: the lint learns of the exception one line at a time. 35 `native-first-allow` comments in six card files
  exempt lines from `scripts/guardrails/ios-native-first.py`: 25 fixed inks, 4 fixed type sizes, the slab's 2
  shadows, 1 blur, 1 glass emblem drawn only in previews, and 2 that trip no rule. That script has no rule for
  radius or gradient, and ruling 5 does not say whether fixed ink and fixed type are part of the exception.
  Other card lines carry no comment and count against the script's floor, such as seven inks in
  `CardPrintImprint.swift`.
- Glass: the switch is still in the Cars tab's Filters sheet.
- Sets: the phone decodes the cohort's label and never prints it (`CardDoctrine.swift`, line 418). The word
  "set" names two other things today: the eight foil era sets the face prints (`card_foil_sets`) and a print
  edition's `set_code`.

Next, by his 2026-12-30 words above: the anatomy and trigger documentation first, then the generative structure.
The documentation is in [`docs/design/card-anatomy/`](design/card-anatomy/README.md) since 2026-12-31. The generative
structure is its last page, as a proposal: he has not ruled on it.

Glass cards: on 2026-12-31 he said "the only "creative"  versions im interested in is liquid glass versions but they
are supposed to be in the same manner of fabrication as the pokemon cards", with their embossing, textures and
"different finishes in different areas" (1:52 AM AST), and then "Start Liquid Glass" (7:12 AM AST), to a proposal to
build them in SwiftUI as a set of their own. The first face is in the app under Account, "Liquid Glass card": zone words, no
car data, not in the Cars tab. How it is made is in
[`docs/design/LIQUID_GLASS_CARD.md`](design/LIQUID_GLASS_CARD.md). After its first pictures and clip (about 9:06 AM AST) he
wrote "its pretty much developing in the right directiom" and asked whether the set could go to a real printer; what each
layer would need for that is in [`fabrication.md`](design/card-anatomy/reference/fabrication.md), section 6. He had not seen
the card on a phone then.

Since his 1:33 PM words above a car's card in the Cars tab, one card across, is its own glass card. The reader
`vehicle_card_layers` joins the car's rows to the rule rows and returns every layer of the card with its place, finish, words, the
rows it came from and the rule that put it there; the phone draws those rows and a tap on a part opens them. The grid, a frame
picked in the "Card frame" menu and the slab a car earned stay printed, and so does a car whose card cannot be read or drawn. That
the glass card takes the printed card's place there is the agent's reading of "like this i want to have on my phone".

Not yet decided:
- **Size proportions.** `NukeVehicleCard` now has six sizes (feed, board, tile, row and two for search) rather
  than one size everywhere. Open question: is the feed face a portrait trading card (the 2026-11-30 design-book
  prototype used 63:88, the size of a Pokémon card) or the 4:3 photo card? Both are in the Cars tab today: the
  printed 63 × 88 mm card by default and the 4:3 card as a pick.
- **Hollows and detail depth.** Open question: what is a "hollow"? Is it a recessed panel that holds a detail
  field, and how many layers of depth does the face have?
- **Accelerometer-driven motion.** Open question: does tilting the phone move only a light glare or foil, or
  also parallax layers? What is the maximum angle, and what happens under Reduce Motion and Low Power? The
  web prototype tilted 6° and 8° under the pointer with a glare that followed it. A foil ladder by rarity was
  explored (refractor, cracked ice, etched gold, Superfractor, and Starlight while live). Skylar has not
  confirmed either. Since then, foil that follows the phone's tilt and a foil ladder are in the app
  (`CardFoil.swift`, at rest under Reduce Motion and Low Power), and his 2026-12-04 words above ask for a make's
  mark that is "accelerometer run". The glass card (2026-12-31) leans one degree for each degree the phone leans. Its
  parts keep their places, and what shows through the glass shifts a little behind them. It rests under Reduce Motion.
  The angle and the parallax are still his to decide.
- **One card or two.** The 2026-12-01 target is one canonical card, and two are in the app. Open question: which
  one is it, and what happens to the other?
- **The card's shadow.** The one-across printed card sits on a drop shadow (`ExplorePagerCard.swift`, line 556).
  Whether ruling 5 covers a shadow under the card was not put to him.
- **Glass on the printed face.** His 2026-12-03 words above ask for the card's parts and emblems in Liquid
  Glass, and ruling 2 reads the printed face as print. The glass cards of 2026-12-31 answer the parts. Open question:
  does anything on the printed face stay glass, such as the set emblem or the make's mark?

## 3. What the Postgres ledger model means for the app

- The center is four tables: `vehicles`, `vehicle_images`, `vehicle_observations` and `vehicle_events`. Every
  observation lands as a row with its source, its clocks and its trust. State, baselines and predictions are
  computed from that log at a point in time, so any number can be replayed and graded.
- Ledger facts never decay. Bids, sales, receipts and photos of work are locked statements, scoped to their
  own context: a bid says nothing about the next auction. What decays is how well an observation describes
  the car today, such as a lead photo or an engine rebuild from years ago. Each field has a decay rate that
  changes as new evidence lands.
- A value is promoted only through witnesses: a photo reading, a cited document page, shop paper or a VIN
  decode. A slot that can hold one value and has two shows a conflict. It never silently overwrites.
- Where a value came from decides who sees it, not what it looks like (Skylar, 2026-12-30). A phone number on a public
  page is a typed value with its page, its row and its car (`contact_points`), and one label on the type is to show it,
  mask it or hide it. Its reader (`vehicle_contact_points`) and the database readers of an ad's text follow that label; the
  text of auction comments and the site's search do not yet. What a user gives is theirs from the first row: land it with the
  user's key, so row-level security closes it there.
- For the app, this means the phone reads and displays; it does not decide. Every number on screen comes from
  a server reader and opens its source. Readers return counts by grade. The app never computes a value
  itself, and never shows `current_value` as a fact. A missing value is shown as missing.
- A fix is SQL: a constraint, a rule row, a trigger, a fold or a scheduled job, with a test. A doc line or a
  hand edit that makes one car look right is not a fix.
- UI is designed and built in SwiftUI, in Xcode, first (Skylar, 2026-12-03: "we develop ui specifically in xcode /
  swift ui"). The iOS app (`apps/nuke-capture-ios`) is the reference renderer: a new card, sheet, zone layout or
  interaction lands there and is judged on his phone through TestFlight (main is carried to the Xcode Cloud ref
  `fable5/ignition-ios`; see the app's README). HTML prototypes and design books are not the design surface. What a
  card shows is still SQL (readers and rule rows such as `card_frame_zones`): a change of content is a database
  change, a change of look is a SwiftUI change. On the glass card the look is rows too, by his 2026-12-31 words in section 2:
  which zones, finishes, foil, inks and lettering a car gets is a database change, and a new kind of finish is a SwiftUI
  change. The web (`nuke_frontend`) is the second renderer: it reads the same
  readers in the same words and copies the iOS layout; it does not start its own designs. Web-only pages are the
  exception: signed-out public pages (/check, /auctions, vehicle pages for search engines) and sitemaps.

## 4. What "done" looks like, surface by surface

| Surface | Done means | Where it stands (2026-12-01) |
|---|---|---|
| iOS feed | Every ingested listing that is live or asking appears, newest first, rendered whole in under a second. Chrome leaves 77% or more of the screen for content. | It reads `market_pulse_live()` and `classified_ask_board(72,'newest')`. Index #4182 cut the board from 5–17 s to 0.15–0.55 s. Older cards that are in the database still do not all show; this is being investigated today. Explore top chrome measures 207 pt on a 393×852 screen; the target is one 44 pt bar (#4195 item #1). |
| Vehicle card | One canonical card on every surface, dead variants deleted, every field cited, every millimetre used. A price is always small and sits next to its label. | PR #4196 cuts 20 variants to one `NukeVehicleCard` in four sizes (feed, board, tile, row). The glass concept is still PR #4151 (flag off). |
| Vehicle page | The car's full record: provenance, ownership lineage, condition, comparable sales and market context, each with its source. A VIN shows as resolved with a count of the sources behind it. | Live on the web. Photo and promo choice fixed in #4172. |
| /check | Signed out, paste one listing and get a time-boxed position backed by cited comparable sales. | Public page for one BaT listing merged in #3716. |
| /auctions | Signed out, every live lot from every venue, with a toggle per source. | Visitors see live lots (#4170). Coverage is still mostly BaT. |
| /live | The live floor has correct photos, prices and clocks, and nothing stale. | Black tiles, prices and slug sources fixed (#4176). Blank thumbnails and leftover clocks fixed (#4174). |
| Ingest pipeline | Every listing from every source lands once, with its origin, no source starves, and nothing is scraped twice. | Craigslist tier 5 was starved by `selectIntakeFeeds`; fixed in #4180. Facebook Marketplace intake is Muse-only. The 106K legacy Facebook listings landed as events, not as live asks, so they do not appear on the ask board. `marketplace_listings` now land on `vehicle_events` and resolve to vehicles (merged 2026-12-01). |
| MCP and API | An agent or a finance user gets the same cited readers the app uses. Every answer carries its source and confidence, and private data never leaks to a signed-out reader. | Private capture channels are hidden from signed-out readers (#4178, #4171). Image analysis is meant to run on the user's own agent through the MCP, with a context packet per vehicle. |

## 5. What the last few days taught us

- Postgres cleanup. The taxonomy drain was slow because `simple_vehicle_update_trigger` bumped `updated_at` on
  every write, which forced updates to all 55 indexes on `vehicles`. The 2026-11-17 fix keeps `updated_at` for
  drain writes: about 52% of those writes became HOT updates, and drain cron failures fell from 3 in 80 runs to
  0 in 10. On 2026-12-01, cron jobs were retimed: job 747 runs every 15 minutes with its 90 s budget (a 20 s
  budget livelocked), and 4 tables left realtime. VACUUM is blocked by the 10 s statement timeout on the role;
  that is Skylar's decision.
- A missing card is usually a reader or board problem, not missing data. Check the board's filter and index
  before re-ingesting anything.
- Main has no required status checks, so `gh pr merge --auto --squash` can land a PR before CI has run (Db
  Jobs, 2026-12-01). A merge is not "green" until every job has passed; `/workspace/bin/safe-merge.sh` still
  checks that.
- Merged 2026-12-01 included #4165, #4167, #4168, #4169, #4170, #4171, #4172, #4173, #4174, #4175, #4176, #4178,
  #4180, #4182, #4184, #4185, #4187, #4189, #4190, #4191 and #4194. Since #4189, an agent opens a PR ready
  (never a draft). Since 2026-12-02 it merges on green itself (never `--auto`) and the merge train takes the
  rest (`AGENTS.md`, Merge policy). A merge to main deploys. #4194 recorded Skylar's
  1:44 PM AST standing approval for the November 30 and December 1 work.

## How this brief stays current

1. At session start, every agent reads this file. Before a job, it writes one sentence on how the job serves
   this brief. After the job, it writes one sentence on what it learned that belongs here (`AGENTS.md`,
   "Session start").
2. Every PR body carries `Serves the brief:` and `Learned for the brief:` (`.github/pull_request_template.md`).
   A non-blocking check warns when either line is missing.
3. When a PR merges to main, `.github/workflows/brief-learnings.yml` copies its `Learned for the brief:` line,
   dated and with the PR number, into [`docs/brief/learnings.md`](brief/learnings.md). It does this on one
   rolling PR from the branch `brief/learnings-rolling`, never by pushing to main.
   Until that workflow file lands (pushing it needs a token with GitHub's `workflow` permission), the
   coordinating agent copies the line by hand with `PR_BODY=... PR_NUMBER=... node scripts/ci/brief-learning.mjs
   append docs/brief/learnings.md`.
4. The coordinating agent runs a curation pass at least weekly, or once 10 entries pile up. It promotes the
   lasting learnings into the sections above, rewrites anything they contradict, removes promoted lines from
   the log, updates "Last curated", and merges the rolling PR. A PR opened by the workflow's token does not
   trigger checks, so the curator's own commit on that branch is what runs them.
