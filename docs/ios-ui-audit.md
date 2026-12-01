# iOS UI audit

Standing, source-measured list of layout and design problems in `apps/nuke-capture-ios`. This is not a report that sits: **top items become implementation PRs, worked top-down**. When an item ships, mark it **shipped** and link the PR. After each iOS merge, re-audit the screens that PR touched and update this list. Run a **full pass weekly**.

**Recurring trigger:** weekly full pass (Sunday, America/Guadeloupe) plus a pass over touched screens after every iOS merge to `main`.

**Item #1** is the Explore top area. Grok Bot is measuring that stack and will send before/after layout to seed the first implementation. **Implement #1 after the NukeVehicleCard consolidation ships. It merges on green**, like the other items.

## How to read a measurement

- Numbers with a `file:line` citation are taken from SwiftUI source on this audit's `main` (`b9ecd99f`, 2026-12-01).
- System chrome on a **393×852pt iPhone** is stated as assumptions, not as values found in the repo:
  - status bar: **54pt**
  - large-title navigation bar: **96pt** (none of the five tab roots use large titles; they all set `.navigationBarTitleDisplayMode(.inline)`)
  - inline navigation bar content height: **44pt** (standard compact `UINavigationBar`)
  - tab bar, including the home indicator: **83pt**
- `.searchable` field height is **unmeasured** (system-controlled; not set in source). Garage is the only tab that forces the drawer open.
- Where a height cannot be derived from source, the item says **unmeasured**.
- Impacts that add assumed chrome to a source height say so. They are invalid if those assumptions do not match the device Grok Bot is measuring.

`docs/PRODUCT_BRIEF.md` was **not on `main`** at audit time. The "serves the brief" line on each item is grounded in [`docs/VISION.md`](VISION.md) (time-to-act, liquidity), [`docs/POSITIONING.md`](POSITIONING.md) (the instrument, not the chrome), [`docs/design/CONSTRAINTS.md`](design/CONSTRAINTS.md) C3 (comprehension in seconds; depth on demand), and the DesignSystem "wife test" (photos leading, as little text as the facts allow) in `apps/nuke-capture-ios/Sources/NukeCapture/DesignSystem.swift`.

Spacing tokens used below: `NukeSpace.sm` = 8pt, `NukeSpace.md` = 12pt, `NukeSpace.lg` = 16pt; `NukeSize.minTap` = 44pt (`DesignSystem.swift:20-26, 60-62`).

---

## Open items

### 1. Explore top area — heading + sub-tabs + tab bar stacked before content

**Status:** open. Measurements pending from Grok Bot; implement after NukeVehicleCard; merges on green.

**Screen:** Explore tab (`ExploreView`), every landing lens (Browse, Map, Trends, Auctions, For sale).

**Measurement:**

- Tab bar: 83pt (assumption), from `MainTabView.swift:50-87`. The Explore tab item is already labeled "Explore" (`MainTabView.swift:72`).
- Inline title `"Explore"` + visible navigation bar: `ExploreView.swift:267-277`. The bar stays up because `.searchable` lives in it (comments at `ExploreView.swift:269-276`). Search field height: **unmeasured**.
- Floating five-way segmented picker (Browse / Map / Trends / Auctions / For sale) with `.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 10)`: `ExploreView.swift:340-348`. System segmented-control height: **unmeasured**. The 4+10pt padding is 14pt.
- Browse, Auctions, and For sale reserve **52pt** above their content for that picker: `ExploreView.swift:331-334` (`.padding(.top, 52)`). Map uses the same 52pt clearance in its own chrome (`MarketMapView.swift:1016`). Trends uses **44pt** top + **8pt** bottom clearance (`MarketTreemapView.swift:424-426`).

Under the stated assumptions, with search collapsed, chrome before the child lens's own content on Browse / Auctions / For sale is:

54 (status) + 44 (inline nav) + 52 (picker reserve) = **150pt**, which is **17.6%** of 852pt screen height, **plus unmeasured search**. Adding the 83pt tab bar reserves **233pt (27.3%)** of the screen for chrome the user has not yet used to see a car.

**Impact:** The front door spends more than a quarter of the screen on a title that repeats the tab, a search field, a second row of lenses, and the tab bar, before any listing, map, or treemap content owned by the child view. Source already notes the duplication: "Reclaim the title bar on the landing — the tab already says Explore" (`ExploreView.swift:271-273`).

**Proposed fix:** Keep search reachable in the native navigation bar. Drop the redundant "Explore" heading; the tab bar already names the place. Put the five lenses in a compact native or Liquid Glass control in the toolbar (or a single toolbar menu), not a hand-rolled frosted rectangle that forces 52pt/44pt insets in three child files. Minimal text. No custom status-bar wash if the system bar plus a toolbar placement will do.

**Serves the brief:** Explore is the signed-out front door and the first tab after sign-in (`MainTabView.swift:155-159`); every point of chrome before the first car delays the instinct-to-act game and the wife-test of photos leading.

**Learned:** The source already records that hiding the nav broke search, and that the title duplicates the tab. The brief should say the front door's place-name lives in the tab bar, and search may not be paid for with a second heading.

---

### 2. Auctions — 430pt ledger map and stacked filters before the first lot

**Status:** open.

**Screen:** Explore → Auctions (`LiveBoardView`), under the Explore chrome in item 1.

**Measurement:**

- Explore already insets this lens **52pt** (`ExploreView.swift:332`).
- The first `List` section is `LedgerMapView()` (`LiveBoard.swift:1346-1350`). Its canvas is `.frame(height: 430)` whenever the browse level is not `.vehicles` (`LedgerMap.swift:2354`). **430pt is 50.5% of the 852pt screen** by itself.
- That canvas sits under LedgerMap's own header (includes a **44pt** min-height "Explore sales" control at `LedgerMap.swift:2497-2506`), breadcrumbs, a Map/List/Chart segmented picker, prompt text, and disclosure groups (`LedgerMap.swift:2322-2367`). Those header heights are **unmeasured** as a stack.
- Below the map, Auctions adds: an "ALL MAKES · MARKET" header, a subheadline, a three-segment Live / Calendar / Sources picker (`LiveBoard.swift:1351-1365`); window, sort, and bid `Picker`s plus a status row (`LiveBoard.swift:1369-1402`); a "Browse live auctions by make" disclosure and coverage line (`LiveBoard.swift:1404-1429`); then the first lot row (`LiveBoard.swift:1430`). Those section heights are **unmeasured**.

Under item 1's assumed 150pt top + 83pt tab bar, a 430pt canvas that starts after the 52pt inset already occupies most of the remaining 619pt content area (430 / 619 = **69.5%**). Several sourced sections still follow it before the first lot, so the first open lot is below the fold on a 393×852pt phone.

**Impact:** Someone who opened Auctions to see live lots must scroll past a second market map (Explore already has Map and Trends) and a stack of pickers. The lot list — the reason for this lens — is not on the first screen.

**Proposed fix:** Open Auctions on the lot list. Offer the ledger map as a disclosure, a push, or a toolbar jump, not a 430pt preface. Collapse window / sort / bid into one toolbar `Menu` or a native filter sheet. Keep Live / Calendar / Sources as a compact segmented control in the nav or toolbar, not a third header block.

**Serves the brief:** Liquidity and the urgency of an open lot depend on seeing a car now, not scrolling past another market map.

**Learned:** Two market maps already exist as Explore lenses. A third 430pt map above the auction list is duplicate chrome, not a missing instrument. That belongs in the brief as "one map surface, one list surface."

---

### 3. Browse — 44pt tune bar under the 52pt picker inset

**Status:** open.

**Screen:** Explore → Browse (`ExploreFeedView`).

**Measurement:**

- Parent already reserves **52pt** (`ExploreView.swift:331`).
- After load, a full-width `tuneBar` row holds a **44×44pt** slider button (`NukeSize.minTap`) (`ExploreFeed.swift:226-228, 245-264`).
- The card `ScrollView` then adds `.padding(.top, NukeSpace.sm)` = **8pt** (`ExploreFeed.swift:368`).

Additional in-content chrome before the first card: 44 + 8 = **52pt**. Combined with item 1's 52pt picker reserve: **104pt** (12.2% of 852pt) inside the content view alone. With assumed status + inline nav (98pt) that is **202pt (23.7%)** from the top of the screen to the first card, **plus unmeasured search**, and **285pt (33.5%)** of the screen reserved once the 83pt tab bar is included.

**Impact:** Browse is the default landing lens, and a third of the screen can be gone before the first vehicle photo.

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

1. Work the open list from the top. Item 1 waits on NukeVehicleCard, then ships on green.
2. Each implementation PR updates this file in the same change, or in a follow-up docs commit: status **shipped**, PR link, and any new measurement from device or from the after-layout Grok Bot sent.
3. After an iOS merge, re-read the touched SwiftUI files and adjust items (or add one) rather than leaving stale point counts.
4. Weekly: walk the five tab roots plus Job and Vehicle profile, the same way this pass did.
5. Never invent a number. If a layout cannot be derived, write **unmeasured** and, if it is blocking an implementation, ask for a device measurement.
