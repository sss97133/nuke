-- PG17 contract for 20261230082317_retained_listing_readmit_exhausted_work.sql.
-- Synthetic data only; never production. Applies the real migration to a stub of the
-- retained listing work queue and proves: an exhausted transient row is re-admitted
-- once after 24 hours and claimed in the same call; a fresh failure, a non-transient
-- failure and a row already re-admitted once all stay failed.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.retained_listing_property_work') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_* PG17 database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobname text PRIMARY KEY, active boolean NOT NULL);
INSERT INTO cron.job VALUES('project-retained-listing-properties', true);
CREATE FUNCTION public.seed_retained_listing_properties() RETURNS void LANGUAGE sql AS $$ SELECT $$;
-- Columns and checks as live on 2026-12-30 (constraints that need other tables omitted).
-- guardrail-allow(center-key-fk): retained_listing_property_work: disposable test stub; the live table keys source_observation_id, observation_id and vehicle_id (20261008071324)
CREATE TABLE public.retained_listing_property_work(
  source_observation_id uuid NOT NULL, property_id uuid NOT NULL, vehicle_id uuid,
  status text NOT NULL CHECK (status = ANY (ARRAY['pending','claimed','done','skipped','failed'])),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0 AND attempts <= 3),
  next_attempt_at timestamptz NOT NULL DEFAULT now(), created_at timestamptz NOT NULL DEFAULT now(),
  locked_by text, locked_at timestamptz, observation_id uuid, completed_at timestamptz, last_error text,
  PRIMARY KEY(source_observation_id, property_id),
  CHECK ((status = 'claimed') = (locked_by IS NOT NULL AND locked_at IS NOT NULL)),
  CHECK (status = 'claimed' OR (locked_by IS NULL AND locked_at IS NULL)),
  CHECK ((status = 'done') = (observation_id IS NOT NULL AND completed_at IS NOT NULL)),
  CHECK (status = 'done' OR (observation_id IS NULL AND completed_at IS NULL)));

\ir ../migrations/20261230082317_retained_listing_readmit_exhausted_work.sql

-- year property for every row; source ids name the case.
INSERT INTO public.retained_listing_property_work(source_observation_id, property_id, status, attempts, next_attempt_at, last_error) VALUES
 ('00000000-0000-0000-0000-00000000000a','ece619f7-c49a-44f7-999f-a41acf5d4dc3','failed',3,now()-interval '30 days','canonical_request_failed'),
 ('00000000-0000-0000-0000-00000000000b','ece619f7-c49a-44f7-999f-a41acf5d4dc3','failed',3,now()-interval '30 days','lease_expired'),
 ('00000000-0000-0000-0000-00000000000c','ece619f7-c49a-44f7-999f-a41acf5d4dc3','failed',3,now()-interval '1 hour','canonical_request_failed'),
 ('00000000-0000-0000-0000-00000000000d','ece619f7-c49a-44f7-999f-a41acf5d4dc3','failed',3,now()-interval '30 days','some_other_error');
UPDATE public.retained_listing_property_work SET readmitted_at = now() - interval '20 days', readmitted_after_error = 'lease_expired'
 WHERE source_observation_id = '00000000-0000-0000-0000-00000000000d';
INSERT INTO public.retained_listing_property_work(source_observation_id, property_id, status, attempts, next_attempt_at, last_error, readmitted_at, readmitted_after_error) VALUES
 ('00000000-0000-0000-0000-00000000000e','ece619f7-c49a-44f7-999f-a41acf5d4dc3','failed',3,now()-interval '30 days','canonical_request_failed',now()-interval '29 days','canonical_request_failed');

CREATE TEMP TABLE claimed AS SELECT * FROM public.claim_retained_listing_properties('readmit-contract', 20);

DO $$ DECLARE r record; BEGIN
  IF (SELECT count(*) FROM claimed) <> 2
     OR NOT EXISTS(SELECT FROM claimed WHERE source_observation_id='00000000-0000-0000-0000-00000000000a' AND mode='retained_listing_year_v1')
     OR NOT EXISTS(SELECT FROM claimed WHERE source_observation_id='00000000-0000-0000-0000-00000000000b' AND mode='retained_listing_year_v1') THEN
    RAISE EXCEPTION 'exhausted transient rows were not re-admitted and claimed: %', (SELECT jsonb_agg(to_jsonb(c)) FROM claimed c);
  END IF;
  FOR r IN SELECT * FROM public.retained_listing_property_work WHERE source_observation_id IN
    ('00000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-00000000000b') LOOP
    IF r.status <> 'claimed' OR r.attempts <> 1 OR r.readmitted_at IS NULL OR r.locked_by <> 'readmit-contract'
       OR r.last_error <> 'exhausted_work_readmitted' THEN
      RAISE EXCEPTION 're-admitted row has wrong state: %', to_jsonb(r);
    END IF;
  END LOOP;
  IF (SELECT readmitted_after_error FROM public.retained_listing_property_work WHERE source_observation_id='00000000-0000-0000-0000-00000000000a') <> 'canonical_request_failed'
     OR (SELECT readmitted_after_error FROM public.retained_listing_property_work WHERE source_observation_id='00000000-0000-0000-0000-00000000000b') <> 'lease_expired' THEN
    RAISE EXCEPTION 'original error not kept';
  END IF;
  -- The real fault stays visible: fresh, non-transient and twice-exhausted rows remain failed and untouched.
  IF (SELECT count(*) FROM public.retained_listing_property_work WHERE status='failed' AND attempts=3 AND source_observation_id IN
     ('00000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-00000000000e')) <> 3 THEN
    RAISE EXCEPTION 'a row that must stay failed was re-admitted';
  END IF;
END $$;

-- A re-admitted row that exhausts again (as finish_retained_listing_property leaves it) is never re-admitted again.
UPDATE public.retained_listing_property_work SET status='failed', attempts=3, locked_by=NULL, locked_at=NULL,
  next_attempt_at=now()-interval '30 days', last_error='canonical_request_failed'
 WHERE source_observation_id='00000000-0000-0000-0000-00000000000a';
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.claim_retained_listing_properties('readmit-contract-2', 20)
            WHERE source_observation_id='00000000-0000-0000-0000-00000000000a')
     OR (SELECT status FROM public.retained_listing_property_work WHERE source_observation_id='00000000-0000-0000-0000-00000000000a') <> 'failed' THEN
    RAISE EXCEPTION 'a twice-exhausted row was re-admitted';
  END IF;
END $$;

-- A paused job re-admits nothing.
UPDATE cron.job SET active=false;
UPDATE public.retained_listing_property_work SET readmitted_at=NULL WHERE source_observation_id='00000000-0000-0000-0000-00000000000e';
DO $$ BEGIN
  PERFORM public.claim_retained_listing_properties('readmit-contract-3', 20);
  IF (SELECT status FROM public.retained_listing_property_work WHERE source_observation_id='00000000-0000-0000-0000-00000000000e') <> 'failed' THEN
    RAISE EXCEPTION 'paused job re-admitted work';
  END IF;
END $$;
SELECT 'retained listing exhausted-work re-admission contract passed' AS result;
