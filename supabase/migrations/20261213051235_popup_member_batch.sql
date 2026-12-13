-- Fetch the popup's public cohort in one primary-key array scan. The two
-- membership branches already form a UNION of unique vehicle IDs. The former
-- join visited the primary key once per member and could time out before
-- the 48-member price pass. No change to eligibility, RLS or price rules.
-- Revert by restoring the function body of 20261202163000_popup_scores_from_gated_feed.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '2s';

DO $guard$
DECLARE
  target regprocedure := 'public.popup_vehicle_intel(uuid)'::regprocedure;
  before_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target AND NOT prosecdef);
  expected text := '9948da1e6e7c1710554ccf6403480293';
  old_join text := $old$    FROM members m JOIN public.vehicles v ON v.id = m.vehicle_id
    WHERE v.id <> $old$;
  new_join text := $new$    FROM public.vehicles v
    WHERE v.id = ANY (ARRAY(SELECT m.vehicle_id FROM members m))
      AND v.id <> $new$;
BEGIN
  IF before_hash = expected THEN RETURN; END IF;
  IF before_hash IS DISTINCT FROM '78695dd47f48fe2c88a7378b3d2ab016' THEN
    RAISE EXCEPTION 'popup_vehicle_intel(uuid) changed. Inspect the membership rule first.';
  END IF;
  EXECUTE replace(pg_get_functiondef(target), old_join, new_join);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected popup membership patch';
  END IF;
END
$guard$;
COMMIT;
