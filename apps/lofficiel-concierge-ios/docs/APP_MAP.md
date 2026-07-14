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
  loop; otherwise roots **I1 Island**. Session watched by `SessionStore` (Supabase auth).
- **A2 SessionStore** — auth-state stream; `isSignedIn` gates the promote/order paths, never
  the reading room (public editorial layer is anon-readable).

DEBUG-only launch hooks (never ship; gated `#if DEBUG`): `LOFFICIEL_DEBUG_NOAUTOHIDE` keeps
reader chrome up; `LOFFICIEL_DEBUG_OPEN=contents|grid` opens a nav surface on launch;
`LOFFICIEL_DEBUG_AUTOEXIT=<secs>` calls the reader's `dismiss()` after a delay (exit-path test).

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
- **Controls / leads**: tap a cover → **R2 Reader** (`.fullScreenCover(item:)`).
- **States**: loading (`ProgressView "Opening the reading room…"`), error (roomRed line), loaded.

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

- **R2.1 Stage** (`ZoomableSpread.swift`) — the page(s) on a paged `TabView`.
  - Pinch to zoom into a page; drag to pan while zoomed; pinch-out un-zooms (never traps).
  - Firm tap on a subject → **R2.7 Subject lift**; tap empty page → toggle chrome.
  - Page paint: a blurred width-96 render of the same page fills instantly (never black),
    then the sharp width-1400 image lands over it.
  - Turn: horizontal swipe or **left/right edge tap** (64 pt zones), light haptic on turn.
- **R2.2 Chrome** (top row, ALWAYS visible) —
  - `⌄` exit (glass circle) → dismiss to R1. `list.bullet` → **R2.5 Contents**.
    `square.grid.2x2` → **R2.6 Grid**. Room toggle (sun/moon/half) → cycles system/light/dark
    (`@AppStorage readerRoom`). Center: issue brand (Avenir 8) + `p. N` / `pp. N–M` (Didot 17).
- **R2.3 Scrubber** (`ScrubberBar`, bottom; auto-hides idle, returns on tap; landscape edge) —
  glass rail; drag shows a floating **live page-thumbnail preview** + `p. N` (Didot 15) +
  story title (Avenir 9). Release jumps; boundary crossings tick (selection haptic).
- **R2.4 Analyst Dock** (`AnalystDock.swift`) — bottom sheet in portrait (detents: handle 96 pt
  / peek 0.5 / expanded 0.9 — capped so the ⌄ strip always shows and stays tappable), fixed
  glass side-rail in landscape. Plastic: reshapes to the spread and recalcs on every turn.
  - Header: story eyebrow + title (Didot 26) + printed byline (Avenir). Back-to-spread chip
    when drilled. Footer: `Across the issue · N brands · N people · N credits` (Avenir 9).
  - **R2.4.1 Spread view** (default) — reshapes by spine kind:
    - *editorial* → spread thumbnails (R2.4.7) · In the picture (face pills) · The pieces ·
      Brands · "The story →" (to R2.4.2).
    - *ad* → "Whose page is this" brand portal + The pieces.
    - *masthead/toc* → self-describing note.
    - *plain* → pieces / faces / brands, or "analyst hasn't read this spread yet".
  - **R2.4.2 Story view** — Credits (role→name, tap → R2.4.3) · The spreads (thumbnails). No external link.
  - **R2.4.3 Person panel** — leads with the **face crop strip** (verified crops; tap a crop
    turns the book to its page); footprint `N appearances · N issues · Role` (pluralized, one
    filtered role); In this issue (spread thumbnails); Shop it in St Barth (R2.4.6); Appears
    alongside (brand pills). **No "Full profile" link, no ↗ glyphs.**
    - **Data**: `entitySummary(type:person)` → WEB `/api/mag/entity` (footprint + crops + stockists).
  - **R2.4.4 Brand panel** — footprint; In this issue; Shop it in St Barth; Appears alongside.
    Brand pills that resolve to `total=0` are filtered (category leaks like "hospitality").
  - **R2.4.5 Piece detail** (`PieceDetail`) — brand (Avenir·roomRed, tap → R2.4.4) + product
    (Didot 26); price/size/availability via `RootedValueView` (honest absence, never a guessed
    price); **Order — brought by your concierge** (real `ConciergeService.assemble`); Save / Closet.
  - **R2.4.6 Shop-it stockist card** — boutique (Didot 18) + level·inventory; "Browse the
    boutique" opens `/read/shop/<orgId>` (the one outward commerce link) when shoppable, else
    "order through the concierge". **Data**: stockists from `/api/mag/entity`.
  - **R2.4.7 Spread thumbnails** — a horizontal strip of small page images, one per spread,
    captioned `pp. X–Y` (Didot 12); current spread red-bordered; tap flips the book.
- **R2.5 Contents sheet** (`ContentsSheet`, NavSheets.swift) — the spine AS the TOC. In-hierarchy
  overlay (not a system sheet — the drawer owns that channel), grabber + swipe-down + `✕`. Rows:
  page thumbnail + story title (Didot 19) + `pp. X–Y` (Avenir) + first credit. Tap → jump. **Data**: `model.stories`.
- **R2.6 Grid sheet** (`PageGridSheet`) — every page as a thumbnail (numbered, Didot 13), current
  page red-bordered + auto-centered; tap → jump. Grabber + swipe-down + `✕`.
- **R2.7 Subject lift** (`SubjectLift.swift`) — Apple Vision foreground-instance mask + human
  rectangles; firm tap lassos the subject under the finger (medium haptic), dims the page,
  opens the drawer to peek with the piece selected. On-device, no stored boxes.

---

## I — Island front door (`IslandMapView.swift`)  *(other agent's domain — structural)*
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
