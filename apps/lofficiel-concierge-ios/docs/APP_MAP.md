# L'Officiel Concierge — iOS App Map

The canonical tree of every screen, control, sheet, and state. This is the QA
checklist the nightly audit walks. **Keep it in sync with the code: update this
file in the same commit as any UI change.**

Conventions
- **Node IDs** are stable (`R2.4.3` = reader → dock → person panel). Never renumber; append.
- **Type**: `Didot` = display serif (Didot HTF M64 Medium, bundled `DidotHTF-Medium.ttf`,
  matches web `--font-display`). `Avenir` = body/label (Avenir Next). Room-adaptive colors
  (`roomInk` / `roomInkSoft` / `roomInkFaint` / `roomRed` / `roomBackground`) flip with the
  light "paper" room (#FAFAF8/ink) and dark "ink" room (#131312/paper); both clear WCAG AA.
- **Data**: Supabase project `qkgaybvrernstplzjaam`. `REST` = anon PostgREST read; `WEB` =
  `lofficiel-concierge.vercel.app` API; `STORAGE` = public `magazines` bucket via the render
  endpoint (`pageRenderURL`, width-sized, `resize=contain`).

---

## A — App shell (`LOfficielApp.swift`)

- **A1 Root router** — `@main` scene. Env `LOFFICIEL_DEBUG_SCREEN` (DEBUG only) roots on
  `darkroom` / `reader` (shelf) / `reader_issue` (deep-link a slug+page) for the screenshot
  loop; otherwise roots **H Hub** (`HubView`, 2026-12 overhaul; I1 below is no longer rooted). Session watched by `SessionStore` (Supabase auth).
- **A2 SessionStore** — auth-state stream; `isSignedIn` gates the promote/order paths, never
  the reading room (public editorial layer is anon-readable).

DEBUG-only launch hooks (never ship; gated `#if DEBUG`): `LOFFICIEL_DEBUG_NOAUTOHIDE` keeps
reader chrome up; `LOFFICIEL_DEBUG_OPEN=contents|grid` opens a nav surface on launch;
`LOFFICIEL_DEBUG_AUTOEXIT=<secs>` calls the reader's `dismiss()` after a delay (exit-path test);
`LOFFICIEL_DEBUG_DETENT=expanded` roots the analyst dock expanded (screenshot loop);
`LOFFICIEL_DEBUG_ENTITY=<name>` opens the person panel for that name with the dock expanded.

---

## R — Reading Room  *(this agent's domain — full detail)*

### R1 — Shelf (`MagazineShelfView.swift`)
- **Trigger**: tap the library/books icon on **I1**, or debug root `reader`.
- **Shows**: masthead header `THE READING ROOM` (Eyebrow/Avenir·roomRed) + `L'Officiel`
  (Didot 40); per-title sections (`L'Officiel St Barth`, `L'Officiel Riviera`, Didot 22); a
  grid of every owned issue as its real page-1 cover. Each cover: image + cover-star title
  (Didot 16) + `Issue N · YEAR · Np` caption (Avenir 10 · roomInkSoft). Background = roomBackground.
- **Data**: `MagazineService.issues()` → `publications` (REST, `publisher_slug in
  (lofficiel_stbarth,lofficiel_riviera)`, self-hosted only). Covers → `pageRenderURL(page:1,width:420)` STORAGE.
- **Controls / leads**: tap a cover → **R2 Reader** (`.fullScreenCover(item:)`, opens at
  `readingPage`). Header `Closet · N` chip → **R1.3 Closet**.
- **States**: loading (`ProgressView "Opening the reading room…"`), error (roomRed line), loaded.

### R1.3 — Closet (`Closet.swift` · `ClosetSheet`)
- **Trigger**: shelf `Closet · N` chip. **Shows**: `The closet / Your collection` (Didot) +
  live count; a grid of saved pieces (source-spread image + brand + product + `issue · p.N`).
- **Controls**: tap a card → opens the reader at that piece's spread; long-press → Remove.
- **Data**: `Closet.shared` (local, UserDefaults-persisted). Fed by piece Save/Closet (R2.4.5).

### R2 — Reader (`ReaderView.swift`, `ReaderModel`)
- **Trigger**: tap a shelf cover; **exit** = ⌄ button (always visible) → `dismiss()` back to R1
  (proven). Swipe-down on the stage also dismisses.
- **Reading unit is size-class driven**: compact width (portrait phone) → **single full-bleed
  page**; regular width / landscape → **bound spread** + side rail. The spread survives on
  phone only as citations ("pp. 42–43") and how the dock groups.
- **Data**: `ReaderModel.load()` → `entities()` (`publication_pages.spatial_tags` + `garments`,
  REST) and `stories()` (`mag_stories`, verified, REST). Page images → `pageRenderURL(width:1400)` STORAGE.
- **Perf**: `RemoteImageCache` — named 1 GB persistent disk cache (survives restarts) + byte-
  bounded decoded cache (320 MB). `prefetchNeighbors()` warms N±3 full + N±8 thumbnails on
  every turn/appear (cold fetch ≈1.5 s → turns land warm/decoded).

- **R2.1 Stage — the semantic zoom ladder** (`ReaderModel.rung` = `.spread`/`.page`):
  - **Spread rung (resting, default — owner "see spread first")**: `SpreadRest` renders the
    bound pair fit-to-width in a paged `TabView` (pager owns horizontal swipes + edge taps).
    Pinch-IN → `descend(to:)` the page under the fingers (→ page rung); pinch-OUT → **R2.6
    Grid** (escape hatch, never quits the book). Tap → toggle chrome.
  - **Page rung**: `ZoomableSpread` shows the single active page; pinch-IN free-magnifies +
    pan; pinch-OUT at min zoom → `ascendToSpread()`. Firm tap on a subject → **R2.7 Subject
    lift**; tap empty → chrome.
  - `Haptics.detent()` at EVERY rung boundary. The dock (R2.4) recalcs to the resting rung —
    spread = both pages merged, page = that page's split. Chrome label = `pp. N–M` / `p. N`.
  - Page paint: a blurred width-96 render fills instantly (never black), then width-1400 lands.
- **R2.2 Chrome** (top row, ALWAYS visible) —
  - `⌄` exit (glass circle) → dismiss to R1. `list.bullet` → **R2.5 Contents**.
    `square.grid.2x2` → **R2.6 Grid**. Center capsule names the issue (L17): `<library> · N°<n>`
    (Avenir 8, `issueChrome`) + `p. N` / `pp. N–M` (Didot 17) + `<Season> <Year>` (Avenir 7,
    `issueSeason`) — all from `publications.metadata`. **No light/dark button** — the reader
    follows system appearance; long-press the title capsule to override the room (`@AppStorage readerRoom`).
- **R2.3 Scrubber** (`ScrubberBar`, bottom; auto-hides idle, returns on tap; landscape edge) —
  glass rail; drag shows a floating **live page-thumbnail preview** + `p. N` (Didot 15) +
  story title (Avenir 9). Release jumps; boundary crossings tick (selection haptic).
- **R2.4 Analyst Dock** (`AnalystDock.swift`) — bottom sheet in portrait (detents: handle 96 pt
  / peek 0.5 / expanded 0.9 — capped so the ⌄ strip always shows and stays tappable), fixed
  glass side-rail in landscape. Plastic: reshapes to the spread and recalcs on every turn.
  - Header: story eyebrow + title (Didot 26, tracked/`fixedSize` so it never clips) + printed
    byline (Avenir). **Fallback (L6): never the publication name — story title > per-variant
    cover star (`issue.title`) > no title.** Footer: `Across the issue…`.
  - **Back = whole-scene restore (L13)**: every drill (`go(route)`) and every in-dock book
    jump (`jump(to:page)`) pushes a `NavSnapshot {route, page, rung, activePage}` onto
    `history`; the Back chip shows whenever `history` is non-empty (even after a reading swipe
    collapses the drill back to the spread view). `back()` pops the snapshot and calls
    `model.restore(page:rung:activePage:)` so ONE Back undoes both the route change AND the
    book move — an accidental thumbnail jump is one gesture from fully undone.
  - **R2.4.1 Spread view — the per-page-section contract (L15)**: `spreadSectionGroups` splits
    the spread by spine section. **One section** → the curated resting view (header + AT MOST 3
    ranked elements piece > face > brand + one `Everything on this spread (N) ⌄` disclosure;
    expanded → the full per-page look). **A straddle** (two sections, e.g. an edito page facing
    an ad) → the header goes neutral ("On this spread") and EACH section renders as its own
    `miniSectionHeader` (`KIND · p.N` + title + byline) over `sectionContent` scoped to ONLY
    that section's pages via `scoped(pages)` — an ad's brand never contaminates the editorial
    neighbour. Kind dispatch (single or per-section): *cover* → R2.4.8; *ad* → brand portal +
    The pieces + "Talk to the concierge" (R2.4.9); *toc* → **R2.4.10 Contents map**;
    *masthead* → **R2.4.11 Masthead org chart**.
  - **R2.4.10 Contents map** (`contentsBody`) — on a Contents/Sommaire spread, the dock IS the
    issue's own map: the EDITORIAL spine (`model.stories` kind `story`+`edito`, page-ordered)
    as drillable rows — page thumbnail + Didot title + spread label + first credit. Tap →
    `jump(to: pageStart)` turns the book to that story AND records the scene, so Back restores
    the contents (L13). Scaffolding rows (cover, the Sommaire itself, masthead, ads) are
    dropped — a reader's Contents is the stories. Replaces the old placeholder sentence.
  - **R2.4.11 Masthead org chart** (`mastheadBody`) — on a masthead spread, the dock renders
    the people who made the issue: `publication_pages` people grouped by role (`PHOTOGRAPHERS`
    …), each a drillable pill → R2.4.3 person dossier. Replaces the placeholder sentence.
    **Data caveat**: names are vision-OCR and can be slightly off; the drill resolves canonical
    spelling where a `mag_people` row exists.
  - **R2.4.2 Story view** — Credits (role→name, tap → R2.4.3) · The spreads (thumbnails). No external link.
  - **R2.4.3 Person panel — a data DOSSIER (not issue filler)** — leads with the feature hero
    + **`FaceStrip`** (verified crops; tap a crop turns the book to its page); footprint
    `N appearances · N issues · Role`; then person ANALYTICS: **Their pages in this issue**
    (spreads derived from the verified crops, NOT the issue's random pages), **Credited as**
    (cleaned roles), **Photographed in** (brands from the crops' `wearing` tags), Shop it in
    St Barth (R2.4.6) when they're a brand. The generic "In this issue" filler was removed
    (owner: "makes me think they're linked to those pages"). **No "Full profile" link, no ↗.**
    - **Data**: `entitySummary(type:person)` → WEB `/api/mag/entity` (footprint + crops +
      roles + stockists). Crop URLs are run through `MagazineService.sanitizeURLString` (the
      API embeds a stray interior newline that otherwise nulls the URL).
  - **`FaceStrip`** (`FaceStrip.swift`) — the shared face-crop row (person, entity, cover).
    Loads each crop off `RemoteImageCache` and appends it AS it decodes; renders ONLY the
    crops that arrive and collapses to an imperceptible sliver when none do (no black tiles,
    no skeletons). Has a 1 pt invisible host anchor so its load `.task` fires even when the
    row is empty (an empty `Group`'s `.task` never runs).
  - **R2.4.4 Brand panel** — footprint; In this issue; Shop it in St Barth; Appears alongside.
    Brand pills that resolve to `total=0` are filtered (category leaks like "hospitality").
  - **R2.4.5 Piece detail** (`PieceDetail`) — brand (Avenir·roomRed, tap → R2.4.4) + product
    (Didot 26). **The exact piece — shop it (L19)**: when the credit carries `shop` links (real
    products in a house-run store, e.g. Jacques Zolty), a section of product rows (packshot +
    name + "€price · in the boutique") leads over the facade; tap → R3 native boutique via
    `org_id` (`onShop` → `onOpenBoutique`, never leaves the book). Then price/size/availability
    via `RootedValueView` (honest absence, never a guessed price); **Order — brought by your
    concierge** (real `ConciergeService.assemble`); **Ask the concierge about this piece** →
    R2.4.9; Save / Closet → `Closet.shared` (R1.3). **Data**: `shop` = web `/pages` JOIN to
    `concierge_products`, decoded to `GarmentCredit.shop`, merged onto REST credits by page+brand+product.
  - **R2.4.6 Shop-it stockist card** — boutique (Didot 18) + level·inventory; "Browse the
    boutique" opens **R3 Boutique (native, in-app)** when shoppable, else "order through the
    concierge". **Data**: stockists from `/api/mag/entity`.

### R3 — Boutique (`Boutique.swift` · `BoutiqueSheet`) — NATIVE storefront (L1)
- **Trigger**: stockist "Browse the boutique" (bubbled to ReaderView, presented full-screen
  ZStack overlay). **Shows**: `THE BOUTIQUE · ST BARTH` + boutique name (Didot) + `N pieces`;
  category chips w/ counts (selectable); paginated product grid (packshot on paper-white,
  name, price). **Data**: `GET /api/mag/shop/<orgId>?page=N&type=<optional>`.
- **R3.1 Product detail** — big packshot, name (Didot), price, description; **Order via
  concierge** → R2.4.9 inquiry (subjectKind `product`); **Save to closet** → `Closet.shared`.
  No checkout, no invented stock — the only path to buy is a human.
  - **R2.4.7 Spread thumbnails** — a horizontal strip of small page images, one per spread,
    captioned `pp. X–Y` (Didot 12); current spread red-bordered; tap flips the book.
  - **R2.4.8 Cover powerhouse** — on a cover: `THE COVER · <star>` (star = `issue.title`) +
    `FaceStrip` + `Their feature` hero (the star's story, pinned, tap turns the book) + `The
    production` (photographer/CD, location, dates — email layer) + Shop it in St Barth. The
    star's DOSSIER now renders INLINE here (their pages / credited-as / photographed-in via
    `personDossier(coverStar, includeStockists:false)`) — the old "Everything about X" drill
    hop is gone. **Data**: `/api/mag/cover/<slug>` (production) + `/api/mag/entity` keyed by
    `issue.title` (feature/boutique/faces/roles — reliable where cover_star metadata isn't).
  - **R2.4.9 Inquiry form** (`InquiryForm`) — ONE ask, zero forms (L18): a single "Your request"
    field → `POST /api/mag/inquire` (subjectKind, subject, {slug,page}, message, **clientId**).
    NO contact field — identity is the device (`MagazineService.clientId`, persisted per-install
    UUID); the web route treats `contact` as legacy-web-only. Send is a quiet right-set outlined
    capsule ("Send to the house"), enabled when the request is non-empty — not a lead-gen CTA.
    Success → seal haptic + "With the house — we'll be in touch." **No price/availability
    invented** — a routed request for a human.
- **R2.5 Contents sheet** (`ContentsSheet`, NavSheets.swift) — the spine AS the TOC. In-hierarchy
  overlay (not a system sheet — the drawer owns that channel), grabber + swipe-down + `✕`. Rows:
  page thumbnail + story title (Didot 19) + `pp. X–Y` (Avenir) + first credit. Tap → jump. **Data**: `model.stories`.
- **R2.6 Grid sheet** (`PageGridSheet`) — every page as a thumbnail (numbered, Didot 13), current
  page red-bordered + auto-centered; tap → jump. Grabber + swipe-down + `✕`.
- **R2.7 Subject lift** (`SubjectLift.swift`) — Apple Vision foreground-instance mask + human
  rectangles; firm tap lassos the subject under the finger (medium haptic), dims the page,
  opens the drawer to peek with the piece selected. On-device, no stored boxes.

---

## H — Hub (`Island/HubView.swift`) — the root since the 2026-12 overhaul
One spine: the map is the hub; every other surface is a descent from it and returns to it.
Data: `IslandLive` reads public views with PostgREST (publishable key; the legacy anon JWT
was disabled 2026-10-14) and caches each answer on disk (`Caches/island/*.json`), then
polls `v_island_changes` (one row: newest timestamp per island ledger) every 60 s and
refetches only the sets whose ledger moved (island tables are not in the Realtime
publication). The header's status dot is green while that poll answers.
- **H1 Map** (`ClusterMap`, MKMapView) — pins from `v_island_pin` (restaurant tonight state from
  the venue's table readings; one pin per venue); glyph = kind
  (house / fork.knife / sparkles / sailboat), colour = tonight (red taken/full, green
  free/open, orange request-only, grey unknown/closed). MapKit clusters; only pins inside
  the visible rect ±50 % are attached. Cluster tap zooms to its members (same-point stack
  opens the first); pin tap → **H5**.
- **H2 Top bar** (glass) — wordmark; marks only: reading room (→ R1, full-screen, its ✕
  returns here), satellite toggle, requests tray (→ **H6**, badge = open requests),
  what's new (→ **H7**, badge until seen for this build).
- **H3 Header** (`IslandHeader`) — facts from `v_island_header`: calendar blocks since the last
  read, their rate estimate, villa bedrooms with a block during New Year’s week, people on
  the island (estimate). Each tile → `DefinitionSheet` (value, plain definition, method,
  source, as-of absolute + relative). Hidden while no fact is published.
- **H4 Kind filter** — one glass capsule per kind with its count; empty kinds hidden;
  none selected = all.
- **H4.1 Drawer** (in-hierarchy, not a sheet, so map taps keep working) — two heights;
  tabs *Calendar changes* (`v_island_booking_feed`; card tap → villa H5; value capsule →
  definition) and *Tonight* (`v_island_tonight` events, the public face of the private
  `concierge_pulse`; restaurants are the rows of
  `v_venue_night` for island today, fill vs own baseline, request-only marked; a row whose
  venue has a pin opens it, otherwise it is read-only).
- **H5 Unit dossier** (`UnitDossier`, sheet medium/large). A villa with a published
  exterior opens with the 3D viewer. Other homes show an agency photograph when
  available. Tap one of the next 60 nights (`v_unit_nights`) to see how many
  listing calendars cover it, what the mark means and when the data was read.
  A blocked date can reflect a hold, a private stay or a reservation. Tapping a date
  also selects it for rates and the request form. **Price a night** lists what each
  agency publishes for that date and bedroom count (`v_unit_rates`), cheapest first in
  the currency most of them quote. One season quoted in two currencies is one line.
  Other seasons and configurations expand. A villa whose calendar nobody publishes
  says so in one line, without squares (58 of 528 on 30 December). Listings come from
  `v_unit_listing`.
  Restaurants show tonight's fill, the usual pace and the organization record.
  Events show time and place. The harbour explains berths. Nearby dining and
  events open their own dossiers.
- **H5.1 Request** (`RequestControl`). The guest chooses dates, nights and guests
  for a villa. While the house is unreachable, the form offers **Save on this phone**.
  Sending requires a desk check and a receipt for the same request ID from
  `concierge_request`. A saved request stays on the device until sent or removed.
- **H6 Requests tray** (`RequestsTray`). Shows this device's requests and replies,
  including unsent drafts. Reconciles status via `concierge_request_status`.
  Magazine and island requests use the same store. Links to earlier trip quotes
  (H2 legacy `RequestsView`).
- **H7 What's new** (`WhatsNewSheet`) — this build's changes and what waits on the owner.

DEBUG hooks: `LOFFICIEL_DEBUG_UNIT=<unit_id>|first`, `LOFFICIEL_DEBUG_SCREEN=requests|
whatsnew|library|tonight|drawer`, `LOFFICIEL_DEBUG_KIND=<kind>`, `LOFFICIEL_RESET_CACHE=1`,
`LOFFICIEL_UITEST=1` (prefixes request subjects "TEST (app proof, ignore)").
Proof: `UITests/IslandProofTests.swift` walks H1–H7, screenshots to `PROOF_DIR`, and writes
`timings.tsv` (hub first pins cold/warm, dossier open cold/warm).

## I — Island front door (`IslandMapView.swift`)  *(unrooted since the 2026-12 overhaul; kept)*
- **I1 Island map** — the app's default root: a map of St Barth with service pins, category
  filter chips, a search FAB, and the `L'Officiel` wordmark entry to the brief.
  - **I1.1 GreetingSheet** (first launch) — "The house, at your service" + optional name + "Enter the island".
  - **I1.2 Pin sheet** (`.sheet(item: selected)`) — a tapped pin's detail.
  - **I1.3 Loupe/examine** (`.sheet(item: examining)` → `LoupeOverlay` / `DossierSheet`) — deep pin dossier.
  - Leads: brief (B1), requests (H2), search (Misc), reading room (R1).

## B — Brief flow (`BriefView.swift`, `HouseView.swift`)
- **B1 Brief composer** — utterance → on-device comprehension → structured brief; need chips
  (`FlowChips`); `.sheet` SignIn (S1). Leads → **D1 Darkroom**.
- **H1 House** (`HouseView`, nav "The house") — the assembled offer; quote sections (`HouseQuoteSection`).

## D — Darkroom (`DarkroomView.swift`, nav "Darkroom")
- **D1 Darkroom** — the grounding loop over the brief. **D1.1 Evidence sheet**
  (`ClaimEvidenceSheet`, `.sheet(item: drilledClaim)`, nav "Evidence") — a claim's roots.

## H2 — Requests (`RequestsView.swift`, nav "With the house")
- The client's placed orders/requests (incl. magazine orders from R2.4.5), local-first.

## S — Sign in (`SignInView.swift`)
- **S1 Sign-in constellation** — providers; **S1.1 Email** (`EmailSignInView`, nav "Email").
  Optional door; never blocks the reading room.

## Misc
- **SearchView** (nav "Search the island") — pin search; `.sheet(item: selected)`.
- **AgentSheet** (nav "L'O") — the concierge agent surface.

---

### Known parity notes / open
- Cover-story star: the web `/api/mag/[slug]/pages` route now overrides the cover row's title
  with THIS variant's `metadata.cover_star`. iOS reads `mag_stories` directly (REST) so a
  cover-variant may still show the spine's representative star in the dock header (R2.4.1
  "COVER / <name>"). Fix = apply the same `cover_star` override in `MagazineService.stories()`.
- Haptics can't be verified in the Simulator (no Taptic Engine) — feel-test on device.

## G — Places and kinds (`Guide/IslandPlaces.swift`) — added 2026-12-24

Owner, 2026-12-24: "theres not enough things on the island store wise theres not enough organization to benefit from
the map or even the data thats in the db ... we need to define maybe sub views of like shopping, special events,
privatized events ... i have no clue how to investigate whats happening at eden rock or nikki beach".

- **Kinds**: special events, eat & drink, shopping, hotels, things to do, food shops. `IslandKinds` lists them on the
  Guide and on an empty Search; `IslandBrowse(kind:)` is one kind's list; the Map has the same kinds as chips.
- **Place page**: `PlacePage(place:)` answers "what is happening there": its dated programme, the bars and restaurants
  inside a hotel, map, Instagram and website. Reached from Search, a kind's list, a map pin or an event's page.
- **Data**: `public.v_island_place` (one row per place, address-grade points only). `Resources/IslandPlaces.json` is the
  first-launch copy; the live answer replaces it. A place with no dated events says so.
- **Private events**: no view. An invitation-only event never enters the public feed, the view or this repo. It needs a
  signed-in, per-guest reader first.
- Tests: `UITests/IslandPlacesTests.swift`.

## G2 — Find (`Guide/Find.swift`, `Guide/Villas.swift`, `Guide/YachtIndex.swift`), added 2026-12-29

An empty Search lists what a guest can look for, each row with its live count, each opening a page of its own.

- **Tables tonight** (`TablesTonight`): times seen on booking pages in the last 26 hours, by hour. A row opens the place.
- **Villas** (`VillaList`): the villas free for a stay. One bar per arrival day over the next 60 nights, from
  `v_island_villa_nights` (a letter a night: free, taken, closed, unknown). Tap or slide to choose the day, then the
  number of nights. A night is free only when a calendar that is read daily and kept up says so. Villas whose calendars
  don't say are counted under the list. A row opens H5 on the chosen night. Pictures and guest counts: `v_unit_listing`.
- **Yachts** (`YachtIndex`): the map's `VesselList` as a page.
- A search for a villa's name draws the same row (`VillaRow`).
- H5's state line, calendar and rates are about the chosen night. **Request** follows the calendar.
- A web page opens over the app (`OpenURLAction.Result.overTheApp`); addresses open Maps and numbers open Phone.
- **Shop** or **Menu** on a place's page (`Guide/Shelves.swift`, from `v_island_shelf`): only where a catalogue exists,
  with the month it was read ("As of 2024" for the printed guide). A shop opens its pieces, a menu reads by section
  (`BoutiqueSheet`, `isMenu`). A piece leads to a request, a dish doesn't.
- A yacht can have no position (`IslandVessel.coordinate` is nil) when the network that heard her doesn't let it be passed
  on. She keeps her page and her place in the list, without a mark on the map.
- Tests: `UITests/FindTests.swift`.

## G4 — One page for a place, a villa and a yacht (`Theme.swift`), added 2026-12-30

A place, a villa and a yacht are the same thing to a guest: a name, what is true now, what happens next, where it is and
how to ask. They share one page.

- **`PageHead`**: the name in Didot, one line under it. The bar stays empty until the name scrolls away, then shows it
  (`pageBar(_:named:)`), so the name is never on screen twice.
- **`PagePart`**: a red heading, a rule, the content and at most one small note. Nothing on these pages is a card or a
  grouped list.
- **`PageFacts`**: a fact and its value on one line.
- Order: picture or model, name, what is true now, the request, the year or the calendar, the facts, the record behind them.
- `PlacePage`, `UnitDossier` (H5) and `VesselSheet` are built from these. A new kind of page uses them too.
- **`HouseButton`**: the one red action on a page, and the one that ends a form. A page has a single one.
- **`houseForm()`**: a form is a sheet of paper over the page, with white rows, never see-through. The table and villa
  request, the charter request and the Requests list all use it.
- A credit is the name of who said it, and the name is the link.
- A time under a minute old reads "just now".

## G3 — 3D exteriors

- On the unfiltered Map, **Villas in 3D** opens the photographed exteriors published
  by `v_island_villa_model`. Choose a home to open H5 with its model, calendar,
  rates and request. The map uses the same unit ID and identifies approximate areas.
- On Today, **Yachts** shows the newest signal time on the island clock. Marks
  indicate last reported positions. One line under the chips credits the signals and the pins. They fade after a day. Silence alone does
  not establish a departure. When only past visits remain, **Yacht reports**
  still opens the archive. Use **3D only** or search by yacht,
  former name or yard. **Past** opens older models with dates, without map pins or
  a button to move the map to a departed yacht. The map uses a small
  render or an overhead plan at a known heading. A yacht page shows the turnable
  model and the time of its last radio signal.
- On both pages, drag sideways to turn, pinch to zoom, swipe up to read further.
  **Reset** restores the starting view. Villas also have **From above**. If the
  download fails, the preview and the rest of the page stay available.
- Run `ModelProofTests` and the yacht tests in `GuideProofTests`.
