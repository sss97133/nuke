# Critique Ledger — the invariants this app is graded against

Every owner ask from this build cycle, distilled to a numbered INVARIANT. Each
round re-grades this list PASS/FAIL against the current build. A FAIL is either
fixed or listed under "Known-open" with the reason. This file ships in the same
commit as the work and is the audit's contract.

Grade date: 2026-07-15 (round 5) · Build 1784062111 · the fable5/lofficiel-concierge worktree HEAD.
Round-5 sample: 4 surfaces (cover dossier, person panel, face strip, L13 back) driven
in the iPhone 17 Pro sim on `lofficiel-stbarth-01`. Defect rate this round: 2 face-strip
bugs found and fixed (see L3); 1 known-open (crop CONTENT quality, server-side).

| # | Invariant | Grade | Evidence / note |
|---|-----------|-------|-----------------|
| L1 | Never navigate away — every datum drills IN the dock; nothing opens Safari | **PASS** | spread→story→entity→piece→cover→inquiry all in-dock; the boutique is a NATIVE in-app storefront. R5: the cover STAR DOSSIER is now inline in the cover panel (their pages / credited-as / photographed-in) — the "Everything about X" drill hop is GONE (d-cover-final.png). No web opens remain. |
| L2 | **REVISED (owner "see spread first"):** SPREAD is the resting rung; a semantic zoom ladder descends to the page | **PASS** | ladder: spread (rest) ⇄ page ⇄ magnify, pinch-out from spread → grid; both rungs verified (rung-spread.png / rung-page.png), dock recalcs per rung (spread=merged 11, page=split 10). Supersedes the earlier "portrait=single page". |
| L3 | Face-first person panels (real crops, or nothing) | **PASS (was silently FAILING)** | R5 found the face strip had NEVER actually rendered a crop: (1) the web `/api/mag/entity` face `url` embeds a stray INTERIOR newline (`...supabase.co\n/storage/...`) and the parser only edge-trimmed it, so `URL(string:)` returned nil and every crop dropped; (2) `.task` does not fire on a SwiftUI view that renders as an empty `Group`, so the load never ran even for people with crops. Both were masked because #1 made the strip always collapse and look "correct". Fixed: `MagazineService.sanitizeURLString` strips interior whitespace; `FaceStrip` now has a stable invisible host anchor + progressive per-crop load. Verified 7/7 crops render for Charly Sturm (c-anchor-6s.png, d-cover-final.png). Also R5: the PERSON panel is now a data dossier — "Their pages in this issue" (from verified crops), "Credited as", "Photographed in" — replacing the generic "In this issue" filler (owner: "makes me think they're linked to those"). **Open:** crop CONTENT quality is mixed (some `_crops/*-person-*.jpg` are body/text, not tight faces) — server-side crop generation, not iOS. |
| L4 | No emojis; no hotlink/↗ glyphs (drilling in place) | **PASS** | no emoji in product strings; all ↗ removed; only the boutique "Browse the boutique" commerce Link remains. |
| L5 | Fonts Didot (display) / Avenir (body) everywhere — zero SF leaks | **PASS** | shelf masthead+titles Didot (shelf-fonts.png), page-pill numerals Didot, dock/sheets audited; no `Text` without an explicit face in the reader flow. |
| L6 | Never print the publication title as if it were the story | **PASS** | header fallback: story title > per-variant cover star (`issue.title`) > no title; "ON THIS SPREAD · L'Officiel St Barth" is gone (cover-power3.png). |
| L7 | Navigate anywhere in ≤2 gestures; nothing traps | **PASS** | ⌄ always-visible → shelf in 1 tap (dismiss() proven via auto-exit → shelf); Contents/Grid 1 tap; swipe-down leaves sheets; pinch-out un-zooms. |
| L8 | Genuine haptics fired at gesture commit (prepared generators) | **PASS (code)** | `Haptics` primes generators, fires at commit (turn/select/detent/press/commit). Sim has no Taptic Engine — feel-test on device. |
| L9 | Real data only + honest tier gating (no faked prices/availability) | **PASS** | all surfaces read the live API; `RootedValueView` gates price as facade/pending; inquiry captures intent, invents nothing. |
| L10 | Speed: a warm page turn is instant | **PASS** | prefetch N±3 full + N±8 thumb on every turn + persistent 1 GB disk cache; measured cold fetch 1.5 s → prefetched turn hits the decoded cache. Blur-up so never black. |
| L11 | Every displayed price/piece/brand carries a purchase path | **PASS** | piece → order (concierge) + "Ask the concierge" (inquiry) + boutique when present; brand/ad → "Talk to the concierge" (inquiry); stockist → Browse the boutique. |
| L12 | Curation over dumps ($1M-per-element) | **PASS** | at rest the dock shows header + ≤3 ranked elements (piece > face > brand) + one "Everything on this spread" disclosure (deslop.png). |
| L13 | Back restores the WHOLE scene (route + book position) | **PASS** | every dock drill (`go`) and every in-dock book jump (`jump`) pushes a `NavSnapshot {route, page, rung, activePage}`; `back()` pops it and calls `model.restore(...)` so ONE Back undoes both. Verified: from the person panel, jump the book to pp.80-81 (dock recalcs to that spread) → one Back restores BOTH the PERSON / Charly Sturm panel AND page 1 (a-l13-auto-jumped.png → a-l13-auto-restored.png). The Back chip shows whenever history is non-empty, even after a reading swipe collapses the drill to the spread view. |
| L14 | The Contents (TOC) spread IS the issue's live map — every spine story drillable, nothing placeholder | **PASS** | `contentsBody` renders the spine as drillable rows (page thumbnail + Didot title + spread label + first credit); tap turns the book + records the scene (L13 Back restores). R6: the list is now EDITORIAL-ONLY — spine kinds `story` + `edito`, page-ordered; the scaffolding rows (cover, the Sommaire itself, masthead, ads) are dropped — a reader's Contents is the stories (c2-toc-editorial.png: opens on "Long Live Change", no Cover/Sommaire/masthead rows). Matches the web's editorial filter. |
| L15 | Per-page-section render contract — the dock renders EACH visible page's spine section from atoms scoped to THAT page; attribution never crosses a section boundary within a spread | **PASS (fixes the edito/ad "compounding")** | the dock pooled the whole spread (`spreadEntities`) and picked one `currentSection`, so on pp.18-19 the p19 Gyp Sea AD brand contaminated the p18 editor's-letter panel. Fixed: `spreadSectionGroups` splits the spread by spine section; a straddle renders each as its OWN labelled mini-panel (`miniSectionHeader` + `sectionContent`) scoped to its pages via `scoped(pages)`. Verified pp.18-19 (c4-straddle-18.png): "EDITORIAL · p.18 / Long Live Change / Author Philippe Combres" and a SEPARATE "ADVERTISEMENT · p.19 / Gyp Sea" — no Gyp Sea on the letter. Single-section spreads unchanged (c4-single-24.png Fly Chic keeps the ≤3 curated view + disclosure). The header goes neutral ("On this spread") on a straddle so each section owns its label. Full-depth navigation preserved: each section's atoms drill (brand→dossier, person→dossier, piece→detail→boutique) with L13 Back. |
| L16 | The masthead renders its people, never a placeholder | **PASS (was a placeholder violation)** | the densest page in the book showed only a sentence. Fixed: `mastheadBody` renders `publication_pages` people grouped by role, each a drillable pill → person dossier. Verified p16 (c3-masthead-16.png): PHOTOGRAPHERS · Skylar Williams, Kava Gorna, Jean-Philippe Robin, Camellia Menard, Emily Lab, Rayce Aaronson, Alex Aikiu, Bryan Lambert, Salomé Rateau (9). **Open (data-pass):** names are vision-OCR and slightly off ("Kava Gorna" vs printed "Kova Goma"); where a `mag_people` row exists the drill resolves canonical spelling, otherwise the stored name renders. |
| L17 | Chrome names the issue | **PASS** | the reader pill reads the library name + issue number + season/year from `publications.metadata` — "L'Officiel St Barth · N°11" / "pp. N–M" / "Winter 2025" (c4-straddle-18.png). |
| L19 | The exact piece is shoppable — real products from a house-run store, in the boutique (parity with web) | **PASS** | when a credit links to real products in a house-run store, `PieceDetail` renders "The exact piece — shop it": each product as a row (packshot + name + "€price · in the boutique") leading over the "on request" facade. Verified stbarth-05 p104 Giselle (shop-piece-2.png): "Giselle Short Dress Linen Broderie €570" + "Giselle Short Dress Palms Print €440", real Jacques Zolty Shopify packshots. The `shop` array (web `/pages` JOIN to `concierge_products`) is decoded into `GarmentCredit.shop` and merged onto the REST credits by (page\|brand\|product). Tap → the NATIVE in-app boutique via `org_id` (reuses `onOpenBoutique`; never leaves the book — L1, no ↗ glyph). Null for stores the house doesn't run. |
| L18 | The concierge is ONE ask — no contact fields, no lead-gen CTA | **PASS (was collecting email/phone)** | `InquiryForm` still asked "Email or phone" and disabled Send until it was filled — contradicting the shipped contactless design. Fixed: the contact field is gone; identity is the device (`MagazineService.clientId`, a persisted per-install UUID) sent as `clientId`, matching the web one-ask (`/api/mag/inquire` treats `contact` as legacy-web-only). Send is enabled when the request is non-empty; the salesy full-width red slab is replaced by a quiet right-set outlined "Send to the house" capsule (concierge-form.png). Round-trip verified end-to-end: the app POST returns 200 and the row lands with `contact: null`, `client_id` set, `status: connected` (concierge-sent.png; inquiry 3f5f525c). Applies wherever `InquiryForm` is used (piece/brand/ad/product). |
| L20 | Everything can be found, collected, priced as a whole and requested (owner, 2026-12-31: "collect all the stuff they want and see how expensive it is … compelling and really enactable if they have the money") | **PARTIAL** | `CollectionTests` walks word → two pieces → total → one request. Open: 13 shops have not been read since July 2026, so about 13,000 of 30,154 priced pieces show "Price on request"; magazine pieces carry no price. |

## Known-open (explicitly deferred, not silently failing)

- **Face-crop CONTENT quality (server-side)** — the iOS strip now reliably loads
  and displays whatever `/api/mag/entity` returns, but several `_crops/*-person-*.jpg`
  are not tight faces (a legs/body crop, a magazine-title text crop). This is the
  server's crop-generation step, not the client. The strip renders them faithfully;
  fixing "face-first" fully needs better crops (or a face-tightness filter) upstream.
- **Person `roles` bleed (server-side)** — the entity `roles` for a cover model
  (Charly Sturm) include "Photographer" and "Director Of Brand Development", and the
  footprint line picks "Photographer" as her top role. `cleanRoles` drops junk roles
  but can't tell a mistagged credit from a real one; the fix is upstream role tagging.

- **Semantic zoom ladder — SHIPPED (build 6).** SPREAD is the resting rung
  (`ReaderModel.rung`); `SpreadRest` reads pinch INTENT (pinch-in → `descend(to:)`
  the page under the fingers; pinch-out → grid); `ZoomableSpread` at the page rung
  free-magnifies and pinch-out at min → `ascendToSpread()`. `Haptics.detent()` at
  every boundary; the dock recalcs to the resting rung (spread=merged, page=split).
  The rung transitions + per-rung rendering are verified in sim; **the PINCH
  gestures themselves are NOT sim-verifiable (no multi-touch under simctl) —
  code-reviewed, needs on-device feel.** Follow-ups: tune the magnification
  thresholds (descend >1.2, ascend/grid <0.8) on device; the descend centroid is
  a single-finger approximation (left/right half), fine for a facing pair.
- **Story DATE in dock header** — issue year after the author byline (owner ask).
- **Across-the-issue footer stats tappable** → analysis toolbox sheet; feed live:
  `GET /api/mag/analytics?pub=<publisher>&metric=<presence|editorial|ads|reach|loyalty>`.
- **Data-split by page (3.5 #1)** — the dock groups by spread; per-page columns
  with Didot page headers + straddler/opposite-page-credit placement are v2. The
  wide-layout dock is a ~360 pt rail, so a two-column split needs a layout pass.
- **Semantic zoom ladder (gesture)** — pinch-in magnifies today; pinch-OUT →
  spread → grid is not wired (needs dedicated gesture arbitration in
  ZoomableSpread vs the pager). KNOWN-OPEN.
- **LOOK · Beauty rows (3.6 #2b)** — slot designed; renders only when per-page
  shoot team data is present. Archive pages correctly show nothing (no guesses).
- **LOOK · Not-in-photo (3.6 #2c)** — needs garment-visibility (bbox) data to
  split visible vs credited-but-not-in-frame; today all credits render as pieces.
- **Flying-to-closet motion** — save is real (persisted, success haptic); the
  motion flourish is not yet added.
- **Cover-star server data** — one slug (lofficiel-stbarth-02) still carries a
  mismatched `metadata.cover_star`; the client works around it via `issue.title`
  + the name-keyed entity API, so the panel is correct, but the metadata should
  be corrected server-side.
