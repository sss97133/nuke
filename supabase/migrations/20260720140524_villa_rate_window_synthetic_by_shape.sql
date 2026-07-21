-- WHY: `v_villa_rate_observation.window_synthetic` tested provenance by FLAG only
--   — `(structured_data ? 'window_derived')`. That flag is carried by the sibarth (359)
--   and lebarth (368) backfills but NOT by the wimco (388) one. All three are the same
--   thing: an indicative "from" floor stretched over a synthetic 365-day window.
--
--   Consequence, measured live before this migration: 445 of 603 canonical villas read
--   `rate_status='observed_seasonal'` while only 244 hold a genuinely dated season.
--   201 villas asserted a seasonal rate they do not have. Cardinal rule 1 forbids
--   minting a rate; asserting the WRONG KIND of rate is the same fabrication one level
--   down, and it lands on a client-facing booking surface.
--
-- WHY SHAPE IS A SAFE TEST (verified live, this migration's evidence):
--   Window-length census over price_observations where entity_type='villa':
--     genuine seasons top out at 261 days  (edenrock 'Summer' 261/246/244/243…,
--                                           lebarth 'Low Season 2026' 243, 'Low Season 2027' 244)
--     every 365-day window is a from-floor (lebarth 368 flagged, sibarth 359 flagged
--                                           label='from', wimco 388 UNflagged label='from')
--   The band 262..363 days is EMPTY. There is no genuine season the shape test can catch,
--   and wimco's own `season_label` is literally 'from' — the source agrees it is a floor.
--
--   The predicate keeps the flag test as well as the shape test. Provenance stated by the
--   loader still counts; shape is the backstop for loaders that forgot to state it.
--
-- SCHEMA_LAW §4: this is a view change — soft, reversible expansion, preferred over any
--   data mutation. NOTHING is written, superseded or deleted. The 388 wimco rows are
--   correct testimony; only their INTERPRETATION was wrong.
-- SCHEMA_LAW §7: applied through apply_migration, not naked execute_sql DDL.
--
-- BLAST RADIUS (verified live before applying):
--   pg_depend: dependents are views only — v_villa, v_villa_calendar_coverage,
--     v_villa_channel, v_villa_channel_dispersion, v_villa_editorial, v_villa_metrics,
--     v_villa_place, v_villa_price_shape. No table, no function.
--   Application code: grep over src/, scripts/ and supabase/functions/ finds ZERO reads of
--     v_villa or v_villa_rate_observation. The only deployed villa consumer is
--     concierge-ground, which reads v_villa_canonical — untouched by this migration and
--     still returning its own 535 rows.
--   Column list is unchanged, so CREATE OR REPLACE does not disturb the dependents.
--
-- EXPECTED EFFECT (dry-run measured before applying):
--   rate_status  observed_seasonal   445 -> 244
--                observed_indicative 112 -> 313
--                absent               46 ->  46  (unchanged)
--   No villa loses its price. 201 villas stop CLAIMING a season they never had.

CREATE OR REPLACE VIEW v_villa_rate_observation AS
 SELECT l.villa_key,
    l.agency,
    po.id AS observation_id,
    po.entity_id AS property_id,
    po.rate,
    po.rate_unit,
    po.currency,
    po.season_label,
    po.season_start,
    po.season_end,
    daterange(po.season_start, po.season_end, '[]'::text) AS season_window,
    (NULLIF((po.structured_data ->> 'rooms_quantity'::text), ''::text))::integer AS rooms_quantity,
    -- A window is synthetic if the loader SAID so, or if its shape says so regardless.
    -- 364 is chosen with a 103-day margin below it: widest genuine season observed = 261 days.
    (   (po.structured_data ? 'window_derived'::text)
     OR ((po.season_end - po.season_start) >= 364)
    ) AS window_synthetic,
    po.source,
    po.method,
    po.observed_at,
    po.trust,
    po.confidence_score,
    (po.structured_data ->> 'source_url'::text) AS source_url
   FROM (price_observations po
     JOIN v_villa_listing l ON ((l.property_id = po.entity_id)))
  WHERE ((po.entity_type = 'villa'::text) AND (NOT po.is_superseded));

COMMENT ON VIEW v_villa_rate_observation IS
  'Per-listing villa rate testimony. `window_synthetic` is TRUE for indicative "from" floors
   — identified either by the loader''s own window_derived flag or by a >=364-day window,
   which no genuine season reaches (widest observed genuine season: 261 days). A synthetic
   window must never be joined against a real dated season, and must never promote a villa
   to rate_status=''observed_seasonal''.';
