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

- **A1 Root router** — `@main` scene, root `GuideRoot` (`Guide/GuideRoot.swift`): four tabs, Guide, Map,
  Magazine, Plans. Env `LOFFICIEL_DEBUG_SCREEN` (DEBUG only) roots on `darkroom` / `reader` (shelf) /
  `reader_issue` (deep-link a slug+page) / `operations` (**H Hub**), or opens `map`, `magazine`, `plans`,
  `consult`, `calendar`, `privacy`, `account`, `search`, `detail` inside `GuideRoot`. Session watched by
  `SessionStore` (Supabase auth).
- **A2 SessionStore** — auth-state stream; `isSignedIn` never gates the guide or the reading room. It also
  remembers on the phone that deletion was asked for (`account.deletion`) until the person has seen it is done.
- **A3 Launch screen** — colour `LaunchBackground` and image `LaunchWordmark`, light and dark, set by
  `UILaunchScreen` in `project.yml`.
- **A4 Links** — every `Link` opens its page over the app: an `OpenURLAction` on the root view, rule in
  `OpenURLAction.Result.overTheApp` (`SignInView.swift`). Addresses open in Maps, numbers in Phone. `PageLink`
  is the same thing as a button with a Safari sheet.

DEBUG-only launch hooks (never ship; gated `#if DEBUG`): `LOFFICIEL_DEBUG_NOAUTOHIDE` keeps
reader chrome up; `LOFFICIEL_DEBUG_OPEN=contents|grid|boutique` opens a nav surface on launch
(`LOFFICIEL_DEBUG_SHOP=<org id>` names the shelf);
`LOFFICIEL_DEBUG_AUTOEXIT=<secs>` calls the reader's `dismiss()` after a delay (exit-path test);
`LOFFICIEL_DEBUG_DETENT=expanded` roots the analyst dock expanded (screenshot loop);
`LOFFICIEL_DEBUG_ENTITY=<name>` opens the person panel for that name with the dock expanded.

---

## R — Reading Room  *(this agent's domain — full detail)*

### R1 — Shelf (`MagazineShelfView.swift`)
- **Trigger**: the books icon on the Magazine tab or on the Hub (**H2**), or debug root `reader`.
- **Shows**: masthead header `THE READING ROOM` (Eyebrow/Avenir·roomRed) + `L'Officiel`
  (Didot 40); per-title sections (`L'Officiel St Barth`, `L'Officiel Riviera`, Didot 22); a
  grid of every owned issue as its real page-1 cover. Each cover: image + cover-star title
  (Didot 16) + `Issue N · YEAR · Np` caption (Avenir 10 · roomInkSoft). Background = roomBackground.
- **Data**: `MagazineService.issues()` → `publications` (REST, `publisher_slug in
  (lofficiel_stbarth,lofficiel_riviera)`, self-hosted only). Covers → `pageRenderURL(page:1,width:420)` STORAGE.
- **Controls / leads**: tap a cover → **R2 Reader** (`.fullScreenCover(item:)`, opens at
  `readingPage`). Header `Closet · N` chip → **R1.3 Closet**.
- **States**: loading (`ProgressView "Opening the reading room…"`), the list, "Showing the saved catalogue"
  (`shelf.saved`) and "Couldn't load the issues", both with Try again (`shelf.retry`). No button to the house.
  A cover always opens at page 1; a search hit opens at its page.

### R1.3 — Closet (`Closet.swift` · `ClosetSheet`)
- **Trigger**: shelf `Closet · N` chip. **Shows**: `The closet / Your collection` (Didot) +
  live count; a grid of saved pieces (source-spread image + brand + product + `issue · p.N`).
- **Controls**: tap a magazine piece → the reader at its page; tap a shop piece → its product page with the
  saved price and "Price seen [day]". A visible Remove under each card. A piece saved without a photo has no picture box.
- **Data**: `Closet.shared` (local, UserDefaults-persisted). Fed by piece Save/Closet (R2.4.5) and R3.1. A shop
  piece keeps its shop id and its product.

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
    The pieces + "Ask the house" (R2.4.9); *toc* → **R2.4.10 Contents map**;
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
    name + "€price · in the boutique", unrounded, or "Price on request" once the shop's own figure is old)
    leads over the facade; tap → R3 native boutique via `org_id` (`onShop` → `onOpenBoutique`, never leaves
    the book). Then price/size/availability via `RootedValueView` (honest absence, never a guessed price);
    one **Ask the house** → R2.4.9, which records the exact piece, shop and product; Save / Closet →
    `Closet.shared` (R1.3). **Data**: `shop` = web `/pages` JOIN to
    `concierge_products`, decoded to `GarmentCredit.shop`, merged onto REST credits by page+brand+product.
  - **R2.4.6 Shop-it stockist card** — boutique (Didot 18) + level·inventory; "Browse the
    boutique" opens **R3 Boutique (native, in-app)** where there is a catalogue, else "No online catalogue
    yet"; "Ask the house about [shop]". **Data**: stockists from `/api/mag/entity`.

### R3 — Boutique (`Boutique.swift` · `BoutiqueSheet`) — NATIVE storefront (L1)
- **Trigger**: stockist "Browse the boutique" (bubbled to ReaderView, presented full-screen
  ZStack overlay). **Shows**: `THE BOUTIQUE · ST BARTH` + boutique name (Didot) + `N pieces`;
  category chips (selectable, the site's label, only for more than one item; the count only where
  the shelf shows every piece it counts); paginated product grid (packshot on paper-white,
  name, price). **Data**: `GET /api/mag/shop/<orgId>?page=N&type=<optional>`.
  A shelf without photos (a menu, a list of treatments) is a list instead: name, price, description, under the
  shelf's own sections, then "More" for rows without one; `N items`, not pieces; read to its end at once, so
  nothing moves under the reader. On a shelf with photos the site leaves out the pieces without one, and the next
  page loads at the end of the grid. A page that fails says so, with Try again.
- **R3.1 Product detail** — big packshot (nothing in its place when there is no photo), name (Didot), price,
  description; "Ask about this piece" ("Ask about this" without a photo) → R2.4.9 inquiry (subjectKind `product`);
  **Save to closet** → `Closet.shared`, then reads Saved.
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
    field → `RequestStore.commit` (`concierge_request`, the same store and check as H5.1).
    NO contact field — identity is the device (`DeviceID.value`). Send is a quiet right-set outlined
    capsule, enabled when the request is non-empty — not a lead-gen CTA. With the house closed or the
    phone offline it saves on the phone and says so. **No price/availability invented** — a routed
    request for a human.
- **R2.5 Contents sheet** (`ContentsSheet`, NavSheets.swift) — the spine AS the TOC. In-hierarchy
  overlay (not a system sheet — the drawer owns that channel), grabber + swipe-down + `✕`. Rows:
  page thumbnail + story title (Didot 19) + `pp. X–Y` (Avenir) + first credit. Tap → jump. **Data**: `model.stories`.
- **R2.6 Grid sheet** (`PageGridSheet`) — every page as a thumbnail (numbered, Didot 13), current
  page red-bordered + auto-centered; tap → jump. Grabber + swipe-down + `✕`.
- **R2.7 Subject lift** (`SubjectLift.swift`) — Apple Vision foreground-instance mask + human
  rectangles; firm tap lassos the subject under the finger (medium haptic), dims the page,
  opens the drawer to peek with the piece selected. On-device, no stored boxes.

---

## H — Hub (`Island/HubView.swift`) — no longer the root (A1)
Opened from Plans, "Villas and tables" (`guide.operations`); for now the app's only list of villas.
Data: `IslandLive` reads public views with PostgREST (publishable key; the legacy anon JWT
was disabled 2026-10-14) and caches each answer on disk (`Caches/island/*.json`), then
polls `v_island_changes` (one row: newest timestamp per island ledger) every 60 s and
refetches only the sets whose ledger moved (island tables are not in the Realtime
publication). An event keeps its pin only while it is on tonight's list.
- **H1 Map** (`ClusterMap`, MKMapView) — pins from `v_island_pin` (restaurant tonight state from
  the venue's table readings; one pin per venue); glyph = kind
  (house / fork.knife / sparkles / sailboat), colour = tonight (red taken/full, green
  free/open, orange request-only, grey unknown/closed). MapKit clusters; only pins inside
  the visible rect ±50 % are attached. Cluster tap zooms to its members (same-point stack
  opens the first); pin tap → **H5**.
- **H2 Top bar** (glass) — wordmark; marks only: reading room (→ R1, full-screen, its ✕
  returns here), satellite toggle, requests tray (→ **H6**, badge = open requests).
- **H3 Header** — removed from the screen 2026-12-24 (stays booked, their value, tables taken, people on
  the island), with the code and the reads behind it.
- **H4 Kind filter** — one glass capsule per kind with its count; empty kinds hidden;
  none selected = all.
- **H4.1 Drawer** (in-hierarchy, not a sheet, so map taps keep working) — two heights, *Tonight* only:
  `v_island_tonight` events (the public face of the private `concierge_pulse`) that have not ended and
  belong to today; a tap opens exactly that event. Restaurants are the rows of `v_venue_night` for island
  today: "Table available", "No table", "Not bookable online", "By request" or "Not known", with the time it
  was checked, and "Not checked today" when it is older. A row whose venue has a pin opens it, otherwise it
  is read-only. Empty and failed states differ; a failed one has Try again. The bookings list is gone.
- **H5 Unit dossier** (`UnitDossier`, sheet medium/large) — sections follow kind: villa =
  agency lead image (never Airbnb), shape, tonight line (→ definition), next-60-nights
  squares (`v_unit_nights`, each night → definition; a villa opened from a booking card
  without a map pin takes tonight from the first square), rates per agency per night with the
  spread (`v_unit_rates`, compared in one currency), listed by (`v_unit_listing`); restaurant =
  tonight fill + usual; event = when/where and "Where it was announced"; harbour = how berths work. All
  kinds: nearest dining/events (push), **Request**. No booking history and no link to a business record. A
  villa that doesn't load says so, with Try again.
- **H5.1 Request** (`RequestControl`) — a short form by kind (stay: dates and guests; table: day, time,
  guests; event or outing: the day, starting on the event's own; anything else: one line) →
  `concierge_request` RPC (client-made id, idempotent). `RequestStore` asks once, for every kind, whether the
  house takes requests; one that can't leave stays on the phone with the reason, and only Try again sends it.
  Once sent, the control shows the ladder state; a finished request offers "Ask about another date" or
  "Ask again".
- **H6 Requests tray** (`RequestsTray`) — Try again, Remove, and the reason under an unsent request; the
  conversation only while the house can be reached. Every request from this device with its
  seven-step ladder (`concierge_request_status`, polled every 20 s while open) and the
  latest house reply; links to earlier trip quotes (H2 legacy `RequestsView`).
  Magazine inquiries (`InquiryForm`) now go through the same store (nav audit M2).
- **H7 What's new** (`WhatsNewSheet`) — no longer opened from any screen; the file stays.

DEBUG hooks: `LOFFICIEL_DEBUG_UNIT=<unit_id>|first`, `LOFFICIEL_DEBUG_SCREEN=requests|
library|tonight|drawer`, `LOFFICIEL_DEBUG_KIND=<kind>`, `LOFFICIEL_RESET_CACHE=1`,
`LOFFICIEL_UITEST=1` (prefixes request subjects "TEST (app proof, ignore)").
Proof: `UITests/IslandProofTests.swift` walks H1–H6, screenshots to `PROOF_DIR`, and writes
`timings.tsv` (hub first pins cold/warm, dossier open cold/warm).

## I — Island front door (`IslandMapView.swift`)  *(unrooted since the 2026-12 overhaul; kept)*
- **I1 Island map** — no screen opens it now (nor what only it opens: SearchView, AgentSheet, B, D): a map of St Barth with service pins, category
  filter chips, a search FAB, and the `L'Officiel` wordmark entry to the brief.
  - **I1.1 GreetingSheet** (first launch) — "The house, at your service" + optional name + "Enter the island".
  - **I1.2 Pin sheet** (`.sheet(item: selected)`) — a tapped pin's detail.
  - **I1.3 Loupe/examine** (`.sheet(item: examining)` → `LoupeOverlay` / `DossierSheet`) — deep pin dossier.
    Ticked dishes go to that business through the shared Request control (H5.1).
  - Leads: brief (B1), requests (H2), search (Misc), reading room (R1).

## B — Brief flow (`BriefView.swift`, `HouseView.swift`)
- **B1 Brief composer** — utterance → on-device comprehension → structured brief; need chips
  (`FlowChips`); `.sheet` SignIn (S1). Leads → **D1 Darkroom**.
- **H1 House** (`HouseView`, nav "The house") — the assembled offer; quote sections (`HouseQuoteSection`).

## D — Darkroom (`DarkroomView.swift`, nav "Darkroom")
- **D1 Darkroom** — the grounding loop over the brief. **D1.1 Evidence sheet**
  (`ClaimEvidenceSheet`, `.sheet(item: drilledClaim)`, nav "Evidence") — a claim's roots.

## H2 — Requests (`RequestsView.swift`, nav "With the house")
- Earlier trip quotes, opened from H6 only when this phone has some. No staff console button. A failed load
  says the requests are kept on this phone, with Try again. Statuses: Received, The house is confirming,
  Proposal ready, Confirmed, Arranged, Cancelled.

## S — Sign in (`SignInView.swift`)
- **S1 Account** — the last row of Plans (`plans.account`, `GuideSheet.account`). Signed out: one line, Sign in
  with Apple, then "Sign in with your Nuke email". Signed in: the email, Sign out (this phone only), Delete
  account. Below, always: Privacy, Terms, Support. Never a wall.
- **S1.1 Email** (`EmailSignInView`) — for existing Nuke accounts only: address, password, Sign in, Forgot
  password (POST `/auth/v1/recover`, not the library's call). No new accounts by email.
- **S1.2 Delete account** — an alert, then `request_account_deletion()`; the person stays signed in and the page
  says the account is being deleted (`account.deleting`), with Sign out under it. `GuideRoot` asks again on every return to the app
  and opens this page once when it is done (`account.deleted`); the phone is signed out.
- **S1.3 PageLink** — Privacy, Terms, Support, and Privacy policy in Guide preferences, in a Safari sheet
  inside the app (A4).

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

## G — The guide (`Guide/GuideRoot.swift`) — places and kinds added 2026-12-24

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

### Guide screens, 2026-12-25
- **G1 Day list** (Guide tab) — "N listed · act". No Brand research row in search. An event is found by its title,
  place, series, host and by who plays it. A missing time is said one way: "Time unconfirmed".
- **G2 Event page** (`GuideDetail`) — no organizers' link. Share always sends our own page for the date, also before
  the phone has reached the site.
- **G3 Ask the house** (`GuideEnquiry`) — for an event or a stay: the same store and check as H5.1; can be saved,
  copied or checked again. The message starts with the day. "Published listing" and the host's Instagram open over
  the app.
- **G4 Plan your stay** (`Consultation`) — one name everywhere: Guide tab (`guide.consult`), search, event page
  (`event.compare`), Plans. "Edit choices", "Best match", "Ask the house for advice". The suggested stay is seven
  days; one that starts on 24 or 25 December ends on 1 January.
- **G5 Conversation** (`GuideConversation`) — the other side is "The house"; opens only while the house can be reached.
- **G6 Plans** (`GuidePlans`) — "Saved on this phone only." under "My plans". Rows at the end: Plan your stay
  (`plans.consult`), Villas and tables (`guide.operations`), Account (`plans.account`).
- Labels end without arrows; a chevron marks a row that opens something.
