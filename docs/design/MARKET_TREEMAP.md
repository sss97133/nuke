# The market treemap (iOS Explore › Trends)

Code: `apps/nuke-capture-ios/Sources/NukeCapture/GlassTreemap.swift` (layout and drawing), `LedgerMap.swift`
(`LedgerMapView`: readers, path, bar), `ExploreView.swift` (the Explore bar and rail). Reader:
`treemap_brand_family_map` (root), then the family, model and year readers named at the top of `LedgerMap.swift`.

## What Skylar said (2026-12-03)

- On the Duo and iPhone: "this isnt what optimize means. why are you throwing away 40% of the fucking screen".
- "this is where it gets sloppy. not thought through shapes and then you have yo consider what gestures will do.
  its all about cognitive cerebral mapping of users inntentions".
- On the data: "the thing with the tree map is its basically a responsive design view thats highly controllable. i
  could if i wanted to look at the shape of markets at specific timeslots or in different containers.. i could look
  at tree map by vehicle groups... stellantis... gm... fiat... mitsubishi... but those groups change and take shapes
  over time, diamler mercedes... jaguar ford.... so like if a timeline were to run the data would actually want to
  migrate into different containers".

## Rules

**Space.** The map is measured as the `ledger.treemap` frame over the window, per device posture. The target is
77% or more (the brief's Explore target). Measured 2026-12-03 at the root on live data:

| Device | Before | After |
|---|---|---|
| iPhone 18 Pro portrait | 57% | 79% |
| iPhone 18 Pro landscape | 30% | 61% |
| iPhone Duo | 47% | 64% |

On the Duo the ceiling is about 67%, because the system's trailing status column (about 97 pt) is not drawn on:
the clock sits at its head. The section rail and the bar's buttons live in that column instead.

**One bar.**
- **Section switcher:** in every section, one menu named for the section. Where the system leaves a trailing column (iPhone landscape, iPhone Duo), the rail sits in that column.
- **Search:** a glass circle at the trailing end of the bar.
- **Title slot:** the path (back chevron, crumbs) over the totals line. The totals line shows the longest form that fits; the full line is the spoken label.
- **View menu:** Map, List or Chart, plus Refine.

Nothing floats over the map.

**Shapes.** A shape says what a thing is, and it means the same thing everywhere:

| Shape | Means |
|---|---|
| Tinted glass group with cells | A make and its families |
| Square cell inside a group | A family (round only where it meets the group's corner) |
| Clear glass with cells in their own colours | A remainder of several things (makes) you can read |
| Muted tile, laid last (bottom-right) | A remainder too small to read ("+N more", "Other makes", "+N smaller families") |

- A box never holds a single box.
- Corners are concentric (`ConcentricRectangle`) with the container: the screen at the root, the frame below it.
- A cell under 2 pt a side is not drawn.

**Gestures**, mapped to what a person means:

| Gesture | Means |
|---|---|
| Tap a cell or a group's header | Open it |
| Pinch out over a cell | Zoom into it: the same target a tap there would open |
| Pinch in | Zoom out one level (an opened remainder first) |
| Swipe from the leading edge, the bar's chevron, a crumb | Back, or jump up the path |
| Long press | Inspect (value, count, shares), with an open button |

The edge swipe is a drag that must start in the first 24 pt. It is not an overlay, so taps on the leftmost cells still open them.

**Remainders.**
- A make names every family worth at least 0.2% of it (`p_min_share`, migration `20261203200000`). Its "+N smaller families" cell is then at most 4.9% of any make (BMW), and 0.44% on average.
- Tapping a remainder opens the make, where every family is listed.

## Next: containers over time (his third quote)

The root's containers are makes today. Two more container axes follow from the quote. Both need data that does
not exist yet; nothing below is built.

1. **Corporate group as of a date.**
   - Who owned a make, when, by a cited source per row: Jaguar under Ford, then Tata; Chrysler, Dodge and Jeep under Daimler, then FCA, then Stellantis. The dates come from the cited rows, not from this doc.
   - Today `canonical_makes.parent_company` is one undated text, filled for 60 of 403 makes (none of the top ten by dollars).
   - `canonical_make_era_rules` resolves make text by year. It is not ownership.
   - **The table:** make id, parent group, valid from, valid to, source URL, claim. One make has no overlapping periods (an exclusion constraint).
   - **The reader:** folds each make into its group as of a date. Makes with no row stay themselves; they are never guessed.
2. **Time slots.**
   - The shape of the market in a window of sale dates.
   - `mv_family_market` only holds all-time totals and BaT 12-month buckets. No reader gives sales by sale year.
   - A count of dated sales on `mv_treemap_outcomes` joined to `vehicles` timed out (2026-12-03), so it needs a materialized make × sale-year fold first.

With both, running the timeline moves each year's sales into the group that owned the make that year. The map's
containers merge and split as the companies did.
