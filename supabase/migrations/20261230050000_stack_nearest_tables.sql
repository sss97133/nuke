-- Stack registry: a building block nobody has built names the closest thing that exists, and what that lacks.
--
-- Defect: since 2026-12-30 every agent session starts from v_stack_needs_open. For a missing building block the list says only "no table
-- declared for this substrate", which reads as an order for a new table. All 64 undeclared blocks were looked for in the live schema and in
-- docs/ that night: 53 have a close table, 11 have none, and 18 were already worked out in a document of this repo that nothing pointed to.
-- Fix: four columns, filled for every undeclared block.
--   nearest_table       the closest table or view; NULL when the search found none
--   nearest_lacks       what keeps it from being the block; with no table, what the search found
--   nearest_checked_on  when someone last looked; NULL means nobody has
--   worked_out_in       the document that reads the candidates and settles the shape; NULL when there is none
-- 20261230050500 shows them on the list. Nothing is declared here and no verdict moves: a close table is not the block.
-- From here on an undeclared block cannot be registered until someone has looked: stack_substrates_looked_for_first refuses the row.
-- Counts are readings of 2026-12-30, there to size the gap. Whoever closes one or looks again updates the row in a migration.
-- Contract: supabase/sql/test_stack_registry.sql. Undo: supabase/rollbacks/20261230050000_stack_nearest_tables_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.stack_substrates
  ADD COLUMN IF NOT EXISTS nearest_table text CONSTRAINT stack_substrates_nearest_table_is_a_name CHECK (nearest_table ~ '^[a-z_][a-z0-9_]*$'),
  ADD COLUMN IF NOT EXISTS nearest_lacks text,
  ADD COLUMN IF NOT EXISTS nearest_checked_on date,
  ADD COLUMN IF NOT EXISTS worked_out_in text CONSTRAINT stack_substrates_worked_out_in_is_a_doc CHECK (worked_out_in ~ '^docs/[A-Za-z0-9_./-]+[.]md$');
ALTER TABLE public.stack_substrates DROP CONSTRAINT IF EXISTS stack_substrates_nearest_says_what_and_when,
  DROP CONSTRAINT IF EXISTS stack_substrates_looked_for_first;
ALTER TABLE public.stack_substrates ADD CONSTRAINT stack_substrates_nearest_says_what_and_when
  CHECK ((nearest_table IS NULL OR nearest_lacks IS NOT NULL) AND ((nearest_lacks IS NULL) = (nearest_checked_on IS NULL)));
COMMENT ON COLUMN public.stack_substrates.nearest_table IS
  'The closest table or view that already exists. Extend it; do not build beside it. NULL with nearest_checked_on set: a search found none.';
COMMENT ON COLUMN public.stack_substrates.nearest_lacks IS 'What keeps nearest_table from being this building block, as read on nearest_checked_on.';
COMMENT ON COLUMN public.stack_substrates.nearest_checked_on IS 'When someone last looked for this block in the live schema. NULL: nobody has.';
COMMENT ON COLUMN public.stack_substrates.worked_out_in IS
  'Repo path of the document that already works this block out: the candidates it read, the shape it settled on, what to do first. Read it before designing. Its counts are of its date.';

CREATE TEMP TABLE found (substrate text PRIMARY KEY, nearest_table text, nearest_lacks text, worked_out_in text) ON COMMIT DROP;
INSERT INTO found VALUES
  ('account age from profile reads', 'bat_user_profiles', 'first_seen is the earliest comment captured from a name, on about 18% of BaT names (1% sample). It is not when the account was opened; no profile page is read for that.', NULL),
  ('applicant distance from award winners', NULL, 'Nothing close.', NULL),
  ('auction sale entity', 'sale_events', '175 sales of Mecum, Barrett-Jackson and Bonhams. A lot reaches its sale only through source_targets.sale_event_key, which none of the 40,423 Barrett-Jackson targets carries; auction_events has no key to it. conceptcarz_event_calendar lists 992 sales by month.', NULL),
  ('award baseline by state, topic and year', NULL, 'Nothing close.', NULL),
  ('awardee organization key', 'organizations', 'No organization carries a UEI or DUNS. 2,802 NSF awardees were listed 2026-10-07 and never landed.', 'docs/proposals/2026-10-07-org-creator.md'),
  ('awards per organization per year', NULL, 'Nothing close.', NULL),
  ('Census dimension', 'fb_marketplace_locations', 'Population for 582 metro areas. No income, and no key to a county or a ZIP.', NULL),
  ('claims table', 'evidence_claims', '758,642 attributed claims with author, quote and speech act, from BaT only. mine_bat_text_claims() writes them in batches by hand; the newest is of 2026-10-24.', 'docs/proposals/2026-10-09-text-fold.md'),
  ('climate dimension', NULL, 'Nothing close. The design is one county-by-period table keyed to us_county_boundaries.fips, loaded from NOAA.', 'docs/proposals/2026-10-13-climate-dimension.md'),
  ('cohort demand curve by minutes to close', 'prediction_model_coefficients', 'Bid multipliers for 11 price tiers at 7 time windows. A tier is a price band, not a cohort.', NULL),
  ('comment sentiment per lot', 'comment_discoveries', 'Sentiment per car and model run. No key to the lot.', NULL),
  ('comment stance dimension', 'evidence_claims', 'speech_act tells question, denial and hedge apart on BaT claims up to 2026-10-24. It has no bid, reservation or refusal; the design has the table and the rules for them.', 'docs/features/stance-fold/SPEC.md'),
  ('cost-of-carry dimension', 'transaction_cost_estimates', 'Three rows of one-time buying costs. Nothing about holding a car per month.', NULL),
  ('cost-of-operating dimension', 'shop_overheads', 'Seven overhead lines keyed to a shop. No cost per county.', NULL),
  ('cross-platform person identity', 'identity_equivalences', 'The right shape: two handles, the evidence and who asserted it. It has a writer, record_identity_equivalences(), and no rows.', NULL),
  ('cross-platform vehicle identity', 'vehicle_identifiers', 'Identifiers per vehicle record, each with its source and quote. Nothing resolves one number on two records to one car.', NULL),
  ('demand signals keyed to episodes', 'external_auction_bids', 'Bids are keyed to the lot. Watchers are one number per lot (auction_events.watchers), and app searches are not kept by lot.', NULL),
  ('dense dated sales', 'auction_events', 'Dated: auction_end_date is filled on 98.9% of lots. What is missing is a stated rule for how many sales a cohort needs. family_price_index applies one: a month counts when the 95% price range holds within 10%, else a quarter; 19 families pass by month, 40 by quarter.', 'docs/proposals/2026-10-11-dense-dated-sales.md'),
  ('description observations per listing', 'listing_snapshots', 'Facebook Marketplace only. 89% of captures have no description, and no listing has a second text (34,100 with one, 2026-12-30).', NULL),
  ('extension chains from bid frames', 'monitored_auctions', 'extension_count is one number per lot. The bids and extensions in order are not kept; external_auction_bids has every bid time.', NULL),
  ('factory harness baseline', 'factory_harness_circuits', '71 factory circuits of one generation (1973-87 squarebody) share the table with 60 rows of a build.', NULL),
  ('failure-mode dimension', 'condition_knowledge', 'Failure modes quoted from shop manuals, mostly GM trucks and the Mustang. No age, mileage or recalls.', NULL),
  ('funding award observations', NULL, 'Nothing close. The NSF and SBIR.gov award files were downloaded 2026-10-07 and never landed; both source proposals are still open.', 'docs/features/opportunity-matching/SPEC.md'),
  ('funding criteria coverage for an applicant', NULL, 'Nothing close.', 'docs/features/opportunity-matching/SPEC.md'),
  ('funding invitation probability', NULL, 'Nothing close.', NULL),
  ('funding program and phase', NULL, 'Nothing close.', 'docs/features/opportunity-matching/SPEC.md'),
  ('funding topic code', NULL, 'Nothing close.', 'docs/features/opportunity-matching/SPEC.md'),
  ('harness residual against factory', 'v_harness_factory_residual', 'A view over one car, and this gauge reads tables only. It does not say replaced, deleted or new.', NULL),
  ('identity location', 'external_identities', 'A city sits in metadata for some identities (328 on 2026-10-06). No column, key or source for it.', 'docs/features/identity-origin/SPEC.md'),
  ('image fold', 'surface_observations', '378,032 zone and damage flags from one model''s passes, March to May 2026. Nothing about when and where the camera says it was taken. For what was done in a work day, read work_sessions.metadata.synthesis first: 949 of 2,087 days have a written reading, the last made 2026-08-02.', NULL),
  ('image zone dimension', 'image_coordinate_observations', '79,424 photos keyed to 14 of the 106 subject_taxonomy keys, all dated 2025-12-29. Later photos carry no key; vehicle_images.vehicle_zone is text on about 0.6% of photos.', 'docs/ledger/2026-11-10_image-keys-build-design.md'),
  ('job-health snapshots', 'job_cost_daily', 'Runs, failures and run time per job and day. The verdicts of v_job_health are not kept.', NULL),
  ('jurisdiction dimension', 'us_states', 'States and their FIPS codes. No tax, title or emissions rules.', NULL),
  ('library photo to vehicle key', 'vehicle_images', 'A photo names a car only once it is uploaded and filed. No row of library_inventory names one.', NULL),
  ('licensed guide dimension', NULL, 'Nothing close. market_proof_reports.hagerty_value is empty on every row.', NULL),
  ('long clocks', 'vehicle_ownerships', '352,999 owner periods, 4,209 of them with both a start and an end date.', NULL),
  ('macro series', 'fx_rates', 'Currency rates only. No interest rates or fuel prices.', NULL),
  ('market index series beyond BaT live bids', 'family_price_index', 'Measured directly since 20261230051000: family_price_index.fitted_at, from sales at every venue. Of the 11 indexes in market_index_values only the BaT live-bid one is alive; ten stopped in February 2026.', NULL),
  ('modifications dimension', 'vehicle_nomenclature', 'mods holds text tokens read from Chevrolet and GMC listings. No shared list of modifications.', NULL),
  ('non-BaT intake', 'listing_snapshots', 'Measured directly since 20261230051000: listing_snapshots.captured_at, the classifieds as they are captured.', NULL),
  ('odometer observation kind', 'vehicle_observations', 'Property mileage_miles is the home: unit, source and clock on every reading. Most readings are not bound to it (163 bound, 685 not, in a 0.1% sample), and 254,296 more sit in auction_event_listing_mileage.', 'docs/proposals/2026-10-12-odometer-observation-kind.md'),
  ('odometer OCR', 'photo_extracted_fields', 'field_name mileage, as text, on 96 photos.', NULL),
  ('option keys', 'data_sets', 'set_kind rpo_code keys 2,490 GM option codes of six makes, read from text; other makes have none. vehicle_options, one row per option on a car, has 26 rows.', 'docs/proposals/2026-10-07-option-keys.md'),
  ('order book fold per lot per minute', 'lot_order_book', 'One row per bid, with depth and second best. No row per minute and no slope.', NULL),
  ('organization keys re-pointed from archived tables', 'organization_vehicles', 'Live links between shops and cars. vehicles.selling_organization_id and vehicles.owner_shop_id still reference the tables archived 2026-01-29.', NULL),
  ('outcome clocks', 'monitored_lot_resolutions', 'Measured directly since 20261230051000: monitored_lot_resolutions.first_resolved_at. BaT lots only so far.', NULL),
  ('outcome ledger', 'hammer_predictions', 'The real result sits beside each price prediction once a lot closes. Nothing joins results to claims.', NULL),
  ('parts and labor taxonomy', 'part_categories', '19 systems, and nothing is keyed to them: catalog_parts, receipt_items, line_items and labor_operations each carry their own category text. The design starts with a crosswalk.', 'docs/proposals/2026-10-10-parts-and-labor-taxonomy.md'),
  ('person subject', 'discovered_persons', '2,388 people found on the web, eight tables keyed to them, nothing writing now. Not tied to a platform handle; claimed_by_profile_id can tie one to a login.', 'docs/features/organization-entity/SPEC.md'),
  ('pitch result', NULL, 'Nothing close.', NULL),
  ('production dimension', 'vehicle_production_data', '427 totals by model year for 36 models. 19 rows name a body or an engine, and there is no colour.', NULL),
  ('reader-dependency graph', 'pipeline_registry', 'Which function writes each column. Nothing records who reads it.', NULL),
  ('relist chains', 'lot_quality_signal', 'signal relist says whether a listing is a relist: true on 130 of 6,207 checked. The listings are not linked into a chain.', NULL),
  ('research institution key', 'organizations', '252 institutions on NSF Phase I awards were listed 2026-10-07 and never landed.', 'docs/proposals/2026-10-07-org-creator.md'),
  ('residual snapshots', 'sale_residual_episode_measurements', '4,008 price residuals of sales, by calculation run. The readings of v_residual are not kept.', NULL),
  ('state-history dimension', 'vehicle_location_observations', 'Where a listing placed a car, not where it lived. 1.2% of cars have two states (159 of 12,820 sampled). The design is a view over it, and the nightly check reads tables only.', 'docs/proposals/2026-10-14-state-history-dimension.md'),
  ('text fold', 'evidence_claims', 'Attributed claims from BaT comments, mined in batches by hand up to 2026-10-24. No descriptions and no other house.', 'docs/proposals/2026-10-09-text-fold.md'),
  ('the price model', 'nuke_estimates_v2', 'Live, with a low and a high. The range comes from a few calibration cells, so it cannot say what one more observation is worth, and pipeline_registry names no owner.', NULL),
  ('title observations with clocks', 'vehicle_card_claims', 'title_status with its date and source, only the newest per car. No state and no history.', NULL),
  ('VIN build sequence', 'vehicle_spid_data', 'One row. Decoded VINs give the plant, not the sequence.', NULL),
  ('vision gate condition claims', 'image_condition_observations', '18,923 observations by zone from one model run on 2026-03-14.', NULL),
  ('watcher counts as a time series', 'hammer_predictions', 'watcher_count is kept with each prediction, on about 14% of them. No table of watchers by lot and time.', NULL),
  ('work day refused by the person', 'work_sessions', 'owner_confirmed_at records a yes. A connector tool can set status to rejected: no session has it and no reader looks for it.', NULL),
  ('work place to organization key', 'library_places', 'name_rows lists candidate organizations by id. No key says which one it is.', NULL);

UPDATE public.stack_substrates g
   SET nearest_table = f.nearest_table, nearest_lacks = f.nearest_lacks, nearest_checked_on = '2026-12-30', worked_out_in = f.worked_out_in
  FROM found f
 WHERE f.substrate = g.substrate AND coalesce(g.nearest_checked_on, '2026-12-30') <= '2026-12-30';

DO $check$
DECLARE v text;
BEGIN
  SELECT string_agg(f.substrate, ', ') INTO v FROM found f WHERE NOT EXISTS (SELECT 1 FROM public.stack_substrates g WHERE g.substrate = f.substrate);
  IF v IS NOT NULL THEN RAISE EXCEPTION 'no such building block: %', v; END IF;
END $check$;

-- NOT VALID: every row written from now on is checked, and a block registered while this waited to deploy cannot stop the deploy.
ALTER TABLE public.stack_substrates ADD CONSTRAINT stack_substrates_looked_for_first
  CHECK (declared_table IS NOT NULL OR nearest_checked_on IS NOT NULL) NOT VALID;
COMMENT ON CONSTRAINT stack_substrates_looked_for_first ON public.stack_substrates IS
  'Look in the live schema before registering a block as missing, and write what you found: nearest_table (NULL when nothing is close), nearest_lacks, nearest_checked_on.';
COMMIT;
