-- Empty disposable PG17 dm_refinement_* database only. Synthetic rows; never run on production.
-- Contract for 20261230204500_live_finish_checks.sql, on both readers of the finish estimates:
--   * a row the hourly run confirmed within two hours is given, with the time it was confirmed;
--   * a row nobody confirmed is still dropped two hours after it was written, and so is an old confirmation;
--   * a confirmation belongs to one prediction: it does not carry an older row over a newer one, or to another bid;
--   * a confirmation from the future is no confirmation;
--   * visitors read no confirmation; the service key writes one per prediction and can move it forward.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.hammer_predictions') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.ok(label text, value boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF value IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, listing_kind text,
  sale_status text, platform_source text, auction_end_date text, listing_url text);
CREATE TABLE public.live_board_houses (house text PRIMARY KEY, label text, host_pattern text, enabled boolean);
CREATE TABLE public.auction_events_canonical (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source text,
  source_url text, outcome text, auction_end_date timestamptz);
CREATE TABLE public.hammer_predictions (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), model_version integer,
  predicted_hammer numeric, predicted_low numeric, predicted_high numeric, confidence_score numeric, current_bid numeric,
  predicted_at timestamptz, notes text);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL,
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 7);
CREATE TABLE public.test_board (payload jsonb);
CREATE FUNCTION public.market_pulse_live() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT payload FROM public.test_board $$;

\ir ../migrations/20261230204500_live_finish_checks.sql

-- Five open lots. 1: computed ten minutes ago. 2: written five hours ago at the bid it still shows. 3: written five
-- hours ago, then again three hours ago at a higher bid. 4: written five hours ago and dropped by the estimator. 5: one
-- confirmation, stamped tomorrow.
INSERT INTO public.vehicles
SELECT ('00000000-0000-4000-8000-00000000000' || n)::uuid, true, NULL, 'vehicle', 'auction_live', 'bringatrailer',
       (now() + interval '7 hours')::text, 'https://bringatrailer.com/listing/fixture-' || n
FROM generate_series(1, 5) n;
INSERT INTO public.auction_events_canonical
SELECT ('00000000-0000-4000-8000-00000000010' || n)::uuid, ('00000000-0000-4000-8000-00000000000' || n)::uuid, 'bat',
       'https://bringatrailer.com/listing/fixture-' || n, 'live', now() + interval '7 hours'
FROM generate_series(1, 5) n;
CREATE FUNCTION pg_temp.row(p_id int, p_lot int, p_bid numeric, p_estimate numeric, p_age interval) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.hammer_predictions VALUES (('00000000-0000-4000-8000-0000000002' || lpad(p_id::text, 2, '0'))::uuid,
    ('00000000-0000-4000-8000-00000000000' || p_lot)::uuid, 32, p_estimate, p_estimate * 0.8, p_estimate * 1.3, 0.8, p_bid, now() - p_age,
    jsonb_build_object('grade', 'A', 'source_identity_basis', 'retained_native_current_episode',
      'source_event_id', '00000000-0000-4000-8000-00000000010' || p_lot,
      'source_listing_url', 'https://bringatrailer.com/listing/fixture-' || p_lot)::text)
$$;
SELECT pg_temp.row(1, 1, 10000, 12000, '10 minutes'), pg_temp.row(2, 2, 20000, 24000, '5 hours'),
       pg_temp.row(3, 3, 25000, 30000, '5 hours'), pg_temp.row(4, 3, 30000, 36000, '3 hours'),
       pg_temp.row(5, 4, 40000, 48000, '5 hours'), pg_temp.row(6, 5, 50000, 60000, '5 hours');
INSERT INTO public.test_board SELECT jsonb_build_object('synced_at', now(),
  'columns', jsonb_build_array('id', 'current_bid', 'ends_at', 'listing_url'),
  'auctions', (SELECT jsonb_agg(jsonb_build_array('00000000-0000-4000-8000-00000000000' || n, n * 10000, now() + interval '7 hours',
                'https://bringatrailer.com/listing/fixture-' || n) ORDER BY n) FROM generate_series(1, 5) n),
  'identity_links', (SELECT jsonb_object_agg('https://bringatrailer.com/listing/fixture-' || n, jsonb_build_object('applied', true,
                'basis', 'retained_native_current_episode', 'canonical_vehicle_id', '00000000-0000-4000-8000-00000000000' || n,
                'auction_event_id', '00000000-0000-4000-8000-00000000010' || n)) FROM generate_series(1, 5) n));

-- What each reader gives, as lot number → [estimate, minutes since estimated_at].
CREATE FUNCTION pg_temp.board() RETURNS jsonb LANGUAGE sql AS $$
  SELECT coalesce(jsonb_object_agg(right(r->>0, 1), jsonb_build_array((r->>1)::int, round(extract(epoch FROM now() - (r->>7)::timestamptz) / 60))), '{}')
  FROM jsonb_array_elements(public.live_finish_estimates()->'rows') r
$$;
CREATE FUNCTION pg_temp.page() RETURNS jsonb LANGUAGE sql AS $$
  SELECT coalesce(jsonb_object_agg(right(r->>'vehicle_id', 1), jsonb_build_array((r->>'estimate')::int, round(extract(epoch FROM now() - (r->>'estimated_at')::timestamptz) / 60))), '{}')
  FROM jsonb_array_elements(public.live_finish_episode_estimates((
    SELECT jsonb_agg(jsonb_build_object('vehicle_id', '00000000-0000-4000-8000-00000000000' || n,
                                        'listing_url', 'https://bringatrailer.com/listing/fixture-' || n)) FROM generate_series(1, 5) n))->'rows') r
$$;
CREATE FUNCTION pg_temp.left_n() RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE q text := (SELECT count_sql FROM public.done_checks WHERE key = 'live-lots-show-their-estimate'); n bigint; BEGIN
  EXECUTE 'SELECT left_n FROM (' || q || ') t' INTO n; RETURN n;
END $$;

SELECT pg_temp.ok('nobody confirmed: only the row of ten minutes ago, on the board', pg_temp.board() = '{"1": [12000, 10]}');
SELECT pg_temp.ok('nobody confirmed: only the row of ten minutes ago, on the car page', pg_temp.page() = '{"1": [12000, 10]}');
SELECT pg_temp.ok('the standing check counts the four that are held and not shown', pg_temp.left_n() = 4);

-- The hourly run, twenty minutes ago: lots 2 and 3 stand. Lot 3's older row was confirmed four hours ago, before the new bid.
SET ROLE service_role;
INSERT INTO public.live_finish_checks VALUES
  ('00000000-0000-4000-8000-000000000202', now() - interval '20 minutes'),
  ('00000000-0000-4000-8000-000000000203', now() - interval '4 hours'),
  ('00000000-0000-4000-8000-000000000204', now() - interval '20 minutes'),
  ('00000000-0000-4000-8000-000000000206', now() + interval '1 day');
RESET ROLE;
SELECT pg_temp.ok('confirmed rows are given with the time of the confirmation, on the board',
  pg_temp.board() = '{"1": [12000, 10], "2": [24000, 20], "3": [36000, 20]}');
SELECT pg_temp.ok('and on the car page', pg_temp.page() = '{"1": [12000, 10], "2": [24000, 20], "3": [36000, 20]}');
SELECT pg_temp.ok('the check still counts the two nobody confirmed in time', pg_temp.left_n() = 2);

-- A confirmation of the older row does not bring it back over the newer one, or at the bid that has since been passed.
UPDATE public.live_finish_checks SET checked_at = now() - interval '1 minute' WHERE prediction_id = '00000000-0000-4000-8000-000000000203';
SELECT pg_temp.ok('the newer prediction speaks for the lot', pg_temp.board()->'3' = '[36000, 20]' AND pg_temp.page()->'3' = '[36000, 20]');

-- The writer moves a confirmation forward with an upsert, and an old one ages out.
SET ROLE service_role;
INSERT INTO public.live_finish_checks VALUES ('00000000-0000-4000-8000-000000000202', now() - interval '3 hours')
  ON CONFLICT (prediction_id) DO UPDATE SET checked_at = excluded.checked_at;
RESET ROLE;
SELECT pg_temp.ok('a confirmation more than two hours old no longer counts', NOT pg_temp.board() ? '2' AND NOT pg_temp.page() ? '2');

-- The whole writer stopped: nothing, whatever the confirmations say.
UPDATE public.live_finish_checks SET checked_at = now() - interval '1 minute';
UPDATE public.hammer_predictions SET predicted_at = predicted_at - interval '3 hours';
SELECT pg_temp.ok('a stopped writer shows nothing', pg_temp.board() = '{}' AND pg_temp.page() = '{}');
UPDATE public.hammer_predictions SET predicted_at = predicted_at + interval '3 hours';

SELECT pg_temp.ok('visitors read no confirmation, the service key writes them and deletes none',
  NOT has_table_privilege('anon', 'public.live_finish_checks', 'select')
  AND NOT has_table_privilege('authenticated', 'public.live_finish_checks', 'select')
  AND has_table_privilege('service_role', 'public.live_finish_checks', 'insert')
  AND has_table_privilege('service_role', 'public.live_finish_checks', 'update')
  AND NOT has_table_privilege('service_role', 'public.live_finish_checks', 'delete')
  AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.live_finish_checks'::regclass));
SELECT pg_temp.ok('both readers stay definers with a pinned path', bool_and(p.prosecdef AND p.provolatile = 's' AND p.proconfig @> ARRAY['search_path=public, pg_temp']) AND count(*) = 2)
FROM pg_proc p WHERE p.proname IN ('live_finish_estimates', 'live_finish_episode_estimates');
DELETE FROM public.hammer_predictions;
SELECT pg_temp.ok('a confirmation goes with its prediction', NOT EXISTS (SELECT FROM public.live_finish_checks));
