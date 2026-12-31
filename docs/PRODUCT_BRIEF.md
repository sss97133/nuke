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
  flag that is off, in `docs/design/LIQUID_GLASS_CARD.md` on that branch.
- 2026-11-30, his notes on design pass 2: too much text, graphs that looked convincing but were not good, not
  enough Liquid Glass, and the origin logo missing. Pass 3 cut the face to year, make wordmark, model, phase
  glyph (live or for sale), price, one phrase of five words or fewer, and a range bar. Everything else moved
  to sheets.
- 2026-12-01 call: there were about 10 card variants, about 5 in use, and none was good. The target is one
  canonical card. Dead variants get deleted, not left behind.
- 2026-12-01, the iOS agent in PR #4196: every vehicle surface now uses one `NukeVehicleCard` with four sizes
  (feed, board, tile, row). That cut 20 variants down to 4. A price is always small and sits next to its
  label (`Label  $amount` at subheadline size), never as a large number on the photo. `GarageCard`,
  `BuildStoryHero` and `ShareCard` were kept as specialized surfaces.
- 2026-12-01, iOS UI audit PR #4195 item #1: on a 393×852 screen, the Explore top chrome measures 207 pt. The
  target is one 44 pt bar, with content taking 77% of the screen or more.

Rules that already bind the card: every pixel must answer "what data called you into existence?". An empty
field shows the honest absence. A price is a claim that opens its source, always small and next to its label.
Motion uses one curve everywhere: 180 ms `cubic-bezier(0.16, 1, 0.3, 1)`, with no springs or bounce (Codex,
2026-06-10). The Codex says zero radius, shadow or gradient on anything Nuke draws. Apple's glass is Apple's
material, so it does not break that rule. Today's garage card (`GarageCard.swift`) is a 4:3 photo pager with
title, price claim, relationship lane, a 53-week activity grid and the VIN.

Not yet decided:
- **Size proportions.** The live card now has four sizes (feed, board, tile, row) rather than one size
  everywhere. Open question: is the feed face a portrait trading card (the 2026-11-30 design-book prototype
  used 63:88, the size of a Pokémon card) or the current 4:3 photo card?
- **Hollows and detail depth.** Open question: what is a "hollow"? Is it a recessed panel that holds a detail
  field, and how many layers of depth does the face have?
- **Accelerometer-driven motion.** Open question: does tilting the phone move only a light glare or foil, or
  also parallax layers? What is the maximum angle, and what happens under Reduce Motion and Low Power? The
  web prototype tilted 6° and 8° under the pointer with a glare that followed it. A foil ladder by rarity was
  explored (refractor, cracked ice, etched gold, Superfractor, and Starlight while live). Skylar has not
  confirmed either.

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
  change, a change of look is a SwiftUI change. The web (`nuke_frontend`) is the second renderer: it reads the same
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
