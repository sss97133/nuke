# Reference: the print stack and the finishes

On a holo Pokémon card the foil is under the ink: holographic film is laminated to the card stock before any front
ink, and an opaque white ink layer decides where the foil shows. The process colours go on top, texture is a
separate pass, and a clear coat closes the stack. Section 1 gives that stack layer by layer, L0 to L11, with the
evidence for each layer. Section 2 gives the pattern in the film by era, the reverse-holo parallels by set, and 34
finish classes with the fact about the card that earns each one.

Read: sources, card images and repository files on 2026-12-31 (UTC). The study did not record the repository commit.

**Scope.** This file is the first of five that cover everything about a trading card *except* its frame layout: the
physical and print layer stack, the finishes, and the marks that encode rarity, identity and edition, plus the
sports-card parallel ladder and the graded slab. For each finish and mark on the reference cards they record which
data fact calls it into existence and how a viewer reads it at a glance. Frame anatomy by era and the 30th
Celebration set are covered by other references of this set: the 1996 to 2011 reference (reference/), the 2011 to
2026 reference (reference/modern-2011-2026/) and the anniversary-set reference (reference/anniversary-set.md).

**Method.** Facts were read in published sources, and boxes were measured in millimetres on card images against a
drawn grid (0.2). The evidence labels in 0.1 hold for all five files. Section numbers run on across them:

| Section | Holds | File |
|---|---|---|
| Findings in brief, 0, 1, 2 | findings, labels and method, the physical stack, the finishes by era | this file |
| 3, 4 | rarity marks and numbering; edition and event marks | [rarity-and-marks.md](rarity-and-marks.md) |
| 5 | serial numbering and parallels in the sports-card tradition | [parallels.md](parallels.md) |
| 6 | the graded slab | [slabs.md](slabs.md) |
| 7, 8, 9, 10 | summary, what the study gives the generative structure, scans and coverage, sources | [finishes-summary.md](finishes-summary.md) |

How the raised look and the foil are made, and what the cards show when they are tilted, is a separate sheet:
[fabrication.md](fabrication.md).

## Findings in brief

Each line points to the section that carries the evidence.

1. **The foil is under the ink.** Holo stock is card stock with holographic film laminated on before the front is
   printed. An opaque white ink layer decides where the foil shows; the process colours go on top; texture is a
   separate pass made per card and per language; a clear coat closes the stack `[S1][S2][S4]` (section 1).
2. **One film, many finishes.** Picture holo, reverse holo, full art, rainbow and gold differ in the white mask,
   the ink and the texture, not in the foil `[inference]` (1.4, 2.3).
3. **The pattern in the film dates the card**: starlight 1999, cosmos to 2011, tinsel, sheen, water web, line,
   mirage from 2023; Japanese prints foil the border years before international prints do `[S7]` (2.1).
4. **Reverse holo is a parallel, not a rarity** `[S7]`; ball patterns add two scarcer parallel tiers
   `[S11c][S11d]` (2.2).
5. **From 2023 rarity is a two-channel code**: the number of stars and the colour of the stars. Silver and gold
   stars mean a secret card numbered above the set total; black stars and the pink ACE SPEC star stay inside it
   `[S8][S11a]`; colours seen on scans (3.2, [rarity-and-marks.md](rarity-and-marks.md)).
6. **The identity strip changed three times**: in 2002 the set symbol joined the number in the footer; in 2017
   the strip moved from the bottom-right to the bottom-left; in 2023 the set symbol became a code box with the
   language. Boxes measured on eighteen scans are in 3.1 ([rarity-and-marks.md](rarity-and-marks.md)).
7. **Time has its own marks**: 1st Edition, the copyright year, the regulation letter and the anniversary logo say
   when, never how rare (3.5, section 4, [rarity-and-marks.md](rarity-and-marks.md)).
8. **Stamps cluster at the picture's lower corners**: 19 of 22 measured boxes have their top edge between y 32
   and y 50 mm (section 4, [rarity-and-marks.md](rarity-and-marks.md)).
9. **The 2026 anniversary set**: every card is holo; the Futuristic rare has a star in the card's own colour, a
   tinted strip and a rainbow logo; the Pikachu rare prints two numbers; the three RGB rares are the only cards
   of the set without the logo `[S10][S9q][S9r][S9s]` (2.3; 3.2, [rarity-and-marks.md](rarity-and-marks.md)).
10. **The sports ladder**: colour is the print run, pattern is the channel, and the count is stamped on the card.
    A SuperFractor is by definition the single copy, with a gold spiral `[S14][S15]` (section 5, [parallels.md](parallels.md)).
11. **Two phrases in the product's own ladder differ from that tradition**: "Superfractor" for cars with under
    100 built, and "the X-Fractor ... of 1997" (5.5, [parallels.md](parallels.md)).
12. **A slab label is an identity line, a judgement as word and number, a unique key and a class colour.**
    Measured on photographs: a PSA label of about 70 x 20 mm with eight fields on the front, in two generations;
    a BGS label of about 54 to 58 x 16 to 17 mm with a 2 x 2 sub-grade grid and a 6 to 8 mm grade numeral; a CGC
    label of about 63 x 26 mm, the width of the card, with a four-line description and the grade in its own box
    on the top grade. The backs differ most: PSA repeats the key beside a hologram and a QR code, CGC shows a
    hologram and a QR code, BGS shows only its name (section 6, [slabs.md](slabs.md)).
13. **A grader prints a word, not a number, when no numeric grade applies** `[via S22]` (6.5, [slabs.md](slabs.md)).
14. **Unknowns that matter**: how texture is made; whether each stamp is pressed foil or an opening in the mask;
    holder thickness and exact outline; the card's thickness and corner radius (9.5, [finishes-summary.md](finishes-summary.md)).

## 0. How to read this file

### 0.1 Evidence labels

Every fact carries one of these labels.

| Label | Meaning |
|---|---|
| `[scan: file]` | Seen or measured in that scan. The scans, and the grid crops named `crops/...`, are among the study's card images and working files, which are not in the repository. |
| `[S#]` | Read in this study in source number # (list in section 10, [finishes-summary.md](finishes-summary.md)). |
| `[via S#]` | Stated by source #, which cites a primary page that could not be opened (the primary is named). |
| `[code: path:line]` | Read in the repository (read-only). Paths are relative to the repository root. |
| `[snippet]` | Seen only in a web-search result summary; the page itself was not opened. Treat as a lead. |
| `[memory]` | From memory, not checked in this study. |
| `[inference]` | Reasoning from labelled facts; not stated by a source. |
| `[unknown]` | Looked for and not established. |

### 0.2 Measurement method

- A card is 63 x 88 mm `[via S1: nendo]`. Boxes are given as **x, y, w, h in mm**, x and
  y from the top-left corner of the card front, to about 1 mm.
- Tool: a Pillow script draws a 1 mm grid in card coordinates over a zoomed crop, and
  the box was read off the grid. The script and the grid crops (`mm_*.png`) are among the study's card images and
  working files, which are not in the repository.
- Scan sizes differ, and the grid is computed from each file's own pixel size. Of the 83 card-database scans, 59
  are 734 x 1024 px or within 4 px of that width (11.65 px/mm). 14 early-era scans are 600 x 825 or 600 x 835 px,
  whose shape (0.727) is not exactly 63:88 (0.716): x and y were scaled independently, so a box near an edge can
  be off by about 1 mm. 9 scans of the 30th Celebration set, from the second image host, are 652 x 914 or
  654 x 914 px (10.4 px/mm). One (`tcg_bw5-111.png`) is 366 x 512 px. Bulbapedia card scans run from 250 x 343 px
  (a photograph) to 1484 x 2093 px and are named per box.
- A flat scan shows colour, pattern and marks. It does not show how foil moves under light. Where a finish is
  described by its behaviour, the label is a source, not a scan.
- The card-API scans carry a transparent rounded-corner mask of 2.0 mm radius (23 px of 734, identical on
  `tcg_sv1-15.png`, `tcg_swsh1-1.png`, `tcg_hgss1-105.png`, `tcg_sm1-12.png`; 2.2 mm on `tcg_me2pt5-3.png`). That is
  the image provider's mask, not a measurement of a physical corner. The physical corner radius is `[unknown]`
  from sources; about 3 mm `[memory]`.

### 0.3 What could not be reached

- pokemon.com, psacard.com, cgccards.com, beckett.com, topps.com and tcdb.com answered 403 to a plain client, and
  that was not worked around. PSA, Beckett and most CGC facts are therefore `[via S22]` (a secondary article that quotes
  the graders' own dated pages) or `[snippet]`. Two CGC announcements were read directly on a reachable CGC site
  `[S24]`.
- Wikimedia Commons rate-limited the search, so no free slab photographs beyond those in section 6
  ([slabs.md](slabs.md)).
- Slab photographs come from one hobby site and one marketplace blog, plus two pictures from one grader's own
  announcement (6.1 to 6.3, [slabs.md](slabs.md)); none is a grader's specification. No STAFF-stamped or league-stamped Pokémon scan
  was obtained.

---

## 1. The physical stack, back to front

### 1.1 What is established, and by whom

The best chain of evidence for how an international Pokémon card is made is: The Pokémon Company International's
own training film about Millennium Print Group (MPG), reported by PokéBeach `[S2]`; MPG's equipment page `[S3]`;
Bulbapedia's production draft, which cites that film, MPG, and CGC's error-card articles `[S1]`; and Bulbapedia's
error-card catalogue, where each misprint proves that a layer exists as a separate pass `[S4]`. Wizards of the
Coast's 1999 description of premium (foil) printing is quoted by a secondary essay `[S5]`.

Printer facts: MPG has printed international Pokémon cards since 2015 and is a TPCi subsidiary with plants in the
US and the Netherlands `[S1]`. The film shows presses costing $8.5 million and 120 feet long, 26.62 million cards
a day or 220,000 double-sided sheets, and a sheet of 11 x 11 = 121 cards `[S2]`. MPG lists "eighteen 40-inch UV
presses", "in-line cold foil and cast & cure capabilities", and finishing by "die cutting, embossing, hot foil
stamping ... round corning", plus "laser cutting, product placement, serial numbering and collation" `[S3]`.
Japanese production: in 1999 a Nintendo factory in Uji Ogura cut, sorted and packaged pre-printed sheets; the
printer of the sheets is not identified `[S1]`.

### 1.2 The stack

Back to front. "Pass" means a separate trip through a printing unit or a separate finishing step.

| # | Layer | What it is | Evidence | Status |
|---|---|---|---|---|
| L0 | Back print | The shared card back, printed before the front. International back: dark-blue border about 3 mm, a blue and white swirl, a central ball, and the wordmark twice, once upright (x 5.5, y 8.5, w 52, h 16.5) and once rotated 180 degrees (x 5.5, y 63, w 52, h 17.5), so the back reads the same either way up. Japanese back since 2002: gold border about 3 mm, wordmark twice, ball with coloured orbs, an energy icon in each corner. Original Japanese back: "Pocket Monsters Card Game" banner around a ball, red line frame, 1996 copyright. | "The backs are standardly printed first" `[S4]`; "Trading-card backs are generally printed first, followed by the fronts" `[S1]`. Backs seen and measured on `[scan: bulba_Cardback.jpg]` (745 x 1040), `[scan: bulba_TCG_Card_Back_Japanese.jpg]`, `[scan: bulba_JPCardback.jpg]`. Wrong-back error (German Base Set Growlithe with another game's back) proves front and back are separate `[S1][S4]`. | Established |
| L1 | Back paper ply | Outer paper layer carrying the back print. | Card stock is "outer paper layers around an internal core" `[S1]`. | Established (layering); paper grade `[unknown]` |
| L2 | Core | An internal layer that blocks light. A CGC examination of Base Set 2 found a black core in non-holo stock and a blue core in holo stock. | `[via S1: cgccards.com/news/article/8561]` | Established that a core exists; colour by era is known only for that one examination |
| L3 | Front paper ply | Outer paper layer that takes the front print (non-holo stock) or the film (holo stock). | `[S1]` | Established |
| L4 | Holographic film (holo stock only) | Reflective film laminated to the stock before any front ink. "The printing facility creates the holofoil card stock at a rate of 15,000 sheets per day. They do so by laminating the holofoil to the card stock. The holo cards are printed separately." The film is supplied in rolls and often covers more of the card than is visible. The pattern (starlight, cosmos, and so on) lives in this film. | `[S2]` (quote), `[S1]` (rolls, coverage). A splice in the roll shows as tape under the foil (Team Rocket Dark Charizard) `[S1]`. A secondary essay describes the Base Set film as microscopic grooves embossed by laser into a thin sheet of PET polyester, about 2,000 grooves per millimetre, then metallised and coated with lacquer `[S5]`. | Established that film is laminated to the stock before the ink. The film's composition rests on one secondary essay |
| L5 | Opaque white ink (the foil mask) | A white layer printed on the film wherever the foil must not show. Foil is visible exactly where white is absent. This is the "knock-out". | "white opaque layer hides foil" `[S1]`; "Holo shifts are the result of a misaligned white ink layer" and holo bleed comes from missing white ink `[S4]`; Neo Revelation "Double Holo" variants came from changes to the white layer `[via S1: cgccards.com 13125]`; for Wizards' premium cards "Opaque areas required a base of white ink" `[S5 quoting The Duelist #35]`. A promo pair was printed with each other's holo layer, so the mask is per card `[S4]`. | Established |
| L6 | Process colour | Cyan, magenta, yellow, black, plus extra black and white passes. "master plates are created for each color (up to eight plates)". Wizards' premium sheets: "black and white inks had to be double-printed for readability ... premium cards required eight separate color plates"; a test sheet is annotated "POKEY TEST. 8 COLORS. WKCMYWWK. 1 PASS." (white, black, cyan, magenta, yellow, white, white, black). Process inks are not opaque, so foil shows through them tinted. | `[S2]` (eight plates), `[S5]` (quotes and sheet annotation; secondary), `[S4]` (missing-colour errors prove separate CMYK passes). "Process inks are not opaque" is `[inference]` from the need for L5. | Established: separate plates, up to eight. The exact unit order for modern cards is `[unknown]` |
| L7 | Black-plate marks | Small identity marks ride on the black plate. Jungle "No Symbol" holos lost the set symbol from the black plate. The 1st Edition stamp is black ink that could transfer to the next sheet while wet, and exists as grey or low-ink stamps. | `[S4]` | Established |
| L8 | Texture layer | A separate pattern "prepared separately and applied over CMYK"; first on Next Destinies full arts. "They have to create individual card textures for each full art", and English textures differ from Japanese because "the English TCG is printed using a different technology". Texture can shift, or belong to the wrong card. | `[S1]`, `[S2]` (quotes), `[S4]` (a texture shift on a Dark Explorers card; a Burning Shadows rainbow card carrying texture for a third retreat symbol where the print shows two; Japanese copies of one rarity printed with the Traditional Chinese edition's texture, visible around the card names). The texture therefore follows the lettering and is made per card and per language. The Pokémon Company's notice of that 2025 mix-up calls it an error of "surface processing" (表面加工), per the notice title cited in `[via S4: pokemon-card.com/info/005318.html]`. | Established that texture is its own pass, per card and per language. Whether it is embossing, a raised UV coating, or cast-and-cure is `[unknown]` |
| L9 | Clear coat | A clear protective coating over the print; sheets are UV-cured. | Coating `[via S1: cgccards.com 12800]`; UV presses `[S3]`; sheets sticking together prove layers must cure `[S1]`. | Established; gloss level and chemistry `[unknown]` |
| L10 | Stamps | Event and edition marks that sources call "stamps": the foil "PRERELEASE" stamp, set-logo stamps, anniversary logos, and the faint foil type symbol in the attack box of some reverse-holo rares. | "foil" prerelease stamp `[S12]`; "an additional foil stamp matching the Pokémon's type" `[S7]`; "stamped with the year's anniversary logo" `[S10c]`; hot foil stamping is on the printer's finishing list `[S3]`. | The marks are established (section 4). For each one, whether it is metal foil pressed onto the finished print or an opening left in the white mask (L5) is `[unknown]`; a flat scan cannot tell them apart |
| L11 | Cut and corners | Sheets are cut into rectangles; corners are rounded in a separate machine step. | `[S1]`, `[S2]`. Square-cornered errors prove the separate step `[S1]`. | Established |

Card thickness and stock weight: `[unknown]` from sources (about 0.3 mm `[memory]`).

### 1.3 Where the foil sits relative to the ink

There are two different places foil can be, and they read differently:

1. **Foil under ink, shown through knock-outs** (L4 + L5). All Pokémon holofoil, reverse holofoil, full-card
   holofoil and textured full art work this way: film first, white mask, then colour `[S1][S2][S4]`. The foil
   takes the colour of the ink over it. Its edge is wherever the white mask ends, so a misregistered mask moves
   the foil's edge without moving the picture (the "holo shift" error) `[S4]`.
2. **Foil stamped on top** (L10). A metallic mark pressed onto the finished print, hiding what is under it. The
   printer lists hot foil stamping and serial numbering among its finishing steps `[S3]`, and a sports-card
   serial number is "stamped ... on the card" `[S20]` (section 5, [parallels.md](parallels.md)). Pokémon sources call the PRERELEASE mark a
   "foil ... stamp" `[S12]`; that it is pressed on top, and not opened in the mask, is `[inference]` from the
   word and from the mark sitting over the picture on `[scan: bulba_RaichuPrereleaseError.jpg]`.

A third route exists in another game (Magic) and is listed so that it is not confused with the two above:
printed metallic inks with no polyester laminate ("foil-etched"), a frame slightly embossed with a layer of
reflective gold foil ("gilded"), and "neon ink" silk-screened on top of finished cards, which reads matte against
the foil `[S5]`. No source read says Pokémon uses these.

### 1.4 How each finish is built from the stack

| Finish | Stock | White mask (L5) | Colour (L6) | Texture (L8) | Stamp (L10) | Label |
|---|---|---|---|---|---|---|
| Non-holo | plain | not needed | full card | none | none | `[inference]` from `[S1]` |
| Holo, art window only | holo | everywhere except the art window | full card | none | none | `[S1][S4]`; window seen `[scan: bulba_MachampBaseSet8.jpg]` |
| Holo with foil border (Japanese holo from Black & White on) | holo | open over art and border | full card | none | none | coverage `[S7]`; mask shape is `[inference]` |
| Reverse holo | holo | over the art window only; the card body is open | full card | none | set-logo stamp in some eras | coverage `[S7]`; seen `[scan: bulba_OnixLegendaryCollection84Reverse.jpg]`, `[scan: bulba_EnteiWizardsPromo34.jpg]` |
| Full art (textured) | holo | selective, per card | full-card art | yes, per card | none | `[S1][S2][S8]` |
| Rainbow rare | holo | as full art | the full-art drawing recoloured as a rainbow | yes | none | `[S8]`; `[scan: tcg_sm1-150.png]` |
| Gold / hyper rare | holo | as full art | gold | yes ("gilded", with "an additional layer of glitter foil") | none | `[S8]`; how the glitter layer is made is `[unknown]` |
| Stamped variant (prerelease, staff, league, anniversary) | any of the above | as the base card | as the base card | as the base card | yes | `[S12]`; `[scan: bulba_RaichuPrereleaseError.jpg]` |
| 1st Edition | any | as the base card | plus a black stamp on the black pass or a later black pass | none | none | black ink `[S4]`. "Stamped after printing on English Base Set, printed with the sheet in later sets" is hobby lore `[S6]` |

### 1.5 Hobby lore, kept apart

These come from collector forum threads `[S6]` and are not confirmed by the sources above:

- That the front and back are "printed separately and glued with the blue/black glue layer" (the core as an
  adhesive). Sources confirm a core and separate printing of the two sides, not the gluing.
- That the yellow border is its own layer.
- That English Base Set 1st Edition stamps were applied after printing while later sets printed them with the
  sheet.
- That the holofoil of the GX (Sun & Moon) era was called "Sun Pillars" in the film (a reader comment under `[S2]`,
  not the article).


---

## 2. Finishes of Pokémon cards, by era

### 2.0 Vocabulary used in this section

Coverage zones (this study's labels, so that every row uses the same words):

| Zone | Meaning |
|---|---|
| `ART` | the picture window |
| `ART-BG` | the background of the picture, not the creature |
| `FIGURE` | the creature drawn in the picture |
| `BODY` | the card face outside the picture and inside the border: name bar, text box, footer |
| `BORDER` | the outer border ring (about 2.2 mm yellow on `[scan: tcg_base1-4.png]`, about 2.5 mm silver on `[scan: tcg_sv1-15.png]`) |
| `FULL` | the whole face: the art runs under the text to the border or to the edge |
| `MARK` | one small element: a name, an HP number, a symbol, a stamp |

What the foil is bound to:

| Bound to | Meaning |
|---|---|
| `stock` | the pattern is in the film (L4). Every holo card of that era and language shares it. |
| `frame` | the shape of the foil area is the same for every card of that type in the set: it is drawn in the white mask (L5) to follow the template. |
| `art` | the foil area, and where it exists the texture (L8), are drawn for one card and follow its picture. |

A flat scan shows layout, colour and marks. It does not show which areas are foil. In this section the foil zone
of each finish is from a source unless a scan is named for it; scans are named for what they do show (layout,
border colour, numbering, symbols).

Measured picture windows, for scale: `[scan: tcg_base1-4.png]` holo picture x 7, y 12, w 50, h 34 (gold frame
x 6, y 11, w 51, h 35); `[scan: tcg_ex7-96.png]` x 5, y 9, w 54, h 33, with pattern visible across the silver
border; `[scan: tcg_sv1-15.png]` x 5, y 11, w 53, h 32.

### 2.1 The pattern in the film: the standard holo of each era

All from `[S7]` unless marked. Dates are set release dates from the card database `[S13]` where the set was read there,
otherwise `[memory]`.

| Pattern | Used for | Look | Zones, international | Zones, Japanese | Scan |
|---|---|---|---|---|---|
| Starlight | Holo cards of Base (1999-01), Jungle (1999-06) and Fossil | "starbursts of different sizes spread across the image, with a slightly blurry appearance" | `ART` | not stated | `bulba_MachampBaseSet8.jpg`, `tcg_base1-4.png` |
| Cosmos ("often referred to as Galaxy Holofoil" `[S7b]`) | Every Holo card from Base Set 2 until Call of Legends (2011-02); the default until Tinsel replaced it in April 2011 `[S7b]`; afterwards a common promo pattern `[S7b]` | "dots and circles of different sizes spread across the image" | `ART`; on Pokémon-ex `ART` + `BORDER` `[S8]`; on δ Delta Species cards a plain holo on `BORDER` + `FIGURE` | not stated | `bulba_RaichuBaseSet216.jpg`, `tcg_ex7-96.png` |
| Tinsel | Black & White (2011-04) to Legendary Treasures (2013-11); once more in Black Bolt & White Flare (2025-07), where holo rares also have tinsel borders `[S8]` | "horizontal stripes across the image" | `ART` | `ART` + `BORDER` | `bulba_SamurottLegendaryTreasures39.jpg`, `bulba_SerperiorWhiteCollection3.jpg` |
| Sheen | XY to Steam Siege `[S8]` | a diagonal band of light | `ART`, running bottom-right to top-left | the entire card, running bottom-left to top-right; Korean: same direction, `ART` only | `bulba_VivillonContinentalXY17.jpg`, `bulba_VivillonElegantCollectionX8.jpg` |
| Water Web | Sun & Moon (2017-02) to Cosmic Eclipse | "a wavy pattern similar to flowing water" | `ART` | `ART` + `BORDER` `[S8]` | `bulba_LittenSunMoon24.jpg` |
| Line | Sword & Shield (2020-02) through Crown Zenith (2023-01) | "thin vertical lines that refract light from the top to the bottom" | `ART`; "international releases retained their yellow borders" | `ART` + `BORDER` | `bulba_HisuianZoroarkLostOrigin76.jpg` (Japanese) |
| Mirage | Scarlet & Violet series (2023-03) on | like Sheen, "but refracts light horizontally rather than diagonally" | `ART` + `BORDER`: "Standard Holo cards also have Holofoil silver borders" | not stated separately | none; "difficult to see clearly in photographs" `[S7]` |
| Cracked Ice (also "Broken Glass", "Shards") | The exclusive version of the featured card in theme decks, Platinum series into Sword & Shield series; blister-pack promos | "irregular reflective shapes resembling pieces of cracked or shattered glass" | usually `ART`; on some cards everything but the picture | not stated | `bulba_EmboarBlackWhite19.jpg` |
| Crosshatch | "generally used only for cards awarded at Play! Pokémon events" | "intersecting diagonal lines that form a reflective grid" | often the background, as in a reverse holo | not stated | `bulba_TropiusPlasmaBlast5_CHH.jpg` (a photograph; carries a championship stamp, section 4) |
| Sequin | General Mills cereal promos, from August 2017 | "many small reflective geometric shapes" | `ART` | not stated | `bulba_Galarian_Ponyta_SWSH013_Sequin_holo.jpg` |
| Pixel or Confetti | McDonald's Collection sets; Celebrations Classic Collection (2021-10) | "small, blocky reflective shapes ... resembling pieces of confetti" | `ART` on the McDonald's card seen | not stated | `bulba_TepigMcDonaldsCollection3.jpg`, `tcg_cel25c-4_A.png` |
| Fireworks (30th) | The 30 Pikachu rare cards of 30th Celebration (2026-09) `[S9r]` | "fireworks-style holofoil pattern" | `ART` + `BORDER` ("across the card's artwork and border") | same subset numbers in every language `[S9r]` | `tcg_me55-23.png` |

What the pattern encodes: the era of printing, and for the last five rows the channel the card came through
(theme deck, organised-play event, cereal box, restaurant promotion, anniversary subset) `[inference]` from the
"used for" column.

Seen on flat scans: starlight, cosmos, cracked ice, sequin and pixel are visible as shapes; tinsel, sheen, water
web, line and mirage barely register `[scan: crops/sheet_holo_patterns_1.png, crops/sheet_holo_patterns_2.png]`.

### 2.2 Reverse holofoil: the parallel of the ordinary card

Definition `[S7]`: "In contrast to a regular Holofoil card where the effect is applied to the picture, a Reverse
Holofoil usually has the effect applied to the entire card apart from the picture, or the picture uses an
alternative holo pattern, in addition to possible background patterns." A reverse holo "is usually available for
every card in a set, excluding Ultra Rare and Secret Rare cards, and any full-art cards". One per booster pack
since Legendary Collection, two since Scarlet & Violet. It was introduced to replace 1st Edition (section 4, [rarity-and-marks.md](rarity-and-marks.md)), on
the model of another game's premium cards, "a Reverse Holographic card for every single card in the set" `[S7]`.
The Japanese, Korean and Chinese equivalent is called "Mirror Holofoil" `[S11c]`.

What it encodes: nothing about the card's own rarity. It says "this is the parallel print of this card". Its
pattern says which set or era.

| Sets | Pattern | Zones | Extra marks on the reverse print | Scan |
|---|---|---|---|---|
| Legendary Collection | "fireworks" | `BODY` (everything except the art) | none | `bulba_OnixLegendaryCollection84Reverse.jpg` |
| Expedition to EX Team Magma vs Team Aqua | flat holographic finish | `BODY` + `BORDER` ("every aspect of the card aside from its art") | In Aquapolis and Skyridge the holo rares were numbered apart (e.g. H12) and got no reverse | `bulba_FeraligatrExpedition12.jpg` |
| EX Hidden Legends | an array of energy symbols behind the creature | `ART-BG` | on Rares, "an additional foil stamp matching the Pokémon's type appears as a faint foil symbol in the attack box" | `bulba_ExploudEXHiddenLegends6.jpg` |
| EX FireRed & LeafGreen | energy symbols | `ART-BG` | on Rares, a faint foil Poké Ball in the attack box | `bulba_PidgeotEXFireRedLeafGreen10.jpg` |
| EX Team Rocket Returns | as above | `ART-BG` | set logo in the bottom-right corner of the art; on Rares gold holofoil over the HP and the name, and a silver rarity symbol ("continued off and on until the start of the Diamond and Pearl era") | `bulba_DarkTyranitarEXTeamRocketReturns19.jpg` (logo stamp measured x 41, y 35, w 16, h 6) |
| EX Deoxys | "pinwheel" | `ART` | set logo bottom-right of the art | `bulba_AltariaEXDeoxys1.jpg` |
| EX Emerald | Poké Ball and stars | `ART` | set logo | `bulba_KyogreEXEmerald6.jpg` |
| EX Unseen Forces | a 3D Poké Ball pattern | `ART` | set logo | `bulba_MeganiumEXUnseenForces9.jpg` |
| EX Delta Species to EX Power Keepers | plain holo | `ART-BG` (in EX Dragon Frontiers the `FIGURE` instead, "similar to Shining cards") | set logo stamped bottom-right of the art; reverse prints of holo rares may add gold foil text and, in some sets, a holo gold border | `bulba_MarowakEXDeltaSpecies10.jpg`, `bulba_OmastarEXLegendMaker23.jpg` |
| Diamond & Pearl to Black & White | plain holo | `BODY` ("the background of the card") | none | `bulba_HippowdonDiamondPearl29.jpg` |
| Emerging Powers to Steam Siege | the card's type symbol repeated (a ball for Trainers) | `BODY` | dual-type cards split the two designs | `bulba_InfernapeSteamSiege20RH.jpg` |
| Plasma Storm, Freeze, Blast (Team Plasma cards); Double Crisis; Evolutions | plain holo | `BODY` | none | none |
| Primal Clash, Roaring Skies, Ancient Origins (Ancient Trait cards) | plain holo | the name area and the bottom quarter only | none | none |
| Sun & Moon to Cosmic Eclipse | one large type symbol on the left | `BODY` | none | `bulba_CaterpieUnbrokenBonds2.jpg` |
| Sword & Shield to Crown Zenith | "tile" design, a type symbol in each tile | `BODY` | none | `bulba_ZarudeCrownZenith16-ParallelReverse-Holo.jpg` |
| Scarlet & Violet to Black Bolt & White Flare | a more intricate tile design with symbols of different sizes; Ancient and Future cards plain | `BODY` | "The set symbol is black-on-white, as opposed to white-on-black on non-Reverse Holo cards" | none |
| Mega Evolution on | plain holo background | `BODY` | not stated | none |
| Gem Pack 1 (Asia) | "pinwheel" or "prismatic" over the whole card; a "glitter" pattern of small five-pointed stars | `FULL` | not stated | none |

**Ball patterns.** A second and third parallel tier, layered on the reverse holo:

- Japanese, Korean and Traditional Chinese 151: common, uncommon and rare cards "have Mirror Holofoil variants
  featuring a Poké Ball pattern; or, rarely, a Master Ball pattern" `[S11c]`.
- Prismatic Evolutions (2025-01) and Black Bolt & White Flare (2025-07): "two parallel Holofoil variants ...
  featuring a Poké Ball or a Master Ball etched in the background, alongside the regular parallel holofoil
  variant. Pokémon cards of common, uncommon, and rare rarity are available in all three variants"; Trainer cards
  (and Special Energy in the 2025-07 set) of common and uncommon rarity come only in the regular and Poké Ball
  variants `[S11d]`.
- Zones `BODY`; bound to the set. What it encodes: the parallel tier (regular, then Poké Ball, then Master Ball
  as the scarcest) `[inference]` from "rarely". No scan obtained.

### 2.3 Finish classes: zones, binding, and what earns each one

"Trigger" is the fact about the card that earns the finish. "JP" is the Japanese rarity code for the same class.
A date written year-month is the set's release date in the card database `[S13]`; a bare year is `[memory]`.

| # | Finish | First seen | Foil zones | Bound to | Trigger: what earns it | Mark that goes with it | Evidence |
|---|---|---|---|---|---|---|---|
| 1 | Non-holo | 1999 | none | n/a | Common, Uncommon, and (until 2023 internationally) most Rares. From Scarlet & Violet a Rare pulled from a pack is always holo; non-holo Rares survive in decks and Build & Battle boxes | circle, diamond, star | `[S7]`; `tcg_base1-58.png`, `tcg_sv1-1.png` |
| 2 | Holo rare (picture holo) | 1999 | `ART`; plus `BORDER` in Japan from 2010s sets and everywhere from 2023 (2.1) | stock (pattern) + frame (window) | A rarer print slot than the plain Rare. The printed symbol is the same star: a separate "Rare Holo" symbol exists only in set guidebooks. Wizards printed non-holo twins, under their own numbers, of cards that were holo-only in Japan | star | `[S7]`; `tcg_base1-4.png` |
| 3 | Reverse holo | 2002 | 2.2 | frame, per set | Parallel of every Common, Uncommon, Rare | era-dependent (2.2) | `[S7]` |
| 4 | Ball-pattern parallel | 2023 Japan; 2025 international | `BODY` | frame, per set | Scarcer parallel tier of Common, Uncommon, Rare | none known | `[S11c][S11d]` |
| 5 | Shining | Neo Revelation (2001 `[memory]`), Neo Destiny (2002-02) | `FIGURE`: "a reflective foil treatment on the Pokémon itself" | art | Secret card of a differently coloured creature; one per deck | number above the total (65/64, 107/105); in Neo Destiny a three-star "Shining Holo" symbol | `[S9g]`; `tcg_neo3-65.png`, `tcg_neo4-107.png` |
| 6 | Crystal | Aquapolis, Skyridge (2003-05) | `ART`, cosmos | stock | Secret rare | number above the total (146/144) | `[S8]`; `tcg_ecard3-146.png` |
| 7 | Pokémon-ex (lower-case; 2003 to 2007 `[memory]`) | EX Ruby & Sapphire | `ART` + `BORDER`, cosmos | stock + frame | The card belongs to a stronger class (gives two prizes) | "ex" in the name; star | `[S8]`; `tcg_ex7-96.png` |
| 8 | Pokémon Star | EX Team Rocket Returns (2004-11) | "Golden tinges and holographic shadows"; the creature extends outside the art border | art | Differently coloured creature; one per deck; rarity "Rare Holo ☆" | gold star as the rarity symbol, seen at x 56, y 85 | `[S8]`; `tcg_ex7-107.png` |
| 9 | LV.X | Diamond & Pearl (2007-05) | `BORDER` holo; the art "pops out of the frame" | frame + art | "Level-Up" class; rarity "Rare Holo LV.X" | star | `[S8]`; `tcg_dp1-120.png` |
| 10 | Prime | HeartGold & SoulSilver (2010-02) | the name and the art | frame | Stronger class without a name change; rarity "Rare Prime" | star | `[S8]`; `tcg_hgss1-105.png` |
| 11 | LEGEND | HeartGold & SoulSilver (2010-02) | `FULL`: "The entire card is holofoil"; one card holds half of a two-card picture | art | Two-card legendary; rarity "Rare Holo LEGEND" | not measured | `[S8]`; `tcg_hgss1-111.png` |
| 12 | Full Art | Black & White (2011-04) | `FULL` | art | A second print of a chase card with the art over the whole face. International: numbered at the end of the set, inside the total (114/114). Japan: a secret card (SR) | star | `[S9a][S9h]`; `tcg_bw1-114.png` |
| 13 | Textured (etched) Full Art | Next Destinies (2012-02) | `FULL`, with a texture drawn per card: "a special embossed etching treatment" on the English releases of most Full Art Pokémon-EX and all Full Art Pokémon-GX and Pokémon V | art | As 12 | star; from 2023 two silver stars (row 21) | `[S9h][S1][S2]`; `tcg_bw4-94.png`, `tcg_sm1-138.png`, `tcg_swsh1-187.png` |
| 14 | Gold secret card | Dark Explorers (2012-05) | First form: gold border and name box, holo picture, a ball design printed under the text. From Sun & Moon the art covers the full card. Legendary Treasures added two all-gold Full Arts | frame (gold) + art | Secret card: number above the total (111/108, 114/113, 158/149, 211/202) | star; from 2023 three gold stars (row 22) | `[S8]`; `tcg_bw5-111.png`, `tcg_bw11-114.png`, `tcg_sm1-158.png`, `tcg_swsh1-211.png` |
| 15 | Rainbow rare | Sun & Moon (2017-02) to Silver Tempest | `FULL`: "the same art as their Full Art variants, but all have a rainbow holographic color instead of the actual color" | art | Secret in every region (150/149, 203/202). JP: HR | star | `[S8]`; `tcg_sm1-150.png`, `tcg_swsh1-203.png` |
| 16 | BREAK | BREAKthrough (2015-11) | gold creature on a "squared holofoil pattern in the background"; the card is read sideways | art | BREAK Evolution class; rarity "Rare BREAK" | star | `[S8][S9i]`; `tcg_xy8-12.png` |
| 17 | Prism Star | Ultra Prism (2018-02) | "rainbow tinges" on parts of the design; black border | frame | One copy per deck; rarity "Rare Prism Star" | the prism-star symbol beside the name and large behind the text | `[S8][S9j]`; `tcg_sm5-58.png` |
| 18 | Shiny subset | Hidden Fates (2019-08), Shining Fates (2021-02), Paldean Fates (2024-01) | "a variant of holographic cards"; the foil extent is `[unknown]` from a flat scan. Seen: the ordinary frame with a white picture field strewn with star shapes; the chase cards are Full Art on white | art | Differently coloured creature. Its own numbering (SV1/SV94, SV001/SV122) until 2024, then numbers above the total (092/091). JP: S and SSR, "limited to ... select High Class expansion sets" | 2019 and 2021: a star after the subset number (seen); from 2024 one hollow gold star (Shiny Rare) or two (Shiny Ultra Rare) | `[S9c][S9d]`; `tcg_sma-SV1.png`, `tcg_swsh45sv-SV001.png`, `tcg_sv4pt5-92.png`, `tcg_sv4pt5-212.png` |
| 19 | Amazing | Vivid Voltage (2020) | a multi-coloured swirl behind the creature that "goes beyond the frame": seen running over the name bar and the left of the body | art + frame | Legendary or Mythical creature; its own rarity. JP: A | a multi-coloured burst with "A" in place of the star, seen x 17, y 83, w 2, h 3 | `[S9e]`; `tcg_swsh4-50.png` |
| 20 | Radiant | Astral Radiance (2022) to Crown Zenith (2023-01) | "an exclusive foiling style" / "a special holofoil layer"; zones `[unknown]` from a flat scan | frame | Differently coloured creature; one Radiant card per deck. JP: K `[memory]` | "Radiant" as a name prefix; a white star | `[S8][S9f]`; `tcg_swsh10-46.png` |
| 21 | Ultra rare (2023 meaning) | Scarlet & Violet (2023-03) | `FULL` | art | Full Art print of a Pokémon ex or a Supporter; from Mega Evolution any card type. Secret. JP: SR | two silver stars | `[S9a]`; `tcg_sv1-223.png` |
| 22 | Hyper rare | Scarlet & Violet (2023-03) | `FULL`, "gilded cards with gold backgrounds", with "an additional layer of glitter foil" | frame (gold) + art | Gold reprint of a chase card or of a staple Trainer or Energy; not Supporters. Secret. JP: UR | three gold stars | `[S9b]`; `tcg_sv1-253.png` |
| 23 | Illustration rare | Scarlet & Violet (2023-03) | `FULL`: "holographic reprints ... with alternate artwork" | art | A Common, Uncommon or Rare from the same set redrawn in its habitat; not a Pokémon ex. Secret. JP: AR | one gold star | `[S9k]`; `tcg_sv1-199.png`, `tcg_zsv10pt5-87.png`, `tcg_me55-129.png` |
| 24 | Special illustration rare | Scarlet & Violet (2023-03) | `FULL`, "an additional layer of glitter foil" | art | Alternate art of a chase card (ex, Supporter). Secret. JP: SAR | two gold stars | `[S9l]`; `tcg_sv1-243.png`, `tcg_me55-147.png` |
| 25 | Double rare | Scarlet & Violet (2023-03) | holo; zones not stated | frame | The regular print of a Pokémon ex. Not secret. JP: RR | two black stars | `[S8]`; `tcg_sv1-19.png`, `tcg_me2pt5-3.png` |
| 26 | ACE SPEC | Boundaries Crossed (2012-11); returned in Temporal Forces (2024) | not stated | frame | One ACE SPEC card per deck. 2012: "grey designs with red and blue accents", rarity "Rare ACE". 2024: magenta with blue, rarity "ACE SPEC Rare", may replace the first reverse holo. JP: ACE | 2012 a star; 2024 a pink star | `[S8][S9m]`; `tcg_bw7-137.png`, `tcg_sv5-153.png` |
| 27 | Trainer Gallery, Galarian Gallery | Brilliant Stars (2022-02) to Crown Zenith (2023-01) | `FULL` | art | A subset of creature-with-trainer art, numbered apart (TG01/TG30, GG01/GG70). JP: CHR, CSR `[memory]` | a white star | `[S13]`; `tcg_swsh9tg-TG01.png`, `tcg_swsh9tg-TG29.png`, `tcg_swsh12pt5gg-GG35.png` |
| 28 | Black White rare | Black Bolt & White Flare (2025-07) | `FULL`; "the entire print being one color": art, symbols, text and border in black and white | art | One per half-set so far (172/086). Secret. JP: BWR | two stars, one filled and one hollow | `[S9n]`; `tcg_zsv10pt5-172.png` |
| 29 | Mega hyper rare | Mega Evolution (2025) | `FULL`, "gold-etched cards with gold backgrounds" | art | Alternate art of a Mega Evolution Pokémon ex. Secret. JP: MUR | one four-pointed gold star with a dark border, seen x 17, y 83, w 2, h 2; the footer boxes print gold-brown | `[S9o]`; `tcg_me2pt5-294.png` |
| 30 | Mega attack rare | Japan: MEGA Dream ex (2025). English: promos, then Ascended Heroes (2026-01) | `FULL`; "the Pokémon itself is rendered in etched foil ... while the attack name is rendered in glossy foil with a pattern over the letters" | art | Mega Evolution Pokémon ex drawn in a pop-art style with its attack name in the other language across the art. Secret. JP: MA | one pink and one green star | `[S9p]`; `tcg_me2pt5-265.png` |
| 31 | Futuristic rare | 30th Celebration (2026-09) | `FULL`; the creature "appearing to have a metallic texture", "in holographic colors", among ten energy symbols with a ball in the background | art | A Pokémon ex of the anniversary set (157/128, 158/128) or a promo. Secret. JP: FUR | one larger star in the card's own colour (purple on 157, teal on 158), seen x 18, y 83, w 2, h 2; the set-code box and number tinted to match; the 30th logo "in holographic colors" | `[S9q]`; `tcg_me55-157.png`, `tcg_me55-158.png` |
| 32 | Pikachu rare | 30th Celebration (2026-09) | `ART` + `BORDER` fireworks; "A large holofoil 30th Anniversary logo also appears behind the card text" | frame | One of 30 Pikachu cards (023/128 to 052/128), one per pack `[S10]` | a yellow pill with a black head silhouette and the subset number "01/30", seen x 18, y 83, w 8, h 2 | `[S9r]`; `tcg_me55-23.png` |
| 33 | RGB rare | 30th Celebration (2026-09) | `FULL`; three saturated colours only: one for the background, one for the subject, one for the frame and text | art | Three secret cards "numbered" R, G or B out of RGB; the only cards of the set without the anniversary logo; not acknowledged in official material | "R/RGB" then a three-colour symbol, seen x 12, y 83, w 8, h 2 | `[S9s]`; `tcg_me55-R.png` |
| 34 | Classic Collection | Celebrations (2021-10): 25 cards. 30th Celebration (2026-09): 30 cards | "a textured confetti holofoil pattern"; in the Mega Evolution series "a golden card border" | frame | Reprint of a historic card. Keeps the original set symbol, rarity symbol and number. The Classic Collection symbol itself "does not appear on the cards" | the year's anniversary logo (section 4); gold border in 2026, the original yellow in 2021 | `[S10c]`; `tcg_cel25c-4_A.png`, `tcg_me55c-4.png`, `tcg_me55c-203.png` |

Notes on the table:

- Rows 12 to 15 and 21 to 24 are the same physical recipe (holo stock, selective mask, full-card art, per-card
  texture) `[inference]` from `[S1][S2][S9h]`; what changes is the ink (natural, rainbow, gold) and the mark.
- From Scarlet & Violet "all cards with any rarity other than Common, Uncommon, Rare, Double Rare, and ACE SPEC
  Rare are secret cards" `[S11a]`: the finish, the star colour and a number above the set total always arrive
  together.
- In the 30th Celebration set "Every single card included in this set, including Basic Energy cards, is
  Holofoil, and almost all of them feature the Pokémon 30th Anniversary logo"; a pack holds 5 cards, one of them a
  Pikachu rare, plus a Basic Energy `[S10]`. The same set list also records retailer-exclusive prints of ordinary
  cards with their own stamp or their own holo pattern `[S10]`: the channel is encoded as a mark.
- Counts by rarity in that set, from the card database `[S13]`: 128 numbered cards and 161 in total; Pikachu rare 30;
  Illustration rare 18 (129 to 146); Special illustration rare 10 (147 to 156); Futuristic rare 2 (157, 158);
  three RGB cards filed under letters. The companion Classic Collection has 30 cards and keeps each original
  rarity `[S13]`.

---
