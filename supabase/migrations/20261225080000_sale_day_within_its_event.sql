-- A sale's day must fall in the sale event its lot URL names. The day we loaded the row is not a sale day.
--
-- Defect (measured 2026-12-24 over all 62,714 Barrett-Jackson rows of auction_events, duplicates included):
--   11,381 rows carry a day in February or March 2026, when the lots were loaded, and 702 another wrong year. Of 35,326 rows
--   whose year is right and whose lot is in the house's stored docket table, 9,991 carry the lot's own run day; most of
--   the others carry the event's opening day. No constraint compared the day with the event, so nothing refused either.
--
-- Rows and keys
--   sale_event_url_rules  one row per house: the pattern that takes the sale event's key out of a lot URL. A second house
--                         is a row, not code.
--   sale_events           (exists) gains 79 events of this house: first and last day a lot ran, from the house's stored
--                         docket table (bj_results_stage_v1_20261024) and stored lot pages (run_datetime). New events
--                         arrive by trigger from bj_docket_sync_state, which the docket jobs already keep.
--   auction_event_end_date_provenance.precision  gains 'event': only the day of the whole sale is known.
-- Checks
--   sale_event_day_problem(source, url, day, loaded_on)  NULL when the day can stand, else the reason:
--     outside_sale_event     the event is in sale_events and the day is more than 3 days outside it (a house prints an
--                            opening day up to 3 days before the first lot runs);
--     year_not_in_url_event  the event is not in sale_events and the day is in another year than the URL's event key;
--     equals_load_day        neither says more, and the day is the day the row was loaded, or today.
--   A lot sold while we watch is inside its event, so a true sale day that is also the load day passes.
--   guard_auction_event_day  on INSERT keeps the sale, leaves the day empty (an upsert keeps the stored row's day) and
--     records it in raw_data.date_held[]; on UPDATE of the day it raises check_violation. It runs only when the day changes, so an old wrong row can still be
--     moved, relinked or corrected. Houses without a rule row are not checked.
-- Writer
--   correct_auction_event_dates (base: live prosrc md5 7f00be16ccd718b6e540860ecd7b127d) accepts any house with a rule
--     row, takes precision (exact, day, event), required for those houses, and records it in
--     auction_event_end_date_provenance in the same transaction. Without precision it behaves as before.
-- scottsdale-1999, 2000 and 2002 to 2005 get no sale_events row, because the house states one placeholder day for every
-- lot; for them only the year is checked. scottsdale-2002 also holds two sales under one URL event: 258 lot numbers occur
-- in both halves, and the half the house dates 2001-01-05 has no car newer than 1999. That half stays undated.
-- No auction_events row changes here. Rollback: rollbacks/20261225080000_sale_day_within_its_event_down.sql
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '3s';
DO $guard$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.correct_auction_event_dates(jsonb,text)'::regprocedure)
     <> '7f00be16ccd718b6e540860ecd7b127d' THEN
    RAISE EXCEPTION 'correct_auction_event_dates is not the body this file was built on'; END IF;
END $guard$;

CREATE TABLE public.sale_event_url_rules (
  source_slug  text PRIMARY KEY,
  url_pattern  text NOT NULL CHECK (url_pattern ~ '\('),
  basis        text NOT NULL CHECK (length(btrim(basis)) >= 10),
  enabled      boolean NOT NULL DEFAULT true,
  created_at   timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.sale_event_url_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.sale_event_url_rules FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.sale_event_url_rules TO service_role;
COMMENT ON TABLE public.sale_event_url_rules IS
  'One row per auction house (auction_events.source): url_pattern''s first group is the sale event key in a lot URL (sale_events.sale_event_key), and the first 4-digit year in the key is the year of the sale. Read by sale_event_day_problem and correct_auction_event_dates.';
INSERT INTO public.sale_event_url_rules (source_slug, url_pattern, basis) VALUES
  ('barrett-jackson', 'barrett-jackson\.com/([a-z0-9-]*(?:19|20)[0-9]{2}[a-z0-9-]*)/docket/',
   'Lot URLs are /<event>/docket/vehicle/<lot>-<item id>; the event names its year first or last (2026-scottsdale, scottsdale-2015). All 11,319 stored pages read by 2026-12-24 that name an event and a run day agree on the year.');
SELECT public.register_reference_table('sale_event_url_rules', 'enforced', 'policy', 'basis');

CREATE FUNCTION public.sale_event_day_problem(p_source text, p_url text, p_day date, p_loaded_on date)
RETURNS text
LANGUAGE sql STABLE
SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT CASE
           WHEN p_day IS NULL THEN NULL
           WHEN s.ends_on IS NOT NULL THEN
             CASE WHEN p_day < coalesce(s.starts_on, s.ends_on) - 3 OR p_day > s.ends_on + 3 THEN 'outside_sale_event' END
           WHEN substring(k.key FROM '(?:19|20)[0-9]{2}')::int <> extract(year FROM p_day)::int THEN 'year_not_in_url_event'
           WHEN p_day IN (p_loaded_on, (now() AT TIME ZONE 'UTC')::date) THEN 'equals_load_day'
         END
  FROM public.sale_event_url_rules r
  CROSS JOIN LATERAL (SELECT substring(lower(p_url) FROM r.url_pattern) AS key) k
  LEFT JOIN public.sale_events s ON s.source_slug = r.source_slug AND s.sale_event_key = k.key
  WHERE r.source_slug = p_source AND r.enabled
$$;
REVOKE ALL ON FUNCTION public.sale_event_day_problem(text, text, date, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sale_event_day_problem(text, text, date, date) TO service_role;
COMMENT ON FUNCTION public.sale_event_day_problem(text, text, date, date) IS
  'NULL when the day can be the sale day of the lot at this URL (or the house has no sale_event_url_rules row), else outside_sale_event, year_not_in_url_event or equals_load_day.';

CREATE FUNCTION public.guard_auction_event_day() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_why text := public.sale_event_day_problem(NEW.source, NEW.source_url, (NEW.auction_end_date AT TIME ZONE 'UTC')::date,
                                              (coalesce(NEW.created_at, now()) AT TIME ZONE 'UTC')::date);
BEGIN
  IF v_why IS NULL THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'auction_events %: % cannot be the sale day (%)', NEW.id, NEW.auction_end_date, v_why
      USING ERRCODE = 'check_violation', HINT = 'Send the day the lot ran, with its source, through correct_auction_event_dates.';
  END IF;
  NEW.raw_data := coalesce(NEW.raw_data, '{}'::jsonb) || jsonb_build_object('date_held',
    coalesce(NEW.raw_data -> 'date_held', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
      'field', 'auction_end_date', 'value', NEW.auction_end_date, 'reason', v_why, 'held_at', now(),
      'writer', nullif(current_setting('app.writer', true), ''))));
  -- An upsert that lands on a stored row would copy this value over it, so hand back the stored day; a new row gets none.
  NEW.auction_end_date := (SELECT a.auction_end_date FROM public.auction_events a
                           WHERE a.vehicle_id = NEW.vehicle_id AND a.source_url = NEW.source_url LIMIT 1);
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.guard_auction_event_day() FROM PUBLIC, anon, authenticated;

ALTER TABLE public.auction_event_end_date_provenance
  DROP CONSTRAINT auction_event_end_date_provenance_precision_check,
  ADD CONSTRAINT auction_event_end_date_provenance_precision_check CHECK (precision IN ('exact', 'day', 'event'));
COMMENT ON COLUMN public.auction_event_end_date_provenance.precision IS
  'exact: the closing instant; day: the day this lot ran; event: only the day of the whole sale is known (the one day the house states for every lot, or the opening day), not the lot''s own.';

CREATE OR REPLACE FUNCTION public.correct_auction_event_dates(p_rows jsonb, p_asserted_by text DEFAULT 'agent'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
-- house-ok: a sanctioned repair writer; the one lane that predates sale_event_url_rules keeps its eligibility by name
DECLARE
  c_writer     CONSTANT text := 'correct_auction_event_dates';
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  r            jsonb;
  v_id         uuid;
  v_ev         auction_events%ROWTYPE;
  v_spec       jsonb;
  v_new        timestamptz;
  v_exp        timestamptz;
  v_ruled      boolean;
  v_prev_writer text := current_setting('app.writer', true);
  v_corrected  jsonb := '[]'::jsonb;
  v_noop       jsonb := '[]'::jsonb;
  v_missing    jsonb := '[]'::jsonb;
  v_stale      jsonb := '[]'::jsonb;
  v_refused    jsonb := '[]'::jsonb;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 60 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION '%: p_rows must be a JSON array', c_writer;
  END IF;
  IF jsonb_array_length(p_rows) > 200 THEN
    RAISE EXCEPTION '%: at most 200 rows per call (got %)', c_writer, jsonb_array_length(p_rows);
  END IF;
  IF coalesce(btrim(p_asserted_by), '') = '' THEN
    RAISE EXCEPTION '%: asserted_by is required', c_writer;
  END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    IF coalesce(r -> 'source' ->> 'type', '') = '' OR coalesce(r -> 'source' ->> 'ref', '') = '' THEN
      RAISE EXCEPTION '%: event % has no cited source (source.type, source.ref)', c_writer, r ->> 'event_id';
    END IF;
    IF length(btrim(coalesce(r ->> 'reason', ''))) < 10 THEN
      RAISE EXCEPTION '%: event % needs a reason of 10+ characters', c_writer, r ->> 'event_id';
    END IF;
    v_spec := r -> 'corrections' -> 'auction_end_date';
    IF v_spec IS NULL OR jsonb_typeof(v_spec) <> 'object' OR NOT (v_spec ? 'value') OR NOT (v_spec ? 'expected')
       OR (SELECT count(*) FROM jsonb_object_keys(r -> 'corrections')) <> 1 THEN
      RAISE EXCEPTION '%: event % needs corrections {auction_end_date: {value, expected}} and no other field', c_writer, r ->> 'event_id';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(ARRAY[v_spec ->> 'value', v_spec ->> 'expected']) x
               WHERE x IS NOT NULL AND x !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}.*(Z|[+-]\d{2}(:?\d{2})?)$') THEN
      RAISE EXCEPTION '%: event % value/expected need a time and an explicit offset', c_writer, r ->> 'event_id';
    END IF;
    IF r ? 'precision' AND (coalesce(r ->> 'precision', '') NOT IN ('exact', 'day', 'event') OR v_spec ->> 'value' IS NULL) THEN
      RAISE EXCEPTION '%: event % precision must be exact, day or event, and needs a value', c_writer, r ->> 'event_id';
    END IF;
  END LOOP;

  PERFORM set_config('app.writer', c_writer, true);
  FOR r IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    v_id   := (r ->> 'event_id')::uuid;
    v_spec := r -> 'corrections' -> 'auction_end_date';
    v_new  := nullif(v_spec ->> 'value', '')::timestamptz;
    v_exp  := nullif(v_spec ->> 'expected', '')::timestamptz;
    SELECT * INTO v_ev FROM auction_events WHERE id = v_id FOR UPDATE;
    IF NOT FOUND THEN v_missing := v_missing || to_jsonb(v_id); CONTINUE; END IF;
    IF v_ev.vehicle_id IS DISTINCT FROM nullif(r ->> 'expected_vehicle_id', '')::uuid THEN
      v_stale := v_stale || jsonb_build_object('event_id', v_id, 'why', 'vehicle', 'live_vehicle_id', v_ev.vehicle_id);
      CONTINUE;
    END IF;
    -- A house is correctable once it has a URL rule, because the guard trigger can then check the new day.
    v_ruled := EXISTS (SELECT 1 FROM sale_event_url_rules u WHERE u.source_slug = v_ev.source AND u.enabled);
    IF NOT v_ruled AND v_ev.source IS DISTINCT FROM 'bat' AND v_ev.source IS DISTINCT FROM 'bringatrailer' THEN
      v_refused := v_refused || jsonb_build_object('event_id', v_id, 'why', 'no sale_event_url_rules row for source ' || coalesce(v_ev.source, 'null'));
      CONTINUE;
    END IF;
    IF v_ruled AND v_new IS NOT NULL AND NOT r ? 'precision' THEN
      v_refused := v_refused || jsonb_build_object('event_id', v_id, 'why', 'precision (exact, day or event) is required for this source');
      CONTINUE;
    END IF;
    IF v_ev.auction_end_date IS NOT DISTINCT FROM v_new THEN v_noop := v_noop || to_jsonb(v_id); CONTINUE; END IF;
    IF v_ev.auction_end_date IS DISTINCT FROM v_exp THEN
      v_stale := v_stale || jsonb_build_object('event_id', v_id, 'why', 'value', 'live', v_ev.auction_end_date, 'expected', v_exp);
      CONTINUE;
    END IF;
    BEGIN
      UPDATE auction_events SET
        auction_end_date = v_new,
        raw_data = jsonb_set(coalesce(raw_data, '{}'::jsonb), '{date_corrections}',
          coalesce(raw_data -> 'date_corrections', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'field', 'auction_end_date', 'original', v_ev.auction_end_date, 'corrected', v_new,
            'source', r -> 'source', 'reason', btrim(r ->> 'reason'),
            'asserted_by', p_asserted_by, 'asserted_at', now(), 'writer', c_writer)))
      WHERE id = v_id;
      -- a BEFORE UPDATE trigger (preserve_bat_live_projection) can keep the live value silently: count only what stuck
      IF (SELECT a.auction_end_date FROM auction_events a WHERE a.id = v_id) IS DISTINCT FROM v_new THEN
        RAISE EXCEPTION 'a trigger kept the live auction_end_date';
      END IF;
      IF v_ruled OR r ? 'precision' THEN
        UPDATE auction_event_end_date_provenance p SET superseded_at = now()
         WHERE p.auction_event_id = v_id AND p.superseded_at IS NULL;
      END IF;
      IF r ? 'precision' THEN
        INSERT INTO auction_event_end_date_provenance (auction_event_id, old_end_date, new_end_date, precision, source, run_id)
        VALUES (v_id, v_ev.auction_end_date, v_new, r ->> 'precision',
                (r -> 'source' ->> 'type') || ' ' || (r -> 'source' ->> 'ref'), p_asserted_by);
      END IF;
      v_corrected := v_corrected || to_jsonb(v_id);
    EXCEPTION WHEN OTHERS THEN
      v_refused := v_refused || jsonb_build_object('event_id', v_id, 'why', SQLERRM);
    END;
  END LOOP;
  PERFORM set_config('app.writer', coalesce(v_prev_writer, ''), true);

  RETURN jsonb_build_object('ok', true, 'requested', jsonb_array_length(p_rows),
    'corrected', jsonb_array_length(v_corrected), 'noop', jsonb_array_length(v_noop),
    'missing', v_missing, 'stale', v_stale, 'refused', v_refused, 'asserted_by', p_asserted_by);
END;
$function$;
REVOKE ALL ON FUNCTION public.correct_auction_event_dates(jsonb, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.correct_auction_event_dates(jsonb, text) TO service_role;
COMMENT ON FUNCTION public.correct_auction_event_dates(jsonb, text) IS
  'Sanctioned correction of auction_events.auction_end_date, in place (the row carries cascading links): cited source and reason required, expected value must equal the live one (else stale), before-image kept in raw_data.date_corrections[]. BaT rows, and any house with a sale_event_url_rules row; those need precision (exact, day, event), recorded in auction_event_end_date_provenance. <= 200 rows per call, caller statement_timeout 1..60 s, service role only.';

-- The events, through the roster's own writer.
SELECT public.record_sale_event_roster('barrett-jackson', 'docket_run_days', (
  SELECT jsonb_agg(jsonb_build_object('sale_event_key', e.key, 'name', e.name, 'starts_on', e.a, 'ends_on', e.b))
  FROM (VALUES
    ('eclassics-corvettes-2000', 'Eclassics Corvettes 2000', '2000-10-05', '2000-10-05'),
    ('petersen-museum-2001', 'Petersen Museum 2001', '2001-06-08', '2001-06-08'),
    ('petersen-museum-2002', 'Petersen Museum 2002', '2002-06-05', '2002-06-05'),
    ('palm-beach-2003', 'Palm Beach 2003', '2003-04-11', '2003-04-13'),
    ('petersen-museum-2003', 'Petersen Museum 2003', '2003-06-21', '2003-06-21'),
    ('petersen-museum-2004', 'Petersen Museum 2004', '2004-03-19', '2004-03-19'),
    ('palm-beach-2004', 'Palm Beach 2004', '2004-03-19', '2004-03-22'),
    ('palm-beach-2005', 'Palm Beach 2005', '2005-04-01', '2005-04-03'),
    ('scottsdale-2006', 'Scottsdale 2006', '2006-01-16', '2006-01-25'),
    ('palm-beach-2006', 'Palm Beach 2006', '2006-03-30', '2006-04-01'),
    ('scottsdale-2007', 'Scottsdale 2007', '2007-01-16', '2007-01-21'),
    ('palm-beach-2007', 'Palm Beach 2007', '2007-03-29', '2007-04-01'),
    ('scottsdale-2008', 'Scottsdale 2008', '2008-01-15', '2008-01-20'),
    ('palm-beach-2008', 'Palm Beach 2008', '2008-03-27', '2008-03-30'),
    ('las-vegas-2008', 'Las Vegas 2008', '2008-10-16', '2008-10-18'),
    ('scottsdale-2009', 'Scottsdale 2009', '2009-01-13', '2009-01-18'),
    ('palm-beach-2009', 'Palm Beach 2009', '2009-04-09', '2009-04-11'),
    ('las-vegas-2009', 'Las Vegas 2009', '2009-10-08', '2009-10-10'),
    ('scottsdale-2010', 'Scottsdale 2010', '2010-01-19', '2010-01-24'),
    ('palm-beach-2010', 'Palm Beach 2010', '2010-04-01', '2010-04-03'),
    ('orange-county-2010', 'Orange County 2010', '2010-06-25', '2010-06-27'),
    ('las-vegas-2010', 'Las Vegas 2010', '2010-09-23', '2010-09-25'),
    ('scottsdale-2011', 'Scottsdale 2011', '2011-01-18', '2011-01-23'),
    ('palm-beach-2011', 'Palm Beach 2011', '2011-04-07', '2011-04-09'),
    ('orange-county-2011', 'Orange County 2011', '2011-06-24', '2011-06-26'),
    ('las-vegas-2011', 'Las Vegas 2011', '2011-09-22', '2011-09-24'),
    ('scottsdale-2012', 'Scottsdale 2012', '2012-01-17', '2012-01-22'),
    ('palm-beach-2012', 'Palm Beach 2012', '2012-04-05', '2012-04-07'),
    ('orange-county-2012', 'Orange County 2012', '2012-06-22', '2012-06-24'),
    ('las-vegas-2012', 'Las Vegas 2012', '2012-09-20', '2012-09-22'),
    ('scottsdale-2013', 'Scottsdale 2013', '2013-01-15', '2013-01-20'),
    ('palm-beach-2013', 'Palm Beach 2013', '2013-04-04', '2013-04-06'),
    ('reno-2013', 'Reno 2013', '2013-08-08', '2013-08-10'),
    ('las-vegas-2013', 'Las Vegas 2013', '2013-09-26', '2013-09-28'),
    ('scottsdale-2014', 'Scottsdale 2014', '2014-01-14', '2014-01-19'),
    ('palm-beach-2014', 'Palm Beach 2014', '2014-04-11', '2014-04-13'),
    ('reno-2014', 'Reno 2014', '2014-07-31', '2014-08-02'),
    ('las-vegas-2014', 'Las Vegas 2014', '2014-09-25', '2014-09-27'),
    ('scottsdale-2015', 'Scottsdale 2015', '2015-01-12', '2015-01-18'),
    ('palm-beach-2015', 'Palm Beach 2015', '2015-04-17', '2015-04-19'),
    ('reno-2015', 'Reno 2015', '2015-08-07', '2015-08-08'),
    ('las-vegas-2015', 'Las Vegas 2015', '2015-09-24', '2015-09-26'),
    ('scottsdale-2016', 'Scottsdale 2016', '2016-01-26', '2016-01-31'),
    ('palm-beach-2016', 'Palm Beach 2016', '2016-04-08', '2016-04-10'),
    ('northeast-2016', 'Northeast 2016', '2016-06-23', '2016-06-25'),
    ('las-vegas-2016', 'Las Vegas 2016', '2016-10-13', '2016-10-15'),
    ('scottsdale-2017', 'Scottsdale 2017', '2017-01-16', '2017-01-22'),
    ('palm-beach-2017', 'Palm Beach 2017', '2017-04-06', '2017-04-08'),
    ('northeast-2017', 'Northeast 2017', '2017-06-22', '2017-06-24'),
    ('las-vegas-2017', 'Las Vegas 2017', '2017-10-19', '2017-10-21'),
    ('scottsdale-2018', 'Scottsdale 2018', '2018-01-15', '2018-01-21'),
    ('palm-beach-2018', 'Palm Beach 2018', '2018-04-12', '2018-04-15'),
    ('northeast-2018', 'Northeast 2018', '2018-06-21', '2018-06-23'),
    ('las-vegas-2018', 'Las Vegas 2018', '2018-09-27', '2018-09-29'),
    ('scottsdale-2019', 'Scottsdale 2019', '2019-01-14', '2019-01-20'),
    ('palm-beach-2019', 'Palm Beach 2019', '2019-04-11', '2019-04-13'),
    ('northeast-2019', 'Northeast 2019', '2019-06-27', '2019-06-29'),
    ('las-vegas-2019', 'Las Vegas 2019', '2019-10-03', '2019-10-05'),
    ('scottsdale-2020', 'Scottsdale 2020', '2020-01-13', '2020-01-19'),
    ('online-may-2020', 'Online May 2020', '2020-05-08', '2020-05-08'),
    ('online-july-2020', 'Online July 2020', '2020-07-06', '2020-07-06'),
    ('2020-fall-auction-at-westworld-of-scottsdale', 'Fall Auction At Westworld Of Scottsdale 2020', '2020-10-22', '2020-10-24'),
    ('scottsdale-march-2021', 'Scottsdale March 2021', '2021-03-23', '2021-03-27'),
    ('las-vegas-2021', 'Las Vegas 2021', '2021-06-17', '2021-06-19'),
    ('houston-2021', 'Houston 2021', '2021-09-16', '2021-09-18'),
    ('scottsdale-2022', 'Scottsdale 2022', '2022-01-24', '2022-01-30'),
    ('palm-beach-2022', 'Palm Beach 2022', '2022-04-07', '2022-04-09'),
    ('houston-2022', 'Houston 2022', '2022-10-20', '2022-10-22'),
    ('scottsdale-2023', 'Scottsdale 2023', '2023-01-23', '2023-01-29'),
    ('palm-beach-2023', 'Palm Beach 2023', '2023-04-13', '2023-04-15'),
    ('las-vegas-2023', 'Las Vegas 2023', '2023-06-22', '2023-06-24'),
    ('new-orleans-2023', 'New Orleans 2023', '2023-09-28', '2023-09-30'),
    ('scottsdale-2024', 'Scottsdale 2024', '2024-01-22', '2024-01-28'),
    ('palm-beach-2024', 'Palm Beach 2024', '2024-04-18', '2024-04-20'),
    ('scottsdale-fall-2024', 'Scottsdale Fall 2024', '2024-10-10', '2024-10-13'),
    ('scottsdale-2025', 'Scottsdale 2025', '2025-01-20', '2025-01-26'),
    ('palm-beach-2025', 'Palm Beach 2025', '2025-04-24', '2025-04-26'),
    ('scottsdale-fall-2025', 'Scottsdale Fall 2025', '2025-10-15', '2025-10-18'),
    ('2026-scottsdale', 'Scottsdale 2026', '2026-01-19', '2026-01-25')
  ) e(key, name, a, b)), '[]'::jsonb);

-- Coming and new events: the docket jobs write their dates to bj_docket_sync_state.
CREATE FUNCTION public.docket_event_to_sale_events() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$ BEGIN
  PERFORM public.record_sale_event_roster('barrett-jackson', 'docket_event_dates', jsonb_build_array(jsonb_build_object(
    'sale_event_key', NEW.slug, 'name', regexp_replace(coalesce(NEW.event_name, NEW.slug), '^([0-9]{4})[ -]+(.+)$', '\2 \1'), 'starts_on', NEW.event_start, 'ends_on', NEW.event_end)), '[]'::jsonb);
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN -- the calendar copy never stops the docket job; without the row the guard checks the year
  RAISE WARNING 'docket_event_to_sale_events %: %', NEW.slug, SQLERRM;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.docket_event_to_sale_events() FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE TRIGGER trg_docket_event_to_sale_events_ins AFTER INSERT ON public.bj_docket_sync_state
  FOR EACH ROW WHEN (NEW.event_end IS NOT NULL AND NEW.event_start <= NEW.event_end) EXECUTE FUNCTION public.docket_event_to_sale_events();
CREATE OR REPLACE TRIGGER trg_docket_event_to_sale_events_upd AFTER UPDATE OF event_start, event_end, event_name ON public.bj_docket_sync_state
  FOR EACH ROW WHEN (NEW.event_end IS NOT NULL AND NEW.event_start <= NEW.event_end AND (OLD.event_start, OLD.event_end, OLD.event_name) IS DISTINCT FROM (NEW.event_start, NEW.event_end, NEW.event_name))
  EXECUTE FUNCTION public.docket_event_to_sale_events();
SELECT public.record_sale_event_roster('barrett-jackson', 'docket_event_dates', (
  SELECT jsonb_agg(jsonb_build_object('sale_event_key', d.slug, 'name', regexp_replace(coalesce(d.event_name, d.slug), '^([0-9]{4})[ -]+(.+)$', '\2 \1'), 'starts_on', d.event_start, 'ends_on', d.event_end))
  FROM (SELECT DISTINCT ON (slug) * FROM public.bj_docket_sync_state
        WHERE event_end IS NOT NULL AND event_start <= event_end ORDER BY slug, mode) d), '[]'::jsonb);

-- Last, so the lock on the busy table is held for the shortest time.
CREATE OR REPLACE TRIGGER trg_guard_auction_event_day_ins BEFORE INSERT ON public.auction_events
  FOR EACH ROW WHEN (NEW.auction_end_date IS NOT NULL) EXECUTE FUNCTION public.guard_auction_event_day();
CREATE OR REPLACE TRIGGER trg_guard_auction_event_day_upd BEFORE UPDATE OF auction_end_date ON public.auction_events
  FOR EACH ROW WHEN (NEW.auction_end_date IS NOT NULL AND NEW.auction_end_date IS DISTINCT FROM OLD.auction_end_date)
  EXECUTE FUNCTION public.guard_auction_event_day();
COMMIT;
