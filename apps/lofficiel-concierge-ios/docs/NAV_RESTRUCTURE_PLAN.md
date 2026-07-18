# L'Officiel iOS — Navigation Restructure: ONE Spine

## Audit findings — verified against source

| Claim | Verdict | Evidence |
|---|---|---|
| Two disconnected spines under one root | **Confirmed** | Root is `NavigationStack { IslandMapView }` (`LOfficielApp.swift:54`); reader world enters via `fullScreenCover` from a toolbar books icon (`IslandMapView.swift:382`); commerce world via bottom wordmark → Brief sheet (`:356`). Only shared terminus is `ConciergeService.assemble`/inquiry. |
| HouseView buried inside client Requests sheet | **Confirmed** | `RequestsView.swift:66` — `NavigationLink { HouseView() }` behind a `building.columns` toolbar icon; the Keychain gate is inside HouseView itself (`HouseView.swift:66-67`), so every guest sees the staff key-entry door. |
| DossierSheet 3 doors, divergent MapPin construction | **Confirmed** | pin tap → `$selected` (`IslandMapView.swift:320`), loupe → `$examining` (`:325`) — two identical `.sheet(item:)` blocks; `SearchView.swift:33-37` fabricates `relevance_tier: 3, phone: nil, featured_page: nil`. `DossierSheet.idn` (`LoupeView.swift:141`) papers over it after load, but the pre-load header and anything reading `pin.*` directly still sees fiction. |
| PinSheet near-duplicates DossierSheet | **Confirmed** | `IslandMapView.swift:469-508` — second identity header + contact block with its own `tel:` handler; drifts from the dossier's `idn`-outranks-pin fix. |
| Map surface leaves the app | **Confirmed** | `UIApplication.shared.open` for site (`LoupeView.swift:246`), Instagram (`:253`); plus `Link("Open the page")` → Safari (`:541-545`); context-menu "Directions" → Apple Maps (`IslandMapView.swift:444-448`). Contradicts reader L1 (CRITIQUE_LEDGER: "No web opens remain"). `tel:` (`:239`, `IslandMapView.swift:441`) is a phone call, not a browser — keep. |
| Boutique bridge + logo chips landed today | **Confirmed** | `LoupeView.swift:308-325` ("Enter the boutique" → `BoutiqueSheet`), `IslandMapView.swift:103-119` (`logoChip`). |

---

## The ONE spine

**The island is the stage; everything else is a descent from it; every descent ends at the same three terminals.**

```
ISLAND (permanent root — never replaced)                     [ruling: the map is the hub]
 ├─ pin / loupe / search  ──►  DOSSIER (one component, one constructor)
 │                               ├─ Enter the boutique ──► BoutiqueSheet ─┐
 │                               ├─ menu/product order ───────────────────┤
 │                               └─ GUEST BOOK p.N ──► READER @ page N    │   [NEW bridge]
 ├─ books icon ──► Shelf ──► READER (the immersive room)                  │   [ruling: the reader is the soul]
 │                             └─ dock drills ──► entity ──► BoutiqueSheet┤
 └─ wordmark ──► Brief ──► Darkroom ──────────────────────────────────────┤
                                                                          ▼
                                              THE THREAD (RequestsView) — one ledger
STAFF: key-gated door on the map root, fully outside guest paths          [ruling: staff separated]
```

The two spines already share a bottom (assemble/inquire/LocalBriefStore → RequestsView). What's missing is the **top**: the reader is unreachable *as depth of an island entity*, and the dossier is not one component. The spine is completed by (a) one canonical dossier regardless of door, and (b) the Guest Book bridge — a pin whose org appears in the magazine opens the reader at that page. The magazine becomes the island's evidence layer, not a parallel app.

---

## Per-screen changes

### 1. `IslandMapView.swift` — one dossier presentation site
- **Collapse `selected` + `examining` into one `@State var openDossier: MapPin?`** with a single `.sheet(item:)`. Two identical sheet blocks (`:320-329`) are the same door twice. *(Ruling: drill in place — one descent channel per layer.)*
- **Delete `PinSheet` (`:469-508`).** The context-menu `preview:` renders a new `DossierHeaderCard` — the identity header + contact block **extracted from** `DossierSheet` (its `:146-181` + `:233-257` sections) so preview and dossier can never diverge. *(Sync hazard kill; ruling: one component per concept.)*
- **Context menu "Directions" → fly the camera to the pin** (set `MapCameraPosition` to the coordinate at street span) instead of `MKMapItem.openInMaps()`. The map IS the map app here. *(Ruling: never navigate away.)*
- **Staff door**: when `HouseKey.load() != nil`, add a trailing toolbar `building.columns` item → `fullScreenCover { NavigationStack { HouseView() } }`. Guests without a key never see it. *(Ruling: staff console separated from guest paths; ≤2 gestures — staff reach the board in 1.)*

### 2. `SearchView.swift` — search resolves through the hub, never fabricates
- Replace the hand-built `MapPin` (`:33-37`) with resolution: `IslandStore`/parent lookup `pins.first { $0.org_id == hit.id }`, falling back to the existing `.bare(orgId:name:)` constructor (already used by the debug hook, `IslandMapView.swift:391`) which honestly carries *nothing* rather than fake `relevance_tier: 3`. Better still: give SearchView an `onSelect: (MapPin) -> Void` — dismiss the search sheet, fly the camera to the pin, set the map's single `openDossier`. Search becomes a lens on the hub, not a fourth world with its own sheet stack. *(Rulings: map is the hub; one dossier — the call affordance stops vanishing on the search path.)*

### 3. `LoupeView.swift` (`DossierSheet`) — the no-leave pass + the Guest Book bridge
- **site row (`:242-247`)**: drop the `UIApplication.shared.open` drill. Render the domain as an attributed datum (no `onDrill`), and add "Ask the house about <name>" → the existing `InquiryForm` — the reader's answer to external surfaces. *(Ruling: no Safari; the concierge is the bridge to the outside.)*
- **instagram row (`:249-256`)**: connected orgs already get the mirrored in-app feed + `IgFeedPager` (`:197-223`). For unconnected handles, show `@handle` as a datum with no drill — never fake a feed, never open the IG app/site. *(Rulings: no Safari; no fabricated data.)*
- **`Link("Open the page")` (`:541-545`)**: delete. The evidence terminal is the mirrored `page_image_url` already rendered inline one row above — the Link is a Safari leak to a page we already hold. *(Ruling: no Safari; evidence renders in place.)*
- **keep `tel:`** (`:236-240`) — a phone call is the concierge-grade action, not navigation.
- **NEW — Guest Book pages become doors** (`:170-180`): the `GUEST BOOK p.34` block is currently dead text. Make each page number tappable → `fullScreenCover` `ReaderView(issue: <guest-book issue>, initialPage: n)`. This is the single highest-value spine weld: island pin → its printed feature in 2 taps, and from that page the dock's existing drills carry on (story → piece → boutique → order). Needs the identity payload to carry the issue slug alongside `guestbook_pages` (one field on `/api/mag/entity` or the dossier endpoint if absent). *(Rulings: map is the hub / reader is the soul — this makes the soul reachable *from* the hub; ≤2 gestures.)*

### 4. `RequestsView.swift` — pure guest surface
- **Delete the toolbar `NavigationLink { HouseView() }` (`:64-70`).** The thread is the guest's ledger; the staff console moves to the map-root key-gated door (change 1). *(Ruling: staff separated from guest paths.)*

### 5. `HouseView.swift` — key entry moves to the identity surface
- Keep `HouseView` as-is (console + `HouseKey`), but its key-entry `door` form is presented from **`SignInView`** — a quiet "House staff" row — not from any guest browsing path. On save, the map's staff toolbar door appears. *(Ruling: staff separation; the sign-in sheet is already the app's only identity surface.)*

### 6. `ReaderView.swift` / `AnalystDock` — no structural change
- The reader's internals already model the target grammar (L1/L7/L13 all PASS — drill in dock, ≤2 gestures, whole-scene Back). Do **not** merge it into the map chrome; it stays the fullScreen immersive room. Only addition: it becomes *addressable* (`issue + initialPage` init already exists, `:179`) so the Guest Book bridge costs zero reader work. *(Ruling: the reader is the soul — protect it.)*

### 7. `docs/APP_MAP.md` + `docs/CRITIQUE_LEDGER.md`
- Same-commit updates (protocol in HANDOFF): I1.2 PinSheet node dies; I1 gains the staff door + Guest Book bridge; add ledger invariant **L20: "One dossier, every door — pin, loupe, search, and preview render the same component from the same constructor"** and **extend L1's scope to the map surface** (it's currently graded only on the reader, which is how the map's Safari leaks survived five rounds).

---

## Migration order (smallest shippable first)

1. **Dedupe the dossier channel** — collapse `selected`/`examining`; SearchView resolves the real pin by `org_id` (fallback `.bare`). Pure deletion + a lookup; kills the fabricated-pin bug same day. *(~30 lines)*
2. **Kill PinSheet** — extract `DossierHeaderCard`, use it for the context-menu preview. *(~60 lines moved, ~40 deleted)*
3. **No-leave pass** — site/IG rows to non-navigating data + inquiry; delete `Link("Open the page")`; Directions → camera fly. Map now honors L1. *(~40 lines)*
4. **Staff separation** — remove the Requests toolbar link; key-gated `building.columns` door on the map root; key-entry row in SignInView. *(~50 lines)*
5. **Search through the hub** — `onSelect` callback, dismiss → fly → open the map's own dossier. *(~30 lines)*
6. **Guest Book bridge** — tappable pages → `ReaderView(issue:initialPage:)`; small API addition if the identity payload lacks the issue slug. The one step with a server dependency, so it ships last — everything before it is client-only. *(~60 lines iOS + 1 API field)*
7. **Docs** — APP_MAP + ledger L20 / L1-scope, in the same commits as 1–6 per protocol.

Steps 1–5 are independently shippable and each is a net deletion or near-neutral; nothing above requires touching `ReaderView`, `AnalystDock`, `BriefView`, or `DarkroomView`.

Files: `/Users/skylar/.worktrees/lofficiel-concierge/apps/lofficiel-concierge-ios/Sources/LOfficiel/{IslandMapView,LoupeView,SearchView,RequestsView,HouseView,SignInView,LOfficielApp}.swift`, `docs/APP_MAP.md`, `docs/CRITIQUE_LEDGER.md`.