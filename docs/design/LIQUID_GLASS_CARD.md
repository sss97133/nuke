# Liquid Glass Explore card (concept, flag off)

Status: concept-first draft. Behind `explore.glassCard` (default **off**) and `#available(iOS 26, *)`;
with the flag off, or below iOS 26, the current card renders unchanged. Turn it on in
Browse → Tune → Card style, or launch with `-explore.glassCard YES`.

Code: `apps/nuke-capture-ios/Sources/NukeCapture/ExploreGlassCard.swift` (glass layer, page-kind lens,
toolbar) and three small switches in `ExplorePagerCard.swift`. Nothing about data, reads, signals or
drill-downs changes.

## Why

Skylar, 2026-11-30: "the vehicle cards need to be a lot more ios liquid glass native." His references
(shared in chat, not committed): Apple's Liquid Glass with real refraction and light on the edges; a Control
Center-style pill and round glass buttons over a colourful photo; a clear glass "Button" pill floating on a
product photo; a dark tab bar whose selected item sits under a raised glass lens; glass slider thumbs, a glass
capsule toolbar, a round glass + button and a glass toggle; and the article
https://www.hudsandguis.com/home/2025/apple-liquid-glass.

What we took from them: thick native glass, capsule shapes, an interactive lens that morphs to the selection,
glass sitting directly on the photo, minimal chrome. What we did not take: anything faked. The current card
painted its own depth (a black gradient scrim, a 35%-black chip with a hairline stroke, a drop shadow under
the card, black 55–65% capsules). That is the "too AI" look. Apple's material does the refraction, the
legibility and the light/dark ink; we draw none of it.

## Layer map

| Layer | What is in it | Material |
|---|---|---|
| **Photo** | The vehicle's photos (and the map, clock and listing pages) in the pager, edge to edge, rounded by the card's existing hero radius. | None. No scrim, no gradient, no shadow. |
| **Glass, over the photo** | Price button (bottom left) · countdown (bottom right) · photo source (top left, photos after the cover) · `n / N` counter (top right). | One `GlassEffectContainer`. Price and countdown are `.buttonStyle(.glass)` (interactive) when they open something; readings are `Glass.clear`. Each has a `glassEffectID`, so leaving the photo pages morphs them away. |
| **Glass, under the photo** | Page-kind lens (Photos · Map · Clock · Listing) · action toolbar (Comments · Follow · Share · Listing). | Lens: one `Glass.regular.interactive()` capsule with `glassEffectID("lens")` that morphs between kinds, on a plain `tertiarySystemFill` tray. Toolbar: one `Glass.regular.interactive()` capsule holding plain buttons. |
| **Plain text** | Title, the line under it, the source's mark (the logo door), the follow message. | None. Existing `nukeCardTitle` / `nukeDetail`, untouched. |

Rule kept everywhere: glass never sits on glass. The lens tray is a system fill, not glass; toolbar buttons are
plain inside one capsule; the readings and buttons over the photo are siblings in one container, not nested.

## Each element, and why it earns its place

- **Price button** — the one prominent control on the photo, because the price is the number you came for
  (Codex: one screen, one number). Glass button = visibly a button; tap opens "Why this range" (or the bid
  reading for a live lot). Rounded-rect border shape only when the rail's band is shown (four lines don't fit a
  capsule); capsule otherwise. Without evidence to open, it is a reading on clear glass, never dressed as a
  button. Ink is `.primary` / `.secondary`, so the system picks light or dark for the photo underneath.
- **Countdown** — only the real end: time left to it (`ExploreClock.text`, server-clock corrected, ticking every
  second in the last hour). No auction length anywhere. Red only in the last hour, when it is the thing to know;
  system ink otherwise. A glass button that opens the clock sheet; "Status unavailable" is a reading.
- **Photo source / counter** — facts that already existed (`ExplorePhotos.sourceLabel`, `ExplorePhotos.counter`),
  now on clear glass instead of black capsules. Counter appears only once the reel is read and has >1 photo.
- **Page-kind lens** — replaces the thin progress segments. Same kinds (`ExplorePagePlan.kinds`), now tappable:
  a tap jumps to that kind (Listing opens the source, exactly as swiping onto it does). The lens morph is the
  tab-bar cue from the references; selection haptic on change.
- **Action toolbar** — same four actions, same order, same signals and haptics, grouped in one glass capsule
  (the capsule-toolbar cue).
- **Not added:** sliders or toggles on the card. The price rail is a reading, not an input; drawing it as a
  native `Slider` would claim you can move the price. Native glass slider/toggle styles apply where there are
  real inputs (Tune Browse already uses the native `Slider` and `Toggle`, which get glass thumbs on iOS 26).

## Type, logo, colour, motion

- Typography is the app's existing set (`nukeCardTitle`, `nukeDetail`, `nukePill`, `nukeBigNumber`), SF Pro /
  SF Rounded through Dynamic Type; digits stay monospaced. Logo treatment (`NukeSourceLogo` under the title) is
  unchanged.
- Colours: system ink plus the two semantic ones already there (accent for the rail's band, red for the last
  hour). No new hues, no gradients, no shadows.
- Motion: glass morphs ride the Codex curve (180 ms, `cubic-bezier(0.16, 1, 0.3, 1)`), no bounce.
- Codex reconciliation: the Codex squares every *Nuke-drawn* surface and keeps *Apple's* material stock
  ("borrowed material must look borrowed"). Liquid Glass is Apple's material, so it keeps Apple's capsule
  geometry. Nuke still draws nothing rounded, shaded or gradiented of its own in this layer.

## Before and after

| | Before (flag off, unchanged) | After (flag on) |
|---|---|---|
| Legibility over photo | Black gradient scrim on the lower half | None; the glass adapts its own ink |
| Price | White text in a 35% black rounded chip, hairline stroke, custom press scale | `.glass` button, system press and light response |
| Countdown | Red text pill, always red | Glass button, red only in the last hour |
| Counter / source | 55–65% black capsules | Clear glass capsules |
| Page indicator | Thin grey segments, display only | Glass lens over a tray, tappable, morphs |
| Actions | Bare icon row | One glass capsule toolbar |
| Card depth | Drop shadow under the photo | None |
| Swipe | Overlays fixed, photos page underneath (#3740) | Same; the glass layer is one fixed overlay over the pager |

## Previews

`ExploreGlassCard.swift` has one SwiftUI preview, "Glass layer over a photo": the page-kind lens on a teal
field, for checking the lens and tray contrast. The full card needs a feed item and a session, so check it on
device or in the simulator with the flag on (fixture backend: `NUKE_FIXTURE_SCENARIO`).

## Garage

`GarageCard` does not share these components (it uses `NukePill` only), so it is not changed here. If the
Explore card lands, the Garage card should get the same treatment in its own PR.

## Open questions for Skylar

1. Page-kind lens tappable, or keep it display-only like the old segments?
2. Rail band shown inside the price button (current), or only in the evidence sheet so the button stays a capsule?
3. Ship as the default once it has been on device for a few days?

## The trading card in glass (2026-12-03)

Skylar, 2026-12-03: "the cards should be redesigned in xcode.... i envision them as the liquid glass versions of
trading card classic design as well as the vector assets being refined in xcode. like a vector file of an emblem in
liquid glass."

What that sets:
- **Where the design happens.** In Xcode's canvas, on real rows. `TradingCardPreviews.swift` holds eight live lots
  copied read-only from `market_pulse_live`, `vehicle_card_face` and `vehicle_card_foil`, plus the `card_foil_sets`
  and `card_foil_parallels` rule rows. Its "Card workbench" preview has controls for car, frame, era set, tier, glass
  emblem, zone map and layer list. The same workbench runs in the simulator with `NUKE_DEBUG_SCREEN=workbench`.
- **The classic card stays the skeleton.** The six printed frames (`TradingCard.swift`, `CardPrintKit.swift`,
  `CardPrint.metal`) and their zone map (`card_frame_layers`) are the trading-card layout. Glass is laid on that
  skeleton; it does not replace the zone map.
- **Emblems are vector files rendered in Liquid Glass.** Each emblem is an SVG in
  `Sources/NukeCapture/Emblems/` with a `glass` group (the silhouette, filled with `glassEffect` in the emblem's
  own shape, so the glass bends what is under it and keeps its edge light on the outline) and a `detail` group
  (the engraving on the glass). `CardEmblem.swift` reads them; edit a file in any vector tool, save, and the canvas
  redraws. The first eight are the era sets (`card_foil_sets.key`), drawn by `Emblems/make_emblems.py`.
  The "Glass emblems" preview (`NUKE_DEBUG_SCREEN=emblems`) shows them over a real photo.
- **Next.** Move one printed part at a time to glass in the workbench, starting with the set mark (the emblem on
  the photo) and the name and price plates, and keep a part printed where the glass has nothing behind it to bend.

## The glass card, a set of its own (2026-12-31)

Skylar, 2026-12-31, 1:52 AM AST: "the only "creative"  versions im interested in is liquid glass versions but they are
supposed to be in the same manner of fabrication as the pokemon cards with te elaborate embossing and minute detailing the
fine details in the cards that make it look so special the textures the different finishes in different areas." At 7:12 AM AST
he answered "Start Liquid Glass" to a message that proposed building the glass versions in SwiftUI from the drawn card
pieces, as a set of their own, because the printed face stays print (`docs/PRODUCT_BRIEF.md`, section 2, ruling 2). So the
plan above to move the printed parts to glass one at a time no longer applies: the printed card stays print, and glass cards
are built beside it.

**What is built:** a car's own card, in the Cars tab with one card across, and the first face, `dark-metal`, with 33
separate pieces and zone words ("Name", "000") instead of a car: Account, then "Liquid Glass card", or in the simulator
`NUKE_DEBUG_SCREEN=glass-card`.

**A car's own card** is rows. `vehicle_card_layers(ids)` joins the car's rows to the rule rows and returns, for each car, every layer
of its card in order: its place in millimetres, its finish, its inks, its drawing, mark or word, the rows it was read from and the
rule that put it there. A layer whose fact is missing is not returned, so nothing stands in for it. The rule rows are
`card_frame_layers` (frame `glass`), `card_finishes`, `card_ramps`, `card_openings`, `card_dress_axes` and `card_mark_shapes`, beside
the ones the printed card already had. A change of look is a row; only a new kind of finish needs the app.

The phone adds what needs eyes or a ruler:
1. It cuts the car out of the listing's photo with Apple's own cut-out, on the phone, and sets it whole into the place the rows give
   it. Where no whole car can be cut out, or the photo cuts it off, the photo is printed whole.
2. It lets the photo's colours run on over the rest of the card with no drawing in them, and prints that on the foil.
3. It sets the words. Words that share a line are set together: narrower first (to 90 %), then smaller (each kind of lettering has
   its smallest size), then without the last one. A word that does not fit is read on the panel, never cut.
4. It draws the parts and lights them. A new bid changes ink only, so the glass is not worked out again.

A tap opens the rows behind the part. The printed card is up until a glass one is made: a car the database gives no card keeps it, and
so does one whose card this version cannot draw (`v` is another number).

How each layer of a real card ([`fabrication.md`](card-anatomy/reference/fabrication.md)) is made here:

| On a real card | In glass |
|---|---|
| Rainbow film under the whole sheet | The same film: its colour at a point comes from the angle between the lamp, the cut line there and the eye |
| Clear inks over the film | Stained glass: each part lets a set share of the picture under it through (`clear` in the face file), colours it less the more it lets through, and throws a coloured shade on the level below |
| Pressed lines, 0.40 to 0.42 mm apart, another way in every part | Lines cut into the glass at the same spacing: waves on the frame, leaf strokes on the ground, lines and arcs in the subject, each part its own way, and rings on the balls and the kind mark. The shader averages the light across the lines inside each pixel, or a fine line would break into dots |
| A raised border | A glass frame with polished bevels, 0.62 mm wide and 0.31 mm high, and its waves on the flat between them |
| Smooth name bar, tab and rule box | Polished see-through bars that also carry Apple's own `.clear` glass, cut to their outlines |
| Type marks and rarity star | Glass beads on white rims |
| Lettering and stamp, printed last | Solid ink, laid on last; the light does not move on it |

The card has four levels (sheet; frame, ball and signs; subject; plates and marks). Each bends the picture of the levels under
it. It leans one degree for each degree the phone leans, until `FoilLight` stops its light (13 to 27 degrees, by direction), under
two lamps that stay still. It rests under Reduce Motion.

**What is Apple's and what is ours.** `glassEffect` takes an outline and draws a smooth pane in it. It cannot carry cut lines, a
bevel or a facet, and it blurs a drawing under it (simulator pictures, 2026-12-31). So Apple's glass lies on four
smooth plates only (header tray, header blade, stage tab and the clear plate inside the rule box), and every worked surface is
drawn by `GlassCard.metal`. In a narrow neck it creases, so the rule box's pane leaves out the strip round the title, and a
piece shown alone goes without it. Under Reduce Transparency the plates show without Apple's glass too.

| File in `Sources/NukeCapture/GlassCard/` | What it holds |
|---|---|
| `GlassCardRows.swift` | The rows of a car's card, as the database returns them |
| `GlassCardMaker.swift`, `GlassCardLettering.swift` | The rows made into parts, and words set from outlines |
| `GlassCardGround.swift` | The photo: the cut-out, the picture with the car and without it |
| `GlassCardPress.swift` | Makes cards off the main thread, one after the other, and keeps the last photos |
| `GlassCardPanel.swift` | What a tap opens: the facts of that place, where they come from, and the rule |
| `glass-card-letters.json`, `-license.txt` | The letters as outlines, made by `scripts/card-art/letter-shapes.py`, and their open licence |
| `glass-card-<key>.json`, `glass-card-<key>-ground.png` | The first face: outlines, colours, line recipes, forms, lettering, Apple's panes, and the pieces with their zone numbers; and the picture of its smooth inks. Without the picture nothing is drawn |
| `GlassCardFace.swift` | A face, from its rows or its file |
| `GlassCard.metal` | The line recipes, the forms and the light |
| `GlassCardScene.swift` | Works a face out once for a size, then lights it for every tilt |
| `GlassCardView.swift`, `GlassCardScreen.swift` | The card, a piece alone, the page and the close-up. Cards worked out last are kept up to 300 MB (a whole card's maps take about 85 at 370 points wide), so a page has its card at once when it comes back |
| `GlassCardLight.swift` | The phone's tilt, taken from the same light that moves the printed card's foil (`FoilLight`). How the phone is held when a page opens is level |

`Bench/GlassCard` is a small app with only these files, the outline reader in `CardEmblem.swift` and a stand-in for `FoilLight`,
so it does not show how the card follows a phone. `.github/workflows/ios-glass-card.yml` builds it, photographs its pages in
Apple's simulator and puts a finger on the card (`Touch/`) when a pull request changes them, so a change is looked at before it
reaches the phone. Started by hand it can be given cars' own cards, so a rule can be judged in the real renderer before it is live:
`cards` is an answer of `vehicle_card_layers` (gzip, base64) and `lock` a certificate (PEM, base64). The pictures come back locked,
because a listing's photos belong to its seller; its key opens them:
`openssl smime -decrypt -binary -inform DER -in cars.p7m -inkey key.pem | tar xz`.
