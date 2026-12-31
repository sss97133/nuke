-- Contract for 20261213191700_model_fold_snapshot_pages in a fresh database: a snapshot refresh reads at most
-- snapshot_page vehicles a step, walks named models then rows with no model, keeps only the scope's vehicles, swaps
-- the generation after the last page, and a refresh caught mid-way by the migration starts again.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
\set ON_ERROR_STOP on
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, vin text, year int);
CREATE INDEX idx_vehicles_lower_make_model_id ON public.vehicles (lower(make), lower(model), id);
CREATE TABLE public.model_fold_scopes (scope text PRIMARY KEY, sweep boolean, ord int);
CREATE TABLE public.model_fold_cursor (scope text PRIMARY KEY, cursor uuid, snap_step int, snap_gen int NOT NULL DEFAULT 0,
  snapshot_at timestamptz, snapshot_n int, verified_key text, pass_started_at timestamptz, pass_key text, wrapped_at timestamptz,
  cycle int NOT NULL DEFAULT 0, enqueued_total bigint NOT NULL DEFAULT 0, forced_at timestamptz, updated_at timestamptz DEFAULT now());
CREATE TABLE public.model_fold_scope_members (scope text, vehicle_id uuid REFERENCES public.vehicles (id), gen int, PRIMARY KEY (scope, vehicle_id));
CREATE TABLE public.model_fold_work (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), state text NOT NULL DEFAULT 'pending', priority int NOT NULL DEFAULT 5,
  reasons text[], first_dirty_at timestamptz, dirty_at timestamptz, next_attempt_at timestamptz, attempts int NOT NULL DEFAULT 0,
  folded_key text, folded_at timestamptz, updated_at timestamptz DEFAULT now());
CREATE FUNCTION public.model_fold_scope_make(p_scope text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'pontiac' $$;
-- the scope is the Firebirds and, by VIN, one car with no model
CREATE FUNCTION public.model_fold_scope_of(p_make text, p_model text, p_vin text, p_year int) RETURNS text LANGUAGE sql IMMUTABLE AS
$$ SELECT CASE WHEN p_model ILIKE 'firebird%' OR p_vin = 'FB' THEN 's1' END $$;

INSERT INTO public.model_fold_scopes VALUES ('s1', true, 10);
-- 7 Firebirds (two spellings), 3 GTOs, 1 model '' , 3 with no model (one in scope by VIN), 1 Chevrolet Firebird-named car
INSERT INTO public.vehicles (id, make, model, vin) VALUES
  ('a0000000-0000-0000-0000-000000000001', 'Pontiac', 'Firebird', NULL), ('a0000000-0000-0000-0000-000000000002', 'Pontiac', 'Firebird', NULL),
  ('a0000000-0000-0000-0000-000000000003', 'Pontiac', 'Firebird', NULL), ('a0000000-0000-0000-0000-000000000004', 'PONTIAC', 'FIREBIRD', NULL),
  ('a0000000-0000-0000-0000-000000000005', 'Pontiac', 'Firebird Trans Am', NULL), ('a0000000-0000-0000-0000-000000000006', 'Pontiac', 'Firebird Trans Am', NULL),
  ('a0000000-0000-0000-0000-000000000007', 'Pontiac', 'firebird formula', NULL),
  ('b0000000-0000-0000-0000-000000000001', 'Pontiac', 'GTO', NULL), ('b0000000-0000-0000-0000-000000000002', 'Pontiac', 'GTO', NULL),
  ('b0000000-0000-0000-0000-000000000003', 'Pontiac', 'GTO Judge', NULL), ('b0000000-0000-0000-0000-000000000004', 'Pontiac', '', NULL),
  ('c0000000-0000-0000-0000-000000000001', 'Pontiac', NULL, 'FB'), ('c0000000-0000-0000-0000-000000000002', 'Pontiac', NULL, NULL),
  ('c0000000-0000-0000-0000-000000000003', 'pontiac', NULL, NULL),
  ('d0000000-0000-0000-0000-000000000001', 'Chevrolet', 'Firebird', NULL);
-- a stale member of the old generation, and a refresh caught mid-way through the old year buckets
INSERT INTO public.model_fold_scope_members VALUES ('s1', 'b0000000-0000-0000-0000-000000000001', 3);
INSERT INTO public.model_fold_cursor (scope, snap_gen, snap_step, snapshot_at, snapshot_n) VALUES ('s1', 4, 9, now() - interval '7 hours', 1);

\ir ../migrations/20261213191700_model_fold_snapshot_pages.sql
\ir ../migrations/20261213191700_model_fold_snapshot_pages.sql

DO $t$
DECLARE r jsonb; steps int := 0; c record;
BEGIN
  SELECT * INTO c FROM public.model_fold_cursor WHERE scope = 's1';
  IF c.snap_step IS DISTINCT FROM 0 OR c.snap_gen <> 4 OR c.snap_id IS NOT NULL THEN RAISE EXCEPTION 'mid-way refresh must restart: %', c; END IF;
  LOOP
    r := public.model_fold_sweep('K', '{"snapshot_page": 3, "sweep_pending_cap": 1000, "sweep_scan": 2000}');
    EXIT WHEN NOT coalesce((r ->> '_snapshot')::boolean, false) OR steps > 30;
    steps := steps + 1;
    IF (r -> 's1' ->> 'read')::int > 3 THEN RAISE EXCEPTION 'a step read more than a page: %', r; END IF;
    EXIT WHEN (SELECT snap_step IS NULL FROM public.model_fold_cursor WHERE scope = 's1');
  END LOOP;
  -- 11 rows with a model at 3 a page = 4 steps (the last one short), 3 with no model = 2 steps (a full page, then an empty one)
  IF steps <> 6 THEN RAISE EXCEPTION 'steps: %', steps; END IF;
  SELECT * INTO c FROM public.model_fold_cursor WHERE scope = 's1';
  IF c.snap_step IS NOT NULL OR c.snap_model IS NOT NULL OR c.snap_id IS NOT NULL OR c.snap_gen <> 4 OR c.snapshot_n <> 8
     OR c.snapshot_at < now() - interval '1 minute' THEN RAISE EXCEPTION 'finished cursor: %', c; END IF;
  IF (SELECT array_agg(left(vehicle_id::text, 8) || right(vehicle_id::text, 1) ORDER BY vehicle_id) FROM public.model_fold_scope_members WHERE scope = 's1')
     IS DISTINCT FROM ARRAY['a00000001', 'a00000002', 'a00000003', 'a00000004', 'a00000005', 'a00000006', 'a00000007', 'c00000001'] THEN
    RAISE EXCEPTION 'members: %', (SELECT array_agg(vehicle_id ORDER BY vehicle_id) FROM public.model_fold_scope_members); END IF;
  IF EXISTS (SELECT 1 FROM public.model_fold_scope_members WHERE gen <> 4) THEN RAISE EXCEPTION 'old generation left'; END IF;
  -- the snapshot is fresh: the next call sweeps (queues the members), it does not refresh again
  r := public.model_fold_sweep('K', '{"snapshot_page": 3, "sweep_pending_cap": 1000, "sweep_scan": 2000}');
  IF r ? '_snapshot' OR (r ->> '_queued')::int <> 8 THEN RAISE EXCEPTION 'sweep after refresh: %', r; END IF;
END
$t$;
SELECT 'model_fold_snapshot_pages contract ok' AS result;
