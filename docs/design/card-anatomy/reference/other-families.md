# Reference: other card families

Card families outside Pokémon carry the same few jobs on the face and solve them differently: Score's Dragon Ball Z
cards print a power ladder of eleven cells, Yu-Gi-Oh! shows rarity only by where the foil sits, and on Topps Chrome and
Panini Prizm the parallel lives in the border and frame field. Look up here, family by family, the measured zone boxes,
the kinds of card, the rarity marks, the set names and numbers, and the treatments one subject can appear in. What the
families share, and what belongs to only one of them, is in [genre-invariants.md](genre-invariants.md), sections 7 to 11.

Read: 2026-12-31 (UTC), from card images, public web pages, public card APIs and official card lists, and the repository.
The study records no time of day and no commit for its repository lines.

This is a structural study only: which zones exist, where they sit, what each encodes, how layers stack, what finish
marks what. No rule text, flavour text or logo artwork is reproduced.

## 0. How to read this file

**Provenance tags.** Every fact carries one:

| Tag | Meaning |
|---|---|
| `[scan X]` | Seen or measured on scan file X, one of the study's card images, which are not in the repository |
| `[src URL]` | Read in that page on 2026-12-31 |
| `[api ...]` | Rows read from a public card API or an official card list on 2026-12-31 |
| `[code file:line]` | Read in the repository |
| `[memory]` | From memory, not checked today |
| `[judgment]` | An inference from the facts beside it |

**Boxes.** `x, y, w, h` in millimetres on a 63 x 88 mm card, origin at the top-left corner. Each scan was scaled to
630 x 880 px and read against a 5 mm grid, so a box is good to about 1 mm on the scan it names. Three limits:
- Yu-Gi-Oh! cards are smaller than 63 x 88 (59 x 86 mm `[memory]`) and sports cards slightly larger (63.5 x 88.9 mm
  `[memory]`). Their boxes are on the card stretched to 63 x 88, so read them as proportions of the face.
- The Score Dragon Ball Z scans are 400 x 550 px (aspect 0.727 against 0.716). Allow 1.5 mm.
- Bandai's and the sports images are publisher renders, not photographs of printed cards: foil, embossing and stamps do
  not show in them.

**Scans.** 118 files. They, the manifests that hold the source URL of each file, and the grid overlays the boxes were
measured on are the study's card images and working files, which are not in the repository. A scan is named here by its
file name only, and any `crops/...` file named below is one of those working files.
Not every downloaded file was opened: a fact tagged `[scan X]` was seen on X, and the Fusion World energy marker and
the lower-resolution Magic files were downloaded and not looked at. The fourteen Yu-Gi-Oh! prints of section 4.4 were
compared side by side.

**The Pokémon side of each comparison is `[memory]`** and must be replaced by what the Pokémon sheets in `reference/`
measured. No Pokémon card was measured in this study.

**What the product already borrows** (so the reader can place the sports sheet):
- The foil is built as a print run: `set` = era pattern, `ink` = make colour, `cut` = model hash, `parallel` = scarcity
  tier `[code supabase/migrations/20261202150000_card_foil_rules.sql:3-11]`.
- Parallel names by tier, seven rows in the migration: Base (unrated, common), Refractor (10,000 to 99,999 built), Ink refractor (1,000 to 9,999),
  Gold (100 to 999), Superfractor (under 100 built, gold spiral), 1 of 1 (one built, etched gold)
  `[code supabase/migrations/20261202150000_card_foil_rules.sql:157-163]`. The live table holds an eighth row, `plain` / None,
  for a card that earned no dress ([card_foil_parallels.json](../backend/live/rows/card_foil_parallels.json)).
- Era patterns include X-Fractor (1996 to 2009, "the X-Fractor cross-hatch grid of 1997") and Speckle (2010 on), both
  citing the Refractor card article `[code supabase/migrations/20261202150000_card_foil_rules.sql:103-108]`.
- "Price never enters it" `[code apps/nuke-capture-ios/Sources/NukeCapture/CardFoil.swift:12-13]`. That is the renderer's
  comment. The live function does otherwise: for a car with a current score the parallel follows its dress, and dress points
  include price ([foil.md](../backend/foil.md)).

---

## 1. Dragon Ball Z, Score Entertainment (2000 to 2006)

Scans: `Z1` = `dbz_saiyan_158_goku-lv1.jpg` (personality), `Z2` = `dbz_saiyan_001_orange-standing-fist-punch.jpg`
(combat card), `Z3` = `dbz_saiyan_247_gokus-truce-ultra-rare.jpg`, `Z4` = `dbz_saiyan_179_goku-lv1-hightech.jpg`,
`Z5` = `dbz_saiyan_187_earth-dragon-ball-7.jpg`, `Z6` = `dbz_promo_P1_goku-lv4-silver.jpg`, later frames
`dbz_trunks_starter_161.jpg`, `dbz_buu_starter_1543.jpg`, `dbz_cell_ur_1571.jpg`, `dbz_kidbuu_ur_1248.jpg`,
`dbgt_baby_266_goku-lv1.jpg`, `dbgt_baby_187_black-science-mastery.jpg`,
`dbztcg2005_arrival_122_goku-battle-ready-lv1.jpg`, `dbztcg2005_arrival_001_black-arrogant-block.jpg`.
Art is anime screen capture, not commissioned illustration `[src https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game]`.

### 1.1 Personality card zones (measured on Z1)

| Zone | Box (mm) | Encodes |
|---|---|---|
| Level tab | 4.5, 4.5, 6.5, 5 | The character's level, 1 to 5. A main personality is a stack of level cards of one character, lowest on top `[src https://rulespal.com/dragon-ball-z-ccg/rulebook]` |
| Name | 13.5, 5.5, 12.5, 3.5 | Character name |
| Rarity icon | 50.5, 5, 4.5, 5 | A dragon ball; the number of stars drawn in it is the rarity (see 1.4) |
| Card number | 56, 6.5, 4, 2 | Index in the set, plain digits, no set size |
| Art window | 5, 11.5, 40, 45.5 | Screen capture; 33% of the face |
| Power-stage ladder | 47, 11, 13, 65 | Eleven stacked cells, about 6 mm pitch, highest value at the top and zero at the bottom. The printed scale is the stat: play marks the current cell. 15% of the face |
| Power-up rating tab | 4, 61, 6, 10 | One digit: how many stages the character regains |
| Power text box | 10.5, 57.5, 35.5, 17 | The card's named power; 11% of the face |
| Head shot | 8.5, 75.5, 6.5, 8.5 | Portrait of the speaker of the quote |
| Quote box | 17.5, 78.5, 33.5, 7 | One line of dialogue (flavour) |
| Series glyph and counter | 4, 83, 12.5, 3.5 | A kanji or saga symbol and "n of m" (see 1.5) |
| Maker logo | 51.5, 80.5, 8.5, 4 | Manufacturer |
| Legal line | 5, 86.5, 54, 1.5 | Licensor, year, maker; the game's URL sits just above it |
| First-print mark | 59.5, 85.5, 3, 2.5 | A kanji in the bottom-right corner on cards from the Limited run (see 1.6) |
| Background colour | whole face | Hero is blue, villain is red `[src https://rulespal.com/dragon-ball-z-ccg/rulebook]`; blue on Z1, red on `dbz_trunks_starter_161.jpg` `[scan]` |

### 1.2 Combat and other non-personality cards (measured on Z2)

| Zone | Box (mm) | Encodes |
|---|---|---|
| Title | 3.5, 5.5, 39.5, 4 | Card title; the first word is often the fighting style ("Orange ...") |
| Rarity icon | 49.5, 5, 5, 5 | As above |
| Card number | 57.5, 6.5, 1.5, 2 | As above |
| Art window | 4.5, 10.5, 55.5, 35.5 | Landscape screen capture; 36% of the face |
| Card-type banner | 14.5, 45, 44.5, 5 | The kind of card in words: Physical Combat, Energy Combat, Combat, Non-Combat `[scan Z2, Z3, Z5]` |
| Power line | 11, 52.5, 41, 4 | The word POWER, then a sword glyph (attack) or a starburst (defence) `[scan Z2, Z3]`, meaning per `[src https://rulespal.com/dragon-ball-z-ccg/rulebook]` |
| Text box | 10, 50.5, 50.5, 26.5 | Effect text |
| Style kanji | 50, 69, 5, 6.5 | One kanji naming the martial-arts style: orange on Z2, green on Z3, blue on Z5 `[scan]` |
| Head shot, quote, counter, logo, legal, first-print mark | as 1.1, within 1 mm | As above |

### 1.3 Kinds of card

Personality (main personality or ally), Physical Combat, Energy Combat, Combat (later "Event Combat"), Non-Combat (later
Setups and Support), Drill, Dragon Ball (its own type from Buu Saga), Mastery (from Trunks Saga), Sensei (from World Games
Saga), Location or Battleground, Fusion personalities. Styles: Red, Blue, Orange, Black, Saiyan, Namekian, Freestyle, and
Majin `[src https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game]`.

### 1.4 Rarity

| Stars in the ball | Rarity | Seen on |
|---|---|---|
| 1 | Common | Z2 (card 1) |
| 2 | Promo | Z6 (P1) |
| 3 | Uncommon | `dbz_saiyan_157_eyes-of-the-dragon.jpg` |
| 4 | Fixed: starter-deck personalities | Z1 (158), Z4 (179) |
| 5 | Rare | Z5 (187), `dbz_saiyan_216_krillins-energy-disk.jpg` |
| 6 | Ultra Rare, always foil | Z3 (247) |
| 7 | Premium or "Uber" Rare | not seen |

Mapping `[src https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game]`; star counts confirmed on the scans
named, enlarged in `crops/dbz_rarity_icons.png`. Base sets carry 4 ultra rares and expansions 2 (GT: 8 and 4); a foil
came in about one booster in two or three; "Alt. Foil" tournament versions replace the number with UR 1 to 22; a
holographic stamp is on every rare and foil card (same Wikipedia page; the stamp from the rulebook transcription at
rulespal.com). The stamp and the foil could not be seen in these flat scans.

### 1.5 Sets, sagas and numbering

- A set is named after the story arc it adapts. Dragon Ball Z game, 11 sets: Saiyan, Frieza, Trunks, Androids, Cell,
  Cell Games, World Games, Babidi, Buu, Fusion, Kid Buu Saga. Dragon Ball GT: Baby, Super 17, Shadow Dragon Saga, Lost
  Episodes. The 2005 relaunch (Dragon Ball Z TCG): Arrival, Showdown, Transformation, Revelation. Subsets are named for
  films and themes (Movie 7, Broly, Cosmic Anthology, Capsule Corp Power Pack and others)
  `[src https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game]`.
- Numbering restarts at 1 in every saga, and the number carries the rarity by position: Saiyan Saga runs 1 to 250 as
  commons 1 to 60, uncommons 61 to 157, starter personalities 158 to 185 (179 to 185 are the "High Tech" foils), rares
  186 to 246, ultra rares 247 to 250. Promos take a letter prefix (P1), previews PR or C
  `[src http://retrodbzccgcom.fatcow.com/card-images/ , counted from its image file names; approximate]`.
- Size pattern from the same archive's file counts: sets sold with starter decks hold about 200 to 250 cards and 4 ultra
  rares, booster-only expansions about 125 and 2. Cell Saga is 200 cards (Wikipedia).
- A second counter runs beside the set number: "1 of 38" on Z1, "35 of 38" on Z3 (both Goku), "4 of 44" on Z2, "8 of 10"
  on Z5. Later sets print the name under it ("1 of 21 Frieza" on `dbz_trunks_starter_161.jpg`, "4 of 6 Gotenks" on
  `dbz_buu_starter_1543.jpg`, "55 of 60" on the GT card) `[scan]`. It numbers the cards that carry the same head-shot
  character within the set `[judgment]`: a per-subject index printed next to the per-set index.
- The glyph beside that counter changes with the saga: a turtle kanji in Saiyan Saga, a circled "C" in Trunks Saga, a
  Majin "M" in Buu and Kid Buu Saga `[scan Z1, dbz_trunks_starter_161.jpg, dbz_kidbuu_ur_1248.jpg]`. The rulebook
  transcription calls it the saga series symbol.

### 1.6 Print runs and treatments of one subject

- Limited and Unlimited runs: Limited cards carry a dragon symbol (a GT symbol in the GT game)
  `[src https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game]`; the corner kanji is on every Saiyan Saga scan
  looked at and a GT mark is in the same corner of `dbgt_baby_266_goku-lv1.jpg` `[scan]`. An Unlimited scan to set beside
  one was not found in this study.
- One character, many cards: levels 1 to 5 as separate cards. Cards 158, 159 and 160 are levels 1, 2 and 3 of one
  character and the ladder's top cell rises with the level: 1400, 7700, 12500, then 32000 on the level 4 promo
  `[scan Z1, dbz_saiyan_159_goku-lv2.jpg, dbz_saiyan_160_goku-lv3.jpg, Z6; crops/dbz_levels.png]`. Then: a
  "High Tech" version of the same level with other art and the frame dissolved into a full-card picture, the same
  zones kept in the same places (Z4, card 179 against card 158; the scan has the washed look of a foil card, which
  could not be confirmed); a promo at level 4 (Z6, P1), above the levels in the starter range, read here as three per
  character from the 21 numbers 158 to 178 `[judgment]`; then the same character again in each later saga under a new
  number.
- Frame eras: the same zone set was re-skinned at least four times. Saiyan Saga 2000 (Z1, Z2); later Z sagas, where
  starter personalities go full-art with the ladder overlaid (`dbz_buu_starter_1543.jpg`, copyright line 2003); the GT
  frame, which moves the rarity ball to the top-left, the level to the top-right and adds a vertical kind label on the left
  edge ("HERO PERSONALITY", "MASTERY") (`dbgt_baby_266`, `dbgt_baby_187`); the 2005 frame, which puts a name banner
  top-centre with a subtitle under the name, an icon column left of the text and a vertical kind label bottom-right
  (`dbztcg2005_arrival_122`, `_001`). The ladder stays on the right edge in all four `[scan]`.

### 1.7 Against Pokémon

- Has, Pokémon lacks `[memory for the Pokémon side]`: a printed stat scale (the ladder) instead of one number; a level
  tab that makes one character a stack of cards; the head shot and quote strip, which attributes the flavour line to a
  speaker; a per-subject counter beside the set number; the kind of card spelled in a banner under the art; number
  position carrying rarity.
- Shares: name at the top, art window in the upper half, number and rarity glyph at the top-right, a type glyph
  (style kanji against energy type), a first-print mark (Limited kanji against the 1st Edition stamp), a foil version of
  a card, a legal line at the bottom edge.

---

## 2. Dragon Ball Super Card Game (Masters, 2017 on) and Fusion World (2024 on)

Masters was released 28 July 2017, Fusion World 16 February 2024, as a separate, simpler game
`[src https://en.wikipedia.org/wiki/Dragon_Ball_Super_Card_Game]`. Scans are the official list images (260 x 363 px for
Masters, 600 x 838 for Fusion World, with a SAMPLE watermark): `S1` = `dbs_BT1-004.png` (Battle), `S2` = `dbs_BT1-001.png`
and `dbs_BT1-001_b.png` (Leader, two faces), `S3` = `dbs_BT1-024.png` (Extra), `S4` = `dbs_BT10-003.png` (Unison),
`F1` = `dbsfw_FB01-015.webp` (Fusion World Battle), `F2` = `dbsfw_FB01-001_f.webp` and `_b.webp` (Leader).

### 2.1 Masters Battle card zones (measured on S1)

| Zone | Box (mm) | Encodes |
|---|---|---|
| Art | 0, 0, 63, 88 | Full bleed; every other zone sits on it |
| Energy cost orb | 1, 1, 8, 10 | Total cost; small pips to its right (9, 2.5, 2.5, 6) give how much of it must be the card's colour |
| Name | 13, 2, 40, 5.5 | Card title, usually epithet plus character |
| Card-type tag | 55, 2, 7.5, 2.5 | BATTLE, EXTRA, UNISON, LEADER FRONT, LEADER BACK, Z-BATTLE and so on, in words |
| Combo strip | 1, 21.5, 5, 21.5 | Vertical on the left edge: combo cost in a circle and combo power. It is the card's value when played from the hand in support, and it stays readable when the hand is fanned `[judgment]` |
| Skill box | 4.5, 62, 56, 15.5 | Translucent panel over the art; keyword labels are coloured chips |
| Power | 11, 79, 15.5, 6 | Headline number, with a small POWER label at 5, 80, 5.5, 1.5 |
| Trait table | 27.5, 79, 31.5, 6.5 | Three labelled rows: Character, Special Trait, Era |
| Copyright | 3.5, 85.5, 16.5, 2 | Licensor, maker, year |
| Number and rarity | 52.5, 86, 8.5, 1.5 | Set code, index and rarity letters, e.g. "BT1-004 SR" |
| Frame colour | edges and bars | The card's colour (red, blue, green, yellow, black; multi-colour splits) |

The trait table is the part to notice. The card title is free text, and the canonical subject is a separate printed
field: Character = "Champa" on three differently titled cards (BT1-004, -005, -006)
`[api https://www.dbs-cardgame.com/us-en/cardlist/?search=true&category=428001]`. The official list also keeps a second
character key for versions of one person ("Son Gohan: Adolescence", "Son Gohan: Childhood", "Son Gohan: Future",
"Gogeta: GT", "Gogeta: Xeno": 107 values) (same list, filter `character2`).

**Era is a per-card field naming the saga.** The filter holds 50 values ("Saiyan Saga", "Frieza Saga", "Android Cell
Saga", "Majin Buu Saga", "Universe Survival Saga", "Shadow Dragon Saga" and so on); Series 1 alone mixes six of them
(Champa 44 faces, Resurrection 'F' 28, Frieza 23, Battle of Gods 21, Broly 14, Android Cell 5) (same list). So in this
game the saga left the set name and became a field on the card.

### 2.2 Leader against Battle

| | Leader | Battle |
|---|---|---|
| Faces | Two printed faces of one card: front and awakened back, each with its own name, power and skill box. Tag reads LEADER FRONT or LEADER BACK; the back has an "Awaken" badge top-left `[scan S2]` | One face |
| Cost orb, combo strip | None `[scan S2]` | Both |
| Name | Centre band 5, 51, 53, 7 `[scan dbs_BT1-001.png]` | Top bar |
| Skill box | 5, 59, 54.5, 18 | 4.5, 62, 56, 15.5 |
| Power, trait table, number | Same boxes as Battle within 1 mm | |
| Rarity | Not tied to the kind: R and UC leaders in Series 1, a C leader in Series 7 `[api]` | Any |

Other kinds `[api, list filter "rank"]`: EXTRA (no power, no trait table, no combo strip `[scan S3]`), UNISON (from the
Unison Warrior block; cost shown as X and a column of numbered marker abilities down the left `[scan S4]`), and the
Z-prefixed kinds of the Zenkai block (Z-LEADER, Z-BATTLE, Z-EXTRA, Z-UNISON), which add a stacked-card count on the left
edge `[scan dbs_BT18-003.png, dbs_BT18-005.png]`.

### 2.3 Rarities (Masters)

The official list's rarity filter has 25 values `[api https://www.dbs-cardgame.com/us-en/cardlist/]`:
Common C, Uncommon UC, Rare R, Super Rare SR, Special Rare SPR, Special Rare Signature SPR_S, Starter Rare ST, Secret Rare
SCR, Feature Rare FR, Destroyer & Angel Rare DAR, Destruction Rare DR, Giant Force Rare GFR, Duo Power Rare DPR, Iconic
Attack Rare IAR, Infinite Saiyan Rare ISR, Ignoble Villain Rare IVR, Noble Hero Rare NHR, Reboot Leader Rare RLR, God Rare
GDR, Expansion Rare EX, Son Gohan Rare SGR, Promotion PR, Special Leader Rare SLR, Dragon Ball Rare DBR, Concept Rare CR.

Structure in that list `[judgment from the api rows and scans]`:
- A fixed ladder C, UC, R, SR, SCR that every booster has (faces listed for Series 1: 89 C, 50 UC, 21 R, 11 SR, 4 SPR;
  Series 2 adds 1 SCR) `[api]`.
- SPR is a second version of a card that already exists at SR, under the **same number**: BT1-011 is SR and BT1-011_SPR
  is the same card with other art and gold stamping `[scan dbs_BT1-011.png, dbs_BT1-011_SPR.png]`.
- Named rarities are minted per set as a theme: ISR in Series 7 (gold card, figure drawn in blue line) `[scan
  dbs_BT7-125.png]`, SPR_S with a signature printed across the art `[scan dbs_BT7-006_SPR_S.png]`, FR in a themed
  booster `[scan dbs_TB3-014.png]`, DBR and SLR in Zenkai sets, CR (concept-art style, name moved to a centre band)
  `[scan dbs_BT32-143.png]`, GDR at one to three per set `[api]`.
- The rarity letters are printed after the number in every image that was enlarged. Gold on the name and frame separates SCR
  from SR `[scan dbs_BT2-123.png]`. Foil itself does not show in these renders.

### 2.4 Sets and numbering (Masters)

- A set has a block label, an index and a subtitle: "Series 1 Booster -GALACTIC BATTLE-" through "Series 9", then
  "UW01" to "UW08" (Unison Warrior), "Z01" to "Z10" (Zenkai), "UB01" to "UB05" `[api list filter "category"]`.
- Card numbers ignore the block and count boosters straight through: BT1 ... BT32 (UW01 is BT10, Z01 is BT18, UB05 is
  BT32) `[api]`. Form: `BT1-004`.
- Themed Boosters are small single-story sets with their own prefix: TB1 The Tournament of Power, TB2 World Martial Arts
  Tournament, TB3 Clash of Fates. In TB1 122 of 131 faces carry the one era "Universe Survival Saga" `[api]`. That is
  the Score idea (one saga, one set) kept as a side product.
- Other prefixes: starter decks, Expansion Sets (EX), draft boxes, anniversary boxes, promotion cards `[api]`.
- Variants keep the number and add a suffix: `_SPR`, `_SPR_S`, `_GDR`, `_PR`, `_PR02` ... `_PR06` (BT1-053 has six promo
  versions), `_BD` (meaning not established) `[api]`. Series 1 lists 175 faces under 161 distinct codes on 110 base
  numbers.

### 2.5 Fusion World zones (measured on F1)

| Zone | Box (mm) | Encodes |
|---|---|---|
| Art | 0, 0, 63, 78 | Full bleed above a dark bottom panel |
| Cost orb | 2, 2, 7.5, 8.5 | Cost; colour pips at 10, 3.5, 2, 5.5 |
| Power | 46, 2.5, 15, 8 | Top-right, the largest type on the face |
| Combo marker | 1.5, 19, 3, 17 | Vertical, left edge |
| Card-type label | 58.5, 23, 3.5, 14 | Vertical, right edge: BATTLE, EXTRA, LEADER FRONT, LEADER BACK |
| Skill box | 4.5, 55, 54.5, 22 | Translucent dark panel over the art |
| Copyright | 59.5, 55.5, 2, 22 | Vertical, right edge |
| Bottom panel | 0, 78, 63, 10 | Holds the next four zones |
| Name | 22, 80, 19, 4.5 | Centred. The name moved from the top (Masters) to the bottom |
| Traits bar | 3, 85, 56.5, 2.5 | Traits separated by slashes |
| Hexagon mark | 2.5, 81.5, 4.5, 3 | A letter in a hexagon with "R1" or "R2" beside it; meaning not established |
| Number | 54.5, 80.5, 6.5, 1.5 | `FB01-015` |
| Circled digit and rarity pill | 54.5, 82.5, 7, 2 | A circled digit (meaning not stated on the detail page that was read) and the rarity letters in a pill |

- Kinds: LEADER, BATTLE, EXTRA, ENERGY MARKER. Rarities: L (leader), C, UC, R, SR, SCR, PR
  `[api https://www.dbs-cardgame.com/fw/en/cardlist/ filter labels]`.
- Parallels share the number and the rarity and add a star to the pill: `FB01-001` "L" and its parallel "L★";
  `FB01-015` "SR" and "SR★"; `FB01-139` "SCR", then two parallels marked with stars, the second drawn as gold line on
  white `[scan dbsfw_FB01-139.webp, _p1.webp, _p2.webp; enlarged in crops/dbsfw_corner.png]`. The official images are
  named `_p1`, `_p2` `[api]`.
- First set: 140 numbers; 163 images = 132 single faces, 8 leader fronts, 8 leader-front parallels, 14 `_p1`, 1 `_p2`
  `[api https://www.dbs-cardgame.com/fw/en/cardlist/?search=true&category[0]=583001]`.
- Set prefixes: FB booster packs ("BOOSTER PACK -AWAKENED PULSE- [FB01]" to FB12), FS starter decks, SB manga boosters,
  ST story boosters, E energy markers `[api]`.

### 2.6 Against Pokémon

- Has, Pokémon lacks `[memory for the Pokémon side]`: a leader card with two printed faces (base and awakened); the
  edge strip that gives a card a second value; a printed subject key apart from the title; the saga as a field; rarity
  letters after the number; the same number reissued in a higher rarity; the name at the bottom (Fusion World).
- Shares: cost or stage marker top-left, headline number top-right (power against HP), colour-coded frame, full-bleed
  art with a translucent text panel (as on full-art cards), set code and index, secret rare at the end of the number
  run (BT2-123 is the last number of its set `[api]`).

---

## 3. Magic: The Gathering

Scans (Scryfall PNG, 745 x 1040 px): `M1` = `mtg_dmu_107_sheoldred-regular.png` (2015 frame), `M2` =
`mtg_lea_161_bolt-1993frame.png`, `M3` = `mtg_btd_41_bolt-1997frame.png`, `M4` = `mtg_m10_146_bolt-2003frame.png`,
`M5` = `mtg_sta_42_bolt-showcase-mystical-archive.png`, `M6` = `mtg_2x2_361_bolt-borderless.png`, `M7` =
`mtg_dmu_290_sheoldred-showcase.png`, `M8` = `mtg_dmu_435_sheoldred-borderless-concept.png`, `M9` =
`mtg_ltr_380_one-ring-extended-art.png`, `M10` = `mtg_ltr_0_one-ring-serialized-1of1.png`.

### 3.1 Zones of the current frame (measured on M1)

| Zone | Box (mm) | Encodes |
|---|---|---|
| Border | about 3 mm all round | Black; the 2015 frame narrowed it by almost a millimetre `[src https://mtg.wiki/page/Parts_of_a_card]` |
| Name bar | 4.5, 4, 55, 6 | Card name; a crown on the bar marks a legendary card (reaches y 2.5) |
| Mana cost | 48, 5, 11, 4.5 | A string of symbols at the right end of the name bar: amount and colour of cost |
| Art box | 5, 10, 53.5, 39.5 | Commissioned illustration; 38% of the face |
| Type line | 4.5, 50, 55, 6 | Supertype, type and subtype in words |
| Set symbol | 54.5, 51, 4, 4.5 | Shape names the set; **colour is the rarity** (3.3) |
| Text box | 5, 56.5, 53.5, 25.5 | Rules text, a rule line, then italic flavour; 25% of the face |
| Watermark | about 26, 58, 12, 22 | A faint emblem behind the text (faction or set) |
| Power and toughness box | 49.5, 79.5, 10, 5 | Two numbers, creatures only |
| Holofoil stamp | 28.5, 82, 6, 3 | A foil oval cut into the bottom of the text box (3.4) |
| Collector line | 4, 84, 18.5, 3 | Two lines: number, set size and rarity letter; then set code, foil mark, language, artist (3.5) |
| Legal line | 37.5, 86, 21.5, 1.5 | Trademark and year |
| Frame colour | bars and text box | The card's colour identity |

### 3.2 Frame eras

| `frame` value | From | What changed | Seen |
|---|---|---|---|
| 1993 | Alpha | Name and type printed straight on a textured frame, no set symbol, no collector number. Name 5, 5, 20, 4; art 7.5, 9.5, 48.5, 38; type text 7, 49.5, 9, 3; text box 7.5, 53, 48.5, 25.5; artist 7, 79.5, 33, 3 | M2 |
| 1997 | Mirage block | Art and text box made the same width; set symbol at the right of the type line; collector number in the bottom line (from Exodus, 1998) | M3 ("41/90") |
| 2003 | Eighth Edition | Boxes drawn round name, type and power/toughness; larger art and text boxes; designed to look better in foil | M4 |
| 2015 | Magic 2015 | New font, holofoil stamp, the rebuilt collector line on a black band meant to be machine-read, narrower border | M1 |
| future | Future Sight, 2007 | An alternate layout, used again for effect | not downloaded |

Values and meanings `[src https://scryfall.com/docs/api/frames]`; history `[src https://mtg.wiki/page/Card_frame]`.
An old frame is reusable as a treatment: the retro frame has been a booster variant since 2021 (same page). A live
example of one subject across all five: "Lightning Bolt" has 65 paper printings covering every `frame` value
`[api https://api.scryfall.com/cards/search, unique=prints]`.

### 3.3 Rarity in the set symbol's colour

Since Exodus the symbol's colour encodes rarity: black common, silver uncommon, gold rare, orange-red mythic rare (from
Shards of Alara, 2008), purple for the Time Spiral "timeshifted" cards `[src https://mtg.wiki/page/Rarity]`. Seen: orange
on M1 (mythic), black on M4 (common). The rarity is printed a second time as a letter in the collector line (C, U, R, M)
`[scan M1: "107/281 M"]`.

### 3.4 The stamp

A small holofoil sticker at the bottom centre of rares, mythic rares and promos since Magic 2015, for authenticity. Its
shape names a product class: silver oval (normal), gold oval, silver circle, heart, gold triangle (licensed crossover
sets until 2025), silver acorn (cards outside tournament play), a gold "A" for digital-only
`[src https://mtg.wiki/page/Holofoil_stamp]`. Triangle seen on M9 and M10, oval on M1.

### 3.5 The collector line

Up to eight elements, always in English, used by the factory for collation: rarity letter, collector number, product
marker, set code, premium indicator, language code, artist credit after a brush glyph, legal text
`[src https://mtg.wiki/page/Information_below_the_text_box]`.
- Number: "number/set size" until 2023, four digits since `[same page]`. Seen "107/281 M" on M1, "M 0380" on M9.
- Premium indicator between set code and language: a dot for non-foil, a star for foil `[same page]`. Seen "DMU • EN" on
  M1 and "LTR ★ EN" on M10.
- Product marker: free words in the number line. Seen "Concept Praetor" on M8 and "1 of 1 Ring" on M10.
- Traditional foils share the non-foil's number; other foil kinds often get their own `[same page]`.

### 3.6 Treatments (collectively "Booster Fun")

All are versions of cards already in the set, each with its own collector number above the base set's
`[src https://mtg.wiki/page/Booster]`.

| Treatment | Rule | Seen |
|---|---|---|
| Showcase | A frame drawn for that set's theme, same zones in the same order; first in Throne of Eldraine | M5 (ornate archive frame), M7 (stained glass) |
| Borderless | Art to all four edges and visible behind the text box; often new art | M6, M8 |
| Extended art | Art widened to the left and right edges only; top bar, type line and text box unchanged | M9 |
| Retro frame | A new card in the 1997-style frame | not downloaded |
| Etched foil | Metallic ink on chosen parts, no foil laminate, grainy look; from Commander Legends | not seen in a scan |
| Language or script swap | Same card with text in an invented script | M10; the Phyrexian-script printing is DMU 369 `[api]` |
| Serialized | A gold plate with "NNN/NNN" in the art box, lower-left: 4.5, 43.5, 14.5, 4 on M10. First in 2021; runs of 500, 250, 100, and the single 001/001 of 2023 | M10 |

Definitions `[src https://mtg.wiki/page/Parts_of_a_card , https://mtg.wiki/page/Premium_card ,
https://mtg.wiki/page/Serialized_card]`. Foil is a layer stack: a foil laminate bonded to the card, a white under-print
that masks where the foil shows, then the colour plates `[src https://mtg.wiki/page/Premium_card]`.

One card under one set code `[api https://api.scryfall.com/cards/search, read 2026-12-31]`: "Sheoldred, the Apocalypse"
has nine printings, eight of them under the code DMU or its promo code: 107 regular, 290 showcase, 331 textured-foil
showcase, 369 other script, 435 borderless concept art, 436 special foil, plus a dated prerelease stamp and a promo-pack
stamp on 107. "The One Ring" has eleven, from LTR 246 to the 001/001. A set code's number space stays open: DMU 435 and
436 are dated 2023-02-03, five months after the set's 2022-09-09 release, and LTR 697, 748 and 791 are dated 2023-11-03
against 2023-06-23 (same rows). The 65 printings of "Lightning Bolt" split 8, 3, 5, 48 and 1 across the frame values
1993, 1997, 2003, 2015 and future.

### 3.7 A data model already published

Scryfall's card object separates the subject from the print `[src https://scryfall.com/docs/api/cards]`: `oracle_id`
(the subject), `id` (one printing), `illustration_id` (one artwork, stable across reprints); print fields `frame`,
`frame_effects` (showcase, extendedart, etched, inverted, legendary ...), `border_color`, `finishes` (nonfoil, foil,
etched), `promo_types`, `full_art`, `textless`, `security_stamp`, `collector_number`, `rarity`, `set`, `watermark`. The
1993 artwork of "Lightning Bolt" (`illustration_id` 2cb6200c...) comes back in a 2023 printing `[api]`.

### 3.8 Against Pokémon

- Has, Pokémon lacks `[memory for the Pokémon side]`: a type line across the middle; rarity in the symbol's colour and
  again as a letter; language code and foil mark in the bottom line; the security stamp whose shape is a class; a
  watermark; set-specific showcase frames; a serial plate; a bottom band built for machines.
- Shares: name top-left and cost or HP top-right, art box above text box, stat at the bottom-right, artist credit,
  "number/set size", special versions numbered past the set size, foil as a parallel, old frames reissued as a
  treatment.

---

## 4. Yu-Gi-Oh! Trading Card Game

Scans (Yugipedia), all the one card "Blue-Eyes White Dragon": `Y1` = `ygo_BlueEyesWhiteDragon-LDK2-EN-C-UE.png`
(Common), and thirteen more English prints named by set and rarity in the file name
(`-25YC-EN-R-LE`, `-DLG1-NA-SR-UE`, `-LOB-EN-UR-UE-Reprint`, `-KC01-EN-ScR-UE`, `-KC01-EN-QCScR-UE`, `-OP28-EN-UtR-UE`,
`-GFP2-EN-GR-1E`, `-BLMM-EN-StR-1E`, `-MAGO-EN-PGR-1E`, `-RA04-EN-PlScR-1E`, `-HAC1-EN-DUPR-1E`, `-RA04-EN-QCScR-1E-AA`,
`-LOB-NA-UR-1E`).

### 4.1 Monster card zones (measured on Y1; see the size note in section 0)

| Zone | Box (mm) | Encodes |
|---|---|---|
| Card border | about 2.5 mm | Frame colour is the kind of card (normal monster yellow here) `[src https://yugipedia.com/wiki/Card_layout]` |
| Name bar | 4, 4, 55, 8 | Card name |
| Attribute icon | 53, 5.5, 5.5, 5.5 | One of the attributes, a kanji in a disc, inside the name bar |
| Level stars | 25.5, 13, 32.5, 4 | A row of star discs, right-aligned; the count is the level (8 here) |
| Art box | 7, 17.5, 49.5, 46.5 | Square on the real card; 42% of the face |
| Card number | 45, 65, 11, 2 | Under the art, right: set prefix, region, index ("LDK2-ENK01") |
| Text box | 5, 67.5, 53.5, 17.5 | Type line in brackets at the top, then lore or effect; 17% of the face |
| ATK and DEF | 33.5, 82, 24.5, 2.5 | Two numbers on the last line of the text box, under a rule |
| Passcode | 3, 85.5, 8.5, 2 | Eight digits, bottom-left |
| Edition text | beside the passcode | "1st Edition" or "LIMITED EDITION"; nothing on an unlimited print. Seen, not measured, on the `-GFP2-`, `-MAGO-` and `-25YC-` scans |
| Copyright | 35, 85.5, 22.5, 2 | Rights holder |
| Security foil | 57.5, 84.5, 3.5, 3 | A small foil square in the bottom-right corner |

### 4.2 Rarity is where the foil sits

"Rarity ... is the type of foiling and styling that a card uses"; it is fixed by the foiling alone, not by how the card
is distributed `[src https://yugipedia.com/wiki/Rarity]`. There is no rarity symbol on the card. The same page tabulates
each rarity by which sub-zones are foiled:

| Rarity | Name | Art | Other foiled zones | Seen |
|---|---|---|---|---|
| Common | none | none | none | Y1 |
| Rare | silver (or black) foil | none | none | `-25YC-EN-R-LE` |
| Super Rare | none | holofoil | none (level and attribute too, from 2017) | `-DLG1-NA-SR-UE` |
| Ultra Rare | gold foil | holofoil | none (level and attribute too, from 2017) | `-LOB-EN-UR-UE-Reprint` |
| Secret Rare | rainbow foil | cross-hatched "parallel" holofoil | none | `-KC01-EN-ScR-UE` |
| Ultimate Rare | gold foil | embossed | attribute, stars and art border embossed; card border later | `-OP28-EN-UtR-UE` |
| Ghost Rare | silver foil | pale, colourless, three-dimensional | none | `-GFP2-EN-GR-1E` |
| Gold Rare family | gold | holofoil | art border, text border and card border in gold | `-MAGO-EN-PGR-1E` |
| Starlight Rare | foiled | foiled | a prismatic lattice over the whole face except the text box | `-BLMM-EN-StR-1E` |
| Quarter Century Secret Rare | speckled pale-gold foil | Secret-style foil | the whole surface, plus an anniversary mark as a watermark in the text box | `-KC01-EN-QCScR-UE` |
| Parallel, Duel Terminal, Starfoil, Mosaic, Shatterfoil | varies | varies | a coating or pattern over the entire surface | not downloaded |

So a Yu-Gi-Oh! rarity is a row of booleans and materials over a fixed list of zones (name, art, attribute icon, stars,
art border, text border, card border, whole surface). That list is the family's own "layer map".
A "Short Print" is a Common that is simply printed in smaller numbers, with nothing on the card to show it
`[src https://yugipedia.com/wiki/Short_Print]`.

### 4.3 Identity, edition and numbering

- The passcode is the same on every print and every artwork of a card: it is the subject's id printed on the face
  `[src https://yugipedia.com/wiki/Passcode]`. All the scans above read 89631139 where legible `[scan]`.
- The card number is the print's id: set prefix (2 to 5 characters), region code, position, e.g. LOB-EN001; a reprint in
  the same set keeps its number `[src https://yugipedia.com/wiki/Card_Number]`.
- Edition is carried twice: the text, and the colour of the security foil, gold for 1st Edition and Limited Edition,
  silver for Unlimited `[src https://yugipedia.com/wiki/Edition , https://yugipedia.com/wiki/Eye_of_Anubis_Hologram]`.
- Sets are named for a headline monster or theme and known by their prefix (LOB, LDK2, MAGO).

### 4.4 Treatments of one subject

Fourteen English prints of one card among the study's card images alone: twelve rarities, three editions, at least five artworks, one
with an event logo printed over the corner of the art (`-25YC-EN-R-LE`). Thirteen keep every zone in the same place. On the
first edition coded LOB-NA the edition text sits under the picture; on the other first editions it stands at the foot, beside
the number code. Apart from that only the foil map, the artwork, the set number and the edition text change `[scan]`.

### 4.5 Against Pokémon

- Has, Pokémon lacks `[memory for the Pokémon side]`: rarity with no printed mark at all; a subject id printed on every
  print; edition shown by a foil's colour; a stat shown as a count of repeated glyphs.
- Shares: name bar with a type icon at its right end, art box, text box, two stats at the bottom, set number under the
  art, 1st Edition text (early English Pokémon), foil on the art as the first step up from common.

---

## 5. Modern sports cards: Topps Chrome, Bowman Chrome, Panini Prizm

Scans (publisher renders shown on a checklist site): `T1` = `sport_tc2023_Base-Corbin-Carroll-RC.jpg` (2023 Topps Chrome
base), `T2` = `sport_tc2023_Chrome-Autograph-Gold-Refractor-Adley-Rutschman-RC-Rookie-Cup.jpg`, `T3` =
`sport_tc2023_back-1-adley-rutschman-variation-codes.jpeg` (a card back, photographed), `T4` =
`sport_tc2023_Topps-Chrome-Authentics-Patch-MLB-Authenticated-Mike-Trout.jpeg` (relic), `B1` =
`sport_bc2023_Chrome-Prospect-SuperFractor-Felnin-Celesten-1st-Bowman.jpg`, `B2` =
`sport_bc2023_Chrome-Prospect-Autographs-Ethan-Salas-1st-Bowman.jpg`, `B3` =
`sport_bc2023_Chrome-Autograph-Relic-Adley-Rutschman-RC.jpg`, `B4` = `sport_bc2023_AFL-Relics-Jasson-Dominguez.jpg`,
`P1` = `sport_prizm2223_Base-Black-Gold-Prizms-Paolo-Banchero-RC.jpg` (2022-23 Prizm base, a parallel), `P2` =
`sport_prizm2223_Base-Rookies-Choice-Nebula-Prizms-Jaden-Ivey-RC.jpg`, `P3` =
`sport_prizm2223_Rookie-Signatures-Black-Prizms-Jabari-Smith-Jr-RC-Auto.jpg`.

### 5.1 Base card front

| Zone | Topps Chrome (T1) | Panini Prizm (P1) | Encodes |
|---|---|---|---|
| Brand logo | 5, 4.5, 11.5, 5 (top-left) | 22, 4, 19, 5 (top-centre) | The product line. The subject does not own the top of the card; the brand does |
| Photo | 4, 4, 55.5, 67 (67% of the face; the figure is cut out over the lower panel) | 10.5, 16, 42.5, 56 (43%; the figure breaks the frame at the top) | One licensed photograph |
| Rookie mark | 44.5, 69.5, 5, 5 | 49.5, 9, 6, 7 | A boolean: this is the subject's rookie-year card (5.4) |
| Team name | 22, 68.5, 16.5, 1.5 | 22, 81.5, 19, 2 | Team in words |
| Team logo | 23, 70.5, 20, 13.5 | none | Team |
| Inset head shot | 6, 63, 15, 21 | none | A second picture of the subject |
| Position tab | 51.5, 77.5, 7.5, 5.5 | none | Role, two letters |
| Nameplate | 9, 82, 42, 4 | 12, 75.5, 39, 4.5 | Subject name, at the bottom |
| Border and frame field | 3.5 mm chromium border plus a team-colour keyline | everything outside the photo window, about 10 mm bands left and right | **The parallel lives here**: this field changes colour and pattern, nothing else does (compare T1 with T2, P1 with P2) |
| Corner stars | 3.5, 83, 2.5, 3 and 57.5, 83, 3, 3 | none | Meaning not established; grey on T1, gold on T2 |

Bowman Chrome prospect card (measured on B2): brand logo 4, 4, 9.5, 8 top-left; "1st Bowman" logo 47.5, 6, 12.5, 6
top-right; photo in a shaped window with a coloured keyline, about 3, 5, 57, 71; team logo bottom-centre; nameplate
5.5, 79.5, 52.5, 4; position in words under it `[scan B1, B2]`.

### 5.2 Card back (T3, landscape)

Team logo top-left; name, team and a vitals block (height, weight, bats and throws, drafted, born); card number
top-right; position and a brand tab; a paragraph of career text; a statistics table, one row per season and club with a
totals row; a footer with maker logo, legal text, league and union logos `[scan T3]`. In the fine print is a code whose
last digits tell a base card from a variation: base cards end 121, image variations 173, super short prints 181 in this
product `[src https://www.cardboardconnection.com/2023-topps-chrome-baseball-variations]`. A Refractor is confirmed on
the back by an "R" or the word, usually beside or beneath the card number; the first ones in 1993 carried no such mark
`[src https://en.wikipedia.org/wiki/Refractor_card]`. Game cards share one back; here the back is the data sheet.

### 5.3 The parallel ladder

A parallel is "a modified base card", the same design with another finish, usually a smaller run
`[src https://en.wikipedia.org/wiki/Trading_card , https://en.wikipedia.org/wiki/Insert_card]`. A refractor is a
reflective coating that shows a rainbow at an angle, introduced in 1993 Topps Finest; the name is Topps's trademark, so
Panini says Prizm `[src https://en.wikipedia.org/wiki/Refractor_card]`.

**2023 Topps Chrome Baseball, 220-card base set** `[src https://www.cardboardconnection.com/2023-topps-chrome-baseball-cards]`:

| Step | Parallel | Run or odds |
|---|---|---|
| unnumbered | Refractor | 1 in 3 packs |
| unnumbered | Prism Refractor | 1 in 6 packs |
| unnumbered, retail only | X-Fractor; Sepia; Pink | 10 per Monster box; 2 per blaster; 2 per blaster |
| unnumbered | Negative Refractor | 1 in 96 packs |
| numbered | Magenta; Magenta Speckle | /399; /350 |
| numbered | Purple Speckle; Purple Sonar; Purple | /299; /275; /250 |
| numbered | Aqua; Aqua Lava | /199; /199 |
| numbered | Blue; Blue Sonar; Blue Wave | /150; /125; /75 |
| numbered | Green; Green Wave; Green Sonar | /99; /99; /99 |
| numbered | Gold; Gold Wave | /50; /50 |
| numbered | Orange; Orange Wave | /25; /25 |
| numbered | Red; Red Wave | /5; /5 |
| numbered | Sub-Zero FrozenFractor | numbered out of "-5" |
| one of one | SuperFractor; Printing Plates | 1/1 |

**2023 Bowman Chrome Baseball, 100-card base set** (same site, `/2023-bowman-chrome-baseball-cards`): Refractor /499,
Fuchsia /299, Aqua RayWave /199, Blue /150, Wave /100, Green /99, Yellow /75, Gold /50, Orange /25, Red /5, SuperFractor
1/1. The 100 "Chrome Prospects" have 23 steps on the same colours with Shimmer, Speckle and Vapor Wave patterns.

**2022-23 Panini Prizm Basketball, 300-card base set** (same site, `/2022-23-panini-prizm-basketball-nba-cards`): 52 named
parallels: 17 unnumbered (Silver, Hyper, Ice, Pulsar, Green, Ruby Wave and others), 33 numbered from Red /299 down
through Blue /199, Purple /99, Orange /49, Mojo /25, Gold /10 to Black Gold /5, and two 1/1 (Black, and Choice Nebula).

What the ladders have in common `[judgment from the three lists]`:
- Two axes. **Colour is the run size**, and each maker keeps its own order across products and years: purple above
  blue above green /99, gold /50, orange /25, red /5 at Topps; blue /199, purple /99, orange /49, gold /10 and black 1/1 at
  Panini. **Pattern is the channel**: Wave
  is Hobby and Jumbo only, Sonar and Lava and Speckle sit beside the plain colour at the same or a nearby run, Sepia
  and Pink and X-Fractor are retail only; Panini's Choice, Fast Break and first-off-the-line boxes each have their own
  patterns.
- The top of every ladder is a single copy with its own name and its own pattern: the SuperFractor "has a production
  run of just 1", is numbered 1/1 and "usually" has a gold spiral background
  `[src https://en.wikipedia.org/wiki/Refractor_card]`. Gold spiral seen on B1.
- Inserts, autographs and relics get a shorter copy of the same ladder (for example Green /99, Gold /50, Orange /25, Red
  /5, SuperFractor 1/1 on most Topps Chrome inserts).

Two places where the product's names differ from this source usage, recorded as facts, not as a
verdict: the product gives "Superfractor" to cars with under 100 built and adds "1 of 1" above it
`[code supabase/migrations/20261202150000_card_foil_rules.sql:162-163]`, where the hobby's SuperFractor is the 1/1; and
its X-Fractor row dates the pattern to 1997 citing the Refractor card article
`[code supabase/migrations/20261202150000_card_foil_rules.sql:103-105]`, while that article, as read today, dates the
first refractor variant, the Embossed Refractor, to 1997 and gives no year for the X-fractor, which it describes as a
checkerboard background.

### 5.4 Serial numbers, rookie marks, inserts, autographs, relics

- **Serial number.** A stamped "n/N" makes each copy of a numbered parallel its own object. None of the renders
  reached shows the stamp (not on T2 /50, B1 1/1 or P2 1/1), so its position on these three products is unknown from
  these scans. Wikipedia notes the 1/1 is written "1/1", "01/01", "001/001" or "One-of-One" (Refractor card article).
- **Rookie mark.** A logo on the front: the league's RC shield on T1 and T2, Panini's "ROOKIE RC CARD" shield on P1 to
  P3, and Bowman's "1st Bowman" on B1 and B2 for a prospect's first card `[scan]`. Since 2006 Major League Baseball has
  rules for which cards may bear its rookie logo; hobby convention is that a true rookie card belongs to a product's
  base set, not an insert `[src https://en.wikipedia.org/wiki/Rookie_card]`. It is a boolean about the subject's
  timeline, printed on the card.
- **Inserts.** Sets inside the set, with their own design and their own numbering by prefix: FS-1 (Future Stars), TT-1,
  UV-1, YQ-1; autograph cards are numbered by a prefix and the subject's initials, RA-AB, CPA-EC, with no running
  number `[src https://www.cardboardconnection.com/2023-topps-chrome-baseball-cards]`. 2023 Topps Chrome lists 11 insert
  sets, 8 autograph sets, one relic set and one autograph-relic set beside the base set (same page, counted in this study from its
  checklist headings).
- **Variations.** The same number with another photograph, short-printed (20 image variations at 1 in 497 packs, 5 super
  short prints at 1 in 16,938) and told apart only by the code on the back (5.2).
- **Autograph zone.** A signature written on the card, and printed words that certify it.
  Topps Chrome (T2): signature across the lower photo at 14, 54, 41.5, 7; certification words in two small lines at
  28.5, 66, 9, 2.5; the base layout is otherwise unchanged.
  Bowman Chrome (B2): the photo fades to white from y 48 to give the pen a clear field; signature at 12, 49.5, 39, 19;
  team logo 26, 66, 11, 13; certification words split left and right of the logo at 6, 75.5, 14, 1.5 and
  43, 75.5, 15, 1.5; nameplate 5.5, 79.5, 52.5, 4; position 28, 84, 7.5, 2.
  Panini (P3): a signed label set into a panel at 8, 53, 47, 18, with the insert's title in a banner under it at
  8, 73.5, 47, 4 `[scan T2, B2, P3]`.
- **Relic window.** A die-cut opening that shows a piece of an object, with a printed statement of what it is: a
  vertical window with "GAME-USED MEMORABILIA" down the left edge and a league logo under it on B4; a shield-shaped
  window holding a patch and an authentication sticker on T4; a round window beside a signature on B3 `[scan]`. Relic
  cards are thick and often landscape.
- **Award emblem.** A small trophy at 49.5, 65, 9.5, 9.5 on T2 marks a named honour `[scan T2]`.

### 5.5 Sets and numbering

Year plus brand plus sport is the set ("2023 Topps Chrome Baseball"); the same brand returns every season with a new
design. Base cards are numbered 1 to N on the back; every parallel of a card keeps its number. Bowman numbers prospects
in their own run (BCP-151 ...) `[src https://www.cardboardconnection.com/2023-bowman-chrome-baseball-cards]`.

### 5.6 Against Pokémon

- Has, Pokémon lacks `[memory for the Pokémon side]`: a brand logo on the face; a data-bearing back; a ladder of dozens
  of finishes for one card; per-copy serial numbers as the norm at the top; a rookie-year mark; a signature zone with a
  certification statement; a physical relic window; same-number photo variations; no rules text at all.
- Shares: subject name, one dominant picture, team colour doing the job of type colour, insert sets as subsets, foil as
  the scarcity signal, a rarest one-of-a-kind tier.

---

## 6. Newer games, kept to what they add

### 6.1 Disney Lorcana (2023 on)

Scans: `L1` = `lorcana_winterspell_123_elsa-ice-artisan-legendary.jpg` (measured), `L2` =
`lorcana_tfc_040_elsa-queen-regent-common.png`, `L3` = `lorcana_tfc_042_elsa-spirit-of-winter-legendary.png`, `L4` =
`lorcana_winterspell_233_elsa-ice-artisan-enchanted.jpg`, `L5` = `lorcana_ssk_067_elsas-ice-palace-location.png`.

| Zone | Box (mm) on L1 | Encodes |
|---|---|---|
| Cost hexagon | 2, 2, 9, 9.5 | Ink cost. A swirl ring round the hexagon is a second, boolean fact: the card may be turned into a resource. Ring on L2 and L1, bare hexagon on L3 `[scan, crops/lorcana_checks.png]` |
| Art | 2.5, 2.5, 58, 46.5 | 49% of the face |
| Name band | 2.5, 48, 58, 10 | **Two lines: subject, then version.** "ELSA" at 6, 49.5, 8.5, 4.5 and "Ice Artisan" at 6, 54.5, 9.5, 2.5 |
| Strength, willpower | 45.5, 48.5, 7, 8.5 and 53.5, 48.5, 7, 8.5 | Two stats, each in its own shape (disc, shield) |
| Classification bar | 2.5, 58, 58, 4 | Ink icon at the left, then origin class and roles in words |
| Text box | 2.5, 62, 58, 22.5 | Ability names in dark labels, then text; 24% of the face |
| Lore pips | 56.5, 71, 3.5, 5 | One diamond per point the card earns: a stat shown as a count |
| Artist | 3.5, 85, 12, 1.5 | Brush glyph and name |
| Collector line | 3.5, 87, 12.5, 1 | "123/204 • EN • 11": number/set size, language, set number |
| Rarity icon | 29.5, 85, 4, 3.5 | Shape and colour, bottom-centre |
| Legal | 53, 85, 7.5, 2.5 | Rights |

What it adds:
- The version line. One character has many cards and the second line names which one. The API returns 19 cards for
  "Elsa" across 11 sets, each "Elsa - <version>" `[api https://api.lorcana-api.com/cards/fetch?search=name~Elsa]`.
- An origin class on every character: Storyborn (as in the source film), Dreamborn (re-imagined), Floodborn (altered)
  `[src https://en.wikipedia.org/wiki/Disney_Lorcana]`, printed first in the classification bar `[scan L1, L2]`. It is a
  statement about how far the depiction is from the original.
- Enchanted: the top rarity is a borderless re-drawing of a card already in the set, numbered past the set size (123/204
  Legendary and 233/204 Enchanted are the same card) `[api; scan L1, L4]`. Rarities in the API rows: Common, Uncommon,
  Rare, Super Rare, Legendary, Epic, Enchanted.
- Orientation as a kind: Location cards are printed landscape `[scan L5]`.
- Sets are named as chapters of one story (The First Chapter, Rise of the Floodborn, Ursula's Return ...) and numbered;
  the set's number is printed on the card `[api; scan]`.
- One conflict to keep visible: the API row for card 123 of set 11 says `Inkable: False`, and the scan L1 shows the
  ring. It is not resolved in this study.

### 6.2 One Piece Card Game (2022 on)

Scans: `O1` = `op_OP18-011.png` (measured), `op_OP18-001.png` (Leader), `op_OP18-018.png` (Event), `op_OP18-075.png`
(Stage), `op_OP17-119.png` and `op_OP17-119_p2.png` (a secret rare and its parallel).
Same publisher and the same skeleton as Fusion World: cost orb 1.5, 1.5, 8.5, 9; power at the top-right; an attribute
icon in the corner 55.5, 1.5, 5.5, 7; a counter value vertical on the left edge 2.5, 31, 2.5, 19; effect text laid over
the art 4.5, 55, 54, 13.5; kind label 25, 73.5, 12.5, 2 above the name; name 19.5, 76.5, 24.5, 6 and trait bar 19.5,
83.5, 24, 3 at the bottom; a colour hexagon bottom-left 1.5, 81, 7, 6.5; number, rarity box and a digit in a circle
bottom-right 48.5, 84.5, 12.5, 2.5 `[scan O1]`. The art inside the colour frame is 75% of the face.

What it adds to the others:
- The circled digit is a "Block icon" in the official field list `[api https://en.onepiece-cardgame.com/cardlist/]`: a
  printed cohort number for rotation, like a regulation mark.
- Leaders have a life value bottom-right in place of a cost `[scan op_OP18-001.png]`; events can carry a second,
  banner-marked effect `[scan op_OP18-018.png]`.
- Rarity codes C, UC, R, SR, SEC, L, plus SP CARD and TR for special reissues; parallels keep the number
  (`OP17-119_p2`) and older numbers reappear in later boosters as special versions (OP13-012 in the OP-18 list) `[api]`.
- Set prefixes by product kind: OP booster packs, ST starters, EB extra boosters, PRB premium boosters `[api]`.

---
