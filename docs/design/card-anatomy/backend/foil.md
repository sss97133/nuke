# Backend: foil

A card's foil is four separate choices made on each read: the set (from the model year), the ink (from the make, else its country), the cut (from a hash of make and first model word) and the parallel. For a car with a current cohort row the parallel is its dress parallel, so price enters the foil, although the table's own comment says it never does. The phone draws the foil shader only when the parallel is neither `base` nor `none`. This sheet holds the rule rows and the SQL for each choice, and what the phone adds on top.

Read: code at commit `2f3c49a71`; rule rows from the registry dump at 23:01 AST. The date, the other times and the labels are in [README.md](README.md).

## 5. Foil: set, ink, cut, parallel

### 5.1 The chain

| Step | What |
|---|---|
| Source rows | `vehicles` (year, make, model, `canonical_make_id`); `canonical_makes.country_of_origin`; the current cohort row (`parallel_tier`); `vehicle_card_scarcity`. |
| Rule rows | `card_foil_sets` (8), `card_foil_inks` (31), `card_foil_parallels` (8). |
| Fold | none. Computed on each call. |
| Reader | `vehicle_card_foil(p_vehicle_ids uuid[])`, first 200 ids, 24 columns `[reg functions/vehicle_card_foil.sql]`. |
| Swift field | `CardFoilRecipe` decodes all 24 `[code S/CardFoil.swift:19-51]`. |
| Layer | the foil layer over the art window on every printed frame (`*.art_foil`; `art_foil_v2` on tech), drawn by `CardFoil.metal`, plus the metal band of battle (`band_foil`) and of tech (`frame_foil`), which get no starlight. The make's ink also colours house's border. At the full step it colours the field or border of creature, battle, stages and arcane, and the state plate's `venue_ink` case, only when the venue has no ink of its own `[code S/TradingCard.swift:2795, :2801]`; the small body always uses the make's ink. `pattern` drives the field pattern `[code S/CardPrintKit.swift:62]`. |

A vehicle gets **no foil row at all** when it is deleted, when `year IS NULL` `[:17-19]`, or when no live set covers its year `[:42-45]`. The phone then draws a grey ink and no foil `[code S/TradingCard.swift:497]`.

### 5.2 How each part is chosen

**Set** (which era pattern) `[:42-45]`: the `card_foil_sets` row, not retired, whose `year_min..year_max` covers `vehicles.year` `[reg rows/card_foil_sets.json, 23:01]`:

| Set | Years | Pattern |
|---|---|---|
| `brass` | to 1918 | 5 |
| `deco` | 1919 to 1945 | 6 |
| `atomic` | 1946 to 1959 | 7 |
| `wave` | 1960 to 1972 | 8 |
| `stripe` | 1973 to 1983 | 9 |
| `prism` | 1984 to 1995 | 10 |
| `xfractor` | 1996 to 2009 | 11 |
| `speckle` | 2010 on | 12 |

The pattern returned is `coalesce(fp.pattern, fs.pattern)` `[:29]`: a parallel with its own pattern overrides the era's. Two do: `superfractor` (pattern 4) and `one_of_one` (pattern 3) `[reg rows/card_foil_parallels.json]`.

**Ink** `[:30-33, :51-54]`: the `card_foil_inks` row for the vehicle's `canonical_make_id`; else the row for the make's country (`usa` and `united states` read as United States; `uk`, `united kingdom` and `england` as United Kingdom `[:11-14]`); else `#C0C6CC` "Silver". `ink_basis` is `make`, `country` or `none`. 22 rows are by make and 9 by country (Belgium, France, Germany, Italy, Japan, Netherlands, Sweden, United Kingdom, United States) `[reg index.md section 5]`.

**Cut** (the angle and offset of the foil pattern) `[:35-37, :41]`:

```sql
h       = hashtext(v.make || '|' || v.model_word)::bigint & 2147483647
cut_deg = h % 360
cut_x   = ((h / 360) % 1000) / 1000.0
cut_y   = ((h / 360000) % 1000) / 1000.0
```

`make` is the lowercased, trimmed make text; `model_word` is the first word of the model. The body's comment: "every Corvette shares a cut and a Camaro gets another".

**Parallel** `[:48-50]`:

```sql
JOIN public.card_foil_parallels fp ON fp.tier = coalesce(d.parallel_tier, s.tier, 'unrated')
```

1. the earned dress parallel, when the car has a current cohort row (`card_dress_tiers.parallel_tier`);
2. else the production tier from `vehicle_card_scarcity`;
3. else `unrated`.

`card_foil_parallels` `[reg rows/card_foil_parallels.json, 23:01]`:

| `tier` (key of the row) | Parallel key | Name | sat | ink | gold | strength | Reached by |
|---|---|---|---|---|---|---|---|
| `plain` | `none` | None | 0 | 0 | 0 | 0 | dress tier plain |
| `common` | `base` | Base | 0.35 | 0.25 | 0 | 0.55 | dress tier standard; production common |
| `unrated` | `base` | Base | 0.35 | 0.25 | 0 | 0.55 | no cohort row and no production row |
| `uncommon` | `refractor` | Refractor | 1 | 0.15 | 0 | 0.75 | dress tier foil; production uncommon |
| `rare` | `ink` | Ink refractor | 0.9 | 0.75 | 0 | 0.85 | dress tier premium; production rare |
| `ultra` | `gold` | Gold | 0.7 | 0.2 | 1 | 0.95 | dress tier grail; production ultra |
| `grail` | `superfractor` | Superfractor | 1 | 0.2 | 0.75 | 1 | production grail only |
| `one_off` | `one_of_one` | 1 of 1 | 1 | 0.3 | 1 | 1 | production one-off only |

Two consequences `[reading]`:

- **Price enters the foil.** For any car with a current cohort row, the parallel is the dress parallel, and dress points include price. The table comment says "Card foil parallel by cited scarcity tier (vehicle_card_scarcity). Price never enters it" `[reg index.md section 1]`, and the phone repeats it `[code S/CardFoil.swift:12-13, :415]`. The live body contradicts both.
- **Superfractor and 1 of 1 cannot be worn by a car with a current cohort row.** No dress tier maps to them. A car without one (never scored, or scored and hidden by the gate in 3.7) could wear them, but with the counts reviewed today none does: no review that can be selected is under 100 built (the lowest is 107, read 04:55 AST on 2026-12-31).

The row still returns the production answer separately (`produced`, `tier`, `basis`, `production_url`), so the rarity line on the card is the cited count even when the foil is the dress `[:39]`.

### 5.3 What the phone adds

| Thing | Rule (Swift) | Source |
|---|---|---|
| Whether the shader draws at all | only when `parallelKey` is neither `base` nor `none` | `[code S/CardFoil.swift:347]` |
| Starlight on an open lot | `0.4 + 0.6 * (1 - min(left, 72 h) / 72 h)`; nil after the end or when the end is unknown; none when the parallel is `none` or `base`, because the shader that carries it is not applied. So a lot in the Open shelf or Commons shows no starlight | `[code S/CardFoil.swift:100-113]` |
| Metal of the frame | on creature and stages only: gold when `foil.gold > 0.3` or the production tier is grail or one-off; else silver. Battle's metal is tinted with its ink (`S/TradingCard.swift:1343`), tech's is always silver (`:1870`), and house and arcane draw none. So the Top case, whose only frame is tech, never has a gold frame | `[code S/CardPrintKit.swift:47-50]` |
| Tilt | moves only the light point; off under Reduce Motion, Low Power and a serious thermal state | `[code S/CardFoil.swift:225-304, :342-348]` |
| Applied to a card | `.cardFoil(foil, live: item.kind == .live ? CardFoilLive.strength(endsAt:) : nil, ...)` | `[code S/ExplorePagerCard.swift:798]` |

With today's rules, a car in the Open shelf (parallel `base`) and a car in Commons (parallel `none`) both draw no foil shader. The brief's table says of the Open shelf: "base, which the phone draws as no foil" (`docs/PRODUCT_BRIEF.md`, section 2).

---
