# Co-enjoyment & Navigation — the development brief

## 1. Executive summary

1. The owner asked for two things: mechanics that make the app enjoyable to return to, and a fix for navigation that is "deeply flawed." This brief covers both, from a 20-mechanic proposal scored by a three-judge panel and a full code-level navigation audit.
2. Every surviving mechanic runs on data the platform already holds — real orgs, real citations, real inquiry statuses, real issues. Nothing fabricates numbers, urgency, or social proof; absence renders as silence.
3. Nine mechanics survived; five were killed outright; six were merged into survivors so we build each idea once.
4. The single biggest external dependency: `concierge_pulse` has zero rows and no writer. Every "Tonight" variant is parked until an events pipeline exists. Do not build surfaces for an unfed table.
5. The single biggest internal fragility: identity is a per-install UserDefaults clientId. "Your second season with the house" dies on reinstall. Durability work is a prerequisite for the recognition mechanics.
6. Navigation today is two disconnected apps under one root: map/commerce and shelf/reader. The fix is one spine — the island map is the permanent hub, everything else is a descent, all descents end at the same request ledger.
7. Two navigation defects are outright traps: the reading room has no exit (force-quit required), and inquiries sent through the app's flagship one-ask flow vanish with no visible record and silent failure.
8. The restructure is mostly deletion: one dossier component for every door, PinSheet dies, staff console leaves the guest tray, Safari leaks on the map surface close, search resolves through the hub instead of fabricating data.
9. The Guest Book bridge (pin → printed page in the reader) is both the last navigation weld and the first creative mechanic — one build serves both.
10. First three increments: unbreak the traps; unify the dossier; ship the citation row. Each is a day or less.

---

## 2. Mechanics that survived — build sequence

Ordered smallest-and-foundational first. Each carries the judge concerns to honor while building.

### 2.1 In the pages of L'Officiel — citation row on every cited storefront (S)

**Trigger data:** `publication_features_public` — 368 anon-readable endorsement rows live in prod, **294 org-matched** (verified, better than the 110 originally claimed). Only ~6% of the 1,717 island orgs carry one; the scarcity is real and unpurchasable in-app.

**Surface:** I1.3 DossierSheet and R3 BoutiqueSheet, both existing. One citation row when org_match rows exist; silence when they don't.

**Interaction:** A small sealed row — "In the pages of L'Officiel — Issue 8, p.44" with the actual page thumbnail. Tap → the reader opens at that page (slug+page deep-link exists), detent haptic at the turn. From the page, the existing drill ladder continues: story → piece → boutique → concierge. Back restores the map scene.

**Why it compounds:** The boutique's status artifact is the house's printed citation, one tap from the printed page itself. Map browsing becomes reading; reading sends the guest back to addresses; each circuit ends at a purchase path. It also gives Jenny's advertiser graph a consumer-visible payoff.

**Substrate:** publication_features_public, organizations, publication_pages, publications.

**Judge concerns to honor:** This absorbs the "Guest Book Hunt" — keep the map chip and the gold Guest Book ring; **drop the hunt framing and any "4 of 110 uncovered" counter** (it gamifies ad-adjacent citations and the "can't know until you enter" premise was contradicted by the map ring). Watch the boundary flagged on the advertiser pitch: paid placement must never wear editorial-endorsement clothes.

### 2.2 Numéro Day — the sealed cover (S)

**Trigger data:** A new `publications` row whose created_at postdates a local last-seen shelf ledger. Fires 4–6 times a year, when an issue actually ships — including each of the 8 pending BlueToad re-exports.

**Surface:** R1 Shelf. The newest unopened issue renders as a sealed cover: full-bleed page-1 render dimmed under a paper band — "N°12 · Winter 2026 · Uncut" in Didot. Previously opened issues untouched. Optionally the app's single rarest local notification: "The Winter numéro has arrived" — nothing else ever pushes from the reader.

**Interaction:** Tap the sealed cover → the band cuts with the commit haptic, the cover reveals full-bleed (~1.5s, skippable by a second tap), then drops into the reader at page 1 with the dock open on the cover powerhouse (star, production team, shop path).

**Why it compounds:** Rare-cadence calendar anchoring — the September-issue effect. A notification channel that speaks four times a year is the one nobody mutes, and it re-summons lapsed users exactly when the product is newest. The payoff is the deepest drill in the app.

**Substrate:** publications (created_at, metadata), publication_pages (page-1 render), local last-seen ledger (UserDefaults).

**Judge concerns to honor:** The notification rides BGAppRefresh — opportunistic, can miss the day; accept that, do not build push infra for it. Cadence depends on issues actually shipping; the mechanic is inert between them and that is correct.

### 2.3 The Shelf Remembers — reading depth as gilt (S)

**Trigger data:** Local reading log: distinct spreads visited per issue, dock drills made, pieces saved — depth events only, never time-on-page. Denominator = the issue's real spine (`mag_stories` count per publication; 432 rows, already loaded into ReaderModel).

**Surface:** R1 Shelf — each cover gains a discreet gilt line along its bottom edge, length = distinct-spreads-visited over spine total, and a quiet "read" state when every spine story has been reached. No badges, no streaks, no shouted percentages.

**Interaction:** Gilt accrues silently as you read. Tap a cover's gilt line → your trail through that issue: stories reached, entities drilled, pieces saved, each row jumping the book back to that scene. Two gestures max from shelf to any remembered moment.

**Why it compounds:** Completion over a finite real corpus — 27 books, not a feed. An issue only reads as "read" when its spine is traversed, so the mechanic structurally cannot reward scroll-time.

**Substrate:** mag_stories, publications, new device-only reading-log store. Zero server writes.

**Judge concerns to honor:** This **absorbs "Shelf plates"** — carry its per-issue kept-pieces line ("· 3 kept", drilling to the closet filtered by issue) into the gilt trail sheet, and use spine-story traversal as the only denominator (page counts include ad pages and can be filled by flipping). Note: ReaderModel does not persist position today — the small UserDefaults ledger is a declared new store, build it.

### 2.4 My Island — kept places as a personal map layer (S)

**Trigger data:** The 1,717 geocoded orgs (528 with mirrored logo marks; the rest render fleck stones — accept the cosmetic gap) plus the org-matched Guest Book rows. A kept org that appears in the Guest Book shows its plate line ("In the book · N°9 p.44") drilling to the page via 2.1.

**Surface:** I1 Island map + DossierSheet, existing. Kept orgs ride the offline carried directory.

**Interaction:** One tap on a "Keep" seal in the DossierSheet (seal haptic at commit); the pin's chip gains a thin ink ring. A "Mine · N" chip joins the existing category filter row — one tap collapses the island to your places. Long-press the seal to release it. Removal exactly as easy as keeping.

**Why it compounds:** Endowment over a real corpus. Returning guests — the actual St Barth clientele returns yearly — open to a map already theirs, pre-curated from last season. Honestly stated: a saved-places list rendered as owned territory with real editorial provenance.

**Substrate:** organizations, org_assets (map_mark), publication_features_public, local KeptPlaces store on the Closet.shared UserDefaults pattern.

**Judge concerns to honor:** Local-only persistence is the fragility for a once-a-year clientele — design the KeptPlaces store so it can later mirror to the server keyed by a durable client identity (see 2.7). This is also the substrate the parked Tonight surface will filter by; keep the org-id set cleanly addressable.

### 2.5 The Closet acquisition ladder — kept pieces with live provenance (M)

**Trigger data:** Closet.shared saves (real, fed by piece Save and product Save) joined to `concierge_inquiries` and the real status ladder (requested→connecting→connected→order_confirmed→delivery_in_process→delivered→closed), plus `concierge_products` price/packshot and `garments.attributes.jz_linked_products` for exact-piece matches.

**Surface:** R1.3 Closet — the existing sheet, developed in place from a flat grid.

**Interaction:** Each closet card gains a one-line provenance footer: "Giselle dress · Jacques Zolty · N°11 p.104 · €570 in the boutique" and, when an inquiry exists, the current rung in quiet Avenir: "with the house — connecting". Segmented head: By issue / By boutique / With the house. Tap a card → the reader at its source spread; tap the rung line → the inquiry thread. Rung changes fire the seal haptic on next open.

**Why it compounds:** A saved piece is an open desire with genuine progress states — the guest returns to see whether the house has moved. "Connecting → order_confirmed" is a true event. Pieces never inquired about rest honestly at "kept." The dopamine loop is the revenue loop.

**Substrate:** Closet.shared, concierge_inquiries, concierge_products, garments, organizations.

**Judge concerns to honor:** The join is better than proposed — **LocalBriefStore already holds quote ids; use those, not fuzzy clientId+subject matching.** ClosetItem carries no org_id/price, so footers need a render-time join API; prices exist only for the JZ-linked slice (25 credits / 58 products) plus boutique saves — most reader saves rest at "kept" with no price line, which is correct. Prod has 2 inquiries today; the surface grows with the desk's use.

### 2.6 The Ladder Watch — a request that moves (M)

**Trigger data:** `concierge_inquiries.status` transitions along the shipped ladder, keyed to the device clientId. RequestsView already reads fresh via local quote ids; the delta between last-seen and current status is the trigger.

**Surface:** H2 Requests ("With the house"), plus a one-line echo in the map chrome when an undelivered request exists ("1 with the house"). State-change notice as a local notification on background refresh, in the house voice: "Your table at Bagatelle — confirmed."

**Interaction:** The status row renders as a typographic ladder — six rungs in Avenir small caps, filled rungs in ink, current rung in red, timestamps under filled rungs, every rung drilling to its ledger row. A rung advancing while the app is open fires the seal haptic. Zero new gestures.

**Why it compounds:** An open request is an unclosed loop advanced by a real human, so latency is genuinely variable — the strongest honest reopen trigger the platform owns. The transactional notification removes the need for compulsive checking rather than cultivating it. Rewards exactly the monetized behavior.

**Substrate:** concierge_inquiries, local last-seen status cache — **plus one small migration:** the proposal's per-rung timestamps assumed a `status_history` that does not exist (`concierge_inquiries` has only status + updated_at). Add the history table and the studio write path before rendering timestamps; until then show current rung only, no invented times.

**Judge concerns to honor:** This **absorbs "The Print Develops"** — the blur-to-sharp darkroom treatment is a candidate card style for the state-change moment inside this surface, not a separate build; drop its "pull down to check the bath" gesture (invites compulsive checking of a slow human process the notification already covers), and never let blur cost the guest legibility of their own request.

### 2.7 The House Knows You — the client standing ledger (M)

**Trigger data:** concierge_inquiries rows keyed by the per-install clientId, with real statuses and timestamps. Every number shown is a count of events that actually happened to this client.

**Surface:** H2 Requests becomes the standing ledger; the GreetingSheet gains recognition derived from the same rows.

**Interaction:** H2 leads with the relationship: "Your second season with the house · 4 requests placed · 1 delivered," then the request threads exactly as today. A request reaching `delivered` earns a quiet seal on its row and — if it was a piece — stamps "brought by the house" provenance onto that closet item. On return launches the greeting reads from the same ledger. Tap any figure → its rows.

**Why it compounds:** The rarest mark (delivered provenance) is only earnable by completing the full commerce loop — the deepest revenue act is the only source of the deepest status. Being known by the concierge is literally true, computed from the ledger.

**Substrate:** concierge_inquiries, local Closet store, MagazineService.clientId.

**Judge concerns to honor:** This **absorbs "The Guest's Own Dossier"** — take its footprint-header idea (the guest rendered in the same dossier grammar as Dior: "3 requests · 2 delivered · 5 pieces in the closet · 9 of 27 issues opened," every stat drilling) and build H2 once, not twice. **Blocker-grade caveat:** per-install clientId means an annual clientele on an annual phone-upgrade cycle is silently forgotten. Before shipping any "second season" language, give the clientId a durability path (keychain persistence at minimum; server-side merge on sign-in as the real fix). The fantasy is honest only as long as the ledger survives the device.

### 2.8 The Closet Casts Shadows — saved pieces mark their addresses (M+)

**Trigger data:** Closet saves joined to real stockists: `garments.attributes.jz_linked_products` (org_id), `concierge_products` (15K products across 50 orgs), `organization_brands` stockist rows, org coordinates.

**Surface:** I1 map (small closet mark at each boutique holding a saved piece) + R1.3 Closet (one line per piece: "on the island at Carla, Gustavia") + R3 BoutiqueSheet (opens with your saved piece first).

**Interaction:** Saving a piece in the reader silently casts its mark onto the map — the deferred flying-to-closet flourish, now flying somewhere real. Map mark → BoutiqueSheet with your piece leading; Closet address line → the map centered on it. Two gestures each way.

**Why it compounds:** A save becomes a standing errand with a physical address that ends at a till or a concierge ask. The full loop crosses every surface: read → save → map holds the intention → boutique entered → ask. Best cross-surface loop in the set.

**Substrate:** concierge_products, organization_brands, organizations, garments, local Closet store.

**Judge concerns to honor:** The joins are thin today — jz_linked_products on only 25 garments, stockist rows for a few orgs, boutique saves resolving by name only. **Most reader saves will cast no shadow initially; that silence is honest — do not fake stockists.** Budget it as M+ (ClosetItem schema extension + lookup API), and build after 2.5 so the closet's join plumbing exists.

### 2.9 The Approach — an arrival countdown the guest sets (M)

**Trigger data:** One guest-contributed datum: their arrival date (we hold no booking data; the guest tells the house, like the one-ask inquiry). Countdown days are fed only by real dated rows inside the stay window: pulse events (when the table is fed), newly ingested products (created_at), Instagram syncs, and which numéro will be current on landing.

**Surface:** The GreetingSheet becomes the countdown surface; the map wordmark chrome carries the day count ("12 days"), quiet, Avenir 8.

**Interaction:** Once: "When do you arrive?" — a two-tap date wheel, skippable forever. Daily thereafter: one card in the house voice — "Nine days. The night you arrive…" — a single real datum, never a feed. Tap → the datum's native drill. Post-arrival it decays gracefully into the evening cadence.

**Why it compounds:** Goal-gradient on a date the guest contributed — checking frequency rises as arrival nears, converting the currently-zero-open pre-trip weeks into the highest-open period.

**Substrate:** local UserDefaults (arrival date), concierge_pulse, concierge_products, org_instagram_media, publications.

**Judge concerns to honor:** **The content engine is mostly dry today** — pulse empty, IG at 2 rows from one test org, product ingests batch-not-weekly. The card must be allowed to stay silent on thin days; never stretch a stale sync into a whisper or the house voice becomes filler. Ship the surface with the silence rule enforced in code (no row in window → no card), and let the feeds catch up.

### Deferred (not killed — gated)

| Mechanic | Gate |
|---|---|
| **Tonight / Ce Soir** (one consolidated evening surface: Ce Soir's card deck + camera flight, the kept-places priority line from "Tonight at your places", the pre-subjected "Have the house place you" ask from "Tonight, by the house") | `concierge_pulse` has 0 rows and **no writer exists anywhere in the codebase**. Build the sprint an events pipeline is actually funded (desk entry by Jenny/Philippe, or venue-IG ingest). Design is done; do not build ahead of the data. Drop the red badge dot (most compulsion-shaped element proposed) and never write "attended" from an ask — asking is not attending. |
| **The Plate** (shareable closet artifact) | Passes doctrine (real citations, system share sheet, no counts), but it puts the house's masthead on a guest-composed artifact — a brand decision for the owner, not an agent default. Park until the core collection mechanics prove out; then ask. |
| **The Regular's Welcome** (per-org recognition) | The psychology is right and doctrine-clean, but the join keys don't exist: concierge_inquiries has no org_id, ClosetItems carry no org ids, IG feed covers one test org. Realistically L, not M. Revisit after 2.5/2.8 build the org-id plumbing. When built: recognize only true events (delivered orders, closet pieces, past asks) — never call sheet-opens "visits." |

---

## 3. Killed mechanics — do not re-propose

| Mechanic | Reason |
|---|---|
| The Map Remembers (wax-sealed pins, "9 of 113 entered") | Honesty defect: "Entered" labels a sheet-open as visiting a boutique, and the coverage counter rewards bulk shallow taps — Foursquare check-in physics that games our own depth metric. The trail-dim easter egg may return inside My Island under an honest label ("viewed"). |
| Tonight at your places | Rides an empty table (concierge_pulse = 0 rows, no writer), and with few keeps on a small island it would pay out too rarely to sustain checking. Its kept-place filter survives inside the parked Tonight surface. |
| Tonight — the island resets every evening | Same empty table, plus it writes a fabricated fact ("asked-for night lands as attended"). Its map-layer economy survives as the implementation shape for the parked Tonight surface. |
| Tonight, by the house — the daily card | Third rendering of the same empty organ, and it mints a new card surface for a feature that renders nothing daily. Its pre-subjected inquiry survives in the parked Tonight surface. |
| Guest Book Hunt (as a hunt) | Same rows and same drill as the citation row (2.1); the hunt framing and uncovered-counter gamify ad-adjacent citations. Merged, not shipped. |
| Shelf plates (as a separate build) | Duplicate of The Shelf Remembers with a worse denominator (page counts include ads and reward flipping). Its kept-count line merged into 2.3. |
| The Guest's Own Dossier (as a separate build) | Same H2 surface and rows as The House Knows You. Footprint header merged into 2.7. |
| The Print Develops (as a separate build) | A skin on the same organ as The Ladder Watch; the check-the-bath gesture invites compulsive checking. Develop animation merged into 2.6 as the state-change treatment. |

---

## 4. Navigation restructure — one spine

The audit confirmed the app is two disconnected worlds under one root, plus two outright traps and several honesty defects. The target:

**The island is the stage; everything else is a descent from it; every descent ends at the same ledger.**

```
ISLAND (permanent root — never replaced)
 ├─ pin / loupe / search ──► DOSSIER (one component, one constructor)
 │                             ├─ Enter the boutique ──► BoutiqueSheet ─┐
 │                             ├─ menu / product order ─────────────────┤
 │                             └─ GUEST BOOK p.N ──► READER @ page N    │  [new bridge]
 ├─ books icon ──► Shelf ──► READER (the immersive room)                │
 │                             └─ dock drills ──► entity ──► Boutique ──┤
 └─ wordmark ──► Brief ──► Darkroom ────────────────────────────────────┤
                                                                        ▼
                                        THE THREAD (RequestsView) — one ledger
STAFF: key-gated door on the map root, fully outside guest paths
```

The two worlds already share a bottom (assemble/inquire → RequestsView). What's missing is the top: the reader unreachable as depth of an island entity, and the dossier not one component. The weld is (a) one canonical dossier regardless of door, and (b) the Guest Book bridge — which is the same build as mechanic 2.1.

### Per-screen changes

**IslandMapView.swift**
- Collapse `selected` + `examining` into one `openDossier: MapPin?` with a single `.sheet(item:)` — the same door exists twice today.
- Delete `PinSheet` (:469-508). Context-menu preview renders a `DossierHeaderCard` extracted from DossierSheet so preview and dossier can never diverge (also kills the third copy of the tel-sanitizing logic).
- Context-menu "Directions" → fly the map camera to the pin instead of `MKMapItem.openInMaps()`. The map is the map app here.
- Staff door: when `HouseKey.load() != nil`, a trailing toolbar item → fullScreenCover HouseView. Guests without a key never see it.
- Distinguish the two `magnifyingglass` icons (search vs loupe mode) and give loupe mode a visible active state — today the loupe overlay intercepts pin taps with no hint beyond FAB tint.
- Label the wordmark door (it carries no verb today) and surface the agent entry honestly — a 0.45s secret long-press landing on an API-key form is a hostile front door for a guest.

**MagazineShelfView.swift — the trap**
- Add a dismiss affordance (or swap the fullScreenCover for a dismissible presentation). Today the shelf has no exit at all: nav bar hidden, no swipe-down, force-quit required. Extend the ledger's L7 test to cover shelf→map, not just reader→shelf.

**SearchView.swift**
- Never fabricate a pin (`relevance_tier: 3, phone: nil` at :33-37). Resolve the real pin by org_id from IslandStore, falling back to the honest `.bare(orgId:name:)` constructor. Better: an `onSelect` callback — dismiss, fly the camera, open the map's single dossier. Search becomes a lens on the hub, not a fourth world.

**LoupeView.swift (DossierSheet)**
- Site row: drop `UIApplication.shared.open`; render the domain as a datum and add "Ask the house about <name>" → InquiryForm.
- Instagram row: mirrored in-app feed for connected orgs; `@handle` as a non-drilling datum otherwise. Never open the IG app.
- Delete `Link("Open the page")` — a Safari leak to a page we already render inline.
- Keep `tel:` — a phone call is the concierge-grade action, not navigation.
- Guest Book pages become doors: each page number → `ReaderView(issue:initialPage:)`. Needs the identity payload to carry the issue slug (one API field). This is mechanic 2.1's plumbing.

**Offline phone fix**
- `DossierOrg` gains a `phone` field; `asDossierOrg` passes it through. Today the carried directory holds the number on disk but the offline search→dossier path shows no call affordance — the exact scenario offline search exists for.

**Inquiry persistence (the black hole)**
- `InquiryForm` POSTs but never calls `LocalBriefStore.rememberRequest`, so every one-ask inquiry vanishes from the app forever, and failure is silent (haptic only). Persist inquiry ids locally, list them in RequestsView, and render the send error visibly. This is also a prerequisite for mechanics 2.5–2.7, which all read this ledger.

**Sheet-state protection**
- BriefView and the dossier's menu cart lose all composed state on an accidental swipe-down. Add `interactiveDismissDisabled` when state is dirty, or persist-and-restore draft state.

**RequestsView.swift / HouseView.swift / SignInView.swift**
- Delete the Requests toolbar NavigationLink to HouseView — today any guest can reach a staff password form (accepting any ≥12-char string) from their own requests tray. Key entry moves to a quiet "House staff" row in SignInView; the map's staff door appears once a key is saved.
- Resolve the "house" polysemy: staff console, guest requests, publisher dossier, and inquiry CTA all currently share the word, two of them sharing the identical `building.columns` glyph. One name and one glyph per destination.

**BoutiqueSheet (Boutique.swift)**
- The grabber capsule is decorative in the reader overlay path (no drag gesture) — either wire the real swipe-down (`Dismissible` in NavSheets.swift already does this) or remove the capsule. Also close the "View on Instagram ↗" exit per the no-leave pass.

**DarkroomView.swift**
- After ASSEMBLE, link to the request thread — today the quote lives behind a tray icon the guest has never opened. Close "Open original listing" per the no-leave pass.

**Docs (same commits)**
- APP_MAP: PinSheet node dies; staff door + Guest Book bridge added; document R1's exit.
- CRITIQUE_LEDGER: add **L20 "One dossier, every door"**; extend **L1's scope to the map surface** (grading it only on the reader is how the map's Safari leaks survived five rounds); extend **L7's test to every surface's exit**, not just the reader's.

### Migration order (smallest shippable first)

1. Trap fixes: shelf dismiss (M1), offline phone passthrough (M4). (~10 lines)
2. Dedupe the dossier channel: collapse selected/examining; SearchView resolves the real pin. (~30 lines)
3. Kill PinSheet; extract DossierHeaderCard for the preview. (~60 moved, ~40 deleted)
4. Inquiry persistence + visible send error (M2). (small product decision, then ~40 lines)
5. No-leave pass: site/IG rows, delete "Open the page", Directions → camera fly, Boutique IG link. (~40 lines)
6. Staff separation: remove Requests link; key-gated map door; SignInView row. (~50 lines)
7. Search through the hub: onSelect → dismiss → fly → open dossier. (~30 lines)
8. Guest Book bridge: tappable pages → ReaderView(issue:initialPage:); one API field if the payload lacks the slug. The only server-dependent step, so it ships last. (~60 lines + 1 field)
9. Sheet-state protection + house-polysemy rename + loupe/search icon fix.
10. Docs in the same commits throughout.

Steps 1–7 are client-only and each is a net deletion or near-neutral. Nothing touches ReaderView internals, AnalystDock, BriefView composition, or DarkroomView's develop flow.

---

## 5. First three increments (each ≤1 day)

**Increment 1 — Unbreak the traps.**
Shelf dismiss affordance (the reading room currently requires force-quit); `phone` through `DossierOrg`/`asDossierOrg` (offline call affordance); visible error on inquiry send failure. Three small fixes, all pure client, all removing broken behavior a first-time guest hits in minutes. Update L7's scope in the ledger in the same commit.

**Increment 2 — One dossier, every door.**
Collapse `selected`/`examining` into one presentation site; SearchView resolves the real pin by org_id (no more fabricated `relevance_tier: 3, phone: nil`); delete PinSheet and extract DossierHeaderCard for the context-menu preview. Net deletion; kills the divergence class permanently. Add ledger L20 in the same commit.

**Increment 3 — The citation row (mechanic 2.1) + inquiry persistence.**
Ship "In the pages of L'Officiel" on DossierSheet and BoutiqueSheet — 294 org-matched rows are live in prod, the reader deep-link exists, and the tappable Guest Book pages are the first plank of the nav bridge (step 8's API field can follow). Alongside it, persist inquiry ids into LocalBriefStore and list them in RequestsView, because every subsequent mechanic (acquisition ladder, ladder watch, standing ledger) reads that ledger.

After these three: build sequence 2.2 → 2.3 → 2.4 (all S, all local), then the M-tier in order 2.5 → 2.6 → 2.7 → 2.8 → 2.9, with the status-history migration landing before 2.6's timestamps and the clientId durability work landing before 2.7's "second season" language.