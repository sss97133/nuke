# Reference, 1996 to 2011: how the measurements were made

Fifteen years of frames, from the first Japanese print of 1996 to Call of Legends in 2011, measured zone by zone. This page says how each
fact is known, how pixels were turned into millimetres and how far a box can be off.

The sheets hold frame and zone anatomy only. Finishes and rarity marks are in [../finishes.md](../finishes.md) and
[../rarity-and-marks.md](../rarity-and-marks.md), 2011 onward in [../modern-2011-2026/README.md](../modern-2011-2026/README.md), the anniversary set in
[../anniversary-set.md](../anniversary-set.md). 271 card images were studied; none is reproduced. No rule text or flavour text is quoted beyond the few words
needed to name a zone.

| Sheet | Holds |
|---|---|
| [1996-first-print.md](1996-first-print.md) | section 1: the Japanese first print |
| [1999-wizards-classic.md](1999-wizards-classic.md) | sections 2 to 4: the 1999 frame, the villain cards, the owner cards |
| [2000-neo.md](2000-neo.md) | section 5: Neo |
| [2002-e-card.md](2002-e-card.md) | section 6: e-Card, with the machine strips |
| [2003-ex.md](2003-ex.md) | section 7: the EX series |
| [2007-diamond-pearl-platinum.md](2007-diamond-pearl-platinum.md) | section 8: Diamond & Pearl, Platinum, LV.X |
| [2010-heartgold-soulsilver.md](2010-heartgold-soulsilver.md) | section 9: HeartGold & SoulSilver, Prime, LEGEND |
| [stamps-and-back.md](stamps-and-back.md) | sections 10 and 11: stamps, the card back |
| [zone-inventory.md](zone-inventory.md) | sections 12 to 14: every zone once, what never moved, conventions |
| [triggers.md](triggers.md) | section 15: what triggers a zone |
| [not-covered.md](not-covered.md) | sections 16 and 17: gaps, open points, sources |

## 0. How to read this sheet

### 0.1 Labels on every fact

| Tag | Meaning |
|---|---|
| **[M file]** | Measured with a script on the named scan file (`<set>-<number>_<name>.png`; the scans are not in the repository). |
| **[S file]** | Seen in the named scan (looked at with a calibrated grid over it); position read to about 1 mm. |
| **[R url]** | Read in a source at that URL. |
| **[mem]** | From memory, not checked against a scan or a source in the study. |
| **[U]** | Unknown. Not established here. |

A table headed "measured on X" means every box in it is [M X] or [S X] unless the row carries another tag.

### 0.2 Box notation

Boxes are `x, y, w x h` in millimetres on the 63 x 88 mm card, x and y from the card's top-left corner. A range written `x 6.4..56.5` is the left and right edge. Boxes are good to about 1 mm (see 0.4).

### 0.3 Layer kinds

`stock` (the cut card and its corner), `border` (the outer printed margin), `frame plate` (the coloured or metallic field inside the border, and panels on it), `art window` (the picture and its bevel), `foil` (a zone whose identity is a reflective layer), `text`, `icon` (symbol glyphs: type, energy cost, set symbol, rarity), `stamp` (a mark added to a print run: edition, promo, event).

### 0.4 Scan classes and the calibration that turns pixels into millimetres

This is the finding the rest depends on. The scans served at `images.pokemontcg.io/<set>/<number>_hires.png` are of four kinds:

| Class | Size (px) | What it is | Conversion used |
|---|---|---|---|
| Trimmed scan | 600 x 825 | A physical scan with the outer ~1.2 mm (sides) and ~1.4 mm (top, bottom) cut off, then resized. Covers most Wizards-era, e-Card, EX, Diamond & Pearl and Platinum cards. | 9.89 px/mm in x, 9.68 px/mm in y; card centre (31.5, 44) placed on the centre of the printed frame found in the scan, or on the scan centre where no frame edge is detectable. Visible window is about 60.7 x 85.2 mm. |
| Small trimmed scan | 400 x 550 | Same, lower resolution (ex1, ex2, ex4). | Same scale x 2/3. |
| Tall trimmed scan | 600 x 835 | ex5, ex7. | 10.02 and 9.82 px/mm. |
| Full-card render | 734 x 1024, RGBA, rounded corners | Publisher-style render of the whole card (all HeartGold & SoulSilver era files, plus ex3-100 and ex6-114). | x = px x 63/734, y = px x 88/1024. True millimetres. |

How the trimmed-scan scale was found [M]:

- Four true full-card photographs of Base Set Unlimited cards (TCGplayer stock images, rounded physical corners on white: `alt-tcgplayer_42382_charizard.jpg`, `alt-tcgplayer_base1-58_pikachu.jpg`, `alt-tcgplayer_base1-88_professor-oak.jpg`, `alt-tcgplayer_base1-96_double-colorless-energy.jpg`) give the physical yellow border as 3.0 to 3.7 mm left and right (mean 3.2) and 3.2 to 4.2 mm top and bottom (mean 3.6), and the printed inner frame as 56.6 x 80.5 to 80.7 mm. Cut registration alone moves the border by up to 1 mm from card to card.
- The same frame in the trimmed pokemontcg.io scans is 557 to 564 x 781 to 789 px, which gives 9.9 and 9.7 px/mm.
- Full renders (`hgss1-78_pikachu.png`, `ex3-100_charizard-secret.png`) and a render-style Diamond & Pearl image (`alt-tcgplayer_dp1-5_infernape.jpg`) give a 2.4 to 2.8 mm border and a 58.0 x 83.0 mm inner frame for 2003 to 2011 cards. The trimmed scans of those cards show that frame at 575 x 797 to 801 px: the same 9.9 and 9.65 px/mm. One scale therefore fits every era, and the Wizards-era border really is thicker than the later one.
- Corner radius: the renders start their corner arc 2.3 to 2.4 mm in from the corner along the first pixel row, which corresponds to a radius of about 3 mm; the physical Base Set photo gives 3.07 mm [M `alt-tcgplayer_42382_charizard.jpg`].

Accuracy to carry with every box:

- Full renders: about 0.2 mm.
- Trimmed scans: scale error under 1 percent, centring error up to about 0.5 mm in x and 0.7 mm in y. On e-Card scans (asymmetric border) and on holo-bordered cards the frame edge cannot be found automatically and the scan centre is used; treat those as +/- 1 mm.
- Japanese 1996 scans come from Pokellector, which masks every image to the same rounded rectangle; how much was trimmed first is [U]. Their boxes are normalised to the mask and are good to about 1.5 mm.
- How each box was taken. Text and icon boxes are ink boxes from a blob tool (threshold on dark ink, then the bounding box) and repeat to about 0.2 mm inside one scan. Frame and picture edges come from edge profiles and from zooms under a labelled 1 mm grid. A box written with "about" was read by eye from a grid and can be off by up to 1 mm. A first pass read several boxes from zooms whose origin was the scan edge, not the card edge. Re-measured afterwards with the blob tool or a labelled zoom: the header, art window and footer of the principal Pokémon scan of every family in sections 2 to 9, the Trainer art window of every family, the edition-stamp and set-symbol slots of families 2 to 5, the Trainer and Energy headers and footers of families 6 and 7, and every box in sections 8 and 9. The other Trainer, Energy and special-frame rows of sections 3 to 7 keep their first-pass values: treat those as good to about 1 mm. The 1996 boxes (section 1) were read from a grid on a masked image and are good to about 1.5 mm.
- All Base Set files on pokemontcg.io (`base1-*`) are 1st Edition prints with the shadowless frame [S `base1-4_charizard.png`, `base1-58_pikachu.png`]. The Unlimited frame was measured on the TCGplayer photos.

### 0.5 Families covered and the scan each sheet rests on

| # | Family | Years (English release) | Principal scan |
|---|---|---|---|
| 1 | Japanese first print (Expansion Pack) | 1996 | `alt-pokellector_jp-exp-21_charizard.png` |
| 2 | Wizards classic: Base Set (shadowless and Unlimited), Jungle, Fossil, Base Set 2, Legendary Collection | 1999 to 2002 | `base1-58_pikachu.png`, `base1-4_charizard.png` |
| 3 | Team Rocket (Dark Pokémon) | 2000 | `base5-4_dark-charizard.png` |
| 4 | Gym Heroes, Gym Challenge (owner's Pokémon) | 2000 | `gym2-2_blaines-charizard.png` |
| 5 | Neo Genesis to Neo Destiny (Baby, Dark, Light, Shining, Darkness and Metal types) | 2000 to 2002 | `neo1-9_lugia.png` |
| 6 | e-Card: Expedition, Aquapolis, Skyridge (dot-code strips, Crystal) | 2002 to 2003 | `ecard1-124_pikachu.png`, `ecard1-6_charizard-holo.png` |
| 7 | EX series (ex, star, delta species, dual type, owner's Pokémon) | 2003 to 2007 | `ex8-48_starmie.png`, `ex3-100_charizard-secret.png` |
| 8 | Diamond & Pearl and Platinum (LV.X, SP) | 2007 to 2009 | `dp1-76_chimchar.png`, `dp1-5_infernape.png` |
| 9 | HeartGold & SoulSilver and Call of Legends (Prime, LEGEND halves) | 2010 to 2011 | `hgss1-78_pikachu.png`, `hgss1-14_ampharos.png` |

Set release dates are from the pokemontcg.io set list [R https://api.pokemontcg.io/v2/sets]: Base 1999-01-09, Jungle 1999-06-16, Fossil 1999-10-10, Base Set 2 2000-02-24, Team Rocket 2000-04-24, Gym Heroes 2000-08-14, Gym Challenge 2000-10-16, Neo Genesis 2000-12-16, Neo Destiny 2002-02-28, Legendary Collection 2002-05-24, Expedition 2002-09-15, Skyridge 2003-05-12, EX Ruby & Sapphire 2003-07-01, EX Power Keepers 2007-02-02, Diamond & Pearl 2007-05-01, Platinum 2009-02-11, HeartGold & SoulSilver 2010-02-10, Call of Legends 2011-02-09.

---
