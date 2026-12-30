# Island villa prices

What a St Barth villa costs a night, from the agencies' published season rates to the app's villa list. Schema `island` is
private; the app reads `public.v_unit_rates` (one villa's page) and `public.v_island_villa_price` (the list).

| Term | Grain | Meaning |
|---|---|---|
| `island.rate_period` | listing × source × read × ordinal | One published rate as it landed: season name, dates, amount, per week or night, rooms, minimum stay. Never edited. |
| `island.rate_correction` | agency × season name | What our reading of an agency got wrong, by what its own page prints: its currency (season empty) or a season's dates. Applies to reads before `read_before`. Rows come by migration. |
| `island.v_rate_latest` | rate | Rates still running from the newest read of each listing, corrected. `rooms` is what the rate is for, `villa_rooms` what the villa has. |
| `island.rate_left_out` | rate × reason | The nights on which a rate is not the price, and why. `{(,)}` is the whole rate. Written by the fold. |
| `public.v_unit_rates` | rate × stretch of nights | `v_rate_latest` without those nights. A season with nights left out in the middle comes as two rows. |
| `island.villa_price` | villa | Prices for the whole villa by date, 120 nights from tonight. Read through `v_island_villa_price`. |
| `villa_price.seasons` | villa × stretch of nights | The lowest price of each night, whoever asks it. Good for one night. `min` is said only when every agency at that price asks for a shortest stay. |
| `villa_price.agencies` | villa × agency × stretch of nights | Each agency's own prices, for the agencies that can be the cheapest for some stay. The price of a stay is the lowest average among those that price all its nights. |
| Whole villa | - | A rate for as many rooms as the villa has. A rate that names no rooms, or no dates, never sets the list price. |
| Far below / above | rate | Beyond anything the other agencies ask at any time, and under 0.3 of the lowest or over 5 times the highest on most nights they price. With no other agency near it: under an eighth or over ten times the middle price of its size. |

`public.island_fold_villa_prices()` writes `rate_left_out` and `villa_price` once a day and ends by holding the list against the
page, five nights and three stays of a week; the result is in `job_assay_readings`. The rates themselves were read once, on 2026-12-08. Before they are read again, two
parsers need the fix their correction rows describe: Hamaka's writes EUR for dollars, Elan's takes dates from the page's code
instead of its rate table.
