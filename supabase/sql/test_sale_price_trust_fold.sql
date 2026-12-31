-- Disposable PG17: sale_price_trust_fold (20261216233000). Covers: the fold equals vehicle_sale_price_untrusted for
-- every fixture vehicle, including the wrong-vehicle duplicate clause; reasons and evidence ids; the dirty triggers on
-- events, vehicles, trust, marks, observations and quarantine; a price removed drops the row; the view keeps the live
-- rule until the seed is done and the queue is empty, then reads the fold and returns the same ids; the drain then
-- drops cron 447's three planner switches and keeps its old command for rollback; the rollback restores the live view
-- and the cron command and drops the new objects. Synthetic fixtures only. Run from the repo root in an empty
-- database named dm_refinement_<name>.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, sale_price integer);
CREATE TYPE public.sale_outcome_t AS ENUM ('sold', 'bid_to', 'withdrawn', 'no_sale');
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id),
  final_price numeric, sale_outcome public.sale_outcome_t, sale_truth_role text, price_verification text, source_suspect text[]);
CREATE TYPE public.source_trust_t AS ENUM ('normal', 'low');
CREATE TABLE public.vehicle_event_trust (event_id uuid NOT NULL, run_id text NOT NULL, writer text NOT NULL DEFAULT 'w',
  trust public.source_trust_t NOT NULL, retired_at timestamptz, PRIMARY KEY (event_id, run_id));
CREATE TABLE public.vehicle_sale_price_untrusted_marks (id bigserial PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), sale_price numeric NOT NULL,
  reason text NOT NULL DEFAULT 'r', run_id text NOT NULL DEFAULT 'r', retired_at timestamptz);
CREATE FUNCTION public.vehicle_event_low_trust(p_event_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $f$
  select exists (select 1 from public.vehicle_event_trust t where t.event_id = p_event_id and t.retired_at is null and t.trust = 'low') $f$;
CREATE FUNCTION public.vehicle_sale_price_untrusted(p_vehicle_id uuid, p_sale_price numeric) RETURNS boolean LANGUAGE sql STABLE PARALLEL SAFE AS $f$
  select p_sale_price is not null and (
    (exists (select 1 from public.vehicle_events lt where lt.vehicle_id = p_vehicle_id
              and lt.final_price = p_sale_price and public.vehicle_event_low_trust(lt.id))
     and not exists (select 1 from public.vehicle_events ok where ok.vehicle_id = p_vehicle_id
              and ok.final_price = p_sale_price and not public.vehicle_event_low_trust(ok.id)
              and ok.sale_truth_role is distinct from 'duplicate'))
    or
    (exists (select 1 from public.vehicle_events ns where ns.vehicle_id = p_vehicle_id
              and ns.sale_outcome in ('bid_to','no_sale','withdrawn') and ns.final_price = p_sale_price)
     and not exists (select 1 from public.vehicle_events ok where ok.vehicle_id = p_vehicle_id
              and ok.final_price = p_sale_price and ok.sale_outcome = 'sold'))
    or
    exists (select 1 from public.vehicle_sale_price_untrusted_marks mk where mk.vehicle_id = p_vehicle_id
              and mk.retired_at is null and mk.sale_price = p_sale_price)
    or
    (exists (select 1 from public.vehicle_events pv where pv.vehicle_id = p_vehicle_id
              and (pv.price_verification in ('unverified','contradicted') or 'vehicle_id' = any(coalesce(pv.source_suspect, '{}')))
              and pv.final_price = p_sale_price)
     and not exists (select 1 from public.vehicle_events ok where ok.vehicle_id = p_vehicle_id
              and ok.final_price = p_sale_price and (ok.price_verification is null or ok.price_verification = 'verified')
              and ok.sale_truth_role is distinct from 'duplicate'
              and not ('vehicle_id' = any(coalesce(ok.source_suspect, '{}')))))
    or
    (exists (select 1 from public.vehicle_events pv where pv.vehicle_id = p_vehicle_id
              and pv.price_verification = 'verified' and pv.final_price <> p_sale_price
              and not ('vehicle_id' = any(coalesce(pv.source_suspect, '{}'))))
     and not exists (select 1 from public.vehicle_events ok where ok.vehicle_id = p_vehicle_id
              and ok.price_verification = 'verified' and ok.final_price = p_sale_price
              and not ('vehicle_id' = any(coalesce(ok.source_suspect, '{}')))))
  )
$f$;


CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL DEFAULT '* * * * *',
  command text NOT NULL, active boolean NOT NULL DEFAULT true);
CREATE FUNCTION cron.schedule(n text, sch text, cmd text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, sch, cmd)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET command = coalesce(alter_job.command, j.command) WHERE j.jobid = alter_job.job_id $$;
CREATE FUNCTION cron.unschedule(n text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = n RETURNING true $$;
INSERT INTO cron.job (jobname, schedule, command, active) VALUES ('refresh-feed-mv', '20 */4 * * *',
  'SET client_min_messages = error; SET statement_timeout = ''600s''; SET lock_timeout = ''5s''; SET work_mem = ''256MB''; SET max_parallel_workers_per_gather = 0; SET enable_indexscan = off; SET enable_bitmapscan = off; SET enable_nestloop = off; REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;', false);

\i supabase/migrations/20261204234100_sale_price_untrusted_ids_equivalence.sql

CREATE TABLE pg_temp.cases (k text PRIMARY KEY, id uuid NOT NULL DEFAULT gen_random_uuid(), sale_price integer, expect boolean NOT NULL);
CREATE FUNCTION pg_temp.ev(p_case text, p_price numeric, p_outcome public.sale_outcome_t DEFAULT 'sold', p_role text DEFAULT NULL,
                           p_verif text DEFAULT NULL, p_suspect boolean DEFAULT false, p_low boolean DEFAULT false, p_low_retired boolean DEFAULT false)
RETURNS void LANGUAGE plpgsql AS $f$
DECLARE e uuid := gen_random_uuid();
BEGIN
  INSERT INTO public.vehicle_events (id, vehicle_id, final_price, sale_outcome, sale_truth_role, price_verification, source_suspect)
    VALUES (e, (SELECT id FROM pg_temp.cases WHERE k = p_case), p_price, p_outcome, p_role, p_verif, CASE WHEN p_suspect THEN ARRAY['vehicle_id'] END);
  IF p_low THEN
    INSERT INTO public.vehicle_event_trust (event_id, run_id, trust, retired_at) VALUES (e, 'r1', 'low', CASE WHEN p_low_retired THEN now() END);
  END IF;
END $f$;
INSERT INTO pg_temp.cases (k, sale_price, expect) VALUES
  ('no_events', 50000, false),
  ('plain_sold', 50000, false),
  ('no_price', NULL, false),
  ('low_only', 50000, true),                 -- the only event at the price is low trust
  ('low_two', 50000, true),                  -- two low-trust events, nothing else
  ('low_and_normal', 50000, false),          -- a normal event vouches for the same price
  ('low_and_duplicate', 50000, true),        -- the only other event at the price is a duplicate
  ('low_other_price', 50000, false),         -- the low-trust event carries another amount
  ('low_retired', 50000, false),             -- the low-trust mark is retired
  ('normal_trust_row', 50000, false),        -- a trust row that says normal
  ('no_sale_only', 50000, true),             -- the price is a no-sale bid
  ('bid_to_only', 50000, true),
  ('withdrawn_only', 50000, true),
  ('no_sale_and_sold', 50000, false),        -- a sold event carries the same price
  ('no_sale_other_price', 50000, false),
  ('no_sale_null_price', 50000, false),
  ('only_null_evidence', 50000, false),
  ('null_cannot_vouch', 50000, true),
  ('clean_corroboration', 50000, false),
  ('mark_and_event', 50000, true),
  ('unverified_only', 50000, true),
  ('unverified_and_verified', 50000, false),
  ('suspect_only', 50000, true),
  ('verified_other_price', 50000, true),
  ('verified_same_and_other', 50000, false),
  ('marked', 50000, true),
  ('marked_other_price', 50000, false),
  ('marked_retired', 50000, false),
  ('low_and_no_sale', 50000, true);          -- both new clauses at once
INSERT INTO public.vehicles (id, sale_price) SELECT id, sale_price FROM pg_temp.cases;
SELECT pg_temp.ev('plain_sold', 50000);
SELECT pg_temp.ev('no_price', 50000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_only', 50000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_two', 50000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_two', 50000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_and_normal', 50000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_and_normal', 50000);
SELECT pg_temp.ev('low_and_duplicate', 50000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_and_duplicate', 50000, 'sold', 'duplicate');
SELECT pg_temp.ev('low_other_price', 61000, 'sold', NULL, NULL, false, true);
SELECT pg_temp.ev('low_other_price', 50000);
SELECT pg_temp.ev('low_retired', 50000, 'sold', NULL, NULL, false, true, true);
SELECT pg_temp.ev('normal_trust_row', 50000);
INSERT INTO public.vehicle_event_trust (event_id, run_id, trust)
  SELECT e.id, 'r1', 'normal' FROM public.vehicle_events e WHERE e.vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'normal_trust_row');
SELECT pg_temp.ev('no_sale_only', 50000, 'no_sale');
SELECT pg_temp.ev('bid_to_only', 50000, 'bid_to');
SELECT pg_temp.ev('withdrawn_only', 50000, 'withdrawn');
SELECT pg_temp.ev('no_sale_and_sold', 50000, 'no_sale');
SELECT pg_temp.ev('no_sale_and_sold', 50000, 'sold');
SELECT pg_temp.ev('no_sale_other_price', 44000, 'no_sale');
SELECT pg_temp.ev('no_sale_other_price', 50000, 'sold');
SELECT pg_temp.ev('no_sale_null_price', NULL, 'no_sale');
SELECT pg_temp.ev('only_null_evidence', NULL, 'bid_to', NULL, 'contradicted', true, true);
SELECT pg_temp.ev('only_null_evidence', NULL, 'sold', NULL, 'verified');
SELECT pg_temp.ev('null_cannot_vouch', 50000, 'withdrawn', NULL, 'unverified', false, true);
SELECT pg_temp.ev('null_cannot_vouch', NULL, 'sold', NULL, 'verified');
SELECT pg_temp.ev('clean_corroboration', 50000, 'bid_to', NULL, 'contradicted', false, true);
SELECT pg_temp.ev('clean_corroboration', 50000, 'sold');
SELECT pg_temp.ev('mark_and_event', 50000, 'no_sale');
SELECT pg_temp.ev('unverified_only', 50000, 'sold', NULL, 'unverified');
SELECT pg_temp.ev('unverified_and_verified', 50000, 'sold', NULL, 'unverified');
SELECT pg_temp.ev('unverified_and_verified', 50000, 'sold', NULL, 'verified');
SELECT pg_temp.ev('suspect_only', 50000, 'sold', NULL, NULL, true);
SELECT pg_temp.ev('verified_other_price', 61000, 'sold', NULL, 'verified');
SELECT pg_temp.ev('verified_same_and_other', 61000, 'sold', NULL, 'verified');
SELECT pg_temp.ev('verified_same_and_other', 50000, 'sold', NULL, 'verified');
INSERT INTO public.vehicle_sale_price_untrusted_marks (vehicle_id, sale_price) SELECT id, 50000 FROM pg_temp.cases WHERE k IN ('marked', 'mark_and_event');
INSERT INTO public.vehicle_sale_price_untrusted_marks (vehicle_id, sale_price) SELECT id, 61000 FROM pg_temp.cases WHERE k = 'marked_other_price';
INSERT INTO public.vehicle_sale_price_untrusted_marks (vehicle_id, sale_price, retired_at) SELECT id, 50000, now() FROM pg_temp.cases WHERE k = 'marked_retired';
SELECT pg_temp.ev('low_and_no_sale', 50000, 'no_sale', NULL, NULL, false, true);


-- A quarantined duplicate with a conflicting date previously leaked
-- through both readers. Backfilled sale_result rows just repeat the price.
ALTER TABLE public.vehicles ADD COLUMN deleted_at timestamptz, ADD COLUMN merged_into_vehicle_id uuid,
  ADD COLUMN sale_date date DEFAULT '2026-03-01';
ALTER TABLE public.vehicle_events ADD COLUMN sold_at timestamptz DEFAULT '2022-01-01 03:00:00+00';
CREATE TYPE public.observation_kind AS ENUM ('listing','sale_result');
INSERT INTO pg_temp.cases (k,sale_price,expect) VALUES
  ('wrong_only',35000,true),('wrong_other_event',35000,false),('wrong_current_sale',35000,false),
  ('wrong_old_sale',35000,true),('wrong_release',35000,false),('wrong_price',32000,false),
  ('wrong_table',35000,false),('wrong_day',35000,false),('wrong_unknown_day',35000,false),
  ('wrong_twice',35000,false),('wrong_unpriced',35000,false),('wrong_role',35000,false);
INSERT INTO public.vehicles (id,sale_price,sale_date)
  SELECT id,sale_price,CASE k WHEN 'wrong_day' THEN '2022-01-01'::date
                           WHEN 'wrong_unknown_day' THEN NULL ELSE '2026-03-01'::date END
  FROM pg_temp.cases WHERE k LIKE 'wrong%';
SELECT pg_temp.ev(k,35000,'sold',CASE WHEN k<>'wrong_role' THEN 'duplicate' END)
FROM pg_temp.cases WHERE k LIKE 'wrong%';
CREATE TABLE public.record_quarantine AS
  SELECT CASE WHEN k='wrong_table' THEN 'vehicles' ELSE 'vehicle_events' END tbl, e.id row_id,
         CASE WHEN k='wrong_release' THEN now() END released_at
  FROM pg_temp.cases c JOIN public.vehicle_events e ON e.vehicle_id=c.id WHERE k LIKE 'wrong%';
CREATE VIEW public.vehicle_event_comp_exclusions AS
  SELECT row_id event_id,'quarantined'::text reason FROM public.record_quarantine
  WHERE tbl='vehicle_events' AND released_at IS NULL;
ALTER TABLE public.record_quarantine ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.vehicle_observations AS
  SELECT c.id vehicle_id,'sale_result'::public.observation_kind kind,k='wrong_old_sale' is_superseded,
         NULL::uuid superseded_by,NULL::timestamptz superseded_at,
         CASE WHEN k='wrong_only' THEN 'backfill-sale-results' ELSE 'independent' END extraction_method
  FROM pg_temp.cases c WHERE k IN ('wrong_only','wrong_old_sale','wrong_current_sale');
SELECT pg_temp.ev('wrong_other_event',35000);
SELECT pg_temp.ev('wrong_twice',35000,'sold','duplicate');
SELECT pg_temp.ev('wrong_unpriced',NULL);
GRANT SELECT ON public.vehicle_event_comp_exclusions, public.vehicle_events, public.vehicles,
  public.vehicle_sale_price_untrusted_marks, public.vehicle_event_trust, public.vehicle_observations,
  pg_temp.cases TO anon;

\i supabase/migrations/20261213084000_sale_price_trust_bulk_scan.sql
\i supabase/migrations/20261213111056_quarantined_sale_price.sql

-- The rule text, kept for audit, as the live view before the fold.
CREATE VIEW public.vehicle_sale_price_untrusted_ids_live AS SELECT vehicle_id FROM public.vehicle_sale_price_untrusted_ids;
CREATE TEMP TABLE ids_before AS SELECT vehicle_id FROM public.vehicle_sale_price_untrusted_ids;

CREATE FUNCTION pg_temp.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;

ALTER TABLE public.vehicle_sale_price_untrusted_marks ADD COLUMN IF NOT EXISTS source_event_id uuid;
ALTER TABLE public.record_quarantine ADD COLUMN IF NOT EXISTS id bigserial;
ALTER TABLE public.vehicle_observations ADD COLUMN IF NOT EXISTS id bigserial;
\i supabase/migrations/20261216233000_sale_price_trust_fold.sql
CREATE FUNCTION pg_temp.mismatch() RETURNS bigint LANGUAGE sql AS $mm$
  SELECT count(*) FROM public.vehicles v
   WHERE v.sale_price IS NOT NULL
     AND coalesce(public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric), false)
         IS DISTINCT FROM coalesce((SELECT t.untrusted FROM public.vehicle_sale_price_trust t WHERE t.vehicle_id = v.id), false)
$mm$;
\i supabase/migrations/20261216233000_sale_price_trust_fold.sql

SELECT pg_temp.assert_true((SELECT count(*) = 1 FROM cron.job WHERE jobname = 'sale-price-trust-drain'), 'drain cron scheduled once (replay)');
SELECT pg_temp.assert_true(pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass) !~ 'vehicle_sale_price_trust ',
  'view still reads the live rule before the fold is complete');

-- Seed in small ranges, stopping before the queue is drained: the view must not switch early.
SELECT public.sale_price_trust_drain(1, 5);
SELECT pg_temp.assert_true(NOT (SELECT view_switched FROM public.vehicle_sale_price_trust_state)
  OR NOT EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty), 'no early switch with work left');

SELECT public.sale_price_trust_drain(30000, 7);
SELECT public.sale_price_trust_drain(30000, 7);
SELECT pg_temp.assert_true((SELECT seed_done AND view_switched FROM public.vehicle_sale_price_trust_state), 'seed done, view switched');
SELECT pg_temp.assert_true(pg_temp.mismatch() = 0, 'fold equals vehicle_sale_price_untrusted');
SELECT pg_temp.assert_true(NOT EXISTS ((SELECT vehicle_id FROM ids_before EXCEPT SELECT vehicle_id FROM public.vehicle_sale_price_untrusted_ids)
  UNION ALL (SELECT vehicle_id FROM public.vehicle_sale_price_untrusted_ids EXCEPT SELECT vehicle_id FROM ids_before)),
  'view over the fold returns the same ids as the live rule');
SELECT pg_temp.assert_true(NOT EXISTS (SELECT FROM public.vehicle_sale_price_trust WHERE untrusted <> (reason <> 'trusted')), 'reason agrees with verdict');
SELECT pg_temp.assert_true((SELECT reason = 'wrong_vehicle_duplicate' FROM public.vehicle_sale_price_trust
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'wrong_only')), 'wrong-vehicle duplicate reason');
SELECT pg_temp.assert_true((SELECT reason = 'low_trust_only' AND cardinality(evidence_event_ids) = 1 FROM public.vehicle_sale_price_trust
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'low_only')), 'low-trust reason cites its event');
SELECT pg_temp.assert_true((SELECT reason = 'manual_mark' FROM public.vehicle_sale_price_trust
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'marked')), 'manual mark reason');
SELECT pg_temp.assert_true((SELECT command NOT LIKE '%enable_%scan = off%' AND command NOT LIKE '%enable_nestloop = off%'
  AND command LIKE '%REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;%' AND NOT active
  FROM cron.job WHERE jobname = 'refresh-feed-mv'), 'cron 447 loses the planner switches, stays paused');
SELECT pg_temp.assert_true((SELECT cron_before LIKE '%SET enable_nestloop = off;%' FROM public.vehicle_sale_price_trust_state), 'old cron command kept');
SELECT pg_temp.assert_true(NOT has_table_privilege('anon', 'public.vehicle_sale_price_trust', 'SELECT'), 'fold not readable by anon');

-- Changes enqueue the vehicle; the next drain updates the verdict.
UPDATE public.vehicle_events SET price_verification = 'verified'
 WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'unverified_only');
SELECT pg_temp.assert_true(EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'unverified_only')), 'event change enqueued');
UPDATE public.vehicles SET sale_price = sale_price WHERE id = (SELECT id FROM pg_temp.cases WHERE k = 'plain_sold');
SELECT pg_temp.assert_true(NOT EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'plain_sold')), 'unchanged sale price enqueues nothing');
INSERT INTO public.vehicle_event_trust (event_id, run_id, trust)
  SELECT e.id, 'r2', 'low' FROM public.vehicle_events e WHERE e.vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'plain_sold');
SELECT pg_temp.assert_true(EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'plain_sold')), 'trust change enqueued');
UPDATE public.record_quarantine SET released_at = now()
 WHERE row_id IN (SELECT e.id FROM public.vehicle_events e WHERE e.vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'wrong_only'));
SELECT pg_temp.assert_true(EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'wrong_only')), 'quarantine release enqueued');
UPDATE public.vehicle_sale_price_untrusted_marks SET retired_at = now()
 WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'marked');
SELECT pg_temp.assert_true(EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'marked')), 'mark retirement enqueued');
UPDATE public.vehicle_observations SET is_superseded = false
 WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'wrong_old_sale');
SELECT pg_temp.assert_true(EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'wrong_old_sale')), 'sale_result observation change enqueued');

SELECT public.sale_price_trust_drain(30000, 7);
SELECT pg_temp.assert_true(NOT EXISTS (SELECT FROM public.vehicle_sale_price_trust_dirty), 'queue drained');
SELECT pg_temp.assert_true(pg_temp.mismatch() = 0, 'fold still equals the function after changes');
SELECT pg_temp.assert_true((SELECT NOT untrusted FROM public.vehicle_sale_price_trust
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'unverified_only')), 'verified event makes the price trusted');

UPDATE public.vehicles SET sale_price = NULL WHERE id = (SELECT id FROM pg_temp.cases WHERE k = 'low_only');
SELECT public.sale_price_trust_drain(30000, 7);
SELECT pg_temp.assert_true(NOT EXISTS (SELECT FROM public.vehicle_sale_price_trust
  WHERE vehicle_id = (SELECT id FROM pg_temp.cases WHERE k = 'low_only')), 'price removed drops the fold row');

\i supabase/rollbacks/20261216233000_sale_price_trust_fold_down.sql
SELECT pg_temp.assert_true(pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass) ~ 'vehicle_sale_price_untrusted_ids_live'
  AND to_regclass('public.vehicle_sale_price_trust') IS NULL
  AND to_regprocedure('public.sale_price_trust_drain(integer,integer)') IS NULL, 'rollback restores the live view and drops the fold');
SELECT pg_temp.assert_true((SELECT command LIKE '%SET enable_nestloop = off; REFRESH%' FROM cron.job WHERE jobname = 'refresh-feed-mv')
  AND NOT EXISTS (SELECT FROM cron.job WHERE jobname = 'sale-price-trust-drain'), 'rollback restores cron 447 and unschedules the drain');
SELECT pg_temp.assert_true(NOT EXISTS (SELECT FROM pg_trigger WHERE tgname LIKE 'sale_price_trust_dirty_%'), 'rollback drops the triggers');
SELECT 'test_sale_price_trust_fold: ok' AS result;
