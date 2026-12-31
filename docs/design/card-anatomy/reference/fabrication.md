# Reference: how the texture, the foil areas and the borders are made

This sheet adds to [`finishes.md`](finishes.md) what a flat scan cannot show: how the ridges are cut, how a textured card lights up
when it is tilted, where the film is open on the 2026 set's own cards, and what each year's border is made of. The order of the
layers (L0 to L11) is in `finishes.md`, section 1.2.

## Evidence labels

| Label | Meaning |
|---|---|
| `[F#]` | read in source number # of the list at the end |
| `[measured: map]` | measured on the ridge maps of 2019 cards that the publisher's own digital game uses. They are not the printer's plates |
| `[measured: film]` | measured on frames of a filmed card, with the card's own size as the scale |
| `[measured: scan]` | colour or place read off a scan of the card |
| `[seen: film]` | read by eye from frames of a filmed card |
| `[reading]` | what follows from the labelled facts; no source states it |
| `[unknown]` | looked for and not established |

## Findings in brief

1. A textured card is many small areas, each ruled in its own direction. An area lights when its lines face the light, so a tilt walks the
   light from one drawn part to the next `[seen: film]`.
2. The lines are 0.40 to 0.48 mm apart on the 2019 cards `[measured: map]` and 0.60 mm on the subject of a gold card of 2021
   `[measured: film]`. A plate maker's settings show 0.30 mm `[F3]`.
3. Outlines, lettering and rule plates carry no lines. That is why they stay readable at every angle `[measured: map]`, `[seen: film]`.
4. On the 2026 set's regular cards the film is smooth. It is open in the border and behind the picture, and covered under everything that is
   read. On the energy cards it is the other way round `[seen: film]`.
5. All 2026 reprints wear one gold border. In their own years the same faces had yellow, silver, blue, black, violet or pearl borders
   `[measured: scan]`.

## 1. How the raised look is made

Two trade methods are documented. Neither source names this game's printer.

| Method | Steps | What it looks like when tilted | Source |
|---|---|---|---|
| Repelling varnish and gloss coat | film glued over the whole sheet; pictures printed on the film by UV offset; a varnish that repels liquid printed on the parts meant to look raised; a clear UV coat over everything, which beads off those parts | the varnished parts stand out from the gloss at an angle; no light travels inside them | `[F1]` (a general trade text of 2013), `[F2]` for the look |
| Refraction pressing | four colours, white ink and the varnish as above, then fine ruled lines pressed from a plate of their own | the light moves through the lines as the card tilts | `[F2]` (one card maker's account) |

What the filmed cards do matches the second method: areas light one after another `[reading]`. Which method this game's printers use is
`[unknown]`. Each card has its own texture, and the English and Japanese textures of one card differ `[F4]`.

### 1.1 How a refraction plate is cut

Read off the settings panel of a plate maker's software, at 779 seconds of the clip `[F3]`.

| Step | Setting |
|---|---|
| 1. Cut the picture into its drawn parts | one shape for each leaf, fold, limb or cloud |
| 2. Give each part a grey ramp | straight, round or radial, following the form |
| 3. Cut the ramp into steps | 7 |
| 4. Give each step one line direction | from 10 to 150 degrees |
| 5. Rule it | lines 0.15 mm wide, 0.30 mm from line to line |
| 6. Drop the stubs | lines under a set length are removed |
| 7. Export | a grey picture for proofing, a bitmap, a vector file for the plate |

The seven steps are what makes a leaf or a fold glow in bands instead of all at once.

### 1.2 Ridges, measured

| Area | Line to line | Direction | Evidence |
|---|---|---|---|
| Border | 0.40 mm | about 36 degrees, in slow waves | `[measured: map]` |
| Subject | 0.40 mm | follows each drawn part: arcs round a body, straight along a limb | `[measured: map]` |
| Open ground behind the subject | 0.40 to 0.42 mm | leaf-shaped strokes thrown out from the middle, with blank splinters between them | `[measured: map]` |
| Weakness and resistance strip | 0.48 mm | straight, 126 degrees | `[measured: map]` |
| Type and cost signs | 0.40 to 0.42 mm | rings round a flat sign | `[measured: map]` |
| Seams between two parts | none | a thin band of fine grain | `[measured: map]` |
| Lettering, outlines, rule plates | none | a smooth pad; the lines of the ground run up to its edge | `[measured: map]` |
| Subject of a gold card, 2021 | 0.60 mm | follows the form | `[measured: film]` |
| Open field of a gold card, 2021 | none | fine grain | `[seen: film]` |

One rainbow run, green to orange, takes about 40 mm on the gold card `[measured: film]`.

### 1.3 What a textured card shows when it is tilted

From one clip of twelve Japanese special art cards of the 30th set under one lamp, 360 x 640 pixels `[F5]`.

| Part | At its own angle | Off its angle |
|---|---|---|
| A drawn part of the picture | pales to fine silver sparkle | clean, saturated colour |
| Black lettering | turns silver | black |
| Border | silver with a run of rainbow, thick with glitter at the foot | grey |
| Rule plate | a smooth metal glint | flat |
| Event stamp | does not change | flat gold with red numerals |

Single ridges cannot be told apart at that size, so the spacing on these cards is `[unknown]`.

## 2. Where the film is open on the 2026 set

"Every single card included in this set, including Basic Energy cards, is Holofoil" `[F6]`. Where the film shows is read from frames of
pack openings and from the publisher's own clip.

| Card | Border | Picture | Name, text, foot | Event stamp | Evidence |
|---|---|---|---|---|---|
| Regular creature, item | open, smooth: one run of the spectrum over about one card height | open behind the subject; white under the subject | white under all of it | flat ink | `[seen: film]`, several frames |
| Basic energy | grey print, no film | the whole coloured ground is open; the centre sign only partly | plain | lower right, in rainbow colours | `[seen: film]`, several frames |
| Subset of one character, 30 cards | broken into sparks | the same sparks | yellow text panel plain; the large mark behind the words sparkles | none beside the large one | `[seen: film]`, the publisher's clip |
| Double rare | said to be holofoil; areas `[unknown]` | | | | `[F6]` |
| Illustration rare | full | full | white under the lettering | flat gold | `[F6]` |
| Special illustration rare | full, with glitter | full, with glitter, each part lit at its own angle | white under the lettering | flat gold | `[F6]`, `[seen: film]` |
| Futuristic, three-colour | full | full | | a mark in five colours; the three-colour cards have none | `[F6]` |
| Classic reprint | gold border over foil | confetti pattern with texture | areas `[unknown]` | gold ink | `[F6]` |

## 3. The border by year

Colours are medians read every few millimetres round scans of the original prints. The middle of each side is given. A flat scan shows a
foil border as the grey it happened to reflect, so silver and pearl values describe the scan, not an ink.

| Year | Class of card | Border | Top | Right | Foot | Left |
|---|---|---|---|---|---|---|
| 1999 | ordinary | flat yellow ink | `#F6D413` | same | same | same |
| 2000 | trainer | flat yellow ink | `#F3D001` | same | same | same |
| 2000 | gym leader's | flat yellow ink | `#F3D22D` | same | same | same |
| 2000 | late 2000 | flat yellow ink | `#F2C800` | same | same | same |
| 2002 | Shining | flat yellow ink | `#F4CF00` | same | same | same |
| 2003 | e-Card | yellow from lemon to orange, left open at the rungs | `#ECB707` | `#F2C205` | `#F2DD03` | `#F3E301` |
| 2003 | ex series, ordinary | yellow with four pale lights, two on each side | `#DFC94C` | `#DEC645` | `#EDD33A` | `#E5CB42` |
| 2005 | Pokémon-ex | bare cosmos film, no ink | | | | |
| 2005 | Delta Species | clear yellow ink over film | | | | |
| 2008 | ordinary | yellow with four pale lights | `#F8E420` | `#FAE613` | `#F5E117` | `#F5E30F` |
| 2008 | LV.X | silver-blue over cosmos film | | | | |
| 2009 | SP | pale brushed straw | | | | |
| 2010 | Prime, LEGEND | worn cream; ink on white on the Prime, over film on the LEGEND | | | | |
| 2012 | EX | brown and grey light streaks over film | `#5C5B50` | `#C09167` | `#665850` | `#C8AC84` |
| 2013 | EX, Team Plasma | deep blue with white lightning over film | `#009DD8` | `#3A94B8` | `#004F70` | `#4A6A86` |
| 2015 | Mega EX | dark violet to pink with ribbons of light over film | `#3D3938` | `#9A6A70` | `#B3368C` | `#868165` |
| 2017 to 2019 | GX, Ultra Beast, TAG TEAM | silver with a black keyline | `#E7E8E7` | `#FEFDFE` | `#D6D9D8` | `#D8D9DB` |
| 2020 | V | black with grey reflections | `#050505` | `#141414` | `#050505` | `#0A0A0A` |
| 2020 | Amazing rare | flat pale yellow | `#FFE165` | same | same | same |
| 2021 | VMAX | none, except black at the foot | | | | |
| 2022 | VSTAR | pearl: thin pink, blue and green over film | `#FFFFFF` | `#F4F0E4` | `#E4C5DD` | `#BFE3DB` |
| 2023 | Illustration rare | silver, brightest in the middle of each side | `#DCDDDF` | `#DADADE` | `#D9D9DB` | `#DCDDDE` |

All rows `[measured: scan]`; "over film" follows from the finish lists in `finishes.md`, section 2.3, and is a `[reading]` where a list does
not name the border.

## 4. Coat and film thickness

| Layer | Thickness | Source |
|---|---|---|
| Gloss coat pressed on a hot plate | about 4 microns | `[F1]` |
| Clear coat cast against a patterned film | about 4 microns | `[F1]` |
| Film laminate | about 15 microns, about 30 for the hot kind | `[F1]` |
| Raised pattern in UV ink under a foil film, another maker's patent | about 2.5 microns (0.1 mil) | `[F7]` |
| The raised-look varnish itself | `[unknown]` | |

`[F1]` is a general trade text, not a statement about these cards.

## 5. Not established

- Which method this game's printers use for the texture, and the ridge spacing on any 2020 to 2026 print.
- Which areas of the plain modern prints of 2012 to 2022 are open film.
- Texture on the VMAX and VSTAR classes, on the futuristic cards and on the three-colour cards.
- Where the confetti pattern sits on the 2026 reprints.
- The exact spark pattern of the one-character subset.

## 6. What a printer needs for each layer

Skylar, 2026-12-31, about 9:06 AM AST, on the drawn pieces: "so would these be in theory ready to send to a real printer to
produce? the different layers need print rules and such". Not yet. The pieces kit of that day (1,353 pieces, not in this
repository) holds every layer apart, but it was drawn for a screen. In press order:

| Layer | What a shop asks for | What the kit holds |
|---|---|---|
| Hologram film | foil board in the right pattern | the pattern of each print ([`finishes.md`](finishes.md), section 2) |
| White ink | a file of its own in a spot colour, covering everything the foil must not show through `[F9]` | a layer of its own in the drawing code, not exported |
| Colour | the four process inks, run past the cut line (`[F9]` asks for bleed and gives no amount) | vectors in millimetres, in screen colours, ending at the cut line |
| Texture | a plate of its own (section 1.1) | the line direction and spacing of each textured part in the drawing code, not exported |
| Clear coat | over the whole sheet | nothing to draw |
| Stamp | on this set it is flat ink or flat gold and does not change with the light (section 2). As ink it prints with the colours, over solid white `[reading]`. If a gold one is foil, which is `[unknown]`, it needs a file of its own with solid shapes, 3 mm or more inside the cut `[F11]` | a vector of its own, 3.19 mm or more inside the cut on every face that has the event stamp |
| Cut | the card's outline and a sheet layout | the outline |

**Sheet.** The one published figure is 11 x 11 = 121 cards ([`finishes.md`](finishes.md), section 1.1). Side by side they take
693 x 968 mm. A1 (594 x 841 mm) is too small for that, and A0 (841 x 1189 mm) is larger than a 40-inch press takes
(720 x 1020 mm `[F8]`).

**Fine lines.** The pressed lines repeat every 0.40 mm at the closest (section 1.2), so a line is about 0.2 mm wide if line and gap
are equal `[inference]`. Shops state limits for foil and
spot gloss, not for texture: at least 0.5 pt, 0.18 mm `[F11]`, or at least 1 pt, 0.35 mm `[F10]`. A maker of refraction plates
works at 0.15 mm (section 1.1). The texture is therefore a job for a shop that makes such plates `[reading]`.

`[unknown]` until a shop is chosen: how far the colour runs past the cut, how far the white stays back from the edge of the colour,
and how much the layers may shift against each other.

## Sources

| # | Source |
|---|---|
| F1 | Japan Federation of Printing Industries, "Gloss finishing", parts 1 and 2, 2013-04-10, pp. 13 to 16: https://www.jfpi.or.jp/files/user/pdf/printpia/%E5%85%89%E6%B2%A2%E5%8A%A0%E5%B7%A5%E2%91%A0.pdf and https://www.jfpi.or.jp/files/user/pdf/printpia/%E5%85%89%E6%B2%A2%E5%8A%A0%E5%B7%A5%E2%91%A1.pdf |
| F2 | A card maker's clip on card layers, 10 to 65 s: https://www.bilibili.com/video/BV19AqiB2EeX/ |
| F3 | A plate maker's clips on refraction plates: https://www.bilibili.com/video/BV1f3ftBREWx/ (settings at 779 s) and https://www.bilibili.com/video/BV1mhA8zsErr/ |
| F4 | Nintendo Life, 2022-09-28: https://www.nintendolife.com/news/2022/09/find-out-how-pokemon-cards-are-made-in-this-never-before-seen-internal-video |
| F5 | Clip of the twelve Japanese special art cards of the 30th set: https://www.bilibili.com/video/BV1uisV6pEY5/ |
| F6 | The set notes quoted in `finishes.md`, section 2.3, and the publisher's page: https://tcg.pokemon.com/en-us/expansions/30th-celebration/ |
| F7 | US patent 5,762,379 (Serigraph): https://patents.google.com/patent/US5762379A/en |
| F8 | Heidelberg, Speedmaster CD 102, "Max. sheet size 720 mm x 1,020 mm (28.35 in x 40.16 in)", read in the page's search entry (the data sheet answered 404): https://heidelberg.com/cn/zh/products/press/sheetfed_offset/spedmaster_cd_102/technical_data___equipment_8/technical_data___equipment_16.jsp |
| F9 | QinPrinting, files for holographic paper: https://www.qinprinting.com/blog/how-to-prepare-print-ready-files-for-holographic-paper-printing/ |
| F10 | 4OVER4, lines and text for spot gloss and foil: https://www.4over4.com/help/artwork-and-design/line-art-and-text-recommendations-for-spot-uv-and-foil |
| F11 | Aura Print, foil files (read through a summary of the page): https://aura-print.com/usa/foil-artwork-setup-guide |
