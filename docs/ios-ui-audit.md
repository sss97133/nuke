# iOS UI audit

Standing, source-measured list of layout and design problems in `apps/nuke-capture-ios`. This is not a report that sits: **top items become implementation PRs, worked top-down**. When an item ships, mark it **shipped** and link the PR. After each iOS merge, re-audit the screens that PR touched and update this list. Run a **full pass weekly**.

**Recurring trigger:** weekly full pass (Sunday, America/Guadeloupe) plus a pass over touched screens after every iOS merge to `main`.

**Item #1** is the Explore top area. Grok Bot measured the Browse stack on a 393×852pt iPhone (2026-12-01, 1:51 PM AST) and the figures below use that reading. **Implement #1 after the NukeVehicleCard consolidation ships. It merges on green**, like the other items.

## How to read a measurement

- Numbers with a `file:line` citation are taken from SwiftUI source, re-verified against `origin/main` (`823e6779`, 2026-12-01). The three Explore files cited in item 1 are unchanged from the first-pass snapshot (`b9ecd99f`).
- Item 1's top/bottom chrome and content share are **device measurements** from Grok Bot on a **393×852pt iPhone**. They supersede the first-pass assumptions for that screen.
- For other items, system chrome on a 393×852pt iPhone is still stated as assumptions where no device reading exists:
  - status bar / top safe area: **54pt** assumed; Grok Bot measured **59pt** on Browse
  - large-title navigation bar: **96pt** (none of the five tab roots use large titles; they all set `.navigationBarTitleDisplayMode(.inline)`)
  - inline navigation bar content height: **44pt** (matches the device reading)
  - tab bar, including the home indicator: **83pt** assumed; Grok Bot measured **91pt** bottom chrome on Browse
- `.searchable` field height is **unmeasured** in source. Grok Bot's 207pt Browse breakdown has no separate search-field row, so search was collapsed into the 44pt inline bar on that measurement. Garage is the only tab that forces the drawer open.
- Where a height cannot be derived from source or from a device reading, the item says **unmeasured**.
- Impacts that still add assumed chrome (54 / 83) say so. Prefer the measured 59 / 91 when applying item 1.

`docs/PRODUCT_BRIEF.md` was **not on `main`** at audit time. The "serves the brief" line on each item is grounded in [`docs/VISION.md`](VISION.md) (time-to-act, liquidity), [`docs/POSITIONING.md`](POSITIONING.md) (the instrument, not the chrome), [`docs/design/CONSTRAINTS.md`](design/CONSTRAINTS.md) C3 (comprehension in seconds; depth on demand), and the DesignSystem "wife test" (photos leading, as little text as the facts allow) in `apps/nuke-capture-ios/Sources/NukeCapture/DesignSystem.swift`.

Spacing tokens used below: `NukeSpace.sm` = 8pt, `NukeSpace.md` = 12pt, `NukeSpace.lg` = 16pt; `NukeSize.minTap` = 44pt (`DesignSystem.swift:20-26, 60-62`).

---

## Open items

### 1. Explore top area — heading + sub-tabs + tab bar stacked before content

**Status:** open. Device-measured by Grok Bot (2026-12-01, 1:51 PM AST). Implement after NukeVehicleCard; merges on green.

**Screen:** Explore tab (`ExploreView`). The 207pt reading is Browse (`ExploreFeedView`). The same parent chrome (title, lens picker, tab bar) also sits on Map, Trends, Auctions, and For sale.

**Measurement (Browse @ 393×852pt, Grok Bot):**

Top chrome is **207pt**:

- **59pt** top safe area (device; first pass had assumed 54pt)
- **44pt** inline `"Explore"` title (`ExploreView.swift:267-268`)
- **52pt** lens-picker reservation (`.padding(.top, 52)` on Browse / Auctions / For sale, plus the floating segmented overlay): `ExploreView.swift:331-360`
- **44pt** tune row (`tuneBar`, `NukeSize.minTap`): `ExploreFeed.swift:227`, `ExploreFeed.swift:246-264`
- **8pt** scroll top padding (`.padding(.top, NukeSpace.sm)`): `ExploreFeed.swift:368`

Bottom chrome is **91pt** (device; first pass had assumed 83pt). Content is **554pt (65%)** of 852pt, which fits exactly one card (~529pt) and nothing of the next. 207 + 91 + 554 = 852.

Cited lines were re-verified against `origin/main` (`823e6779`) on 2026-12-01. No line drift: `ExploreView.swift`, `ExploreFeed.swift`, and `LedgerMap.swift` match the first-pass blobs. The 52pt inset and picker still live at `ExploreView.swift:331-360`; `tuneBar` still at `ExploreFeed.swift:227, 246-264`; scroll padding still at `ExploreFeed.swift:368`; the 430pt ledger canvas still at `LedgerMap.swift:2354`; the "do not hide the nav or search disappears" trap still at `ExploreView.swift:269-276`.

**Drift from the first pass:** that pass reported 150pt top chrome (54 + 44 + 52) and put the 44+8 tune/scroll rows in item 3, and used an 83pt tab bar, for 233pt (27.3%) reserved. The device reading includes those Browse rows and measures 59 / 91, so top chrome is 207pt and reserved chrome is 298pt (35.0%). Search was listed as unmeasured; the 207pt stack has no separate search row.

**Impact:** The front door spends 35% of the screen on chrome. The vehicle card is the product, and 65% content is only enough for one card. Source already notes the title duplication: "Reclaim the title bar on the landing — the tab already says Explore" (`ExploreView.swift:271-273`).

**Proposed fix:**

1. Drop the separate "Explore" title. Use one 44pt bar: a compact Browse menu for the five lenses, a trailing search button that presents the existing `.searchable`, and the tune button. Remove `.padding(.top, 52)` and the floating segmented overlay (`ExploreView.swift:331-360`). Delete the `tuneBar` row (`ExploreFeed.swift:227, 246-264`). Set scroll top padding to 0 (`ExploreFeed.swift:368`).
2. Set `tabBarMinimizeBehavior = .onScrollDown` on the root `TabView` (`MainTabView.swift:50`).
3. Auctions lens: the `LedgerMapView` **430pt** canvas (`LedgerMap.swift:2354`) plus its headers push the first lot more than one screen down. Put the map behind a collapsed disclosure or the Map sub-lens (see item 2).
4. For sale lens: move window / sort / chips into the bar or behind a filter button (see item 6).

**Acceptance @ 393×852pt:**

- Browse content area **≥ 650pt** with the tab bar visible
- The first card fully visible, plus **≥ ~100pt** of the second photo
- Search is one tap away
- Hiding the nav bar must not hide search (the trap documented at `ExploreView.swift:269-276`)

**Serves the brief:** The vehicle card is the product; chrome that steals the screen works against it. Explore is the signed-out front door and the first tab after sign-in (`MainTabView.swift:155-159`).

**Learned:** Device chrome was 59pt top / 91pt bottom, not the 54 / 83 assumptions, and the Browse tune row belongs in the same stack as the parent picker. Hiding the nav to reclaim the title is the search-loss trap already written in source — the bar has to keep search without keeping a second heading and a 52pt inset.

---

### 2. Auctions — 430pt ledger map and stacked filters before the first lot

**Status:** open.

**Screen:** Explore → Auctions (`LiveBoardView`), under the Explore chrome in item 1.

**Measurement:**

- Explore already insets this lens **52pt** (`ExploreView.swift:332`).
- The first `List` section is `LedgerMapView()` (`LiveBoard.swift:1346-1350`). Its canvas is `.frame(height: 430)` whenever the browse level is not `.vehicles` (`LedgerMap.swift:2354`). **430pt is 50.5% of the 852pt screen** by itself.
- That canvas sits under LedgerMap's own header (includes a **44pt** min-height "Explore sales" control at `LedgerMap.swift:2497-2506`), breadcrumbs, a Map/List/Chart segmented picker, prompt text, and disclosure groups (`LedgerMap.swift:2322-2367`). Those header heights are **unmeasured** as a stack.
- Below the map, Auctions adds: an "ALL MAKES · MARKET" header, a subheadline, a three-segment Live / Calendar / Sources picker (`LiveBoard.swift:1351-1365`); window, sort, and bid `Picker`s plus a status row (`LiveBoard.swift:1369-1402`); a "Browse live auctions by make" disclosure and coverage line (`LiveBoard.swift:1404-1429`); then the first lot row (`LiveBoard.swift:1430`). Those section heights are **unmeasured**.

Auctions does not include Browse's 44+8 tune/scroll rows, so its top chrome is not the 207pt Browse reading. Using Grok Bot's measured 59pt safe area + 44pt inline title + 52pt picker inset = **145pt** top, plus **91pt** bottom, the remaining content area is 852 − 145 − 91 = **616pt**. The 430pt canvas already occupies **69.8%** of that, and several sourced sections still follow it, so the first open lot is below the fold on a 393×852pt phone. (The first pass used assumed 54 / 83 and a 150pt top that also excluded the tune row; the canvas share is the same conclusion.)

**Impact:** Someone who opened Auctions to see live lots must scroll past a second market map (Explore already has Map and Trends) and a stack of pickers. The lot list — the reason for this lens — is not on the first screen.

**Proposed fix:** Open Auctions on the lot list. Offer the ledger map as a disclosure, a push, or a toolbar jump, not a 430pt preface. Collapse window / sort / bid into one toolbar `Menu` or a native filter sheet. Keep Live / Calendar / Sources as a compact segmented control in the nav or toolbar, not a third header block.

**Serves the brief:** Liquidity and the urgency of an open lot depend on seeing a car now, not scrolling past another market map.

**Learned:** Two market maps already exist as Explore lenses. A third 430pt map above the auction list is duplicate chrome, not a missing instrument. That belongs in the brief as "one map surface, one list surface."

---

### 3. Browse — 44pt tune bar under the 52pt picker inset

**Status:** open.

**Screen:** Explore → Browse (`ExploreFeedView`). The 44pt tune row and 8pt scroll padding are already in item 1's measured **207pt** Browse stack. This item keeps the structural point so it is not lost when #1 ships.

**Measurement:**

- Parent already reserves **52pt** (`ExploreView.swift:331`).
- After load, a full-width `tuneBar` row holds a **44×44pt** slider button (`NukeSize.minTap`) (`ExploreFeed.swift:227, 246-264`).
- The card `ScrollView` then adds `.padding(.top, NukeSpace.sm)` = **8pt** (`ExploreFeed.swift:368`).

Those 44 + 8 = **52pt** sit under the picker inset and are included in the 207pt device reading (item 1). Do not add them again to that number.

**Impact:** Browse is the default landing lens, and the tune control currently spends a full-width 44pt row instead of living in the 44pt bar item 1 proposes.

**Proposed fix:** Put Tune in the navigation toolbar (trailing) or as a Liquid Glass control over the first card. Keep the active-filter dot. Do not spend a dedicated 44pt row under a picker that already reserved 52pt.

**Serves the brief:** The front door's default lens should lead with cars, not with a filter affordance that already has a natural home in the toolbar.

**Learned:** A 44pt control is the right tap size, but giving it a full-width row under a 52pt reserved picker doubles the gap before the first car. Child insets that compensate for parent chrome should be listed as a brief footgun.

---

### 4. Trends — second glass stack under the Explore picker

**Status:** open.

**Screen:** Explore → Trends (`MarketTreemapView`).

**Measurement:**

- `chrome` is a `VStack(spacing: 6)` of `pulseHeader`, a pivot-chip row plus color menu, and an optional **44pt** "Inspect cars in this selection" link (`MarketTreemapView.swift:407-422`).
- That stack is padded **44pt** top and **8pt** bottom specifically "to clear the floating Map/Pulse toggle" (`MarketTreemapView.swift:424-426`).
- `pulseHeader` itself is several lines of caption/monospaced denominator text plus `.padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)` (`MarketTreemapView.swift:741-796`). Its total height is **unmeasured**.

Explicit padding alone is **52pt**, on top of item 1's picker, before counting the unmeasured header and chips.

**Impact:** The treemap — the instrument — sits under two bands of glass chrome (Explore's picker, then Trends' header and pivots). First paint spends vertical space on captions the user did not ask to read.

**Proposed fix:** Once item 1 lifts the Explore picker into the toolbar, drop the 44pt clearance. Keep one compact Maps-style cluster for pivot and color-by (the file already uses `GlassEffectContainer` / `.buttonStyle(.glass)`). Move the multi-line honesty/denominator copy into an info popover, one tap down (C3).

**Serves the brief:** Trends is the market instrument; the chart should be the first readable surface, not a caption stack.

**Learned:** Child lenses hard-code clearance (44pt, 52pt) for a parent picker they do not own, so chrome heights accumulate in three files. The brief should require a single owner for front-door chrome.

---

### 5. Garage — always-on search drawer and utility rows before the first card

**Status:** open.

**Screen:** Garage tab (`GarageView`).

**Measurement:**

- Inline title `"Garage"` (`GarageView.swift:89-90`) duplicates the tab label (`MainTabView.swift:65`).
- Search is forced always visible: `.searchable(..., placement: .navigationBarDrawer(displayMode: .always), ...)` (`GarageView.swift:91`). Drawer height: **unmeasured** (system), but it is reserved on every visit. Explore and Profile do not force this.
- Below that, before the first vehicle card: "Today in your garage" (`GarageActivityViews.swift:21-25`) and the utility section (unorganized photos, Organize photos, Identity pending) (`GarageView.swift:54-58, 137-166`). Those section heights are **unmeasured** (content-dependent). Cards then use 6pt vertical row insets (`GarageView.swift:118`).

**Impact:** Assumed status (54) + inline nav (44) + always-on search (**unmeasured**) + activity/utility (**unmeasured**) + tab bar (83) all sit above the first car in a list whose job is the owner's vehicles. Unlike Explore, the search row never goes away.

**Proposed fix:** Use the default searchable drawer (appears when the user searches), not `.always`. Let the tab bar carry the place-name. Keep Today and the utility actions reachable — a compact row or a toolbar button — so a long garage can show a vehicle card nearer the top.

**Serves the brief:** The garage is the owner's inventory; the first car should appear quickly, with search available on demand.

**Learned:** `.navigationBarDrawer(displayMode: .always)` is the only tab that permanently spends a search row. That is a brief-level choice: search-on-demand versus search-as-chrome.

---

### 6. For sale — control header and coverage sentence before the first listing

**Status:** open.

**Screen:** Explore → For sale (`CapturedListingsView`), under the Explore 52pt inset (`ExploreView.swift:334`).

**Measurement:** A `List` section of `controlsHeader` (window segmented picker capped at 150pt width, sort menu, horizontal tier pills) with 6pt vertical and 12pt horizontal row insets, then a monospaced coverage `header` on the listings section, then the first row (`CapturedListings.swift:746-771, 855-900`). Stack height: **unmeasured**. Pills use 8pt horizontal / 4–5pt vertical padding (`CapturedListings.swift:885-917`).

**Impact:** Combined with item 1, the first classified listing is not the first thing on the screen. How far down is **unmeasured** until the control header is laid out on device.

**Proposed fix:** Move window, sort, and tier into a toolbar `Menu` or a native filter sheet, same pattern as Browse Tune and the Auctions filters. Keep the coverage sentence as a footnote or a one-line caption, not a header the user must pass to reach a row.

**Serves the brief:** Classified asks are the other half of "what can I act on"; the ask should lead, the window and tier should not.

**Learned:** Each Explore lens invents its own filter chrome (slider row, three menu pickers, window + pills). The brief should name one filter pattern for the market tab.

---

### 7. Profile and Work — duplicate Account control; Profile title repeats the tab

**Status:** open.

**Screen:** Profile tab (`ProfileTab`) and Work tab (`WorkConsoleView`).

**Measurement:**

- Profile: inline title `"Profile"` (`ProfileTab.swift:222-223`) duplicates the tab label (`MainTabView.swift:76`), plus `.searchable` for a handle (`ProfileTab.swift:245`). Search height: **unmeasured**. Trailing toolbar `person.circle` opens `AccountView` (`ProfileTab.swift:229-243`).
- Work: inline title `"Work"` (`WorkConsoleView.swift:32-33`) and the same trailing `person.circle` → `AccountView` (`WorkConsoleView.swift:43-53`).

The Profile photo-record hero is content, not empty chrome. Sourced pieces of it: 44pt headline font (`ProfilePhotoHistory.swift:296`), `PhotoMonthChart` default **96pt** plus a **12pt** tick row (`ProfilePhotoHistory.swift:155, 176, 189`), `NukeSpace.md` (12pt) stack spacing and `NukeSpace.xs` (4pt) vertical padding (`ProfilePhotoHistory.swift:247, 292`). Total hero height is **unmeasured** (bio, mosaic, and metrics are content-dependent).

**Impact:** Two tabs offer the same Account door. Profile spends a title and a search field before the photo record, which is the surface the owner asked to lead with. Exact points lost to the duplicate Account control: not a vertical-space issue; it is a duplicate-control issue.

**Proposed fix:** One Account entry — on Profile, where the person already is. Drop the redundant "Profile" title or let it collapse; keep handle search, preferably as an on-demand drawer. Leave the photo-record hero; it is the content.

**Serves the brief:** The profile should open on the person's record, not on a second copy of Account or a heading that repeats the tab.

**Learned:** Duplicate toolbar doors (Account on Profile and Work) accumulate as the app gains tabs. The brief should say account settings live in one place.

---

### 8. Map — 52pt clearance, floating legend card, and a bottom inset

**Status:** open.

**Screen:** Explore → Map (`MarketMapView` / `CountyZIPDrill`).

**Measurement:** A leading floating card (make, dates, info, status, optional legend) padded `NukeSpace.md` (12pt) with `.padding(.top, 52)` under the Explore picker (`MarketMapView.swift:947-1016`). A `.safeAreaInset(edge: .bottom)` carries the selected-ZIP / scale bar (`MarketMapView.swift:1018-1038`). Both the card height and the bottom inset height are **unmeasured** (state-dependent; the legend and metro jumps appear only in some states).

**Impact:** The map canvas is squeezed from the top by item 1 plus a 52pt-offset card, and from the bottom by the tab bar plus a second inset. How much of 852pt remains for the map is **unmeasured**.

**Proposed fix:** After item 1, drop the 52pt clearance. Use a compact Liquid Glass cluster (make / dates / info) and a native bottom sheet or `safeAreaBar` for the selected ZIP, rather than a tall floating card and a custom inset competing with the tab bar.

**Serves the brief:** Geography is one lens on the same market; the map should be usable at a glance, not framed out by two chrome bands.

**Learned:** The 52pt magic number is copied into Map, Browse, Auctions, and For sale. When the parent picker changes, four files will be wrong. One chrome owner, one inset.

---

### 9. Job — segmented control and title sharing the navigation bar

**Status:** open.

**Screen:** Job (`JobView`), pushed from Work.

**Measurement:** A principal toolbar `Picker` (Live / Details), `.pickerStyle(.segmented)`, `.frame(width: 180)` (`JobView.swift:81-90`). Details mode also sets `.navigationTitle(navigationTitle)` (`JobView.swift:229`). Live mode does not set that title (`JobView.swift:64-66`). Exact overlap or clipping: **unmeasured** (system nav).

**Impact:** Details can stack a job title and a 180pt segmented control in the same inline bar, crowding or truncating both. Duplicate place-naming (toolbar picker already names the mode).

**Proposed fix:** Let the segmented control be the principal chrome; keep the job name as a large title in the content header, or use an inline title without a principal picker. Prefer the native segmented control in the toolbar, not a second title line.

**Serves the brief:** A job in motion should open on the live work, with the name of the job readable, not squeezed by mode chrome.

**Learned:** `.principal` plus `.navigationTitle` on an inline bar is a cramped pattern. Use one or the other.

---

### 10. Inconsistent spacing — DesignSystem scale ignored by one-off paddings

**Status:** open.

**Screen:** cross-cutting (Explore, Auctions, For sale, Trends, Map, and others).

**Measurement:** `NukeSpace` is 4 / 8 / 12 / 16 / 24 / 32pt (`DesignSystem.swift:20-26`), and the kit says to use it "instead of one-off numbers." Many live surfaces do not: Explore picker 4/10/12 and content inset 52 (`ExploreView.swift:331-348`); Trends 44 / 8 / 6 / 14 (`MarketTreemapView.swift:408, 426, 796`); For sale 6 / 5 / 8 / 14 (`CapturedListings.swift:748, 885-887, 979`); LiveBoard list insets 8 / 4 / 12 (`LiveBoard.swift:1348, 1360`); card overlay paddings 12 / 9 / 10 / 6 (`ExploreFeed.swift:754-781`). Visual rhythm impact: **unmeasured**.

**Impact:** Adjacent screens in the same tab do not share a vertical beat, so stacked chrome feels accidental even when each padding was chosen for a local reason.

**Proposed fix:** Prefer `NukeSpace` (and a single named token if a 52pt "picker clearance" must exist, owned in one place). New UI should not introduce raw paddings without a comment that names why the scale does not fit.

**Serves the brief:** The wife test is consistency as much as typography; a shared scale is how the app reads as one product.

**Learned:** A spacing scale that lives in DesignSystem but not in the front-door files will not survive a stacked-chrome audit. The brief should treat the scale as a rule for chrome, not only for cards.

---

## Reviewed, no item (this pass)

These tab roots were read in source. They are not on the list because the first content is the point of the screen, or the large element is intentional.

- **Library** (`LibraryView.swift:57-90`): inline title, toolbar actions, photo grid with 2pt spacing starting immediately. Select mode adds a bottom inset only while selecting (`LibraryView.swift:127-149`). Pattern to copy.
- **Vehicle profile** (`VehicleDetailView.swift`, `BuildStoryHero.swift:38`): the hero is a sourced **300pt** strip that collapses to a **42pt** or **60pt** condensed bar (`VehicleDetailView.swift:840, 1552`). 300pt is 35.2% of 852pt, and that is the photos-leading choice. The system nav background is hidden so title and hero do not stack (`VehicleDetailView.swift:445-450`). Revisit only if a later pass finds the action row cramped.
- **Work** (`WorkConsoleView.swift`): an inline "Work" title over the personal queues. The first sections are the work. Account duplication is covered in item 7.
- **Welcome** (`WelcomeView.swift`): first-run only; not a tab. Not prioritized this pass.

---

## Process for later passes

1. Work the open list from the top. Item 1 is device-measured; implement it after NukeVehicleCard, then ship on green.
2. Each implementation PR updates this file in the same change, or in a follow-up docs commit: status **shipped**, PR link, and any new measurement from device or from the after-layout Grok Bot sent.
3. After an iOS merge, re-read the touched SwiftUI files and adjust items (or add one) rather than leaving stale point counts.
4. Weekly: walk the five tab roots plus Job and Vehicle profile, the same way this pass did.
5. Never invent a number. If a layout cannot be derived, write **unmeasured** and, if it is blocking an implementation, ask for a device measurement.
