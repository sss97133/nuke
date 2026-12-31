-- Contract of 20261231005852_low_trust_visible, on an empty disposable database: who runs it, who may call it, what stays closed,
-- and the undo. It holds no sample marks: the answer itself is proved on real marked cars, read as a visitor (see the PR).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_event_trust') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TYPE public.source_trust_t AS ENUM ('normal', 'low');
CREATE TABLE public.vehicle_event_trust (event_id uuid NOT NULL, run_id text NOT NULL, writer text NOT NULL, trust public.source_trust_t NOT NULL,
  corroborated_by text, corroborated_price numeric, set_at timestamptz NOT NULL DEFAULT now(), retired_at timestamptz, PRIMARY KEY (event_id, run_id));
ALTER TABLE public.vehicle_event_trust ENABLE ROW LEVEL SECURITY;
\ir ../rollbacks/20261231005852_low_trust_visible_down.sql
CREATE TEMP TABLE was AS SELECT pg_get_functiondef('public.vehicle_event_low_trust(uuid)'::regprocedure) d;

\ir ../migrations/20261231005852_low_trust_visible.sql
\ir ../migrations/20261231005852_low_trust_visible.sql
DO $$ BEGIN
  ASSERT (SELECT prosecdef AND provolatile = 's' AND proconfig = ARRAY['search_path=pg_catalog, pg_temp'] FROM pg_proc WHERE oid = 'public.vehicle_event_low_trust(uuid)'::regprocedure),
    'runs as its owner, on a fixed path';
  ASSERT (SELECT bool_and(has_function_privilege(r, 'public.vehicle_event_low_trust(uuid)', 'execute')) FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r), 'its readers keep it';
  ASSERT NOT EXISTS (SELECT FROM pg_policy WHERE polrelid = 'public.vehicle_event_trust'::regclass), 'the marks stay closed';
END $$;
SET ROLE anon;
DO $$ BEGIN ASSERT public.vehicle_event_low_trust(gen_random_uuid()) IS FALSE, 'no mark: false, for a visitor without any right on the table'; END $$;
RESET ROLE;
\ir ../rollbacks/20261231005852_low_trust_visible_down.sql
DO $$ BEGIN ASSERT pg_get_functiondef('public.vehicle_event_low_trust(uuid)'::regprocedure) = (SELECT d FROM was), 'undone'; END $$;
