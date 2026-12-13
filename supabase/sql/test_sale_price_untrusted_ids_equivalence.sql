-- Contract: vehicle_sale_price_untrusted_ids names exactly the vehicles whose current sale price
-- vehicle_sale_price_untrusted(id, sale_price) calls untrusted, clause by clause.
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

-- ---------------------------------------------------------------------------------------------- existing owners (stubs)
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, sale_price integer);
-- Use the real enum so pg_get_viewdef also exercises the migration's drift check.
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
-- the function as it reads on the live database, 2026-12-04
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

\i supabase/migrations/20261204234100_sale_price_untrusted_ids_equivalence.sql
\i supabase/migrations/20261204234100_sale_price_untrusted_ids_equivalence.sql

-- ---------------------------------------------------------------------------------------------- fixture
-- one vehicle a case; ev(vehicle, price, outcome, truth role, verification, suspect, low trust)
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

-- A dependent reader and a non-default ACL must survive replacement and replay.
GRANT SELECT ON public.vehicle_sale_price_untrusted_ids TO service_role;
CREATE TEMP VIEW reader AS SELECT vehicle_id FROM public.vehicle_sale_price_untrusted_ids;
CREATE TEMP TABLE previous_ids AS TABLE reader;
CREATE TEMP TABLE previous_view AS
  SELECT oid, relowner, relacl, reloptions, obj_description(oid, 'pg_class') AS description
  FROM pg_class WHERE oid = 'public.vehicle_sale_price_untrusted_ids'::regclass;
\i supabase/migrations/20261213084000_sale_price_trust_bulk_scan.sql
\i supabase/migrations/20261213084000_sale_price_trust_bulk_scan.sql

-- ---------------------------------------------------------------------------------------------- assertions
DO $t$
DECLARE r record; n integer; plan jsonb;
BEGIN
  -- Count base relation scans without pinning join methods, costs or index choices.
  EXECUTE 'EXPLAIN (FORMAT JSON, COSTS OFF) SELECT * FROM public.vehicle_sale_price_untrusted_ids' INTO plan;
  IF jsonb_array_length(jsonb_path_query_array(plan, 'strict $.** ? (@."Relation Name" == "vehicle_events")')) <> 1
     OR jsonb_array_length(jsonb_path_query_array(plan, 'strict $.** ? (@."Relation Name" == "vehicle_event_trust")')) <> 1 THEN
    RAISE EXCEPTION 'expected one scan each of events and event trust, got %', plan;
  END IF;
  IF EXISTS ((TABLE previous_ids EXCEPT ALL TABLE reader) UNION ALL (TABLE reader EXCEPT ALL TABLE previous_ids)) THEN
    RAISE EXCEPTION 'changed the prior bulk reader result';
  END IF;
  IF EXISTS (TABLE previous_view EXCEPT
      SELECT oid, relowner, relacl, reloptions, obj_description(oid, 'pg_class')
      FROM pg_class WHERE oid = 'public.vehicle_sale_price_untrusted_ids'::regclass) THEN
    RAISE EXCEPTION 'changed the identity, access or description of the bulk reader';
  END IF;
  FOR r IN
    SELECT c.k, c.expect,
           coalesce(public.vehicle_sale_price_untrusted(c.id, c.sale_price::numeric), false) AS by_function,
           EXISTS (SELECT 1 FROM public.vehicle_sale_price_untrusted_ids u WHERE u.vehicle_id = c.id) AS by_view
    FROM pg_temp.cases c ORDER BY c.k
  LOOP
    IF r.by_function IS DISTINCT FROM r.expect THEN RAISE EXCEPTION 'fixture % expects % and the function says %', r.k, r.expect, r.by_function; END IF;
    IF r.by_view IS DISTINCT FROM r.by_function THEN RAISE EXCEPTION 'case %: the view says %, the function says %', r.k, r.by_view, r.by_function; END IF;
  END LOOP;
  SELECT count(*) INTO n FROM public.vehicle_sale_price_untrusted_ids;
  IF n <> (SELECT count(*) FROM pg_temp.cases WHERE expect) OR n <> (SELECT count(DISTINCT vehicle_id) FROM public.vehicle_sale_price_untrusted_ids) THEN
    RAISE EXCEPTION 'the view returns % rows for % untrusted vehicles', n, (SELECT count(*) FROM pg_temp.cases WHERE expect);
  END IF;
  -- still a bulk-reader helper: no grant to anon or authenticated
  IF has_table_privilege('anon', 'public.vehicle_sale_price_untrusted_ids', 'SELECT')
     OR has_table_privilege('authenticated', 'public.vehicle_sale_price_untrusted_ids', 'SELECT') THEN
    RAISE EXCEPTION 'the view must not be readable by anon or authenticated';
  END IF;
END
$t$;
SELECT 'ok' AS sale_price_untrusted_ids_equivalence;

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
CREATE TEMP TABLE trust_before AS
  SELECT oid,proacl,prosecdef,provolatile,proparallel,md5(prosrc) body
  FROM pg_proc WHERE oid='public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure;
DO $$ BEGIN
 IF EXISTS (SELECT FROM pg_temp.cases c JOIN reader r ON r.vehicle_id=c.id WHERE k='wrong_only') THEN
   RAISE EXCEPTION 'expected the old reader to miss a wrong attachment';
 END IF;
END $$;
\i supabase/migrations/20261213111056_quarantined_sale_price.sql
\i supabase/migrations/20261213111056_quarantined_sale_price.sql

DO $$ DECLARE r record;
BEGIN
  FOR r IN
    SELECT c.k,c.expect,public.vehicle_sale_price_untrusted(c.id,c.sale_price::numeric) by_function,
           EXISTS (SELECT FROM reader u WHERE u.vehicle_id=c.id) by_view FROM pg_temp.cases c
  LOOP
    IF r.by_function IS DISTINCT FROM r.expect OR r.by_view IS DISTINCT FROM r.expect THEN
      RAISE EXCEPTION 'wrong-vehicle case % failed',r.k;
    END IF;
  END LOOP;
  IF EXISTS (TABLE previous_view EXCEPT
      SELECT oid,relowner,relacl,reloptions,obj_description(oid, 'pg_class') FROM pg_class
      WHERE oid='public.vehicle_sale_price_untrusted_ids'::regclass) THEN
    RAISE EXCEPTION 'view access or metadata changed';
  END IF;
END $$;
SET ROLE anon;
DO $check$ BEGIN
 IF has_table_privilege('public.record_quarantine','SELECT') OR
    NOT public.vehicle_sale_price_untrusted((SELECT id FROM pg_temp.cases WHERE k='wrong_only'),35000) OR
    public.vehicle_sale_price_untrusted((SELECT id FROM pg_temp.cases WHERE k='wrong_only'),31000) THEN
   RAISE EXCEPTION 'anonymous reader must honor active quarantine through comp exclusions';
 END IF;
END $check$;
RESET ROLE;
\i supabase/rollbacks/20261213111056_quarantined_sale_price_down.sql
\i supabase/rollbacks/20261213111056_quarantined_sale_price_down.sql
DO $$ BEGIN
  IF EXISTS (TABLE trust_before EXCEPT
     SELECT oid,proacl,prosecdef,provolatile,proparallel,md5(prosrc) FROM pg_proc
     WHERE oid='public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure)
     OR EXISTS (SELECT FROM pg_temp.cases c JOIN reader r ON r.vehicle_id=c.id WHERE k='wrong_only') THEN
    RAISE EXCEPTION 'price trust rollback did not restore the old readers';
  END IF;
END $$;
