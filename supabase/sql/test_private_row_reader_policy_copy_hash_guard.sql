-- Disposable PG17: 20261203184500 refuses a private_row_policy_copies row whose recorded_hash is not the live policy hash.
-- Builds on the reader probe contract (its fixture and both watch migrations) and 20261125204500. Synthetic rows only.
-- Which assertion fails if the trigger is removed: "stale insert refused" (the 2026-12-02 #3942 case) and
-- "stale re-record refused".
\set ON_ERROR_STOP on
\ir test_private_row_reader_probes.sql
RESET ROLE;
CREATE TABLE public.work_sessions (id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE);
ALTER TABLE public.work_sessions ENABLE ROW LEVEL SECURITY;
CREATE POLICY work_sessions_author ON public.work_sessions FOR SELECT TO authenticated USING (user_id = auth.uid());
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicle_images_shown ON public.vehicle_images FOR SELECT USING (vehicle_id IS NOT NULL);

\ir ../migrations/20261125204500_private_row_policy_copy_drift.sql
RESET lock_timeout; RESET statement_timeout;
-- the 204500 seed rows carry production hashes, stale in this fixture; the guard must not touch rows already there
\ir ../migrations/20261203184500_private_row_policy_copy_hash_live_guard.sql
\ir ../migrations/20261203184500_private_row_policy_copy_hash_live_guard.sql
RESET lock_timeout; RESET statement_timeout;

CREATE FUNCTION pg_temp.refused(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN NULL; EXCEPTION WHEN check_violation THEN RETURN SQLERRM; END $$;

DO $$
DECLARE live text; stale text := md5('policies as read last week'); msg text; n int;
        f text := 'p.cmd IN (''SELECT'', ''ALL'')';
BEGIN
  SELECT h.policy_hash INTO live FROM public.private_row_policy_hash('vehicle_images', f) h;
  IF live IS NULL THEN RAISE EXCEPTION 'fixture: vehicle_images has no read policy'; END IF;
  IF (SELECT count(*) FROM pg_trigger WHERE tgname = 'private_row_policy_copy_hash_live' AND NOT tgisinternal) <> 1 THEN
    RAISE EXCEPTION 'trigger installed % times', (SELECT count(*) FROM pg_trigger WHERE tgname = 'private_row_policy_copy_hash_live'); END IF;

  -- stale insert refused (a hash typed in from an earlier read, as #3942 did)
  msg := pg_temp.refused(format($q$INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
                                   VALUES ('listing_work_plan_read(uuid)', 'vehicle_images', %L, %L, 'test', 'stale copy')$q$, f, stale));
  IF msg IS NULL OR position(live IN msg) = 0 THEN RAISE EXCEPTION 'FAIL: stale insert refused (got %)', msg; END IF;
  RAISE NOTICE 'PASS: stale insert refused: %', msg;
  IF EXISTS (SELECT 1 FROM public.private_row_policy_copies WHERE reader = 'listing_work_plan_read(uuid)') THEN
    RAISE EXCEPTION 'FAIL: refused row landed'; END IF;

  -- the live hash is accepted
  INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
  VALUES ('listing_work_plan_read(uuid)', 'vehicle_images', f, live, 'test', 'live copy');
  RAISE NOTICE 'PASS: live insert accepted';

  -- note-only edits pass, also on a seed row whose hash is stale here
  UPDATE public.private_row_policy_copies SET note = note || ' | edited' WHERE relation = 'field_evidence';
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n <> 1 THEN RAISE EXCEPTION 'FAIL: note edit on an existing row (% rows)', n; END IF;
  RAISE NOTICE 'PASS: note edit on an existing stale row accepted';

  -- stale re-record refused
  msg := pg_temp.refused(format($q$UPDATE public.private_row_policy_copies SET recorded_hash = %L
                                   WHERE reader = 'listing_work_plan_read(uuid)'$q$, stale));
  IF msg IS NULL THEN RAISE EXCEPTION 'FAIL: stale re-record refused'; END IF;
  RAISE NOTICE 'PASS: stale re-record refused';

  -- a policy change, then a re-record with the new live hash (the sanctioned path) is accepted; the old hash is refused
  CREATE POLICY vehicle_images_new ON public.vehicle_images FOR SELECT TO anon USING (true);
  msg := pg_temp.refused(format($q$UPDATE public.private_row_policy_copies SET recorded_hash = %L, note = note || ' | again'
                                   WHERE reader = 'listing_work_plan_read(uuid)'$q$, live));
  IF msg IS NOT NULL THEN RAISE EXCEPTION 'FAIL: unchanged hash with a note edit refused: %', msg; END IF;
  UPDATE public.private_row_policy_copies c SET recorded_hash = h.policy_hash
    FROM public.private_row_policy_hash('vehicle_images', f) h WHERE c.reader = 'listing_work_plan_read(uuid)';
  IF (SELECT recorded_hash FROM public.private_row_policy_copies WHERE reader = 'listing_work_plan_read(uuid)') = live THEN
    RAISE EXCEPTION 'FAIL: live re-record did not move the hash'; END IF;
  RAISE NOTICE 'PASS: re-record with the new live hash accepted';
  msg := pg_temp.refused(format($q$INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
                                   VALUES ('intake_live_state(integer,integer)', 'vehicle_images', 'p.policyname = ''vehicle_images_shown''', %L, 'test', 'old')$q$,
                                 (SELECT h.policy_hash FROM public.private_row_policy_hash('vehicle_images', 'p.policyname = ''vehicle_images_new''') h)));
  IF msg IS NULL THEN RAISE EXCEPTION 'FAIL: another policy''s hash accepted'; END IF;
  RAISE NOTICE 'PASS: another policy''s hash refused';
  DROP POLICY vehicle_images_new ON public.vehicle_images;

  -- a filter that selects no policy is refused
  msg := pg_temp.refused(format($q$INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
                                   VALUES ('x()', 'vehicle_images', 'p.policyname = ''no_such_policy''', %L, 'test', 'empty filter')$q$, md5('')));
  IF msg IS NULL THEN RAISE EXCEPTION 'FAIL: empty filter accepted'; END IF;
  RAISE NOTICE 'PASS: filter selecting no policy refused';

  -- deactivating a stale row passes; re-activating it is checked
  UPDATE public.private_row_policy_copies SET active = false WHERE relation = 'field_evidence';
  msg := pg_temp.refused($q$UPDATE public.private_row_policy_copies SET active = true WHERE relation = 'field_evidence'$q$);
  IF msg IS NULL THEN RAISE EXCEPTION 'FAIL: re-activating a stale row accepted'; END IF;
  RAISE NOTICE 'PASS: deactivate passes, re-activating a stale row refused';

  -- the table CHECKs still answer for bad shapes (same SQLSTATE)
  msg := pg_temp.refused($q$INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
                            VALUES ('x()', 'vehicle_images', 'true; select 1', md5('x'), 'test', 'injected filter')$q$);
  IF msg IS NULL THEN RAISE EXCEPTION 'FAIL: injected filter accepted'; END IF;
  RAISE NOTICE 'PASS: injected filter refused';
END $$;
