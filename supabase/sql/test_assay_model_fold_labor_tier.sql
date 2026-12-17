-- Contract for 20261216080000_assay_model_fold_labor_tier.sql (empty disposable PG17 dm_refinement_*).
-- Loads the pre-change assay_model_fold (the rollback body) over fixture tables, applies the migration, and checks:
-- a labor re-fold row at priority 4 that also carries a data-signal reason is the planned labor drain, so an old one
-- does not raise the 3-hour data backlog; a data-signal row older than 3 hours still raises; a labor drain that is
-- not draining (nothing folded last hour) still raises; the rollback restores the old classification.
-- Synthetic rows only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.model_fold_work') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.raises(p_sql text, p_like text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLERRM LIKE p_like; END $$;

CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('model_fold', '{"enabled": true}');
CREATE FUNCTION public.model_fold_config() RETURNS jsonb LANGUAGE sql STABLE AS $$
  select coalesce((select config_value from public.platform_config where config_key = 'model_fold' limit 1), '{}'::jsonb) $$;
CREATE FUNCTION public.model_fold_logic_key() RETURNS text LANGUAGE sql STABLE AS $$ select 'k1' $$;
CREATE TABLE public.model_fold_ticks (tick_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), started_at timestamptz DEFAULT clock_timestamp(),
  finished_at timestamptz, status text, skip_reason text);
-- guardrail-allow(center-key-fk): model_fold_signal.vehicle_id: fixture of the live table (live has the FK to vehicles; no vehicles table here)
-- guardrail-allow(center-key-fk): model_fold_work.vehicle_id: fixture of the live table (live has the FK to vehicles; no vehicles table here)
CREATE TABLE public.model_fold_signal (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, vehicle_id uuid, at timestamptz DEFAULT now());
CREATE TABLE public.model_fold_cursor (scope text PRIMARY KEY, cursor uuid, cycle int DEFAULT 0, snapshot_n int, snapshot_at timestamptz, verified_key text, wrapped_at timestamptz);
CREATE TABLE public.model_fold_work (vehicle_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), state text NOT NULL DEFAULT 'pending',
  priority smallint NOT NULL DEFAULT 5, reasons text[] NOT NULL DEFAULT '{}', first_dirty_at timestamptz NOT NULL DEFAULT now(),
  dirty_at timestamptz NOT NULL DEFAULT now(), next_attempt_at timestamptz NOT NULL DEFAULT now(), folded_at timestamptz);
CREATE VIEW public.model_fold_freshness AS
SELECT COALESCE((model_fold_config() ->> 'enabled'::text)::boolean, false) AS enabled,
    ( SELECT count(*) AS count
           FROM model_fold_signal) AS signals_waiting,
    ( SELECT min(model_fold_signal.at) AS min
           FROM model_fold_signal) AS oldest_signal_at,
    count(*) FILTER (WHERE state = 'pending'::text) AS pending,
    count(*) FILTER (WHERE state = 'pending'::text AND next_attempt_at <= now()) AS due,
    count(*) FILTER (WHERE state = 'leased'::text) AS leased,
    count(*) FILTER (WHERE state = 'done'::text) AS done,
    count(*) FILTER (WHERE state = 'dead'::text) AS dead,
    min(first_dirty_at) FILTER (WHERE (state = ANY (ARRAY['pending'::text, 'leased'::text])) AND priority < 5) AS oldest_signal_dirty_at,
    count(*) FILTER (WHERE folded_at > (now() - '01:00:00'::interval)) AS folded_last_hour,
    ( SELECT max(model_fold_ticks.finished_at) AS max
           FROM model_fold_ticks
          WHERE model_fold_ticks.status = 'ok'::text) AS last_ok_tick_at,
    ( SELECT count(*) AS count
           FROM model_fold_ticks
          WHERE model_fold_ticks.started_at > (now() - '01:00:00'::interval) AND model_fold_ticks.status = 'ok'::text) AS ok_ticks_1h,
    ( SELECT count(*) AS count
           FROM model_fold_ticks
          WHERE model_fold_ticks.started_at > (now() - '01:00:00'::interval) AND model_fold_ticks.status = 'skipped'::text) AS skipped_ticks_1h,
    ( SELECT count(*) AS count
           FROM model_fold_ticks
          WHERE model_fold_ticks.started_at > (now() - '01:00:00'::interval) AND (model_fold_ticks.status = ANY (ARRAY['error'::text, 'stale'::text]))) AS bad_ticks_1h,
    ( SELECT jsonb_agg(jsonb_build_object('scope', c.scope, 'cursor_set', c.cursor IS NOT NULL, 'cycle', c.cycle, 'snapshot_n', c.snapshot_n, 'snapshot_at', c.snapshot_at, 'verified_current', c.verified_key = model_fold_logic_key(), 'wrapped_at', c.wrapped_at)) AS jsonb_agg
           FROM model_fold_cursor c) AS sweep
   FROM model_fold_work w;

-- the definition before the change
\ir ../rollbacks/20261216080000_assay_model_fold_labor_tier_down.sql

INSERT INTO public.model_fold_ticks (started_at, finished_at, status) VALUES (now(), now(), 'ok');
-- one labor re-fold at priority 4 that absorbed a data signal, dirty for 10 hours; one fold finished recently so the drain is moving
INSERT INTO public.model_fold_work (state, priority, reasons, first_dirty_at, folded_at)
VALUES ('pending', 4, '{labor_logic_key,vehicle_observations_insert}', now() - interval '10 hours', NULL);
INSERT INTO public.model_fold_work (state, priority, reasons, first_dirty_at, folded_at)
VALUES ('done', 5, '{labor_logic_key}', now() - interval '1 day', now() - interval '10 minutes');

SELECT pg_temp.ok('before: the mixed labor row is read as a data signal and raises the backlog',
  pg_temp.raises('SELECT public.assay_model_fold()', 'model_fold backlog%'));

\ir ../migrations/20261216080000_assay_model_fold_labor_tier.sql

SELECT pg_temp.ok('after: the mixed labor row at priority 4 is the planned labor drain',
  (public.assay_model_fold() ->> 'labor_refold_waiting')::int = 1);
INSERT INTO public.model_fold_work (state, priority, reasons, first_dirty_at)
VALUES ('pending', 4, '{labor_logic_key}', now() - interval '9 hours');
SELECT pg_temp.ok('after: labor-only and mixed labor rows are both counted',
  (public.assay_model_fold() ->> 'labor_refold_waiting')::int = 2);

INSERT INTO public.model_fold_work (state, priority, reasons, first_dirty_at)
VALUES ('pending', 3, '{vehicle_observations_insert}', now() - interval '4 hours');
SELECT pg_temp.ok('after: an old data signal still raises the 3-hour backlog',
  pg_temp.raises('SELECT public.assay_model_fold()', 'model_fold backlog%'));
DELETE FROM public.model_fold_work WHERE priority = 3;

UPDATE public.model_fold_work SET folded_at = now() - interval '2 hours' WHERE state = 'done';
SELECT pg_temp.ok('after: a labor drain with nothing folded last hour still raises',
  pg_temp.raises('SELECT public.assay_model_fold()', 'model_fold labor re-fold not draining%'));
UPDATE public.model_fold_work SET folded_at = now() - interval '10 minutes' WHERE state = 'done';

\ir ../rollbacks/20261216080000_assay_model_fold_labor_tier_down.sql

SELECT pg_temp.ok('rollback: the mixed labor row is read as a data signal again',
  pg_temp.raises('SELECT public.assay_model_fold()', 'model_fold backlog%'));
SELECT 'assay model fold labor tier contract: ok';
