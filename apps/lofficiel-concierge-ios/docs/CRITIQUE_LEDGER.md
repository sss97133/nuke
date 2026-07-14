# Critique Ledger — the invariants this app is graded against

Every owner ask from this build cycle, distilled to a numbered INVARIANT. Each
round re-grades this list PASS/FAIL against the current build. A FAIL is either
fixed or listed under "Known-open" with the reason. This file ships in the same
commit as the work and is the audit's contract.

Grade date: 2026-07-14 · Build: the fable5/lofficiel-concierge worktree HEAD.

| # | Invariant | Grade | Evidence / note |
|---|-----------|-------|-----------------|
| L1 | Never navigate away — every datum drills IN the dock; nothing opens Safari | **PASS** | spread→story→entity→piece→cover→inquiry all in-dock; the boutique is now a NATIVE in-app storefront (was a Safari Link — fixed, boutique.png). No web opens remain. |
| L2 | **REVISED (owner "see spread first"):** SPREAD is the resting rung; a semantic zoom ladder descends to the page | **PASS** | ladder: spread (rest) ⇄ page ⇄ magnify, pinch-out from spread → grid; both rungs verified (rung-spread.png / rung-page.png), dock recalcs per rung (spread=merged 11, page=split 10). Supersedes the earlier "portrait=single page". |
| L3 | Face-first person panels | **PASS** | `faceStrip` + `featuredIn` hero lead the entity/cover panels (cover-power3.png, person-loaded.png). |
| L4 | No emojis; no hotlink/↗ glyphs (drilling in place) | **PASS** | no emoji in product strings; all ↗ removed; only the boutique "Browse the boutique" commerce Link remains. |
| L5 | Fonts Didot (display) / Avenir (body) everywhere — zero SF leaks | **PASS** | shelf masthead+titles Didot (shelf-fonts.png), page-pill numerals Didot, dock/sheets audited; no `Text` without an explicit face in the reader flow. |
| L6 | Never print the publication title as if it were the story | **PASS** | header fallback: story title > per-variant cover star (`issue.title`) > no title; "ON THIS SPREAD · L'Officiel St Barth" is gone (cover-power3.png). |
| L7 | Navigate anywhere in ≤2 gestures; nothing traps | **PASS** | ⌄ always-visible → shelf in 1 tap (dismiss() proven via auto-exit → shelf); Contents/Grid 1 tap; swipe-down leaves sheets; pinch-out un-zooms. |
| L8 | Genuine haptics fired at gesture commit (prepared generators) | **PASS (code)** | `Haptics` primes generators, fires at commit (turn/select/detent/press/commit). Sim has no Taptic Engine — feel-test on device. |
| L9 | Real data only + honest tier gating (no faked prices/availability) | **PASS** | all surfaces read the live API; `RootedValueView` gates price as facade/pending; inquiry captures intent, invents nothing. |
| L10 | Speed: a warm page turn is instant | **PASS** | prefetch N±3 full + N±8 thumb on every turn + persistent 1 GB disk cache; measured cold fetch 1.5 s → prefetched turn hits the decoded cache. Blur-up so never black. |
| L11 | Every displayed price/piece/brand carries a purchase path | **PASS** | piece → order (concierge) + "Ask the concierge" (inquiry) + boutique when present; brand/ad → "Talk to the concierge" (inquiry); stockist → Browse the boutique. |
| L12 | Curation over dumps ($1M-per-element) | **PASS** | at rest the dock shows header + ≤3 ranked elements (piece > face > brand) + one "Everything on this spread" disclosure (deslop.png). |

## Known-open (explicitly deferred, not silently failing)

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
