-- private_row_policy_copy_hash_live_guard_v1: a policy copy row can only record the hash of the policies live at that moment.
--
-- WHY. private-row-exposure-watch failed every hour from 2026-12-02 11:41Z to 2026-12-03 17:41Z on
-- "listing_work_plan_read(uuid) policy copy of vehicle_images". #3942 (20261125233000) typed in the vehicle_images
-- SELECT/ALL hash it read on 2026-11-25 (3af9ebbc...); 20261126034500 moved the live hash (d00a311f...) before #3942
-- merged on 2026-12-02, so the row was stale the moment it landed (re-read and re-recorded by 20261203141900, #4407).
-- A copy row is a claim "this reader was checked against these policies"; a hash that is not live when written is a
-- claim nobody checked.
--
-- WHAT. BEFORE INSERT OR UPDATE trigger on public.private_row_policy_copies. For an active row that is new, re-activated,
-- or whose relation, policy_filter or recorded_hash changes, it computes private_row_policy_hash(relation, policy_filter)
-- and refuses (SQLSTATE 23514, check_violation) when
--   * the filter selects no policy (live hash NULL), or
--   * recorded_hash differs from the live hash.
-- A migration registers or re-records a copy by writing the live hash after re-reading the body
-- (SELECT h.policy_hash FROM private_row_policy_hash(...) h), guarded on what it re-read, as 20261126034500 and
-- 20261203141900 do. Edits to note or owner_lane, and deactivation, are not checked. Existing rows are not touched.
-- A filter the table's CHECKs refuse is left to those CHECKs (same SQLSTATE).
-- TEST. supabase/sql/test_private_row_reader_policy_copy_hash_guard.sql (a stale insert and a stale re-record are refused).
-- REVERT. DROP TRIGGER private_row_policy_copy_hash_live ON public.private_row_policy_copies;
--         DROP FUNCTION public.private_row_policy_copy_hash_live();
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.private_row_policy_copy_hash_live()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE live text; n int;
BEGIN
  IF NOT NEW.active THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND OLD.active
     AND NEW.relation IS NOT DISTINCT FROM OLD.relation
     AND NEW.policy_filter IS NOT DISTINCT FROM OLD.policy_filter
     AND NEW.recorded_hash IS NOT DISTINCT FROM OLD.recorded_hash THEN
    RETURN NEW;
  END IF;
  -- shapes the table's CHECKs refuse never reach the hash (the hash would EXECUTE the filter)
  IF NEW.relation IS NULL OR NEW.relation !~ '^[a-z_][a-z0-9_]*$'
     OR NEW.policy_filter IS NULL OR NEW.policy_filter = '' OR position(';' IN NEW.policy_filter) > 0 THEN
    RETURN NEW;
  END IF;
  BEGIN
    SELECT h.policy_hash, h.policies INTO live, n FROM public.private_row_policy_hash(NEW.relation, NEW.policy_filter) h;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'private_row_policy_copies: policy_filter % on % does not evaluate (%)', NEW.policy_filter, NEW.relation, SQLERRM
      USING ERRCODE = 'check_violation';
  END;
  IF live IS NULL THEN
    RAISE EXCEPTION 'private_row_policy_copies: % copy of %: policy_filter % selects no live policy', NEW.reader, NEW.relation, NEW.policy_filter
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.recorded_hash IS DISTINCT FROM live THEN
    RAISE EXCEPTION 'private_row_policy_copies: % copy of % records %, but the live hash is % (% policies); re-read the reader against the live policies, then record the live hash',
      NEW.reader, NEW.relation, NEW.recorded_hash, live, n
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.private_row_policy_copy_hash_live() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS private_row_policy_copy_hash_live ON public.private_row_policy_copies;
CREATE TRIGGER private_row_policy_copy_hash_live
  BEFORE INSERT OR UPDATE ON public.private_row_policy_copies
  FOR EACH ROW EXECUTE FUNCTION public.private_row_policy_copy_hash_live();

COMMENT ON FUNCTION public.private_row_policy_copy_hash_live() IS
  'private_row_policy_copy_hash_live_guard_v1: refuses a policy copy row whose recorded_hash is not the live private_row_policy_hash (migration 20261203184500).';

COMMIT;
