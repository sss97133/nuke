# 6. What calls each zone into existence

[Front page of this folder](../anniversary-set.md): labels, coordinates, findings in brief.

The rule for our own card is that every element must be able to say what data called it. This section asks the same of the reference cards: for each zone, which field of the card's data decides that it is printed. The data are the card rows of the public API (`api.pokemontcg.io/v2/cards/<id>`, the 29 rows of the original prints, read 2026-12-31). The zones are the dissection tables of section 3.4. The comparison is by script [M]. It shows what the printed card is consistent with; the publisher's own layout rules are not published and are not claimed here.

## 6.1 The data row of each dissected card

| Family | Card | API supertype | API subtypes | API evolvesFrom | API rarity | Number / printed total | API regulation mark | Zones present in the dissection: evo_text, suffix, rule, hp, type, wrr, regmark, flavor, species |
|---|---|---|---|---|---|---|---|---|
| F01 | Charizard | Pokémon | Stage 2 | Charmeleon | Rare Holo | 4/102 | – | evo_text, rule, hp, type, wrr, flavor, species |
| F02 | Misty | Trainer |  | – | Rare Holo | 18/132 | – | – |
| F03 | Erika's Jigglypuff | Pokémon | Basic | – | Common | 69/132 | – | hp, type, wrr, species |
| F04 | Sneasel | Pokémon | Basic | – | Rare | 25/111 | – | hp, type, wrr, flavor, species |
| F05 | Shining Celebi | Pokémon | Basic | – | Rare Shining | 106/105 | – | rule, hp, type, wrr, flavor, species |
| F06 | Lugia | Pokémon | Basic | – | Rare Secret | 149/147 | – | hp, type, wrr, species |
| F07 | Delcatty | Pokémon | Stage 1 | Skitty | Rare Holo | 5/109 | – | evo_text, hp, type, wrr |
| F08 | Dark Tyranitar | Pokémon | Stage 2 | Dark Pupitar | Rare | 19/109 | – | evo_text, hp, type, wrr |
| F09 | Scizor ex | Pokémon | Stage 1, ex | Scyther ex | Rare Holo EX | 108/115 | – | evo_text, suffix, rule, hp, type, wrr |
| F10 | Metagross (delta) | Pokémon | Stage 2 | Metang | Rare Holo | 11/113 | – | evo_text, rule, hp, type, wrr |
| F11 | Uxie | Pokémon | Basic | – | Rare | 43/146 | – | hp, type, wrr, flavor, species |
| F12 | Palkia LV.X | Pokémon | Level-Up | Palkia | Rare Holo LV.X | 106/106 | – | evo_text, suffix, rule, hp, type, wrr, species |
| F13 | Crobat G | Pokémon | Basic, SP | – | Uncommon | 47/127 | – | suffix, hp, type, wrr |
| F14 | Gengar | Pokémon | Stage 2, Prime | Haunter | Rare Prime | 94/102 | – | evo_text, hp, type, wrr |
| F15a | Darkrai & Cresselia LEGEND (top) | Pokémon | LEGEND | – | LEGEND | 99/102 | – | suffix, rule, hp, type |
| F15b | Darkrai & Cresselia LEGEND (bottom) | Pokémon | LEGEND | – | LEGEND | 100/102 | – | rule, type, wrr |
| F16 | N | Trainer | Supporter | – | Rare Ultra | 101/101 | – | rule |
| F17 | Rayquaza-EX | Pokémon | Basic, EX | – | Rare Holo EX | 85/124 | – | suffix, rule, hp, type, wrr |
| F18 | Genesect-EX | Pokémon | Basic, EX, Team Plasma | – | Rare Holo EX | 11/101 | – | suffix, rule, hp, type, wrr |
| F19 | M Gardevoir-EX | Pokémon | MEGA, EX | Gardevoir-EX | Rare Holo EX | 106/160 | – | evo_text, suffix, rule, hp, type, wrr |
| F20 | Greninja BREAK | Pokémon | BREAK | Greninja | Rare BREAK | 41/122 | – | evo_text, suffix, rule, hp, type |
| F21 | Solgaleo-GX | Pokémon | Stage 2, GX | Cosmoem | Rare Holo GX | 89/149 | – | evo_text, suffix, rule, hp, type, wrr |
| F22 | Buzzwole-GX | Pokémon | Basic, GX, Ultra Beast | – | Rare Holo GX | 57/111 | – | suffix, rule, hp, type, wrr |
| F23 | Pikachu & Zekrom-GX | Pokémon | Basic, TAG TEAM, GX | – | Rare Holo GX | 33/181 | – | suffix, rule, hp, type, wrr |
| F24 | Zacian V | Pokémon | Basic, V | – | Rare Holo V | 138/202 | D | suffix, rule, hp, type, wrr, regmark |
| F25 | Raikou | Pokémon | Basic | – | Amazing Rare | 50/185 | D | hp, type, wrr, regmark, flavor, species |
| F26 | Mew VMAX | Pokémon | VMAX, Fusion Strike | Mew V | Rare Holo VMAX | 114/264 | E | evo_text, suffix, rule, hp, type, wrr, regmark |
| F27 | Arceus VSTAR | Pokémon | VSTAR | Arceus V | Rare Holo VSTAR | 123/172 | F | evo_text, suffix, rule, hp, type, wrr, regmark |
| F28 | Magikarp | Pokémon | Basic | – | Illustration Rare | 203/193 | G | hp, type, wrr, regmark, flavor |

## 6.2 Zone against field: the agreement over the 29 faces

| Zone | Field tested | Agree | The misses, each explained |
|---|---|---|---|
| `evo_text` | `evolvesFrom` is set | 29 of 29 | none |
| `evo_text` (same zone) | `subtypes` holds Stage 1, Stage 2, MEGA, BREAK, VMAX, VSTAR or Level-Up | 29 of 29 | none: the stage subtype and the evolution field always travel together |
| `evo_inset` | `evolvesFrom` is set | 28 of 29 | Palkia LV.X has the field and the "Put onto" line and no thumbnail |
| `type` | `types` is set | 29 of 29 | none. Two entries in `types` print two icons (the LEGEND) or one icon and a rule pill with both (the delta species card) |
| `hp` | `hp` is set | 28 of 29 | the LEGEND's second half has the value in data and prints it only on the first half |
| `regmark` | `regulationMark` is set | 29 of 29 | none (D, D, E, F, G on the five cards from 2020 on) |
| `flavor` | `flavorText` is set | 29 of 29 | none |
| `special` | `subtypes` holds GX or VSTAR | 29 of 29 | none |
| `ability` | `abilities` is set | 28 of 29 | Arceus VSTAR: its Ability is printed inside the once-per-game band, so it is filed under `special` |
| `level` | `level` is set | 28 of 29 | Palkia LV.X: the data value is "X", printed as the class logo and filed under `suffix` |
| `suffix` | `subtypes` holds ex, EX, SP, LEGEND, BREAK, GX, V, VMAX or VSTAR | 27 of 29 | Palkia LV.X carries the subtype "Level-Up", which the tested list did not include (with it: 28 of 29); the LEGEND's second half prints no logo |
| `wrr` | `supertype` is Pokémon | 27 of 29 | the LEGEND's first half (printed on the second) and Greninja BREAK (inherited from the card underneath, not printed) |
| `rule` | `rules` is set | 27 of 29 | Charizard: the row filed here as `rule` is the evolution instruction, which the API does not store; Misty: the API stores a Trainer's effect text in `rules`, and the dissection files it as the effect block |
| `attack` | `attacks` is set | 26 of 29 | the two Trainer faces (effect block filed under `attack`) and the LEGEND's first half (attacks printed on the second) |
| `faction` | `subtypes` names a group (Team Plasma, Ultra Beast, TAG TEAM, Fusion Strike, SP) | 26 of 29 | three groups the API does not carry as a subtype: the owner in the name ("Erika's"), the "Dark" prefix, and the delta species class (which the API shows only as two entries in `types` and one line in `rules`) |

Every miss has one of three causes, and none is noise:

1. **A subject split over two cards prints each datum once.** The API gives both LEGEND halves the same full row (HP, both attacks, weakness, retreat); the print puts identity and HP on one half and play data on the other.
2. **A card that sits on another prints only what it adds.** BREAK has weakness and retreat in data and a rule box in their place on the card.
3. **A filing choice.** The same printed block can be read as two zones (an Ability inside the VSTAR band; the X of LV.X as level or as logo; a Trainer's effect as attack text or as rule text).

## 6.3 What the other zones follow

Fields and rules seen on the 29 faces. "Seen" means read on the scans against the API row; a rule here is a pattern on 29 faces and 30 cards, not a specification [J where it generalises].

| Zone or mark | What decides it | Evidence |
|---|---|---|
| `stage` wording | First entry of `subtypes` (Basic, Stage 1, Stage 2), or the class that replaces it (Level-Up, LEGEND, MEGA, BREAK, VMAX, VSTAR), or the supertype (Trainer; Supporter) | 29 of 29 faces [S] [API] |
| `name` | `name`, with the owner or faction prefix as part of the string ("Erika's", "Dark", "M") | [S] [API] |
| `suffix` logo colour | The group overrides the class colour: the GX logo is blue on Solgaleo-GX and red on the Ultra Beast | [S `orig_sm1-89_solgaleo-gx.png`, `orig_sm4-57_buzzwole-gx.png`] |
| `plate` colour | First entry of `types`, unless a group or class overrides it: Team Plasma turns plate and border blue on a Grass card; the Crystal class uses a pastel plate; a Trainer gets grey | [S] |
| `border` colour | Era default (yellow on the ordinary English frames from 1999 to at least 2020, silver-grey on the 2023 card), replaced by the class: silver foil for ex, foil for LV.X, cream for Prime and LEGEND, white and black keyline for GX, black for V and VMAX, white and gold for VSTAR, blue for Team Plasma | [M] [S] |
| `rarity` mark | `rarity`: circle (Common), diamond (Uncommon), one star (Rare and every holo, ex, EX, LV.X, Prime, Ultra, BREAK, GX, V, VMAX and VSTAR rarity; black, or white where the ground is dark), three small stars (Shining), a gold star (LEGEND, Illustration Rare), a rainbow letter A (Amazing Rare). So the star alone does not separate the upper tiers before 2023: the frame does | [S] [API] |
| `number` above or at the printed total | 106/105, 149/147 and 203/193 are above it; 106/106 and 101/101 are at it. All five have a top-tier `rarity` | [S] [API] |
| two `type` icons | `types` has two entries. A two-species card with one type (TAG TEAM) has one icon and two entries in `nationalPokedexNumbers` | [API] [S] |
| `attack` rows | One row per entry of `attacks`, in order, except a once-per-game attack (next row); the cost icons are the `cost` list; a damage value prints at the right end of the name line with its sign (+, −, ×) | the 25 Pokémon faces that print attack rows [S] [API] |
| once-per-game attack | An attack whose name ends in "-GX" is printed in the `special` band instead of an attack row | 3 of 3 GX faces [API] [S] |
| `rule` text | The class, not the card: the same two-line prize rule is on every ex, EX, GX and V; three prizes on TAG TEAM and VMAX | [S] |
| `species` strip, `level`, `machine` marks | Presence follows the frame's era (species strip 1999–2003, 2007–2008 and on the ordinary 2020 frame; level 1999–2002 and 2007–2009; e-Reader marks 2003–2005); the values are card data. The API carries `level` and has no field for category, height or weight | [S] [API field list] |
| `stamp_edition`, `foil` pattern | The print run and the copy, not the card's data | [S] |
| `stamp30` | The 2026 reprint programme: on every reprinted subject once | [M] section 7 |
| `illus` | `artist`. Printed once per subject | [S] [API] |
| `set_symbol`, `regmark`, `copyright` year | The set (`set.id`), its season, and the year of first print | [S] [API] |
