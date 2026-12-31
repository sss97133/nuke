# Backend: rarity

A car's production tier comes from one selected, reviewed production count with a source URL. `unrated` means that no such row was selected for the car; it is not a claim that the car is common. The six tiers run from `one_off` (1 built) to `common` (100,000 and up), and the answer is computed on every read. This sheet gives the thresholds, the order of tests that admits or refuses a production row, and what the card prints for a rated and an unrated car.

Read: code at commit `2f3c49a71`; rule rows from the registry dump at 23:01 AST. The date, the other times and the labels are in [README.md](README.md).

## 4. Rarity: `vehicle_card_scarcity`, the tiers, the cited row, what unrated means

### 4.1 The chain

| Step | What |
|---|---|
| Source rows | `vehicle_production_data` (a published production count: `id`, `total_produced`, `source_url`, `rarity_reason`, `quarantined`). `private.card_production_scope_reviews` (a reviewer's ruling on what a count covers: `make_id`, `model_year`, `model_key`, `production_row_id`, `source_revision`, `measure`, `period_kind`, `geography`, `geographic_gate`, `scope_kind`, `disposition`, `uncertainty`, `required_body`, `variant_labels`); 408 rows `[reg index.md section 5, 23:03]`. `vehicles` (year, make, model, `normalized_model`, trim, series, `canonical_body_style`, vin). `vin_decoded_data` (NHTSA decode, for the assembly country). `canonical_makes`. |
| Rule rows | `card_production_rarity_scale` (6 rows: tier, `production_range`, `mark_key`, `mark_description`). |
| Writer or fold | none for the card. The reader computes on every call. The reviews and the production rows are written elsewhere (their writers were not traced). The cohort fold copies the answer onto the cohort row (`produced`, `rarity_tier`, `production_url`): every hour for a live lot, and for an ask only when it is re-scored for another reason (3.6). |
| Readers | `vehicle_card_production_evidence(p_vehicle_ids)` returns every candidate row with its status. `vehicle_card_scarcity(p_vehicle_ids)` returns only the `selected` row: `vehicle_id, produced, tier, basis, production_row_id, source_url` `[reg functions/vehicle_card_scarcity.sql:6-17]`. `vehicle_card_foil` passes it on as `produced, tier, basis, production_url` `[reg functions/vehicle_card_foil.sql:39]`. |
| Swift field | `CardFoilRecipe.produced`, `tier`, `basis`, `productionUrl` `[code S/CardFoil.swift:19-51]`. `productionTier` is honoured only when the foil row is for this vehicle, `produced > 0`, and the URL parses `[code S/TradingCard.swift:502-506]`. The evidence reader is called when the set panel opens `[code S/CardProductionEvidence.swift:130]`. |
| Zone or layer | zone `set`: at the full step only (4.6 pt per mm and up, a face about 290 pt wide) the set line prints "Catalogue #<n>" then "<Tier> · <n> built" when a tier is honoured, with "(trim)" after a count that covers a trim `[code S/TradingCard.swift:508-511, :2869-2873]`. On creature, battle, stages and arcane the catalogue number drops when the line does not fit. The set mark beside it prints at every size (`*.set_mark`, `*.set_line` layers). The slab prints its grade box in that zone instead. The production panel the set zone opens prints the evidence rows, or "Production rarity unrated" `[code S/CardProductionEvidence.swift:105]`. On creature and stages the tier can also turn the frame's metal gold: `grail` and `one_off` do, and so does any parallel with `gold` over 0.3; otherwise it is silver `[code S/CardPrintKit.swift:47-50]`. On every frame the tier's own symbol is gold for `grail` and `one_off` and silver for the rest `[code S/CardProductionEvidence.swift:16]`. |

### 4.2 Tiers and thresholds

`card_production_rarity_scale` `[reg rows/card_production_rarity_scale.json, 23:01]`. The tier is the row whose `production_range @> total_produced` `[reg functions/vehicle_card_production_evidence.sql:185]`.

| Tier | Range (count built) | `mark_key` |
|---|---|---|
| `one_off` | 1 | `gold_rosette_one` |
| `grail` | 2 to 99 | `three_gold_stars` |
| `ultra` | 100 to 999 | `two_silver_stars` |
| `rare` | 1,000 to 9,999 | `star` |
| `uncommon` | 10,000 to 99,999 | `diamond` |
| `common` | 100,000 and up | `dot` |

`mark_key` and `mark_description` are read by nothing. The phone maps a tier to an SF Symbol in its own table `[code S/CardProductionEvidence.swift:11-36]`.

### 4.3 How one production row is selected

`[reg functions/vehicle_card_production_evidence.sql]`

1. **Cars** `[:6-23]`: public, not deleted, not merged, not a non-vehicle item; first 200 ids.
2. **Candidates** `[:50-53]`: an active `canonical_makes` row whose name equals the vehicle's make text, and whose id is the vehicle's `canonical_make_id` when that is set; a review for that make and `model_year = vehicles.year` whose `model_key` equals the model text, or the normalized model, or is the leading words of the model; the production row that review names, at the same revision (`private.card_production_revision(p.*) = r.source_revision`), with `total_produced > 0`, not quarantined, and a source URL.
3. **Admission** `[:76-88]`, first match wins:

| Admission | When |
|---|---|
| `reference_only` | the review's disposition is `reference` |
| `family_unconfirmed` | the normalized model is set and differs from the model key; or the model text is not the key and does not start with it; or the model text is longer than the key, the normalized model is blank, and the review is not a variant-scoped one that lists exactly the rest of the model text |
| `variant_unconfirmed` | a variant-scoped count, and the car has no trim, series or model suffix at all, or has one that is not among the review's variant labels |
| `body_unconfirmed` | the review requires a body and the car's `canonical_body_style` differs |
| `region_unconfirmed` | the review's `geographic_gate` is `us_scope_unresolved` or `market_unverified`; or it is `assembly_us` and the VIN decode does not say United States; or `assembly_mx` and it does not say Mexico |
| `eligible` | otherwise |

4. **Specificity** `[:89-98]`: variant 30, body 20, otherwise 10, plus 1 when a body is required. Only the most specific eligible rows compete `[:124]`.
5. **Decision** `[:126-132, :158-175]`:

| `scope_status` | When |
|---|---|
| the admission value | the row was not eligible |
| `broader_reference` | eligible, but less specific than the best |
| `conflicting_sources` | the best-ranked eligible rows report more than one distinct count |
| `selected` | the one chosen row: first by `geographic_gate = 'as_reported'`, then by id |
| `corroborating_source` | another best-ranked row with the same count |
| `unrated_range` | selected, but no scale row covers the count |
| `unreviewed` | a production row that matches year, make and model and has no review at its current revision `[:186-205]` |

`basis` in `vehicle_card_scarcity` is `trim` for a variant-scoped count, `body` for a body-scoped one, else `model_year` `[reg functions/vehicle_card_scarcity.sql:9-13]`.

### 4.4 What unrated means

`unrated` means **no production row was selected for this car**. It is not a claim that the car is common. It covers: no published count on file; a count with no review; a review that is reference-only; a family, variant, body or region the car's record cannot confirm; two sources that disagree; a vehicle whose make text does not equal an active canonical make name; a count that changed after its review; a quarantined count; a car whose `canonical_make_id` points at another make; a car with no model year; and a car that is private, merged into another, or not a vehicle.

- In the score it is 0 points, same as `common` (3.3, [cohort-score.md](cohort-score.md)).
- In the foil it maps to the `base` parallel, same as `common` (5.2, [foil.md](foil.md)).
- On the face no rarity symbol or count is printed for it. At the full step the set line carries only "Catalogue #<n>" (or the word "Catalogue") `[code S/TradingCard.swift:2869-2873]`. A car that also has no current cohort row gets an information icon where the set mark would be. The words "Production rarity unrated" print in the production panel `[code S/CardProductionEvidence.swift:105]`.

Each field of the car's record blocks only the counts that ask for it: trim, series or model suffix for a variant count; `canonical_body_style` where the review names a body; a decoded VIN for the 108 of 316 non-reference reviews that need proof of the assembly country. A `normalized_model` that names another family blocks every count; a blank one matters only when the model text is longer than the family name. The 21 reviews gated `us_scope_unresolved` can never be selected, whatever the car's record says `[reading of :76-88]`.

---
