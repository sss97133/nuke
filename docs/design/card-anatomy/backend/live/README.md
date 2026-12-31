# Live card registry: index of the dump

What this is: a mechanical copy of what the live database holds for the printed card, for the sheets of this set to cite. It holds every table and view in schema `public` named `card_*` or `vehicle_card_*`, every function in `public` whose name contains `card`, their triggers and scheduled jobs, and the full rows of every rule table.

- Database: Supabase project `qkgaybvrernstplzjaam`, PostgreSQL 17.6. SELECT only; every query began with `set statement_timeout = '15s';` = True; one query at a time; 25 queries.
- Read window: 2026-12-30 22:53:54 AST to 2026-12-30 23:08:31 AST (UTC-4, results as logged). Each file's read time is in the table below. All clock times in this file are AST on 2026-12-30 unless a value is marked UTC.
- Repository compared: commit `2f3c49a71`, read only. Nothing in the repository or the database was changed.
- Exactness: no database value was typed by hand; each file was written by program from the query results. For each of the 39 functions the md5 of the `.sql` file equals `md5(pg_get_functiondef(oid))` computed in the database.

How each kind of fact is labelled in this file: **live** = a row or catalog entry read from the database at the time given; **computed** = counted by program over the copied rows or sources; **code** = read in the repository at the commit above, cited as path:line; **classification** = a label this dump assigned by the stated rule. Nothing here is from memory.

## Files

| file | holds | read from the database at (AST) |
|---|---|---|
| `tables.json` | 34 relations: kind, pg_class estimate, exact rows where dumped, comment, every column (type, nullability, default, comment), constraints, indexes, policies, grants, view definition, newest timestamp, class | columns and comments 22:56:54; constraints, indexes, policies, grants 22:57:25; newest timestamps 23:02:09; statistics 23:02:20 |
| `rows/<table>.json` (25 files) | all rows of each table under about 400 rows, as `to_jsonb(row)`, ordered by primary key | 23:01:15: card_density_steps, card_design_imprints, card_frame_layers, card_frame_zones, card_frames, card_state_marks, card_type_roles, card_zone_datums, card_zone_doctrine, card_zone_palettes, card_zone_requirements; 23:01:25: card_dress_points, card_dress_tiers, card_foil_inks, card_foil_parallels, card_foil_sets, card_market_price_quantiles, card_price_points, card_production_rarity_scale, card_venue_inks, card_venue_marks; 23:01:31: card_cabinet_board, card_claim_state, card_face_fold_state, card_number_state |
| `functions.json` | 39 functions: arguments, return type, language, security, volatility, comment, who may execute, md5 of source, what the body names and writes, call sites, live-against-main | metadata 22:57:56; sources 22:58:13 (names before card_l) and 22:58:28 (the rest) |
| `functions/<name>.sql` (39 files) | full source, `pg_get_functiondef` byte for byte, under one added comment line | same as the sources above |
| `triggers.json` | 6 user triggers, 64 internal foreign-key triggers, 1 trigger on a private card table | 22:58:43 |
| `jobs.json` | 10 `cron.job` rows containing "card", with the `job_registry` row of each card job | cron.job 22:58:57; job_registry 23:02:58 |
| `dependencies.json` | foreign keys into card tables, the view that reads them, pg_depend for SQL-body functions | 23:02:42 |
| not kept here | card objects outside the stated scope: `private.card_*` tables, `public.film_cartoon_idioms`, 7 functions that read card tables without "card" in a public name; section 9 lists them | catalog 22:59:14 to 23:00:10; sources 23:03:10; rows 23:03:35 |
| `migrations.json` | migration files on main naming a card object; what `supabase_migrations.schema_migrations` holds | 23:08:30 |
| `live_against_main.json` | each live function body compared with `supabase/migrations` and with the repository drift ledger | live side as functions.json; repository at `2f3c49a71` |
| not kept here | where the repository names each card object (iOS, web, edge functions, scripts as file:line; migrations and docs as files) | repository at `2f3c49a71` |

## 1. Tables and views

34 relations (live, pg_class, 22:56:54): 20 rule table, 9 fold, 3 state table, 1 view, 1 other: removal log.

The class is a **classification** by this rule: *state table* = one row keyed by a boolean id holding a job watermark; *fold* = one of the 39 live function bodies writes it; *rule table* = no live function body writes it, so its rows come from migrations; the removal log and the view are named as such. Rows: an exact count is the number of rows dumped at the read time; "est." is `pg_class.reltuples` and is not a count; "never analysed" means reltuples is -1.

| relation | kind | rows at read | pg_class estimate | class | written by | SELECT granted to anon / authenticated | phone reads the table directly at (code, `Sources/NukeCapture/`) | columns with a comment | purpose: the table comment, verbatim |
|---|---|---|---|---|---|---|---|---|---|
| `card_cabinet_board` | table | 6 | 6 | fold | `card_cabinet_board_keep`, `card_face_fold_forget` | no / no | no | 0/6 | Last count of each case for the 720 hour board: one row per case, rewritten by card_cabinet_board_keep. card_face_fold_forget takes a car out when it stops being public. Read through card_cabinets. |
| `card_claim_state` | table | 1 | 1 | state table | `card_claims_run` | yes / yes | no | 0/11 | The card-claims job's watermark over listing observations (ingested_at, id) and its first catch-up. Writer: card_claims_run(). |
| `card_county_stats` | table | est. 27,113 | 27,113 | fold | `card_county_fold_run` | yes / yes | no | 0/12 | Fold (card_county_fold_run): one row per county with make_key '' for every make, and one per lower(btrim(vehicles.make)) located there. located = public vehicles whose newest vehicle_location_observations row in the county has confidence >= 0.5 and is not a sighting; sold_* = auction_events outcome sold, not a duplicate, ended in the last 365 days, coalesce(winning_bid, hammer_price) > 0; live_now / asks_now = the newest vehicle_card_cohort row's listing_kind for cars on the board (market_pulse_live, classified_asks_live 720 h); zips = located per 5-digit ZIP on the all-makes row. Rewritten per county by its fold. |
| `card_county_vehicle_home` | table | est. 271,498 | 271,498 | fold | `card_county_home_refresh`, `sync_card_county_vehicle_home_attrs` | no / no | no | 1/7 | GB-15 r3: home county per board car for card_county_fold_run (NULL = probed, no qualifying observation). Derived; rebuilt by card_county_home_refresh(). |
| `card_density_steps` | table | 3 | never analysed | rule table | migrations | yes / yes | `CardDoctrine.swift:319` | 1/8 | How many card zones print at the size a card is drawn: a card at min_pt_per_mm or more (its width in pt / 63) prints the zones of card_zone_doctrine whose density_rank <= max_density_rank; compact_analysis prints the band as its bar alone (no sentence, no mark labels). The largest step whose min_pt_per_mm the card meets applies. |
| `card_design_imprints` | table | 6 | never analysed | rule table | migrations | yes / yes | no | 0/7 | **no comment** |
| `card_dress_points` | table | 26 | 26 | rule table | migrations | yes / yes | no | 0/7 | Points a card earns per axis case; the sum picks its dress tier (card_dress_tiers). Each axis is read from its own reader and gated by witness class: a seller's claim never moves dress. A card falls when its data moves (a price drop, engagement falling to the bottom quartile, a poor witnessed condition). |
| `card_dress_tiers` | table | 5 | 5 | rule table | migrations | yes / yes | no | 0/10 | Points (card_dress_points summed) to dress: the tier with the highest min_points at or under the sum. cabinet orders the feed (1 is the top case); a feed sorted by cabinet never shelves a grail beside a common. frames are card_frames keys the tier may wear (picked by make and model, so a model keeps one frame); parallel_tier picks the foil (card_foil_parallels). |
| `card_face_fold_state` | table | 1 | 1 | state table | `card_face_fold_run` | yes / yes | no | 0/10 | The card-face-fold job's watermarks (classified_asks_live.folded_at, vehicle_events.created_at), its newest-first fill cursor over the ask board (seen_at) and its counters. Writer: card_face_fold_run(). |
| `card_foil_inks` | table | 31 | never analysed | rule table | migrations | yes / yes | `CardFoil.swift:490` | 0/10 | Card foil ink: a make's badge or racing colour, else its country's racing colour. Read by vehicle_card_foil. |
| `card_foil_parallels` | table | 8 | 8 | rule table | migrations | yes / yes | `CardFoil.swift:488` | 0/11 | Card foil parallel by cited scarcity tier (vehicle_card_scarcity). Price never enters it. Read by vehicle_card_foil. |
| `card_foil_sets` | table | 8 | never analysed | rule table | migrations | yes / yes | `CardFoil.swift:485` | 0/10 | Card foil set by model year: the era picks the foil pattern. Read by vehicle_card_foil. |
| `card_frame_layers` | table | 105 | 96 | rule table | migrations | yes / yes | `CardZoneMap.swift:24` | 0/14 | The trading card's zone map and print layers: per frame, each layer's box on the 63x88 mm card, material, zone (card_frame_zones), the fact that sets it and why. frame_key * = every frame. |
| `card_frame_zones` | table | 43 | 40 | rule table | migrations | yes / yes | `TradingCard.swift:3133` | 0/10 | Each trading-card zone converted to a vehicle fact: the school element, the conversion, its reader and the reasoning. frame_key * = every frame. |
| `card_frames` | table | 6 | never analysed | rule table | migrations | yes / yes | no | 0/9 | Printed card frames (TradingCard.swift draws them). weight > 0: in the feed rotation; 0: gallery only. Read by vehicle_card_face. |
| `card_market_price_quantiles` | table | 26 | 19 | fold | `card_cohort_fold_run` | yes / yes | no | 0/8 | The whole market's sold-price quantiles, one row per as-of (card_cohort_fold_run refreshes it daily). reader names the population. |
| `card_number_families` | table | est. 206,567 | 206,567 | fold | `card_numbers_run`; outside scope: `public.vehicle_label_contact_repair` | yes / yes | no | 0/4 | Fold: cars numbered per make and model (the card number's total). Writer: card_numbers_run(). |
| `card_number_state` | table | 1 | 1 | state table | `card_numbers_run` | yes / yes | no | 0/6 | The card-numbers job's watermark and first catch-up time. Writer: card_numbers_run(). |
| `card_price_points` | table | 13 | never analysed | rule table | migrations | yes / yes | no | 0/6 | Price buckets a card cohort prints as its first term ("$15-20k"). [lo, hi) in US dollars. The bucket is a definition, not a name. |
| `card_production_demand` | view | not counted | never analysed | view |  | no / yes | no | 0/6 | Seeding queue for cited production counts: the live set's cards per make/model/year (latest cohort rows from the last 48 h), the cited rows that match, and status eligible_row \| reference_only \| no_cited_row. Sort by cards desc. Not a gate: vehicle_card_production_evidence admits each car. |
| `card_production_rarity_scale` | table | 6 | never analysed | rule table | migrations | yes / yes | no | 4/4 | Production-specific marks and exclusive count intervals. Unknown counts have no mark. Foil finishes and market dress are independent. |
| `card_state_marks` | table | 5 | never analysed | rule table | migrations | yes / yes | `CardMarks.swift:124` | 0/10 | The state a vehicle card prints as a mark: the word, the SF Symbol the phone draws, and the rule that picks it. Read by the iOS card (TradingCard.swift) like card_frame_zones. The first row in ord whose rule holds is printed. |
| `card_type_roles` | table | 9 | never analysed | rule table | migrations | yes / yes | no | 0/11 | Every type role a trading card prints (mm on the 63x88 face). card_zone_doctrine names a label and a value role per zone. min_scale is the floor a fit may shrink to; below it the value wraps or goes to the panel, it is never cut. |
| `card_venue_inks` | table | 14 | never analysed | rule table | migrations | yes / yes | `CardDoctrine.swift:257` | 0/7 | The ink of a venue: the most common saturated colour in its own mark (nuke.ag/source-logos/<mark_file>.png; opaque pixels, saturation over 0.25, 5-bit buckets, averaged). share is the saturated fraction of the mark's opaque pixels. A venue whose mark has no saturated colour (Bring a Trailer, Bonhams, RM Sotheby's, Gooding) has no row and the card keeps the make's ink. The card stock takes the venue's ink: where the car is listed is the market episode the card is in. |
| `card_venue_marks` | table | 36 | never analysed | rule table | migrations | yes / yes | no | 0/9 | Venue mark for a source label, normalised to lower-case letters and digits (the iOS rule). file_path is under https://nuke.ag. card_venue_inks.mark_file joins for the ink. Writers: migrations only. |
| `card_zone_datums` | table | 34 | never analysed | rule table | migrations | yes / yes | no | 0/4 | Which zone owns each datum a card can print. UNIQUE (datum_key): a datum has exactly one zone, so no face can print it twice. Owner rule 2026-12-04: "absolutely no repeat data allowed on a card". card_frame_repeats(frame) lists any frame layer that places a zone twice. |
| `card_zone_doctrine` | table | 13 | never analysed | rule table | migrations | yes / yes | `CardDoctrine.swift:331` | 1/19 | What a card zone is before any data goes in: purpose, shape, type roles, palette, capacity, overflow, absence and pinch rank (1 survives longest as cards shrink). overflow has no truncate member: a value that does not fit wraps, scales to its role's min_scale, or goes whole to the zone's panel with a count. card_frame_layers places each zone per frame; card_frame_zones says what data and reader fill it. |
| `card_zone_palettes` | table | 14 | never analysed | rule table | migrations | yes / yes | `CardDoctrine.swift:120` | 0/11 | The inks a zone takes per case. palette state: one case per card_state_marks.state_key plus final_day (a live lot inside its last 24 hours). palette band: one case per position of the bid in the similar-sales band. make_ink is the make's foil ink (vehicle_card_foil.ink); venue_ink is the venue's (card_venue_inks), falling back to make_ink; stock is the frame's card stock. |
| `card_zone_requirements` | table | 31 | never analysed | rule table | migrations | yes / yes | no | 0/12 | What a card zone needs before it prints: each required datum or asset with its source, identity key, provenance and freshness. A zone prints only when every blocking row holds; otherwise its card_zone_doctrine absence applies. Checked by card_zone_readiness(uuid[]). Writers: migrations only. |
| `vehicle_card_claims` | table | est. 72,323 | 72,323 | fold | `card_claims_run` | yes / yes | no | 2/13 | Fold: the newest classified listing observation (html_parse) that states a cylinder count or condition for a vehicle, those claims (the seller's), and its citation. Writer: card_claims_run() (job card-claims). Read by vehicle_card_face. |
| `vehicle_card_claims_removals` | table | est. 1,590 | 1,590 | other: removal log | `card_face_fold_run`, `log_vehicle_card_claims_removal` | no / no | no | 0/2 | **no comment** |
| `vehicle_card_cohort` | table | est. 376,650 | 376,650 | fold | `card_cohort_fold_run` | yes / yes | no | 3/26 | A card's set (cohort), dress and cabinet, per vehicle per as-of. A row is written when the cohort, the dress or the price changes, so the history shows a card changing set. The newest row is current. points holds each axis's case and points with its basis. Written only by card_cohort_fold_run. |
| `vehicle_card_face_fold` | table | est. 226,421 | 226,421 | fold | `card_face_fold_forget`, `card_face_fold_run`; outside scope: `public.vehicle_label_contact_repair` | yes / yes | no | 0/28 | Fold: vehicle_card_face_live output for each publicly readable car on the ask board (classified_asks_live), plus its card-number keys, so vehicle_card_face reads one narrow row per car. Holds no private, deleted or off-board car. Writer: card_face_fold_run() (job card-face-fold); trg_card_face_fold_forget removes a car the moment it stops being public. Reader: vehicle_card_face. |
| `vehicle_card_numbers` | table | est. 1,369,111 | 1,369,111 | fold | `card_numbers_run`; outside scope: `public.vehicle_label_contact_repair` | yes / yes | no | 0/5 | Fold: a vehicle's card number within its make and model, in the order Nuke recorded the vehicles. Writer: card_numbers_run() (job card-numbers). Read by vehicle_card_face. |

"Phone reads the table directly" is **code**: a `.from("<table>")` call in a `.swift` file under `apps/nuke-capture-ios` outside `Debug/`, found by a text search. A table with "no" there reaches the phone only through a function, or not at all.

### 1a. Larger tables: estimate and newest timestamp only

| table | pg_class.reltuples | heap bytes | primary key | timestamp column | newest value (UTC) | read at (AST) | how |
|---|---|---|---|---|---|---|---|
| `card_county_stats` | 27,113 | 4,464,640 | (county_fips, make_key) | `folded_at` | 2026-12-31T02:09:00.995712+00:00 | 23:02:42 | NOT a table read: the largest most-common value in pg_stats for folded_at (no index on the column); statistics last gathered 2026-12-31 02:09:33.561159+00 UTC |
| `card_county_vehicle_home` | 271,498 | 20,676,608 | (vehicle_id) | `probed_at` | 2026-12-31 02:09:00.995712+00 | 23:02:09 | max(column) answered by an index-only scan |
| `card_number_families` | 206,567 | 15,212,544 | (make_key, model_key) | `updated_at` | 2026-12-30 04:58:00.267981+00 | 23:02:20 | NOT a table read and NOT the current maximum: the upper bound of the pg_stats histogram, a sample taken at the last ANALYZE, whose time pg_stat_user_tables does not hold (last_autoanalyze None, last_analyze None). No index leads on this column. |
| `vehicle_card_claims` | 72,323 | 12,886,016 | (vehicle_id) | `folded_at` | 2026-12-31 03:00:00.551896+00 | 23:02:09 | max(column) answered by an index-only scan |
| `vehicle_card_claims_removals` | 1,590 | 98,304 | (vehicle_id) | `removed_at` | 2026-12-31 02:56:01.131205+00 | 23:02:09 | max(column) answered by an index-only scan |
| `vehicle_card_cohort` | 376,650 | 404,578,304 | (vehicle_id, as_of) | `as_of` | 2026-12-31 02:07:08.997841+00 | 23:02:09 | max(column) answered by an index-only scan |
| `vehicle_card_face_fold` | 226,421 | 94,486,528 | (vehicle_id) | `folded_at` | 2026-12-31 02:43:00.281519+00 | 23:02:09 | max(column) answered by an index-only scan |
| `vehicle_card_numbers` | 1,369,111 | 111,525,888 | (vehicle_id) | `numbered_at` | 2026-12-23 22:23:00.554663+00 | 23:02:20 | NOT a table read and NOT the current maximum: the upper bound of the pg_stats histogram, a sample taken at the last ANALYZE, whose time pg_stat_user_tables does not hold (last_autoanalyze None, last_analyze None). No index leads on this column. |

No row of these tables was read, counted or sampled. `pg_stat_user_tables.n_live_tup` is in `tables.json` but its counters restart on a statistics reset, so it is not a row count; use reltuples as an estimate only.

### 1b. The view

`card_production_demand` (live, 22:57:25): SELECT granted to anon no, authenticated yes. It aggregates over `vehicle_card_cohort` and `vehicles`, so it was not selected from; only its definition is recorded (`tables.json`, `view_definition`). Comment, verbatim: Seeding queue for cited production counts: the live set's cards per make/model/year (latest cohort rows from the last 48 h), the cited rows that match, and status eligible_row \| reference_only \| no_cited_row. Sort by cards desc. Not a gate: vehicle_card_production_evidence admits each car.

### 1c. Foreign keys between card tables

| from | constraint | definition (live, verbatim) |
|---|---|---|
| `private.card_print_editions` | `card_print_editions_design_key_frame_key_fkey` | FOREIGN KEY (design_key, frame_key) REFERENCES card_design_imprints(design_key, frame_key) |
| `public.vehicle_card_cohort` | `vehicle_card_cohort_dress_tier_fkey` | FOREIGN KEY (dress_tier) REFERENCES card_dress_tiers(tier_key) |
| `public.card_dress_tiers` | `card_dress_tiers_parallel_tier_fkey` | FOREIGN KEY (parallel_tier) REFERENCES card_foil_parallels(tier) |
| `public.card_production_rarity_scale` | `card_production_rarity_scale_tier_fkey` | FOREIGN KEY (tier) REFERENCES card_foil_parallels(tier) |
| `public.vehicle_card_cohort` | `vehicle_card_cohort_parallel_tier_fkey` | FOREIGN KEY (parallel_tier) REFERENCES card_foil_parallels(tier) |
| `public.film_cartoon_idioms` | `film_cartoon_idioms_set_key_fkey` | FOREIGN KEY (set_key) REFERENCES card_foil_sets(key) |
| `private.research_card_panels` | `research_card_panels_rule_frame_key_zone_key_fkey` | FOREIGN KEY (rule_frame_key, zone_key) REFERENCES card_frame_zones(frame_key, zone_key) |
| `public.card_design_imprints` | `card_design_imprints_frame_key_fkey` | FOREIGN KEY (frame_key) REFERENCES card_frames(key) |
| `private.research_card_panels` | `research_card_panels_frame_key_fkey` | FOREIGN KEY (frame_key) REFERENCES card_frames(key) |
| `public.vehicle_card_cohort` | `vehicle_card_cohort_frame_key_fkey` | FOREIGN KEY (frame_key) REFERENCES card_frames(key) |
| `public.vehicle_card_cohort` | `vehicle_card_cohort_market_quantiles_fkey` | FOREIGN KEY (market_quantiles) REFERENCES card_market_price_quantiles(as_of) |
| `public.vehicle_card_cohort` | `vehicle_card_cohort_price_bucket_fkey` | FOREIGN KEY (price_bucket) REFERENCES card_price_points(bucket_key) |
| `public.card_zone_doctrine` | `card_zone_doctrine_label_role_fkey` | FOREIGN KEY (label_role) REFERENCES card_type_roles(role_key) |
| `public.card_zone_doctrine` | `card_zone_doctrine_value_role_fkey` | FOREIGN KEY (value_role) REFERENCES card_type_roles(role_key) |
| `private.research_card_panels` | `research_card_panels_datum_key_fkey` | FOREIGN KEY (datum_key) REFERENCES card_zone_datums(datum_key) |
| `public.card_zone_datums` | `card_zone_datums_zone_key_fkey` | FOREIGN KEY (zone_key) REFERENCES card_zone_doctrine(zone_key) |

### 1d. Columns of the folds, the state tables and the removal log

Live, pg_attribute, 22:56:54. `name type` in column order; NOT NULL columns are marked `!`; a column comment follows in quotes where one exists. Defaults are in `tables.json`.

- `card_cabinet_board`: cabinet smallint!, cabinet_label text!, tier_key text, asks integer!, live_ids uuid[]!, as_of timestamp with time zone!
- `card_claim_state`: id boolean!, watermark_at timestamp with time zone!, watermark_id uuid!, walked bigint!, folded bigint!, caught_up_at timestamp with time zone, last_run_at timestamp with time zone, ebay_cursor_seen_at timestamp with time zone!, ebay_cursor_id uuid!, ebay_refolded bigint!, ebay_refold_done_at timestamp with time zone
- `card_county_stats`: county_fips text!, make_key text!, located integer!, sold_12m integer!, sold_p25 numeric, sold_p50 numeric, sold_p75 numeric, live_now integer!, asks_now integer!, zips jsonb, folded_at timestamp with time zone!, run_id text!
- `card_county_vehicle_home`: vehicle_id uuid!, county_fips text, probed_at timestamp with time zone!, zip text "ZIP of the home observation (never from a photo GPS); same rule as card_county(uuid).zip", zip_v smallint!, make_key text, is_public_active boolean
- `card_face_fold_state`: id boolean!, asks_at timestamp with time zone!, events_at timestamp with time zone!, fill_cursor timestamp with time zone!, filled_at timestamp with time zone, folded bigint!, dropped bigint!, last_run_at timestamp with time zone, last_run_ms integer, last_due integer
- `card_market_price_quantiles`: as_of timestamp with time zone!, n integer!, p50 numeric!, p75 numeric!, p90 numeric!, p97 numeric!, p99 numeric!, reader text!
- `card_number_families`: make_key text!, model_key text!, total integer!, updated_at timestamp with time zone!
- `card_number_state`: id boolean!, watermark_at timestamp with time zone!, watermark_id uuid!, numbered bigint!, caught_up_at timestamp with time zone, last_run_at timestamp with time zone
- `card_production_demand`: make text, model text, year integer, cards integer, cited_rows integer, status text
- `vehicle_card_claims`: vehicle_id uuid!, observation_id uuid!, source_url text, observed_at timestamp with time zone!, trust numeric, cylinders smallint, condition text, engine_text text, engine_text_liters numeric(3,1), folded_at timestamp with time zone!, checked_at timestamp with time zone, title_status text "The title status the listing states (eBay item specific "Vehicle Title"), the seller's words lower-cased. Cited by observation_id.", seller_type text "Who the listing says sells the car (eBay item specific "For Sale By": dealer, private seller), lower-cased. Cited by observation_id."
- `vehicle_card_claims_removals`: vehicle_id uuid!, removed_at timestamp with time zone!
- `vehicle_card_cohort`: vehicle_id uuid!, as_of timestamp with time zone!, listing_kind text!, price numeric "The price that buckets the cohort: for a live lot the similar-sales median when the band rests on 5 or more sales, else the current bid; for a classified its ask. NOT the lot's own price: see own_price.", price_basis text!, price_bucket text, market_quantiles timestamp with time zone, decade text, body text, cohort_key text!, cohort_label text!, produced integer, rarity_tier text!, production_url text, watchers integer, engagement_case text!, condition_case text!, identity_case text!, points jsonb!, points_total smallint!, dress_tier text!, cabinet smallint!, frame_key text!, parallel_tier text!, own_price numeric "The lot's own price when the row was written: the current bid on a live lot, the ask on a classified. Unit: USD. Grain: one cohort row. Clock: as_of. Reader: none at call time (card_zone_readiness reads the live sources); price is the cohort's bucketing price.", own_price_basis text "Source of own_price (market_pulse_live current_bid; classified_asks_live current_price (platform)). NULL with own_price."
- `vehicle_card_face_fold`: vehicle_id uuid!, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb!, trim text, body text, photos integer!, seen integer!, vin_present boolean!, vin_confidence integer, card_make_key text, card_model_key text, card_n integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, folded_at timestamp with time zone!, seller_type text
- `vehicle_card_numbers`: vehicle_id uuid!, make_key text!, model_key text!, n integer!, numbered_at timestamp with time zone!

## 2. Functions

39 functions in `public` have "card" in the name (live, pg_proc, 22:57:56); names overloaded: 0. Grouped by rule (**classification**, `functions.json` `group_basis`): 20 callable by the phone's roles (anon or authenticated) that write no card table, 7 fold writers, 2 helpers only the service role may execute, 4 trigger functions, 6 name matches that are not card functions.

Columns: *security* is definer or invoker; *grants* is anon / authenticated / service_role; *md5* is the first 12 hex of `md5(pg_get_functiondef)` (full value in `functions.json`). Comments are verbatim, cut at 300 characters where marked [cut]; the full comment is in `functions.json`.

### 2a. Readers the phone calls (8)

**code**: a non-comment line naming the function in the iOS sources outside `Debug/`, tests and fixtures.

| function | returns | language, security, volatility | grants | iOS call site | also called by | md5 | comment |
|---|---|---|---|---|---|---|---|
| `card_cabinets(p_hours integer, p_live_ids uuid[])` | TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[]) | plpgsql, definer, stable | yes / yes / yes | `Sources/NukeCapture/CardCabinets.swift:71` | nothing found | `3050b4479f0a` | The feed's cases (card_dress_tiers.cabinet; 0 = not shelved yet): per case the live lots with their vehicle ids and the asks on the board. The ordinary call reads card_cabinet_board (at most 50 minutes old; a car that stops being public leaves it by trigger). Another window, a caller's own live lots [cut] |
| `card_cohort(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, as_of timestamp with time zone, cohort_key text, cohort_label text, price numeric, pric [cut] | sql, invoker, stable | yes / yes / yes | `Sources/NukeCapture/CardDoctrine.swift:438` | nothing found | `e7a9d2df53a6` | Per vehicle (at most 200): its set (the cohort its data places it in, printed as its own definition), cabinet (1 top case to 5 commons; sort and section the feed by it), dress tier, frame and foil parallel, the points per axis with their basis, the production rarity with its source, and since when t [cut] |
| `card_county(p_vehicle_id uuid)` | jsonb | sql, definer, stable | yes / yes / yes | `Sources/NukeCapture/CardCounty.swift:60` | nothing found | `d2960aba05c3` | The card's county (vehicle_location_observations: the listing's place first, a photo's GPS for the county only) and its card_county_stats rows: every make, and the car's make. NULL county when none is recorded; NULL numbers until the county is folded. 20261204203500. |
| `card_lot_engagement_read(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, bids integer, bids_24h integer, bidders integer, comments integer, comments_24h integer [cut] | plpgsql, invoker, stable | yes / yes / yes | `Sources/NukeCapture/CardDoctrine.swift:99` | functions: `card_lot_engagement` | `3a7f811b1d8c` | One lot per input card, first 200 IDs. Engagement and an optional link to the same live event on a different eligible public record. The link authorizes no writes and asserts no vehicle identity. |
| `card_print_credit(p_design_key text, p_frame_key text, p_vehicle_id uuid, p_copy_id uuid)` | TABLE(design_key text, frame_key text, issuer_mark text, rights_holder text, publication_year integer, design_ [cut] | sql, invoker, stable | yes / yes / yes | `Sources/NukeCapture/CardPrintImprint.swift:17` | nothing found | `60cd9089327e` | Credits the given design. Physical edition and serial appear only for an exact published copy, frame and visible vehicle. No copies are inferred or issued on read. |
| `vehicle_card_face(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label t [cut] | sql, invoker, stable | yes / yes / yes | `Sources/NukeCapture/TradingCard.swift:304` | nothing found | `127ad0121057` | The printed face of each car's card (see vehicle_card_face_live for every field): the folded face (vehicle_card_face_fold) for board cars, the live face for the rest; the frame (card_frames), the number gate (card_number_state) and the family total stay live. At most 200 ids. |
| `vehicle_card_foil(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, set_key text, set_name text, pattern smallint, set_rule text, set_url text, ink text, i [cut] | sql, invoker, stable | yes / yes / yes | `Sources/NukeCapture/CardFoil.swift:178` | nothing found | `a8f17d5615e8` | The card foil for each car with a model year: set by era (card_foil_sets), ink by make or country (card_foil_inks), cut by make and model, parallel by cited scarcity (card_foil_parallels, vehicle_card_scarcity). At most 200 ids. |
| `vehicle_card_production_evidence(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, production_row_id uuid, source_revision text, reported_count integer, scope_status text [cut] | sql, invoker, stable | yes / yes / yes | `Sources/NukeCapture/CardProductionEvidence.swift:130` | functions: `vehicle_card_scarcity` | `2a0323889080` | Cited production candidates and exact source qualifiers for public cards; selected alone earns a rarity tier. Geography, measurements, conflicts and unknowns remain explicit. |

Full argument and return signatures of these readers (live, pg_proc, verbatim):

- `card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])` returns `TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])`
- `card_cohort(p_vehicle_ids uuid[])` returns `TABLE(vehicle_id uuid, as_of timestamp with time zone, cohort_key text, cohort_label text, price numeric, price_basis text, cabinet smallint, cabinet_label text, dress_tier text, frame_key text, parallel_key text, points_total smallint, points jsonb, rarity_tier text, produced integer, production_url text, set_since timestamp with time zone)`
- `card_county(p_vehicle_id uuid)` returns `jsonb`
- `card_lot_engagement_read(p_vehicle_ids uuid[])` returns `TABLE(vehicle_id uuid, bids integer, bids_24h integer, bidders integer, comments integer, comments_24h integer, questions integer, seller_replies integer, last_posted_at timestamp with time zone, thread_read_at timestamp with time zone, views integer, watchers integer, watch_rate numeric, page_basis text, page_read_at timestamp with time zone, discussion_auction jsonb)`
- `card_print_credit(p_design_key text, p_frame_key text, p_vehicle_id uuid, p_copy_id uuid DEFAULT NULL::uuid)` returns `TABLE(design_key text, frame_key text, issuer_mark text, rights_holder text, publication_year integer, design_source_url text, rights_url text, copy_id uuid, edition_code text, edition_name text, first_edition boolean, run_code text, serial_no integer, run_size integer, issued_on date, issue_source_url text, set_code text, edition_source_url text, run_source_url text, artwork_sha256 text, artwork_url text)`
- `vehicle_card_face(p_vehicle_ids uuid[])` returns `TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)`
- `vehicle_card_foil(p_vehicle_ids uuid[])` returns `TABLE(vehicle_id uuid, set_key text, set_name text, pattern smallint, set_rule text, set_url text, ink text, ink_name text, ink_basis text, ink_rule text, ink_url text, cut_deg real, cut_x real, cut_y real, parallel_key text, parallel_name text, sat real, ink_amount real, gold real, strength real, produced integer, tier text, basis text, production_url text)`
- `vehicle_card_production_evidence(p_vehicle_ids uuid[])` returns `TABLE(vehicle_id uuid, production_row_id uuid, source_revision text, reported_count integer, scope_status text, scope_kind text, period_kind text, geography text, uncertainty text, scope_label text, source_url text, tier text)`

### 2b. Readers the web or an edge function calls, the iOS sources do not (1)

| function | returns | language, security, volatility | grants | call sites (first 3) | also called by | md5 | comment |
|---|---|---|---|---|---|---|---|
| `vehicle_card_images(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, thumbnail_url text, medium_url text, image_url text, variants jsonb, is_primary boolean [cut] | sql, definer, stable | yes / yes / yes | `nuke_frontend/src/services/vehicleCardImages.ts:24`, `supabase/functions/feed-query/index.ts:476`, `nuke_frontend/src/components/organization/OrganizationAuctionsTab.test.tsx:64` | outside scope: `public.browse_source_read` | `500d8ff62af1` | One image per listed vehicle for a card or a row: the primary image the caller can see, else the earliest one the caller can see (thumbnail_url, medium_url, image_url, variants, is_primary, created_at). Visibility is the vehicle_images SELECT policies for a row with a vehicle, applied per vehicle: o [cut] |

### 2c. Callable by anon or authenticated, called from no client code on main (11)

These are readers and helpers the phone's roles are granted but that no iOS, web or edge source line calls by name; the column says what does call them (**computed** from the live bodies, `cron.job` and triggers).

| function | returns | language, security, volatility | grants | granted to PUBLIC | called by | md5 | comment |
|---|---|---|---|---|---|---|---|
| `assay_card_face_live_folds(p_max_missing integer, p_stale_after interval, p_max_stale integer, p_raise boolean)` | jsonb | plpgsql, definer, stable | yes / yes / yes | yes | jobs: `cron-notice-risk-watch` | `1c23c675c6ec` | **no comment** |
| `card_cohorts_with_current_production(p_vehicle_ids uuid[])` | SETOF vehicle_card_cohort | sql, invoker, stable | yes / yes / yes | no | functions: `card_cohort`, `vehicle_card_face`, `vehicle_card_foil` | `83cbc0798a11` | Current card cohorts only when their retained production inputs agree with the source-scoped reader. Old history remains queryable as history. |
| `card_frame_repeats(p_frame text)` | TABLE(zone_key text, layers text[]) | sql, invoker, stable | yes / yes / yes | yes | nothing found | `1efafcf6075d` | Zones that a frame's live layers place more than once (so their datums would print twice). Empty is the rule. |
| `card_listing_engine_phrase(p_text text, p_model text)` | jsonb | sql, invoker, immutable | yes / yes / yes | yes | functions: `card_claims_run`, `vehicle_card_face_fold_compute`, `vehicle_card_face_live` | `9f2bbb44d1f5` | The engine phrase a listing text names ("4.3 L V6", "350 V8"), as written, and its litres; NULL when none, when two different displacements are named, or when a three-digit number is the model's own (p_model). Read by card_claims_run(). |
| `card_listing_horsepower(p_text text)` | integer | sql, invoker, immutable | yes / yes / yes | yes | functions: `card_zone_readiness`, `vehicle_card_face_fold_compute`, `vehicle_card_face_live` | `18aa84ad002b` | **no comment** |
| `card_listing_specs(p_text text)` | jsonb | plpgsql, invoker, immutable | yes / yes / yes | yes | functions: `vehicle_card_face_fold_compute`, `vehicle_card_face_live` | `245965df1cd8` | **no comment** |
| `card_lot_engagement(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, bids integer, bids_24h integer, bidders integer, comments integer, comments_24h integer [cut] | plpgsql, invoker, stable | yes / yes / yes | no | functions: `card_zone_readiness` | `d8f63ce6322a` | Per vehicle (at most 200 a call): the lot's own thread folded to counts and the listing page counts. The lot is the open event of any venue filed under the vehicle or carrying its listing URL, else the event that closed in the last 72 hours (page_basis says which). Thread rows match by auction_event [cut] |
| `card_zone_coverage(p_vehicle_ids uuid[])` | TABLE(zone_key text, cards integer, ready integer, ready_pct numeric, top_missing jsonb) | sql, definer, stable | no / yes / yes | no | nothing found | `a79555081842` | For the given cards (at most 500): per zone, how many can print today and the five most common missing requirements. |
| `card_zone_readiness(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, zone_key text, status text, absence_action text, missing text[]) | plpgsql, definer, stable | no / yes / yes | no | functions: `card_zone_coverage` | `5692823ba8b1` | Per vehicle and zone: ready, or absent with the doctrine absence action and the missing requirement keys (card_zone_requirements). Price reads the lot's own price from the live sources; the venue resolves through source_alias_mapping; model provenance reads field_evidence. At most 500 vehicles per c [cut] |
| `vehicle_card_face_live(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label t [cut] | plpgsql, invoker, stable | yes / yes / yes | yes | functions: `vehicle_card_face` | `dd96936cfe00` | The card face computed from the vehicle row, its events and the claim and number folds (the one definition of the face). The Title stat falls back to the listing's claim; seller_type is the listing's. vehicle_card_face serves it for ids the face fold does not hold; card_face_fold_run folds its outpu [cut] |
| `vehicle_card_scarcity(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, produced integer, tier text, basis text, production_row_id uuid, source_url text) | sql, invoker, stable | yes / yes / yes | yes | functions: `card_cohort_fold_run`, `card_cohorts_with_current_production`, `card_zone_readiness`, `vehicle_card_foil` | `20099d006963` | A model-year or supported variant production count from an exact reviewed source revision. Unmatched, disputed and nonproduction measures never determine card scarcity. |

### 2d. Fold writers (7)

| function | returns | language, security, volatility | grants | cron job (live) | writes (regex over the live body) | also called by | md5 | comment |
|---|---|---|---|---|---|---|---|---|
| `card_cabinet_board_keep()` | integer | sql, invoker, volatile | no / no / yes | `card-cabinet-board` (job 1020, `2-59/15 * * * *`, active) | `card_cabinet_board` (delete, insert, update) | nothing found | `f869dfd1105e` | Rewrites card_cabinet_board from card_cabinets_count(720). Cron card-cabinet-board. |
| `card_claims_run(p_batch integer)` | integer | plpgsql, definer, volatile | no / no / yes | `card-claims` (job 826, `*/4 * * * *`, active) | `card_claim_state` (update); `vehicle_card_claims` (delete, insert, update) | nothing found | `a2c64ce372e5` | Writer of vehicle_card_claims: walks listing observations past the watermark and folds the newest classified cylinder and condition claims per vehicle. Job card-claims. |
| `card_cohort_fold_run(p_asks integer)` | jsonb | plpgsql, definer, volatile | no / no / yes | `card-cohort-fold` (job 835, `7 * * * *`, active) | `card_market_price_quantiles` (insert); `vehicle_card_cohort` (insert) | nothing found | `cdeff5cee276` | Folds each board card's set (cohort), dress and cabinet into vehicle_card_cohort: the live board whole and up to p_asks asks of the 72-hour window, oldest fold first. Writes a row only on change. Cron card-cohort-fold. |
| `card_county_fold_run(p_budget_ms integer)` | jsonb | plpgsql, definer, volatile | no / no / yes | `card-county-fold` (job 839, `9 * * * *`, active) | `card_county_stats` (delete, insert) | nothing found | `d04112de0554` | Job (cron card-county-fold): refolds card_county_stats for the counties of the board's cars, stalest first, each at most every 6 hours, within p_budget_ms. 20261204203500. |
| `card_county_home_refresh(p_limit integer, p_use_ccb boolean)` | integer | plpgsql, definer, volatile | no / no / yes | no cron job names it | `card_county_vehicle_home` (insert, update) | `card_county_fold_run` | `07e4d5aae29d` | **no comment** |
| `card_face_fold_run(p_batch integer, p_sweep integer, p_fill integer)` | integer | plpgsql, definer, volatile | no / no / yes | `card-face-fold` (job 829, `13,43 * * * *`, active) | `vehicle_card_face_fold` (delete, insert); `vehicle_card_claims_removals` (delete); `card_face_fold_state` (update) | nothing found | `1238065e4b27` | Writer of vehicle_card_face_fold: refolds asks the board refolded, cars whose claims or events changed (p_batch each), the newest-first fill of the board (p_fill) and the p_sweep oldest faces, 200 cars a chunk under a 25 s budget, through vehicle_card_face_live. Publicly readable board cars only. Jo [cut] |
| `card_numbers_run(p_batch integer)` | integer | plpgsql, definer, volatile | no / no / yes | `card-numbers` (job 820, `3-59/5 * * * *`, active) | `card_number_state` (update); `vehicle_card_numbers` (insert); `card_number_families` (insert) | nothing found | `6823938c0b1c` | Writer of vehicle_card_numbers / card_number_families: numbers the next batch of vehicles past the watermark, in the order Nuke recorded them. Job card-numbers. |

### 2e. Helpers only the service role may execute (2)

| function | returns | language, security, volatility | grants | called by | md5 | comment |
|---|---|---|---|---|---|---|
| `card_cabinets_count(p_hours integer, p_live_ids uuid[])` | TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[]) | sql, definer, stable | no / no / yes | functions: `card_cabinet_board_keep`, `card_cabinets` | `503763048796` | Counts live lots and asks into their cases (card_dress_tiers.cabinet; 0 = not shelved yet). About 1.3 s warm, 12 s cold: card_cabinet_board_keep runs it, phones read card_cabinets. |
| `vehicle_card_face_fold_compute(p_vehicle_ids uuid[])` | TABLE(vehicle_id uuid, headline_value text, headline_label text, headline_basis text, horsepower integer, torq [cut] | plpgsql, definer, stable | no / no / yes | functions: `card_face_fold_run` | `ce0cfa3a4267` | **no comment** |

### 2f. Trigger functions (4)

| function | returns | language, security, volatility | grants | trigger | writes | md5 | comment |
|---|---|---|---|---|---|---|---|
| `card_face_fold_forget()` | trigger | plpgsql, definer, volatile | no / no / yes | `trg_card_face_fold_forget` on `public.vehicles`, `trg_card_face_fold_forget_delete` on `public.vehicles` | `vehicle_card_face_fold` (delete); `card_cabinet_board` (update) | `e67c68cb7561` | Trigger on vehicles: a car that stops being public, or is deleted, leaves vehicle_card_face_fold and card_cabinet_board at once. |
| `card_frame_layers_zone_check()` | trigger | plpgsql, invoker, volatile | yes / yes / yes | `trg_card_frame_layers_zone_check` on `public.card_frame_layers` | nothing | `0f652fe2521c` | **no comment** |
| `log_vehicle_card_claims_removal()` | trigger | plpgsql, definer, volatile | no / no / yes | `trg_log_vehicle_card_claims_removal` on `public.vehicle_card_claims` | `vehicle_card_claims_removals` (insert) | `902ae73ad1c6` | **no comment** |
| `sync_card_county_vehicle_home_attrs()` | trigger | plpgsql, definer, volatile | no / no / yes | `trg_sync_card_county_vehicle_home_attrs` on `public.vehicles`, `trg_sync_card_county_vehicle_home_del` on `public.vehicles` | `card_county_vehicle_home` (update) | `31a0b6a5add4` | **no comment** |

### 2g. Name matches that are not card functions (6)

Their names contain "card" inside another word (scorecard, jaccard, product_card, day_card) and their bodies name no card relation or function. They are copied only because the copy was made by name.

| function | language, security | grants | extension | comment |
|---|---|---|---|---|
| `get_day_card_context(p_vehicle_id uuid, p_date date)` | plpgsql, invoker | yes / yes / yes |  | Returns context for DayCard.tsx ANALYSIS section narrative composer. Provides session position in build arc + comparable signals. Per P10 spec. |
| `ingestion_scorecard_misc_v1(p_uid uuid)` | sql, definer | no / no / yes |  | Ingestion scorecard: uploads landed in the last 7 days, last auto-filing (capture_landing_sets.applied_at), and the phone library inventory by drain state. Coun [cut] |
| `ingestion_scorecard_window_v1(p_uid uuid, p_from timestamp with time zone, p_to timestamp with time zone)` | sql, definer | no / no / yes |  | Ingestion scorecard: counts of one owner's vehicle_images created in [p_from, p_to): rows and unique rows (not duplicate, not superseded) with an original-sourc [cut] |
| `jaccard_distance(bit, bit)` | c, invoker | yes / yes / yes | vector | **no comment** |
| `receipt_item_product_card(p_item uuid)` | plpgsql, definer | no / no / yes |  | Internal qualified receipt-to-catalog reader. Exact supplier/SKU/product-line and latest retained page remain required. Unavailable stock bytes suppress only th [cut] |
| `work_order_part_product_card(p_work_order_part_id uuid)` | sql, definer | no / no / yes |  | Internal: the current product link of a job part as a card for the open job readers; null when none. |

## 3. Triggers

Live, pg_trigger, 22:58:43. 6 user triggers; all enabled = True. The other 64 are PostgreSQL's internal foreign-key triggers (listed in `triggers.json`).

| trigger | on | function | enabled | files in supabase/migrations naming the trigger | definition (verbatim) |
|---|---|---|---|---|---|
| `trg_card_frame_layers_zone_check` | `public.card_frame_layers` | `card_frame_layers_zone_check` | enabled | 1 | CREATE TRIGGER trg_card_frame_layers_zone_check BEFORE INSERT OR UPDATE ON card_frame_layers FOR EACH ROW EXECUTE FUNCTION card_frame_layers_zone_check() |
| `trg_log_vehicle_card_claims_removal` | `public.vehicle_card_claims` | `log_vehicle_card_claims_removal` | enabled | 0 | CREATE TRIGGER trg_log_vehicle_card_claims_removal AFTER DELETE ON vehicle_card_claims REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION log_vehicle_card_claims_removal() |
| `trg_card_face_fold_forget` | `public.vehicles` | `card_face_fold_forget` | enabled | 1 | CREATE TRIGGER trg_card_face_fold_forget AFTER UPDATE OF is_public, deleted_at ON vehicles FOR EACH ROW WHEN (old.is_public IS TRUE AND old.deleted_at IS NULL AND NOT (new.is_public IS TRUE AND new.deleted_at IS NULL)) EXECUTE FUNCTION card_face_fold_forget() |
| `trg_card_face_fold_forget_delete` | `public.vehicles` | `card_face_fold_forget` | enabled | 1 | CREATE TRIGGER trg_card_face_fold_forget_delete AFTER DELETE ON vehicles FOR EACH ROW WHEN (old.is_public IS TRUE) EXECUTE FUNCTION card_face_fold_forget() |
| `trg_sync_card_county_vehicle_home_attrs` | `public.vehicles` | `sync_card_county_vehicle_home_attrs` | enabled | 0 | CREATE TRIGGER trg_sync_card_county_vehicle_home_attrs AFTER UPDATE OF make, is_public, deleted_at, status ON vehicles FOR EACH ROW WHEN (old.make IS DISTINCT FROM new.make OR old.is_public IS DISTINCT FROM new.is_public OR old.deleted_at IS DISTINCT FROM new.deleted_at OR old.status IS DISTINCT FROM new.status) EXECUTE FUNCTION sync_card_county_vehicle_home_attrs() |
| `trg_sync_card_county_vehicle_home_del` | `public.vehicles` | `sync_card_county_vehicle_home_attrs` | enabled | 0 | CREATE TRIGGER trg_sync_card_county_vehicle_home_del AFTER DELETE ON vehicles FOR EACH ROW EXECUTE FUNCTION sync_card_county_vehicle_home_attrs() |

One more on a private card table (live, 23:02:42): CREATE TRIGGER validate_card_print_copy BEFORE INSERT ON private.card_print_copies FOR EACH ROW EXECUTE FUNCTION private.validate_card_print_copy().

## 4. Scheduled jobs

Live, cron.job, 22:58:57: 10 rows contain "card"; 7 are card jobs, all active = True. `job_registry` read at 23:02:58.

| job | id | schedule | active | command (verbatim) | registry owner | registry status | max runtime ms | max runs per hour | defined in (registry) |
|---|---|---|---|---|---|---|---|---|---|
| `card-cabinet-board` | 1020 | `2-59/15 * * * *` | yes | `SET statement_timeout = '60s'; SELECT public.card_cabinet_board_keep()` | ios | active | 45000 | 4 | supabase/migrations/20261230041500_card_cabinets_kept_board.sql |
| `card-claims` | 826 | `*/4 * * * *` | yes | `SET client_min_messages = error; SET statement_timeout = '45s'; SELECT public.card_claims_run(5000)` | skylar | active | 10000 | 23 | supabase/migrations/20261203045300_vehicle_card_claims.sql |
| `card-cohort-fold` | 835 | `7 * * * *` | yes | `SET client_min_messages = error; SET statement_timeout = '50s'; SELECT public.card_cohort_fold_run(3000)` | skylar | active | 76000 | 3 | supabase/migrations/20261204143000_card_cohort_dress_cabinet_fold.sql |
| `card-county-fold` | 839 | `9 * * * *` | yes | `SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.card_county_fold_run(30000)` | skylar | active | 83000 | 6 | supabase/migrations/20261204203500_card_cabinets_and_county.sql |
| `card-face-fold` | 829 | `13,43 * * * *` | yes | `SET client_min_messages = error; SET statement_timeout = '50s'; SELECT public.card_face_fold_run(1000, 300, 3000)` | skylar | active | 55000 | 7 | supabase/migrations/20261203120500_card_face_fold.sql |
| `card-numbers` | 820 | `3-59/5 * * * *` | yes | `SET client_min_messages = error; SET statement_timeout = '45s'; SET lock_timeout = '5s'; SELECT public.card_numbers_run(500)` | skylar | active | 9000 | 20 | supabase/migrations/20261202233000_card_frame_zones.sql |
| `cron-notice-risk-watch` | 836 | `23 * * * *` | yes | `SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.assay_cron_notice_risk(); SELECT public.assay_source_species_unlabelled(); SELECT public.assay_card_face_live_folds(50, interval '36 hours', 500)` | skylar | active | 32000 | 2 | supabase/migrations/20261204213100_cron_notice_risk_prefix_and_watch.sql |

Registry purpose and budget basis of each card job (live, `job_registry`, verbatim):

| job | purpose | budget basis |
|---|---|---|
| `card-cabinet-board` | Counts live lots and asks into the six cases the Nuke app opens on, so card_cabinets answers from a table. | Four runs a clock hour. Its last four runs took 10.4, 6.8, 7.9 and 9.2 s (cron.job_run_details, 2026-12-30 03:27 to 03:42 UTC), so an hour costs about 34 s, 1% of the day. A run that fails leaves the last board, and after 50 minutes the reader counts for itself. |
| `card-claims` | Writer of vehicle_card_claims: walks listing observations past the watermark and folds the newest classified cylinder and condition claims per vehicle. Job card-claims. | outage 2026-12-21: the db_share breach is one run frozen about 957 s by the whole-instance stall 05:28-05:44Z; without it the job used a fraction of its budget. Same budget kept. Prior basis: gb32 seed 2026-12-16 from cron.job_run_details 2026-12-09 18:17Z..2026-12-16 19:30Z: 2525 runs, 5 failed, worst daily p95 6126 ms, peak 15 runs in one hour, peak daily DB-time share 0.0044. Budget: runtime 1.5x p95, runs/hour 1.5x peak, window 6 scheduled periods (6-48 h), failure rate 0.34 (policy: more than one run in three), DB share 2x peak day. |
| `card-cohort-fold` | Folds each board card's set (cohort), dress and cabinet into vehicle_card_cohort: the live board whole and up to p_asks asks of the 72-hour window, oldest fold first. Writes a row only on change. Cron card-cohort-fold. | gb32 seed 2026-12-16 from cron.job_run_details 2026-12-09 18:17Z..2026-12-16 19:30Z: 336 runs, 19 failed, worst daily p95 50027 ms, peak 2 runs in one hour, peak daily DB-time share 0.0089. Budget: runtime 1.5x p95, runs/hour 1.5x peak, window 6 scheduled periods (6-48 h), failure rate 0.34 (policy: more than one run in three), DB share 2x peak day. |
| `card-county-fold` | Job (cron card-county-fold): refolds card_county_stats for the counties of the board's cars, stalest first, each at most every 6 hours, within p_budget_ms. 20261204203500. | gb32 seed 2026-12-16 from cron.job_run_details 2026-12-09 18:17Z..2026-12-16 19:30Z: 673 runs, 99 failed, worst daily p95 55131 ms, peak 4 runs in one hour, peak daily DB-time share 0.0236. Budget: runtime 1.5x p95, runs/hour 1.5x peak, window 6 scheduled periods (6-48 h), failure rate 0.34 (policy: more than one run in three), DB share 2x peak day. |
| `card-face-fold` | Writer of vehicle_card_face_fold: refolds asks the board refolded, cars whose claims or events changed (p_batch each), the newest-first fill of the board (p_fill) and the p_sweep oldest faces, 200 cars a chunk under a 25 s budget, through vehicle_card_face_live. Publicly readable board cars only. Job card-face-fold. | GB-33 2026-12-16: 24h measured 144 runs (every 10 min), p95 38.6 s, max 50.1 s (its 50 s timeout), 3,144 s = 2.1% of cron time, 5 timeouts. Share cap 1.5x measured. |
| `card-numbers` | Writer of vehicle_card_numbers / card_number_families: numbers the next batch of vehicles past the watermark, in the order Nuke recorded them. Job card-numbers. | outage 2026-12-21: the db_share breach is one run frozen about 957 s by the whole-instance stall 05:28-05:44Z; without it the job used a fraction of its budget. Same budget kept. Prior basis: gb32 seed 2026-12-16 from cron.job_run_details 2026-12-09 18:17Z..2026-12-16 19:30Z: 2019 runs, 3 failed, worst daily p95 5720 ms, peak 13 runs in one hour, peak daily DB-time share 0.0038. Budget: runtime 1.5x p95, runs/hour 1.5x peak, window 6 scheduled periods (6-48 h), failure rate 0.34 (policy: more than one run in three), DB share 2x peak day. |
| `cron-notice-risk-watch` | Raises when v_cron_notice_risk has a row (a multi-statement cron command that can send a notice mid-run and stall the pg_cron launcher). Read-only. Run hourly by cron-notice-risk-watch. 20261204213000. | gb32 seed 2026-12-16 from cron.job_run_details 2026-12-09 18:17Z..2026-12-16 19:30Z: 169 runs, 169 failed, worst daily p95 21112 ms, peak 1 runs in one hour, peak daily DB-time share 0.0022. Budget: runtime 1.5x p95, runs/hour 1.5x peak, window 6 scheduled periods (6-48 h), failure rate 0.34 (policy: more than one run in three), DB share 2x peak day. |

Rows that matched the text but are not card jobs: `cab-close-read` (job 1010, `2-59/5 * * * *`): the text "card" appears only inside: cardinality; `craigslist-search-cards` (job 830, `1-59/5 * * * *`): the text "card" appears only inside: cards, craigslist-search-cards; `profile-quality-scorecard-hourly` (job 694, `13 */6 * * *`): the text "card" appears only inside: profile-quality-scorecard-hourly. Their commands are in `jobs.json`.

`done_checks` rows mentioning card: none. `stack_needs` rows mentioning card: none (live, 23:02:58).

## 5. What the rule rows hold (digest; the full rows are in `rows/`)

Every cell below is copied from the dumped rows (**live**, read times in the Files table). Long prose columns (`rule`, `reasoning`, `conversion`, `method`, `purpose`) are left out here unless shown; they are in the row files.

### 5a. Frames: `card_frames` (6 rows)

| key | name | school | weight | retired_at | run_id |
|---|---|---|---|---|---|
| arcane | Arcane | Fantasy TCG, 2014 creature-frame grammar | 0 |  | card-frames-20261202 |
| battle | Battle | Anime battle cards, 1990s prism-sticker and 2017 battle-card grammar | 2 |  | card-frames-20261202 |
| creature | Creature | Monster TCG, 1999 base-set grammar | 2 |  | card-frames-20261202 |
| house | Nuke | The house frame: the working group's skeleton B (63 x 88, 2 mm frame, 6:5 photo) | 1 |  | card-frames-20261202 |
| stages | Stages | Anime battle CCG, 2000 main-personality grammar | 2 |  | card-frames-20261202 |
| tech | Tech | Anime battle CCG, 2014 revival grammar | 2 |  | card-frames-20261202 |

Table comment: Printed card frames (TradingCard.swift draws them). weight > 0: in the feed rotation; 0: gallery only. Read by vehicle_card_face.

### 5b. Zones: `card_zone_doctrine` (13 rows), ordered by density rank

| zone_key | density_rank | purpose_class | shape | label_role | value_role | palette_key | capacity_lines | capacity_figures | overflow | absence | yields_to | photo_fit | tap | retired_at |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| art | 1 | art | window |  |  | cell | 0 | 0 | scale | print_unknown |  | fit | gallery |  |
| name | 1 | identity | plate | name_sub | name | cell | 2 | 0 | wrap_then_scale | print_unknown |  |  | profile |  |
| price | 1 | market | plate | label | figure | band | 1 | 1 | scale | print_unknown |  |  | price sheet |  |
| source | 1 | provenance | mark |  | micro | cell | 1 | 0 | scale | print_unknown |  |  | source sheet |  |
| state | 1 | state | tab |  | state | state | 1 | 1 | scale | print_unknown |  |  | state panel |  |
| analysis | 2 | market | bar | label | verdict | band | 2 | 3 | wrap_then_scale | print_unknown |  |  | why sheet |  |
| engagement | 3 | engagement | cell_row | label | figure_small | cell | 2 | 4 | to_panel | yield | specs |  | activity panel |  |
| figure | 3 | identity | hex | label | figure | band | 2 | 1 | scale | omit |  |  | field panel |  |
| make | 4 | identity | mark |  |  | cell | 1 | 0 | scale | omit |  |  | make panel |  |
| location | 5 | provenance | line |  | micro | cell | 1 | 0 | scale | omit |  |  | county map |  |
| specs | 6 | spec | line | label | spec | cell | 1 | 4 | to_panel | omit |  |  | specs panel |  |
| set | 7 | set | line |  | micro | cell | 1 | 2 | to_panel | omit |  |  | set panel |  |
| imprint | 8 | provenance | mark | label | spec | cell | 1 | 1 | to_panel | omit |  |  | imprint panel |  |

### 5c. Datums by zone: `card_zone_datums` (34 rows)

| zone_key | datums |
|---|---|
| `analysis` | band, estimate, heat |
| `art` | photos |
| `engagement` | bidders, bids, comments, views, watchers |
| `figure` | headline |
| `imprint` | design_credit, print_copy |
| `location` | location |
| `make` | make |
| `name` | model, year |
| `price` | price |
| `set` | card_number, cohort, production, tier |
| `source` | venue |
| `specs` | color, drive, engine, interior, mileage, seller_type, title_status, transmission |
| `state` | clock, days_on_market, no_reserve, state_mark |

### 5d. What each zone needs before it prints: `card_zone_requirements` (31 rows)

| zone_key | req_key | req_kind | blocking | identity_key | freshness | retired_at |
|---|---|---|---|---|---|---|
| analysis | estimate_or_band | datum | yes | vehicles.id | the estimator's writer_at |  |
| art | gated_photo | asset | yes | vehicle_images.id |  |  |
| bar | same_as_specs | gate | yes | vehicles.id |  |  |
| counts | photos_seen_vin | datum | yes | vehicles.id |  |  |
| credit | photo_source | datum | yes | vehicle_images.id |  |  |
| cylinders | cylinders | datum | yes | vehicles.id |  |  |
| engagement | thread_or_page_counts | datum | yes | vehicles.id |  |  |
| figure | horsepower | datum | yes | vehicles.id |  |  |
| flavor | listing_words | datum | yes | vehicle_observations.id |  |  |
| imprint | design_imprint | asset | yes | card_design_imprints.design_key |  |  |
| location | location | datum | yes | vehicles.id |  |  |
| make | canonical_make | datum | yes | canonical_makes.id |  |  |
| make | period_make_mark | asset | yes | vehicle_visual_assets.id \| vehicle_identity_marks.id |  |  |
| move | same_as_analysis | gate | yes | vehicles.id |  |  |
| move2 | same_as_state_clock | gate | yes | vehicles.id |  |  |
| name | model_line | datum | yes | canonical_models.id |  |  |
| name | model_provenance | datum | yes | vehicles.id |  |  |
| name | period_model_lettering | asset | yes | vehicle_identity_marks.id |  |  |
| name | year | datum | yes | vehicles.id |  |  |
| price | band_palette | asset | yes | card_zone_palettes (palette_key, case_key) |  |  |
| price | price | datum | yes | vehicles.id | 7 days |  |
| seller | seller_type | datum | yes | vehicles.id |  |  |
| set | card_number | datum | yes | vehicle_card_numbers.vehicle_id |  |  |
| set | cited_production | datum | yes | production_row_id |  |  |
| set | rarity_tier_mark | asset | yes | card_production_rarity_scale.tier |  |  |
| source | venue_mark | asset | yes | card_venue_marks.label_key |  |  |
| specs | specs | datum | yes | vehicles.id | vehicle_card_face_fold.folded_at |  |
| state | clock | datum | yes | vehicles.id |  |  |
| state | listing_status | datum | yes | vehicles.id | 48 hours |  |
| state | state_mark | asset | yes | card_state_marks.state_key |  |  |
| title | title_status | datum | yes | vehicles.id |  |  |

### 5e. Zone to vehicle fact, per frame: `card_frame_zones` (43 rows)

| frame_key | rows | zone_key (ord) |
|---|---|---|
| `*` | 20 | state (1), name (2), figure (3), art (4), credit (5), move (6), move2 (7), bar (8), counts (9), flavor (10), set (11), seller (15), title (16), cylinders (17), source (19), analysis (20), make (21), engagement (22), specs (23), imprint (25) |
| `arcane` | 3 | mana (2), type (5), pt (7) |
| `battle` | 5 | cost (2), figure (3), combo (4), move (6), claims (18) |
| `creature` | 8 | state (1), figure (3), info (4), move (6), set (11), weakness (12), evolves (13), dex (14) |
| `house` | 1 | claims (18) |
| `stages` | 4 | level (3), move (6), pur (9), anger (10) |
| `tech` | 2 | bar (8), claims (18) |

**computed**: 33 distinct zone keys in `card_frame_zones`, 13 in `card_zone_doctrine`. In both: analysis, art, engagement, figure, imprint, make, name, set, source, specs, state. In `card_frame_zones` only (22): anger, bar, claims, combo, cost, counts, credit, cylinders, dex, evolves, flavor, info, level, mana, move, move2, pt, pur, seller, title, type, weakness. In `card_zone_doctrine` only (2): location, price. No foreign key joins `card_frame_zones.zone_key` or `card_frame_layers.zone_key` to `card_zone_doctrine` (section 1c lists every foreign key); trigger `trg_card_frame_layers_zone_check` checks layer zones in a function (`functions/card_frame_layers_zone_check.sql`).

### 5f. Print layers per frame: `card_frame_layers` (105 rows)

| frame_key | rows | live | retired | layers in print order: layer_key [material, zone_key] (retired ones struck) |
|---|---|---|---|---|
| `*` | 3 | 3 | 0 | board [board], publisher_imprint [mark, imprint], varnish [varnish] |
| `arcane` | 14 | 14 | 0 | border [ink], frame [field], title_bar [plate, name], year_pip [mark, mana], window_frame [metal], art [window, art], art_foil [foil, art], type_line [plate, type], set_mark [mark, set], rules_box [plate, move], specs [type, bar], flavor [type, flavor], pt [plate, pt], set_line [type, set] |
| `battle` | 16 | 16 | 0 | ground [field], burst [ink], band [metal], band_foil [foil], art [window, art], art_foil [foil, art], cost_gem [mark, cost], figure [type, figure], combo [plate, combo], phase_tab [metal, state], name_banner [plate, name], skill_panel [plate, move], specs [type, bar], set_mark [mark, set], set_line [type, set], credit [type, credit] |
| `creature` | 19 | 19 | 0 | border [metal], field [field], stage_tab [plate, state], name [type, name], figure [type, figure], type_badge [mark], window_frame [metal], art [window, art], art_foil [foil, art], info_strip [metal, info], cost [mark, move], move [type, move], move_rule [ink], move2 [type, move2], stat_band [plate, bar], flavor_box [plate, flavor], credit [type, credit], set_line [type, set], set_mark [mark, set] |
| `house` | 15 | 15 | 0 | border [field], paper [plate], keyline [ink], name [type, name], wordmark [type, name], header_rule [ink], art [window, art], art_foil [foil, art], price [type], clock [type, move2], counts_rule [ink], counts [plate, counts], credit [type, credit], set_line [type, set], set_mark [mark, set] |
| `stages` | 14 | 14 | 0 | border [field], keyline [metal], night [ink], name_bar [plate, name], level [metal, level], art [window, art], art_foil [foil, art], ladder [plate, move], text_panel [plate], price [type], specs [type, bar], flavor [type, flavor], set_line [type, set], set_mark [mark, set] |
| `tech` | 24 | 16 | 8 | ground [field], ~~art~~ [window, art], art_v2 [window, art], ~~art_foil~~ [foil, art], art_foil_v2 [foil, art], ~~fade~~ [ink], fade_v2 [ink], frame [metal], frame_foil [foil], ink_keyline [ink], level [mark, figure], ~~phase_tab~~ [plate, state], state_plate [plate, state], ~~name_plate~~ [plate, name], name_plate_v2 [plate, name], ~~price_cell~~ [plate], spec_row [type, specs], ~~clock_cell~~ [plate, move2], market_panel [plate, analysis], engagement_row [plate, engagement], ~~hex_cells~~ [plate, bar], set_mark [mark, set], set_line [type, set], ink_name [type] |

**computed**: materials over all rows: type 26, plate 24, mark 12, ink 10, foil 9, metal 9, window 7, field 6, board 1, varnish 1. Layer zone keys: 22 distinct; in `card_zone_doctrine`: analysis, art, engagement, figure, imprint, name, set, specs, state; not in it: bar, combo, cost, counts, credit, flavor, info, level, mana, move, move2, pt, type; not in `card_frame_zones`: none. Frames whose live layers carry each doctrine zone: analysis: tech; art: arcane, battle, creature, house, stages, tech; engagement: tech; figure: battle, creature, tech; imprint: *; location: none; make: none; name: arcane, battle, creature, house, stages, tech; price: none; set: arcane, battle, creature, house, stages, tech; source: none; specs: tech; state: battle, creature, tech. Retired rows: tech.art, tech.art_foil, tech.clock_cell, tech.fade, tech.hex_cells, tech.name_plate, tech.phase_tab, tech.price_cell. Box columns are x_mm, y_mm, w_mm, h_mm on the 63 x 88 mm card; `driven_by` names the fact that sets each layer (row files).

### 5g. Density steps, state marks, type roles

`card_density_steps` (3 rows):

| step_key | min_pt_per_mm | max_density_rank | compact_analysis | proven_min_pt_per_mm | rule |
|---|---|---|---|---|---|
| full | 4.6 | 9 | no |  | About 290 pt wide and up (real size is 380 pt): every zone. |
| mid | 3.6 | 5 | no |  | About 227 to 290 pt: the spec row and the set's words drop; the rarity mark stays. |
| thumb | 0 | 2 | yes | 2.86 | Under about 227 pt (the Duo cover screen draws 180 pt): photo, state, name, price with its band bar, venue mark. |

`card_state_marks` (5 rows), in `ord`; comment says the first row whose rule holds is printed:

| ord | state_key | label | symbol | rule | reader | retired_at |
|---|---|---|---|---|---|---|
| 1 | status_unknown | Status unknown | questionmark.circle | The feed row says its live status could not be read (liveStatusUnavailable). | the feed row (ExploreFeedItem.liveStatusUnavailable) |  |
| 2 | live_no_reserve | No reserve | bolt.fill | An open auction lot (ends_at in the future) that the venue lists with no reserve. | market_pulse_live (no_reserve, ends_at) |  |
| 3 | live | Live | dot.radiowaves.left.and.right | An open auction lot (ends_at in the future). | market_pulse_live (ends_at) |  |
| 4 | ended | Ended | flag.checkered | An auction lot whose ends_at has passed and whose result is not on the row yet. | market_pulse_live (ends_at) |  |
| 5 | for_sale | For sale | tag | A classified listing with an asking price (the ask board). | classified_ask_board |  |

`card_type_roles` (9 rows):

| role_key | size_mm | weight | width | letter_case | digits | min_scale | purpose | retired_at |
|---|---|---|---|---|---|---|---|---|
| figure | 2.9 | heavy | condensed | as_written | monospaced | 0.8 | A headline number: the bid, the level, a count. |  |
| figure_small | 2 | heavy | condensed | as_written | monospaced | 0.85 | A count inside a cell of a row. |  |
| label | 1.2 | black | expanded | upper | proportional | 0.9 | The name of a figure or a spec, printed above or beside it. |  |
| micro | 1.3 | bold | condensed | as_written | monospaced | 0.9 | Footer lines: set, number, ink, the panel count of specs that did not fit. |  |
| name | 2.7 | heavy | condensed | upper | proportional | 0.85 | The model line: the subject of the card. |  |
| name_sub | 1.5 | bold | expanded | upper | monospaced | 0.9 | The year or trim under the name when the level hex does not carry it. |  |
| spec | 1.4 | bold | condensed | as_written | proportional | 0.85 | A spec value in the spec row. |  |
| state | 1.5 | black | expanded | upper | monospaced | 0.9 | The state mark and its clock on one plate. |  |
| verdict | 1.4 | semibold | standard | as_written | monospaced | 0.85 | One sentence placing a figure against its cohort (position, multiple). |  |

### 5h. Palettes: `card_zone_palettes` (14 rows)

| palette_key | case_key | fill_hex | ink_hex | accent_hex | gradient | texture | rule | retired_at |
|---|---|---|---|---|---|---|---|---|
| band | above_high |  | #FFFFFF | #FF9F0A | none | none | Bid over the band's p90. |  |
| band | below_low |  | #FFFFFF | #64D2FF | none | none | Bid under the band's p10. |  |
| band | cold |  | #FFFFFF | #64D2FF | none | none | Within 120 hours of the close, the bid is 0.8x or less of where similar lots sat at this hour. |  |
| band | high_half |  | #FFFFFF | #FFD60A | none | none | Bid between the median and p90. |  |
| band | hot |  | #FFFFFF | #FF453A | none | none | Within 120 hours of the close, the bid is 1.25x or more of where similar lots sat at this hour (the board's bid curve). |  |
| band | low_half |  | #FFFFFF | #5AC8FA | none | none | Bid between p10 and the median. |  |
| band | no_band |  | #FFFFFF | #8E8E93 | none | none | No similar-sales band for this lot: the panel prints the bid and says the band is missing. |  |
| cell | stock | stock | #FFFFFF | make_ink | none | tooth | A recessed cell on the frame's stock; its label in the make's ink. |  |
| state | ended | #3A3A3C | #FFFFFF | #AEAEB2 | bevel | none | The clock has passed and no result is on the row: grey plate, no clock. |  |
| state | final_day | #E8590C | #FFFFFF | #FFE066 | bevel | mottle | An open lot with under 24 hours left: the plate turns to signal orange and the clock to yellow. |  |
| state | for_sale | venue_ink | #FFFFFF | #FFFFFF | bevel | mottle | An ask: the venue's ink (card_venue_inks), else the make's; the plate carries days on market where the row has a listed date. |  |
| state | live | #B3261E | #FFFFFF | #FFB4A9 | bevel | mottle | An open lot: red plate, white type, the clock in the same plate. |  |
| state | live_no_reserve | #B3261E | #FFFFFF | #FFE066 | bevel | mottle | No reserve: the live plate with the bolt mark in yellow; the bid at the close is the sale. |  |
| state | status_unknown | #3A3A3C | #FFFFFF | #FFD60A | bevel | none | The live status could not be read: grey plate with the question mark in yellow; no clock is printed. |  |

### 5i. Dress: points, tiers, price buckets, market quantiles

`card_dress_points` (26 rows):

| axis | case_key | points | rule |
|---|---|---|---|
| age | under_25 | 0 | Under 25 model years old. |
| age | classic_25 | 1 | 25 model years or older. |
| age | pre_1975 | 2 | Model year before 1975. |
| condition | witnessed_bottom | -2 | Witnessed condition in the bottom quartile of its year, make and model. |
| condition | not_witnessed | 0 | No witnessed condition (a seller's claim does not count). |
| condition | witnessed_top | 1 | Witnessed condition in the top quartile of its year, make and model. |
| engagement | bottom_quartile | -1 | Watchers in the bottom quartile at the same price point. |
| engagement | middle | 0 | Watchers between the quartiles. |
| engagement | none | 0 | No engagement reader for this listing (classified asks). |
| engagement | top_quartile | 1 | Watchers in the top quartile of open lots at the same price point. |
| identity | unresolved | -1 | A classified ask whose make and model did not resolve to a market family. |
| identity | resolved | 0 | Identity placed in a market family, or an auction house's lot. |
| price | below_p50 | 0 | Price under the whole market's sold median. |
| price | no_price | 0 | No price on any reader. |
| price | p50_p75 | 1 | Price from the median to p75 of sold cars. |
| price | p75_p90 | 2 | p75 to p90. |
| price | p90_p97 | 3 | p90 to p97. |
| price | p97_p99 | 4 | p97 to p99. |
| price | p99_plus | 5 | The top 1% of sold prices. |
| rarity | common | 0 | 100,000 or more built. |
| rarity | unrated | 0 | No cited production row. |
| rarity | uncommon | 1 | 10,000 to 99,999 built. |
| rarity | rare | 2 | 1,000 to 9,999 built. |
| rarity | ultra | 3 | 100 to 999 built. |
| rarity | grail | 4 | Under 100 built. |
| rarity | one_off | 5 | One built. |

`card_dress_tiers` (5 rows), by cabinet:

| cabinet | cabinet_label | tier_key | min_points | frames | parallel_tier | ornament | rule |
|---|---|---|---|---|---|---|---|
| 1 | Top case | grail | 8 | ["tech"] | ultra | gold | Eight points or more: the metal frame in gold. |
| 2 | Premium case | premium | 6 | ["tech"] | rare | bevel_metal | Six points: the metal frame and the make's ink refractor. |
| 3 | Foil case | foil | 4 | ["stages", "battle"] | uncommon | bevel | Four points: a decorated frame and the refractor. |
| 4 | Open shelf | standard | 2 | ["house", "creature"] | common | keyline | Two points (an old car at a low price, or a mid-price modern car with attention): a simple frame and the base foil. |
| 5 | Commons | plain | -99 | ["house"] | plain | none | Earned nothing: the house frame, plain stock, no foil. |

`card_price_points` (13 rows), `bucket_key` [lo, hi) label: u5k [0, 5000) "Under $5k"; k5_10 [5000, 10000) "$5–10k"; k10_15 [10000, 15000) "$10–15k"; k15_20 [15000, 20000) "$15–20k"; k20_30 [20000, 30000) "$20–30k"; k30_50 [30000, 50000) "$30–50k"; k50_75 [50000, 75000) "$50–75k"; k75_100 [75000, 100000) "$75–100k"; k100_150 [100000, 150000) "$100–150k"; k150_250 [150000, 250000) "$150–250k"; k250_500 [250000, 500000) "$250–500k"; k500_1m [500000, 1000000) "$500k–1M"; m1_plus [1000000, none) "$1M+".

`card_market_price_quantiles` (26 rows, one per `as_of`; a fold output, written by `card_cohort_fold_run`). Oldest and newest row:

| as_of (UTC) | n | p50 | p75 | p90 | p97 | p99 | reader |
|---|---|---|---|---|---|---|---|
| 2026-12-04T14:07:00.43331+00:00 | 376017 | 25850 | 53750 | 105000 | 230000 | 487000 | clean_vehicle_prices: is_sold and best_price > 0, every source and year |
| 2026-12-30T12:07:00.535808+00:00 | 473746 | 25000 | 50600 | 99000 | 211200 | 440000 | clean_vehicle_prices: is_sold and best_price > 0, every source and year |

### 5j. Foil and rarity

`card_foil_sets` (8 rows), by year:

| key | name | year_min | year_max | pattern | rule | retired_at |
|---|---|---|---|---|---|---|
| brass | Brass |  | 1918 | 5 | Brass Era (to the end of the First World War): engine-turned guilloche, the jewelled finish on brass-era dashes. |  |
| deco | Deco | 1919 | 1945 | 6 | Vintage and pre-war (1919-1945): an Art Deco sunburst, rays from one point. |  |
| atomic | Atomic | 1946 | 1959 | 7 | Post-war (1946-1959): Atomic Age starbursts scattered over the card. |  |
| wave | Wave | 1960 | 1972 | 8 | Sixties to the muscle-car peak (1960-1972): an op-art wave refractor. |  |
| stripe | Stripe | 1973 | 1983 | 9 | Malaise era (1973-1983): tape-stripe graphics, parallel bands across the card. |  |
| prism | Prism | 1984 | 1995 | 10 | Eighties and early nineties (1984-1995): a prism refractor of triangular facets. |  |
| xfractor | X-Fractor | 1996 | 2009 | 11 | Late nineties and noughties (1996-2009): the X-Fractor cross-hatch grid of 1997. |  |
| speckle | Speckle | 2010 |  | 12 | Modern (2010 on): a fine speckle refractor. |  |

`card_foil_parallels` (8 rows; primary key `tier`):

| tier | key | name | pattern | sat | ink_amount | gold | strength | rule |
|---|---|---|---|---|---|---|---|---|
| common | base | Base |  | 0.35 | 0.25 | 0 | 0.55 | 100,000 or more built: the set's base foil |
| grail | superfractor | Superfractor | 4 | 1 | 0.2 | 0.75 | 1 | Under 100 built: the gold spiral |
| one_off | one_of_one | 1 of 1 | 3 | 1 | 0.3 | 1 | 1 | One built: etched gold |
| plain | none | None |  | 0 | 0 | 0 | 0 | No dress earned: plain stock, no foil (card_dress_tiers plain). |
| rare | ink | Ink refractor |  | 0.9 | 0.75 | 0 | 0.85 | 1,000 to 9,999 built: the rainbow in the make's ink |
| ultra | gold | Gold |  | 0.7 | 0.2 | 1 | 0.95 | 100 to 999 built: gold |
| uncommon | refractor | Refractor |  | 1 | 0.15 | 0 | 0.75 | 10,000 to 99,999 built: full rainbow |
| unrated | base | Base |  | 0.35 | 0.25 | 0 | 0.55 | No cited production: the set's base foil |

`card_production_rarity_scale` (6 rows):

| tier | production_range | mark_key | mark_description |
|---|---|---|---|
| one_off | [1,2) | gold_rosette_one | Single 1 in a gold rosette |
| grail | [2,100) | three_gold_stars | Three gold stars |
| ultra | [100,1000) | two_silver_stars | Two silver stars |
| rare | [1000,10000) | star | One star |
| uncommon | [10000,100000) | diamond | One diamond |
| common | [100000,) | dot | One dot |

`card_foil_inks` (31 rows): 9 keyed by country (Belgium, France, Germany, Italy, Japan, Netherlands, Sweden, United Kingdom, United States) and 22 keyed by `canonical_make_id` (a uuid; the make's name is not in this table). Distinct inks: 15. Check constraint: exactly one of the two keys is set.

`card_venue_inks` (14 rows): barrett-jackson #C22127, cars-and-bids #4AD291, classiccars-com #83090A, collecting-cars #3A82F6, craigslist #8B12CB, ebay-motors #FCB401, facebook_marketplace #0866FE, gateway-classic-cars #CA181E, gr-auto-gallery #D24446, hemmings #006341, ksl #0D73DA, mecum #FEF300, pcarmarket #CD2127, streetside-classics #004B8C. `card_venue_marks` (36 rows): 28 distinct mark files for 36 label keys; mark files with no ink row: autotrader-classics, barnfinds, bat, bonhams, broad-arrow, carandclassic, classic-com, classicdriver, gooding, hagerty-marketplace, jamesedition, motorious, rm-sothebys, sbx-cars.

### 5k. Imprint, cabinets and job state

`card_design_imprints` (6 rows):

| design_key | frame_key | issuer_mark | rights_holder | publication_year | design_source_url | rights_url |
|---|---|---|---|---|---|---|
| nuke-frame-2026-v1 | arcane | NUKE | NUKE LTD | 2026 | https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5 | https://nuke.ag/TERMS_OF_SERVICE.md |
| nuke-frame-2026-v1 | battle | NUKE | NUKE LTD | 2026 | https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5 | https://nuke.ag/TERMS_OF_SERVICE.md |
| nuke-frame-2026-v1 | creature | NUKE | NUKE LTD | 2026 | https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5 | https://nuke.ag/TERMS_OF_SERVICE.md |
| nuke-frame-2026-v1 | house | NUKE | NUKE LTD | 2026 | https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5 | https://nuke.ag/TERMS_OF_SERVICE.md |
| nuke-frame-2026-v1 | stages | NUKE | NUKE LTD | 2026 | https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5 | https://nuke.ag/TERMS_OF_SERVICE.md |
| nuke-frame-2026-v1 | tech | NUKE | NUKE LTD | 2026 | https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5 | https://nuke.ag/TERMS_OF_SERVICE.md |

`card_cabinet_board` (6 rows, read 23:01:31; a kept count written by `card_cabinet_board_keep`, not counted by this dump). `live_ids` is an array of vehicle ids; only its length is shown:

| cabinet | cabinet_label | tier_key | asks | live_ids (length) | as_of (UTC) |
|---|---|---|---|---|---|
| 0 | Not shelved yet |  | 854 | 3131 | 2026-12-31T02:47:00.419694+00:00 |
| 1 | Top case | grail | 7 | 0 | 2026-12-31T02:47:00.419694+00:00 |
| 2 | Premium case | premium | 315 | 5 | 2026-12-31T02:47:00.419694+00:00 |
| 3 | Foil case | foil | 4428 | 71 | 2026-12-31T02:47:00.419694+00:00 |
| 4 | Open shelf | standard | 16960 | 215 | 2026-12-31T02:47:00.419694+00:00 |
| 5 | Commons | plain | 58367 | 225 | 2026-12-31T02:47:00.419694+00:00 |

`card_claim_state` (1 row, read 23:01:31): id=yes, folded=121455, walked=1083165, last_run_at=2026-12-31T03:00:00.551896+00:00, caught_up_at=2026-12-03T10:44:00.261439+00:00, watermark_at=2026-12-31T02:57:55.886779+00:00, watermark_id=8d1e86bb-a6d2-41f0-b053-50250fde193f, ebay_refolded=19286, ebay_cursor_id=02304efd-0cff-4660-8578-c6c3e123b540, ebay_cursor_seen_at=2026-10-15T12:08:09.188919+00:00, ebay_refold_done_at=2026-12-03T16:26:00.277257+00:00. Comment: The card-claims job's watermark over listing observations (ingested_at, id) and its first catch-up. Writer: card_claims_run().

`card_face_fold_state` (1 row, read 23:01:31): id=yes, folded=2059639, asks_at=2026-12-30T03:07:00.370013+00:00, dropped=35125, last_due=2232, events_at=2026-12-30T13:07:00.303036+00:00, filled_at=2026-12-03T15:31:00.233045+00:00, fill_cursor=2026-10-15T12:08:09.188919+00:00, last_run_at=2026-12-31T02:43:00.281519+00:00, last_run_ms=25213. Comment: The card-face-fold job's watermarks (classified_asks_live.folded_at, vehicle_events.created_at), its newest-first fill cursor over the ask board (seen_at) and its counters. Writer: card_face_fold_run().

`card_number_state` (1 row, read 23:01:31): id=yes, numbered=1767878, last_run_at=2026-12-31T02:58:00.338452+00:00, caught_up_at=2026-12-09T03:35:00.236639+00:00, watermark_at=2026-12-31T02:57:54.606725+00:00, watermark_id=a143c06d-5986-402c-9108-9793504b6435. Comment: The card-numbers job's watermark and first catch-up time. Writer: card_numbers_run().

## 6. Live function bodies against main

The task notes say the fold writers run bodies in production that no file on main holds. Checked mechanically (**computed**, `live_against_main.json`): for each live function, every `CREATE FUNCTION` in `supabase/migrations/*.sql` at `2f3c49a71` was found by regex and its dollar-quoted body compared by md5 with live `pg_proc.prosrc`; the live body was also searched verbatim in every migration file naming the function. Many card migrations do not restate a function: they read the live definition, apply `replace()` and execute the result, so the body that runs exists only in the database (**code**: for example `supabase/migrations/20261230235850_card_headline_cylinders.sql:26`). Those files are counted in the "patch it in place" column (heuristic: the file names the function and contains pg_get_functiondef or prosrc, EXECUTE and replace(). 

The repository keeps its own list of this, `scripts/ci/function-drift-accepted.tsv` (**code**; written at commit `aa2089db6`; columns: function, md5 of the live body, md5 of the latest migration body, 12 hex each). The last column says whether the live md5 read here equals the one that file records.

| function | group | live md5(prosrc) | result | newest file on main with CREATE FUNCTION | files after it that patch it in place | repository drift ledger |
|---|---|---|---|---|---|---|
| `assay_card_face_live_folds` | reader callable by phone roles | `5fda1e35d124` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261209170000_face_fold_live_first.sql` | 1: last `20261213045100_card_face_fold_changed_live_join.sql` | line 43: live 5fda1e35d124, migration 1fece5e03b21, same as live now |
| `card_cabinet_board_keep` | fold writer | `1ae142fda1ff` | live body = newest definition on main | `20261230070000_card_cabinets_read_six_rows.sql` | 0 | not listed |
| `card_cabinets` | reader callable by phone roles | `62e06c0fbbc1` | live body = newest definition on main | `20261230070000_card_cabinets_read_six_rows.sql` | 0 | not listed |
| `card_cabinets_count` | helper service role only | `dc3b5e9c47da` | NO DEFINITION ON MAIN: no migration file creates this function | none | 0 | not listed |
| `card_claims_run` | fold writer | `e61ba3268832` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261203124500_card_claims_ebay_specifics.sql` | 0 | line 189: live e61ba3268832, migration 3d48ee02e69e, same as live now |
| `card_cohort` | reader callable by phone roles | `b0835175eaed` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261204143000_card_cohort_dress_cabinet_fold.sql` | 2: last `20261230135500_car_rows_follow_the_car.sql` | line 190: live b0835175eaed, migration f122954da033, same as live now |
| `card_cohort_fold_run` | fold writer | `15909cf0f56f` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261204203500_card_cabinets_and_county.sql` | 3: last `20261230135500_car_rows_follow_the_car.sql` | line 191: live 15909cf0f56f, migration a18aad322263, same as live now |
| `card_cohorts_with_current_production` | reader callable by phone roles | SQL-standard body | not comparable by body: SQL-standard body (prosrc empty, stored parsed); defined in supabase/migrations/20261213120620_restore_card_cohort_row.sql | `20261213120620_restore_card_cohort_row.sql` | 0 | line 192: live d41d8cd98f00, migration 83e2989ddf91, same as live now |
| `card_county` | reader callable by phone roles | `5e8614e35320` | live body = newest definition on main | `20261204203500_card_cabinets_and_county.sql` | 1: last `20261209000100_card_county_home_counts_gb15.sql` | not listed |
| `card_county_fold_run` | fold writer | `60f005287356` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261208220500_card_county_home_gb15.sql` | 2: last `20261209000100_card_county_home_counts_gb15.sql` | line 193: live 60f005287356, migration f1c778690649, same as live now |
| `card_county_home_refresh` | fold writer | `6e325e2451e0` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261208220500_card_county_home_gb15.sql` | 2: last `20261209000100_card_county_home_counts_gb15.sql` | line 194: live 6e325e2451e0, migration -, same as live now |
| `card_face_fold_forget` | trigger function | `5dfbc037980e` | live body = newest definition on main | `20261230070000_card_cabinets_read_six_rows.sql` | 0 | not listed |
| `card_face_fold_run` | fold writer | `df959b12923d` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261209180000_face_fold_write_cap_and_minutes.sql` | 3: last `20261230135500_car_rows_follow_the_car.sql` | line 195: live df959b12923d, migration c181f3652b00, same as live now |
| `card_frame_layers_zone_check` | trigger function | `a88ab463bd6f` | live body = newest definition on main | `20261203124600_card_frame_layers.sql` | 0 | not listed |
| `card_frame_repeats` | reader callable by phone roles | `beaa07246caa` | live body = newest definition on main | `20261204131500_card_zone_doctrine_and_lot_engagement.sql` | 0 | not listed |
| `card_listing_engine_phrase` | reader callable by phone roles | `9a2ebfe042a2` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261203045300_vehicle_card_claims.sql` | 3: last `20261230235850_card_headline_cylinders.sql` | not listed |
| `card_listing_horsepower` | reader callable by phone roles | `8e8aa1af1ae8` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261209130000_figure_zone_listing_horsepower.sql` | 3: last `20261224235830_record_more_live_app_readers.sql` | line 196: live 8e8aa1af1ae8, migration b82db73b2851, same as live now |
| `card_listing_specs` | reader callable by phone roles | `80605e6af740` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261209160000_specs_parser_cvt_cast.sql` | 3: last `20261224235830_record_more_live_app_readers.sql` | line 197: live 80605e6af740, migration 20a6b93fcbe7, same as live now |
| `card_lot_engagement` | reader callable by phone roles | `b0fd19070fa2` | live body = newest definition on main | `20261228152207_card_lot_engagement_scope.sql` | 0 | not listed |
| `card_lot_engagement_read` | reader callable by phone roles | `6a58958029d1` | live body = newest definition on main | `20261228152207_card_lot_engagement_scope.sql` | 0 | not listed |
| `card_numbers_run` | fold writer | `90ae0816cdcf` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261202233000_card_frame_zones.sql` | 1: last `20261230013500_vehicle_label_contact.sql` | line 198: live 90ae0816cdcf, migration 68568c5c64cb, same as live now |
| `card_print_credit` | reader callable by phone roles | SQL-standard body | not comparable by body: SQL-standard body (prosrc empty, stored parsed); defined in supabase/migrations/20261205023812_card_print_imprints.sql | `20261205023812_card_print_imprints.sql` | 0 | line 199: live d41d8cd98f00, migration -, same as live now |
| `card_zone_coverage` | reader callable by phone roles | `f29cf462c68b` | live body = newest definition on main | `20261209012000_card_zone_gates.sql` | 0 | not listed |
| `card_zone_readiness` | reader callable by phone roles | `fce28bfffe66` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261209130000_figure_zone_listing_horsepower.sql` | 0 | line 200: live fce28bfffe66, migration 5390d573419a, same as live now |
| `log_vehicle_card_claims_removal` | trigger function | `5f7432456a00` | NO DEFINITION ON MAIN: no migration file creates this function | none | 0 | line 728: live 5f7432456a00, migration -, same as live now |
| `sync_card_county_vehicle_home_attrs` | trigger function | `478c1e6ce70c` | NO DEFINITION ON MAIN: no migration file creates this function | none | 0 | line 1145: live 478c1e6ce70c, migration -, same as live now |
| `vehicle_card_face` | reader callable by phone roles | `e4f121d78660` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261204143000_card_cohort_dress_cabinet_fold.sql` | 2: last `20261230235850_card_headline_cylinders.sql` | line 1282: live e4f121d78660, migration a42c6ab2b94a, same as live now |
| `vehicle_card_face_fold_compute` | helper service role only | `9d58324017c7` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261224025900_card_readers_main_level.sql` | 3: last `20261230235850_card_headline_cylinders.sql` | line 1283: live f74a924916fb, migration -, DIFFERS from live now |
| `vehicle_card_face_live` | reader callable by phone roles | `94a45c214db6` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261224235830_record_more_live_app_readers.sql` | 1: last `20261230235850_card_headline_cylinders.sql` | not listed |
| `vehicle_card_foil` | reader callable by phone roles | `51e92e75e9e2` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261204143000_card_cohort_dress_cabinet_fold.sql` | 1: last `20261205024718_card_cohort_scoped_production.sql` | line 1284: live 51e92e75e9e2, migration e8b427c46e9d, same as live now |
| `vehicle_card_images` | reader callable by phone roles | `25776b67d93d` | LIVE BODY IN NO FILE ON MAIN (function is defined on main with a different body) | `20261021030500_vehicle_card_images_gate_for_everyone.sql` | 2: last `20261213071000_org_image_eligibility.sql` | line 1285: live 25776b67d93d, migration fc8d6c1c4e02, same as live now |
| `vehicle_card_production_evidence` | reader callable by phone roles | SQL-standard body | not comparable by body: SQL-standard body (prosrc empty, stored parsed); defined in supabase/migrations/20261205024121_card_production_scope.sql | `20261205024121_card_production_scope.sql` | 1: last `20261205024718_card_cohort_scoped_production.sql` | line 1286: live d41d8cd98f00, migration -, same as live now |
| `vehicle_card_scarcity` | reader callable by phone roles | SQL-standard body | not comparable by body: SQL-standard body (prosrc empty, stored parsed); defined in supabase/migrations/20261205024718_card_cohort_scoped_production.sql | `20261205024718_card_cohort_scoped_production.sql` | 1: last `20261209024000_card_zone_gate_inputs.sql` | line 1287: live d41d8cd98f00, migration 83e2989ddf91, same as live now |

**computed**: of the 33 card functions, 9 run the body of the newest definition on main (`card_cabinet_board_keep`, `card_cabinets`, `card_county`, `card_face_fold_forget`, `card_frame_layers_zone_check`, `card_frame_repeats`, `card_lot_engagement`, `card_lot_engagement_read`, `card_zone_coverage`); 20 run a body that is in no migration file verbatim (`assay_card_face_live_folds`, `card_cabinets_count`, `card_claims_run`, `card_cohort`, `card_cohort_fold_run`, `card_county_fold_run`, `card_county_home_refresh`, `card_face_fold_run`, `card_listing_engine_phrase`, `card_listing_horsepower`, `card_listing_specs`, `card_numbers_run`, `card_zone_readiness`, `log_vehicle_card_claims_removal`, `sync_card_county_vehicle_home_attrs`, `vehicle_card_face`, `vehicle_card_face_fold_compute`, `vehicle_card_face_live`, `vehicle_card_foil`, `vehicle_card_images`); the rest have SQL-standard bodies, which PostgreSQL stores parsed and which cannot be compared as text. To state what a fold or a reader does, cite `functions/<name>.sql` (the live definition at the read time), not a migration file.

`supabase_migrations.schema_migrations` cannot stand in for this (live, 23:08:30): it holds 1,669 versions, the newest is 20261223112615, and 109 of the 118 migration files on main that name a card object are absent from it, including files whose objects are live. 1,128 versions in it match no file on main. Two recent card migrations were therefore checked against the live objects (**computed**). `supabase/migrations/20261230232500_card_face_fold_after_cohort.sql` (**code**: lines 25 and 30 set the 36-hour assay and the schedule `13,43 * * * *`): live `card-face-fold` schedule is `13,43 * * * *` and the live `cron-notice-risk-watch` command contains the 36-hour assay = True. `supabase/migrations/20261230235850_card_headline_cylinders.sql` (**code**: lines 22 and 39 skip a body that already has the change): live `vehicle_card_face_live` contains `type_cylinders` = True, live `vehicle_card_face_fold_compute` = True, live `card_listing_engine_phrase` has the hyphen form `[\s-]?` = True (sources read 22:58:28). Both read as in effect.

## 7. Surprises

1. **Tables with no comment** (live): `card_design_imprints`, `vehicle_card_claims_removals`. Tables where no column has a comment: `card_cabinet_board`, `card_claim_state`, `card_county_stats`, `card_design_imprints`, `card_dress_points`, `card_dress_tiers`, `card_face_fold_state`, `card_foil_inks`, `card_foil_parallels`, `card_foil_sets`, `card_frame_layers`, `card_frame_zones`, `card_frames`, `card_market_price_quantiles`, `card_number_families`, `card_number_state`, `card_price_points`, `card_production_demand`, `card_state_marks`, `card_type_roles`, `card_venue_inks`, `card_venue_marks`, `card_zone_datums`, `card_zone_palettes`, `card_zone_requirements`, `vehicle_card_claims_removals`, `vehicle_card_face_fold`, `vehicle_card_numbers`. Over all 34 relations, 12 of 333 columns have a comment.
2. **Card functions with no comment** (live): `assay_card_face_live_folds`, `card_county_home_refresh`, `card_frame_layers_zone_check`, `card_listing_horsepower`, `card_listing_specs`, `log_vehicle_card_claims_removal`, `sync_card_county_vehicle_home_attrs`, `vehicle_card_face_fold_compute`.
3. **Grants** (live): functions no API role may execute: none. Card functions only the service role may execute (12): `card_cabinet_board_keep`, `card_cabinets_count`, `card_claims_run`, `card_cohort_fold_run`, `card_county_fold_run`, `card_county_home_refresh`, `card_face_fold_forget`, `card_face_fold_run`, `card_numbers_run`, `log_vehicle_card_claims_removal`, `sync_card_county_vehicle_home_attrs`, `vehicle_card_face_fold_compute`. Granted to PUBLIC and SECURITY DEFINER: `assay_card_face_live_folds`, `card_county`. Executable by authenticated but not anon: `card_zone_coverage`, `card_zone_readiness`.
4. **Row security** (live): RLS is enabled on 33 of 33 tables. Granted SELECT to a role that no SELECT policy admits, so a direct table read returns no rows for it: `card_county_stats` (anon, authenticated). No SELECT grant to anon or authenticated at all: `card_cabinet_board`, `card_county_vehicle_home`, `vehicle_card_claims_removals`.
5. **Frames** (live, `card_frames`): 6 rows (arcane weight 0, battle weight 2, creature weight 2, house weight 1, stages weight 2, tech weight 2); none retired = True. The phone's enum has 7 cases (**code**: `apps/nuke-capture-ios/Sources/NukeCapture/TradingCard.swift:318` and `:319`: creature, battle, stages, tech, house, arcane, graded). Cases with no row in `card_frames`, `card_frame_layers`, `card_frame_zones` or `card_design_imprints`: graded. That is the seventh frame of the brief's "seven frames" (**code**: `docs/PRODUCT_BRIEF.md:77` in the working tree, a line another session added; not in the file at the commit). `card_dress_tiers.frames` names 5 of them (battle, creature, house, stages, tech); not named by any tier: arcane.
6. **Two zone vocabularies, no key between them** (computed, section 5e): `card_zone_doctrine` has 13 zones; `card_frame_zones` has 33 distinct zone keys of which 22 are not doctrine zones; doctrine zones with no `card_frame_zones` row: location, price. `card_zone_requirements` holds gate rows that tie old frame zones to doctrine zones (row file, req_kind `gate`: bar.same_as_specs, move.same_as_analysis, move2.same_as_state_clock).
7. **Doctrine zones without a layer** (computed, section 5f): no live `card_frame_layers` row on any frame carries the doctrine zones location, make, price, source; only frame `tech` has live layers for analysis, engagement, specs. Where those zones are drawn for the other frames is not in the registry rows; it is a question for the Swift reader.
8. **Retired layers** (live, `card_frame_layers`): 8 rows are retired, all on frame(s) tech; no row is retired in `card_frame_zones` = True. Section 5f shows which frames carry each doctrine zone in their live layers.
9. **One word, two ladders** (live rows): `card_dress_tiers.tier_key` (points: grail, premium, foil, standard, plain) and `card_foil_parallels.tier` / `card_production_rarity_scale.tier` (production: one_off, grail, ultra, rare, uncommon, common, plus plain and unrated in the parallels) share the keys grail, plain. Dress tier `grail` takes parallel tier `ultra`. Dress tier `plain` takes parallel tier `plain`.
10. **Duplicates** (computed): no function name is overloaded. `card_foil_parallels.key` repeats: `base` for tiers common, unrated. `card_venue_marks` maps 36 label keys onto 28 mark files (aliases by design). Indexes with the same definition after the index name on one table: none. Functions that hold the same rule in more than one body, by their own migration header (**code**: `supabase/migrations/20261230235850_card_headline_cylinders.sql:8`, "The rule stands twice, in the fold and in the live reader behind it"): `vehicle_card_face_fold_compute` and `vehicle_card_face_live`. `card_cabinets_count` is the earlier `card_cabinets` under a new name (**code**: `supabase/migrations/20261230041500_card_cabinets_kept_board.sql:16`).
11. **Estimates** (live): 15 tables have never been analysed (reltuples -1): `card_density_steps`, `card_design_imprints`, `card_foil_inks`, `card_foil_sets`, `card_frames`, `card_price_points`, `card_production_rarity_scale`, `card_state_marks`, `card_type_roles`, `card_venue_inks`, `card_venue_marks`, `card_zone_datums`, `card_zone_doctrine`, `card_zone_palettes`, `card_zone_requirements`. Estimates that differ from the dumped count: `card_frame_layers` estimate 96 against 105 rows; `card_frame_zones` estimate 40 against 43 rows; `card_market_price_quantiles` estimate 19 against 26 rows.
12. **Live objects with no migration on main** (computed, whole-word search of `supabase/migrations` at `2f3c49a71`): relations named in no migration file: `vehicle_card_claims_removals`; card functions no file creates: `card_cabinets_count`, `log_vehicle_card_claims_removal`, `sync_card_county_vehicle_home_attrs` (`card_cabinets_count` exists by `ALTER FUNCTION ... RENAME`, see above; the other two appear only in `scripts/ci/function-drift-accepted.tsv`); triggers named in no migration file: `trg_log_vehicle_card_claims_removal`, `trg_sync_card_county_vehicle_home_attrs`, `trg_sync_card_county_vehicle_home_del`.
13. **Rule tables the iOS app never names** (computed, whole-word search of `apps/nuke-capture-ios`): `card_design_imprints`, `card_dress_points`, `card_price_points`, `card_type_roles`, `card_venue_marks`, `card_zone_requirements`. The comment of `card_type_roles` reads: Every type role a trading card prints (mm on the 63x88 face). card_zone_doctrine names a label and a value role per zone. min_scale is the floor a fit may shrink to; below it the value wraps or goes to the panel, it is never cut.
14. **Print tables are empty** (live, 23:03:35): `private.card_print_editions` 0 rows, `private.card_print_runs` 0 rows, `private.card_print_copies` 0 rows. SQL-body functions and the card tables they depend on (pg_depend): `card_print_credit` on `card_design_imprints`, `vehicle_card_production_evidence` on `card_production_rarity_scale`, `card_cohorts_with_current_production` on `vehicle_card_cohort`.
15. **Registry text behind the schedule** (live): `card-face-fold` runs on `13,43 * * * *` in cron.job while its `job_registry.budget_basis` reads: "GB-33 2026-12-16: 24h measured 144 runs (every 10 min), p95 38.6 s, max 50.1 s (its 50 s timeout), 3,144 s = 2.1% of cron time, 5 timeouts. Share cap 1.5x measured." (max_runs_per_hour 7). `card_county_home_refresh` writes `card_county_vehicle_home` and no cron command names it; what calls it: functions: `card_county_fold_run`.
16. **The removal log is a queue** (computed from live bodies): `vehicle_card_claims_removals` is written by `card_face_fold_run` (delete), `log_vehicle_card_claims_removal` (insert); it has no comment and no migration on main.

## 8. Card objects outside the stated scope

The copy covers `public` relations named `card_*`/`vehicle_card_*` and `public` functions named `*card*`. These also hold or read card rules (live; not copied here):

| object | kind | rows (count(*) at read) | comment | note |
|---|---|---|---|---|
| `private.card_print_copies` | table | 0 | **no comment** | rows not copied here |
| `private.card_print_editions` | table | 0 | **no comment** | rows not copied here |
| `private.card_print_runs` | table | 0 | **no comment** | rows not copied here |
| `private.card_production_scope_reviews` | table | 408 | Reviewed meaning of one vehicle_production_data row revision. Changed fields included in card_production_revision require a fresh decision. Source pages can change without altering that digest. | rows not copied here |
| `private.research_card_panels` | table | 1 | One printed Explore panel detail per account-bound feed event. Actual rendered frame and tapped slot are recorded separately from the rule matched at admission. No field values or coordinates. | rows not read (account-bound) |
| `public.film_cartoon_idioms` | table | 8 | **no comment** | foreign key `set_key` to `card_foil_sets.key`; rows not copied here |

| function | language, security | anon / authenticated / service_role | card relations it names | card relations it writes (regex) | card functions it calls | source |
|---|---|---|---|---|---|---|
| `private.card_production_revision` | sql, invoker | yes / yes / yes | none | none | none | not copied here |
| `private.my_research_activity` | sql, invoker | no / yes / no | research_card_panels | none | none | not copied here |
| `private.record_my_research_batch` | plpgsql, definer | no / yes / no | card_frame_zones, card_frames, card_zone_datums, research_card_panels | research_card_panels (insert) | none | not copied here |
| `private.validate_card_print_copy` | plpgsql, invoker | no / no / no | card_print_editions, card_print_runs | none | none | not copied here |
| `public.browse_source_read` | plpgsql, definer | yes / yes / yes | none | none | vehicle_card_images | not copied here |
| `public.classified_ask_finds` | plpgsql, invoker | yes / yes / yes | card_dress_tiers, vehicle_card_claims, vehicle_card_cohort | none | none | not copied here |
| `public.vehicle_label_contact_repair` | plpgsql, definer | no / no / yes | card_number_families, vehicle_card_face_fold, vehicle_card_numbers | vehicle_card_numbers (delete, update); card_number_families (delete, insert); vehicle_card_face_fold (update) | none | not copied here |

11 more functions contain a `card_` token that is not a card object (for example a payment-card or rate-card column); they were not copied: `accounting_expense_footprints`, `field_coverage_snapshot_v1`, `financial_revenue_gate_rows`, `get_field_provenance`, `land_document_pages`, `receipt_type_signals`, `record_related_party_ledger_entry`, `related_party_ledger`, `text_code_decode_v2`, `vehicle_price_facts`, `visual_work_master_cost_fold`.

## 9. Not covered

- No row of the larger tables was read, counted or sampled (`vehicle_card_cohort`, `vehicle_card_face_fold`, `vehicle_card_claims`, `vehicle_card_numbers`, `vehicle_card_claims_removals`, `card_number_families`, `card_county_stats`, `card_county_vehicle_home`): estimates and newest timestamps only. What a folded row looks like must come from a single-key lookup by another reader.
- The view `card_production_demand` was not selected from.
- No function was executed. What a reader returns for a car is not in this dump; only its definition is.
- Job health and run history (`v_job_health`, `cron.job_run_details`, `job_governor_ledger`) were not read: whether each job last ran and passed is unknown here.
- Rows of `private.research_card_panels` were not read (count only).
- Schema USAGE for anon on schema `private`, and column-level grants beyond "any column select", were not read.
- The write analysis is a regex over function text: dynamic SQL, writes made through a called function, and writers outside these 39 functions (edge functions, migrations, other SQL functions) are not followed.
- Storage objects (venue mark files, make marks) and the Swift drawing code were not read.

