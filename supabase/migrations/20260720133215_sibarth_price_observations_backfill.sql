-- WHY: Sibarth is the ONLY agency reaching the client-facing surface today
-- (v_villa_canonical gates on base_price > 0, which only wimco/sibarth populate;
-- of those two only sibarth can ever score GROUNDED -- see the surface audit).
-- Yet sibarth held ZERO rows in price_observations: 364 listings rendered a price
-- straight off the flat scalar properties.base_price, with observed_at = null on a
-- client-facing claim. That is the Villa Neo case law violation, live, on the only
-- villas a client can actually see.
--
-- SCHEMA_LAW 2: this is NOT a new organ. price_observations already owns this fact
-- class; sibarth simply never landed in it. 3: DNA columns verbatim, trust in the
-- T1/T2/T3 dialect (edenrock and lebarth already speak it here; wimco's 'listed' is
-- the confessed drift and is NOT copied). 4: nothing is UPDATEd and nothing is
-- DELETEd -- these are new observation rows; properties.base_price is left exactly
-- as it is so this migration is reversible by supersession alone.
--
-- LIVE VERIFICATION performed before writing (prod qkgaybvrernstplzjaam, 2026-07-20):
--   * price_observations WHERE source='sibarth.com'  -> 0 rows. Nothing to collide with.
--   * properties villa/country='BL'/sibarth.com       -> 364 rows.
--       - 359 with price_period='week' AND base_price NOT NULL
--       - 5   with price_period='sale' AND base_price NULL  (villas FOR SALE, not
--         rentals) -> DELIBERATELY EXCLUDED. A sale price is not a rental rate and
--         must never be aggregated as one.
--   * metadata->>'scraped_at' present on 359/359 of the priced rows, spanning
--     2026-02-06T15:00:25.898Z .. 2026-02-18T21:02:19.266Z. observed_at is therefore
--     RECOVERABLE and REAL. Cardinal rule 1 held: no timestamp is invented. Had it
--     been absent this migration would not have been written.
--   * Dry run of this exact SELECT returned 359 rows before applying.
--
-- THE WINDOW IS SYNTHETIC AND SAYS SO. Sibarth publishes one indicative "from"
-- figure per villa with no season attached. season_start/season_end are NOT NULL on
-- this table, so a window must exist. We copy the shape wimco already uses
-- (season_label='from', a 365-day window anchored on observed_at) and additionally
-- set structured_data.window_derived = true so every downstream window join can
-- exclude it by predicate. An indicative floor must never be joined against a real
-- dated season -- that is how a summer rate gets compared to New Year.
--
-- BINDABILITY: bindable_until stays NULL. A scraped indicative floor is showable,
-- never bindable. The existing bind gate is untouched.
--
-- BLAST RADIUS ON THE LIVE APP: concierge-ground overlays price_observations rows
-- covering the client's exact dates. Sibarth villas will now match that overlay.
-- The rendered value (the same number) and unit (per_week, same) do not change; the
-- claim gains a real observed_at and the label becomes "rate . from" instead of
-- "rate . listed". Strictly more honest, same Claim shape, no contract break.

INSERT INTO price_observations (
  entity_type, entity_id, season_label, season_start, season_end,
  rate, rate_unit, currency,
  source, method, observed_at, trust, confidence_score,
  bindable_until, is_superseded, structured_data
)
SELECT
  'villa',
  p.id,
  'from',
  ((p.metadata->>'scraped_at')::timestamptz)::date,
  ((p.metadata->>'scraped_at')::timestamptz)::date + 365,
  p.base_price,
  'per_week',
  COALESCE(p.price_currency, 'USD'),
  'sibarth.com',
  'listing_index_backfill',
  (p.metadata->>'scraped_at')::timestamptz,
  'T3',
  NULL,
  NULL,
  false,
  jsonb_build_object(
    'url', p.source_url,
    'window_derived', true,
    'rate_kind', 'indicative_from',
    'migrated_from', 'properties.base_price',
    'note', 'Indicative floor published on the sibarth listing index; no season '
         || 'attached at source. The 365-day window is DERIVED, not observed, and '
         || 'must be excluded from any season-window join.'
  )
FROM properties p
WHERE p.property_type = 'villa'
  AND p.country = 'BL'
  AND p.source_url ILIKE '%sibarth.com%'
  AND p.price_period = 'week'
  AND p.base_price IS NOT NULL
  AND p.metadata->>'scraped_at' IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM price_observations po
    WHERE po.entity_id = p.id AND po.source = 'sibarth.com'
  );;
