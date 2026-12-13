-- Contract for 20261213153700_model_fold_tick_fixed_reads in a fresh database: the sweep's pending-cap decision is the
-- same with the bounded read (at the cap it queues nothing, one under it queues), and the running-tick index exists.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
\set ON_ERROR_STOP on
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, vin text, year int);
CREATE TABLE public.model_fold_scopes (scope text PRIMARY KEY, sweep boolean, ord int);
CREATE TABLE public.model_fold_cursor (scope text PRIMARY KEY, cursor uuid, snap_step int, snap_gen int NOT NULL DEFAULT 0,
  snapshot_at timestamptz, snapshot_n int, verified_key text, pass_started_at timestamptz, pass_key text, wrapped_at timestamptz,
  cycle int NOT NULL DEFAULT 0, enqueued_total bigint NOT NULL DEFAULT 0, forced_at timestamptz, updated_at timestamptz DEFAULT now());
CREATE TABLE public.model_fold_scope_members (scope text, vehicle_id uuid REFERENCES public.vehicles (id), gen int, PRIMARY KEY (scope, vehicle_id));
CREATE TABLE public.model_fold_work (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), state text NOT NULL DEFAULT 'pending', priority int NOT NULL DEFAULT 5,
  reasons text[], first_dirty_at timestamptz, dirty_at timestamptz, next_attempt_at timestamptz, attempts int NOT NULL DEFAULT 0,
  folded_key text, folded_at timestamptz, updated_at timestamptz DEFAULT now());
CREATE INDEX model_fold_work_pending_idx ON public.model_fold_work (priority, dirty_at) WHERE state = 'pending';
CREATE TABLE public.model_fold_ticks (tick_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), started_at timestamptz DEFAULT now(), status text);
CREATE FUNCTION public.model_fold_scope_make(p_scope text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'pontiac' $$;
CREATE FUNCTION public.model_fold_scope_of(p_make text, p_model text, p_vin text, p_year int) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 's1' $$;

INSERT INTO public.model_fold_scopes VALUES ('s1', true, 10);
INSERT INTO public.vehicles (id, make)
SELECT (p || '0000000-0000-0000-0000-00000000000' || g)::uuid, 'Pontiac' FROM generate_series(1, 4) g, unnest(ARRAY['b', 'c']) p;
-- snapshot is fresh, the last pass is old: the sweep goes straight to the cap check
INSERT INTO public.model_fold_cursor (scope, snap_gen, snapshot_at, snapshot_n, pass_started_at)
VALUES ('s1', 1, now(), 4, now() - interval '1 day');
INSERT INTO public.model_fold_scope_members
SELECT 's1', ('b0000000-0000-0000-0000-00000000000' || g)::uuid, 1 FROM generate_series(1, 4) g;
-- three pending rows at priority 5+, one at priority 2 (does not count toward the cap)
INSERT INTO public.model_fold_work (vehicle_id, state, priority, dirty_at)
SELECT ('c0000000-0000-0000-0000-00000000000' || g)::uuid, 'pending', CASE WHEN g = 4 THEN 2 ELSE 9 END, now() FROM generate_series(1, 4) g;

\ir ../migrations/20261213153700_model_fold_tick_fixed_reads.sql

DO $t$
DECLARE r jsonb;
BEGIN
  r := public.model_fold_sweep('K', '{"sweep_pending_cap": 3, "sweep_scan": 2000}');
  IF (r ->> '_queued')::int <> 0 OR r ? 's1' THEN RAISE EXCEPTION 'at the cap the sweep must queue nothing: %', r; END IF;
  r := public.model_fold_sweep('K', '{"sweep_pending_cap": 4, "sweep_scan": 2000}');
  IF (r ->> '_queued')::int <> 4 THEN RAISE EXCEPTION 'under the cap the sweep must queue the scope: %', r; END IF;
  IF (SELECT count(*) FROM public.model_fold_work WHERE reasons = ARRAY['sweep'] AND priority = 5) <> 4 THEN RAISE EXCEPTION 'queued rows'; END IF;
  -- a cap of 0 stops every sweep, as count(*) >= 0 did, even with nothing pending
  UPDATE public.model_fold_cursor SET pass_started_at = now() - interval '1 day', verified_key = NULL WHERE scope = 's1';
  DELETE FROM public.model_fold_work;
  r := public.model_fold_sweep('K2', '{"sweep_pending_cap": 0, "sweep_scan": 2000}');
  IF (r ->> '_queued')::int <> 0 OR r ? 's1' THEN RAISE EXCEPTION 'cap 0: %', r; END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'model_fold_ticks_running_idx'
                    AND indexdef LIKE '%(started_at) WHERE (status = ''running''::text)') THEN
    RAISE EXCEPTION 'running-tick index missing';
  END IF;
  IF (SELECT count(*) FROM pg_class WHERE relname IN ('model_fold_work', 'model_fold_ticks')
         AND reloptions @> ARRAY['autovacuum_vacuum_scale_factor=0.02']) <> 2 THEN RAISE EXCEPTION 'vacuum settings missing'; END IF;
END
$t$;
SELECT 'model_fold_tick_fixed_reads contract ok' AS result;
