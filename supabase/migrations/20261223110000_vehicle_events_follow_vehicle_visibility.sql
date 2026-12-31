-- vehicle_events: an event is readable when its car is.
--
-- The table's one read policy was USING (true), so the public key returned the sales, bids, prices and listing links of
-- private and deleted cars whose vehicles row it could not see. Two owner-run views and three owner-run functions
-- served the same rows past any policy. Measured 2026-12-22: in a sample of 4,371 events, 144 sat on private cars, 108
-- on deleted cars and 11 on a vehicle_id with no vehicles row; on 122 private cars the public key read
-- vehicle_event_summary for 93 and vehicle_event_comp_exclusions for 31.
--
-- What changes:
--   * vehicle_events_public_read: USING (true) becomes "the caller can read the car". It inherits the policies on
--     vehicles, so a public car (merged or not) stays readable, a tied user keeps their own private cars, and an event
--     whose vehicle_id has no vehicles row is service-only. vehicle_events_service_write is unchanged.
--   * vehicle_event_summary becomes security_invoker, so it follows that policy.
--   * vehicle_event_comp_exclusions stays owner-run: record_quarantine has no read policy, so run as the caller it would
--     drop the quarantined rows and a disqualified sale would read as trusted. Its live body is wrapped in the same
--     visibility test for anon and authenticated; other roles read it whole.
--   * vehicle_sold_event_source(uuid, numeric) runs as its caller. Its one caller, vehicle_profile_read, already does.
--   * get_high_bid_signals(...) stays owner-run (it reads record_quarantine) and gains is_public beside deleted_at.
--   * get_unextracted_comment_events(integer) is the comment worker's queue: service_role only. Its one caller,
--     supabase/functions/backfill-comments, uses the service key.
--   * private_row_probes gets the table and both views, so private-row-exposure-watch (hourly) fails if one reopens.
-- Consumers checked 2026-12-22: 58 web and iOS reads go through PostgREST as the caller and none needs a hidden car's
--   event; no edge function reads the table with the public key; no policy on another table names vehicle_events, and no
--   policy on vehicles does, so the lookup cannot recurse.
-- Cost, up to 4,000 public Porsche 911s, warm: anon 80 -> 94 ms, a signed-in stranger 194 -> 202 ms.
-- Tables touched: vehicle_events (policy only) and private_row_probes (three rows). No event row changes.
-- Not covered: sale_price_basis_v1_comps serves event id, platform, date and price with no vehicle_id.
-- Contract: supabase/sql/test_vehicle_events_follow_vehicle_visibility.sql

-- Refuses before any DDL when a live body is not the one this was written for.
DO $g$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.get_high_bid_signals(text,text,integer,integer,integer)'::regprocedure);
  IF def !~ 'v\.is_public' AND regexp_count(def, 'v\.deleted_at is null') <> 1 THEN
    RAISE EXCEPTION 'get_high_bid_signals changed; review its live body';
  END IF;
  IF (SELECT array_agg(a.attname::text ORDER BY a.attnum) FROM pg_attribute a
       WHERE a.attrelid = 'public.vehicle_event_comp_exclusions'::regclass AND a.attnum > 0)
     IS DISTINCT FROM ARRAY['event_id', 'vehicle_id', 'reason'] THEN
    RAISE EXCEPTION 'vehicle_event_comp_exclusions changed its columns; review its live body';
  END IF;
  IF (SELECT array_agg(p.polname::text ORDER BY p.polname) FROM pg_policy p
       WHERE p.polrelid = 'public.vehicle_events'::regclass AND p.polcmd IN ('r', '*'))
     IS DISTINCT FROM ARRAY['vehicle_events_public_read', 'vehicle_events_service_write'] THEN
    RAISE EXCEPTION 'vehicle_events has other read policies than the two expected; review them';
  END IF;
END $g$;

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $v$
DECLARE def text := rtrim(btrim(pg_get_viewdef('public.vehicle_event_comp_exclusions'::regclass), E' \n'), ';');
BEGIN
  IF def ~ 'vehicle_viewer_tied' THEN RETURN; END IF;
  EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_event_comp_exclusions AS SELECT s.event_id, s.vehicle_id, s.reason FROM ('
    || def || $q$) s
     WHERE current_user NOT IN ('anon', 'authenticated')
        OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = s.vehicle_id
                      AND public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id))
        OR public.vehicle_viewer_tied(s.vehicle_id)$q$;
END $v$;
COMMENT ON VIEW public.vehicle_event_comp_exclusions IS
  'Events that may not serve as a comparable sale, one row per event and reason. Runs as its owner because record_quarantine is not readable by callers; anon and authenticated get rows only for cars they can read.';

ALTER VIEW public.vehicle_event_summary SET (security_invoker = true);

DO $f$
DECLARE def text := pg_get_functiondef('public.get_high_bid_signals(text,text,integer,integer,integer)'::regprocedure);
BEGIN
  IF def ~ 'v\.is_public' THEN RETURN; END IF;
  EXECUTE replace(def, 'v.deleted_at is null', 'v.is_public and v.deleted_at is null');
END $f$;

ALTER FUNCTION public.vehicle_sold_event_source(uuid, numeric) SECURITY INVOKER;

REVOKE ALL ON FUNCTION public.get_unextracted_comment_events(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_unextracted_comment_events(integer) TO service_role;

DO $w$ BEGIN
  IF to_regclass('public.private_row_probes') IS NOT NULL THEN
    INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter)
    SELECT r.rank, r.relation, r.row_key, 'vehicle', 'vehicle_id', 'profile-backfill',
           'rows of private cars, or of deleted cars with no keeper: none readable outside their insiders; merged public cars stay readable, as on vehicles (20261223110000)',
           'NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)'
      FROM (VALUES (40, 'vehicle_events', 'id'), (41, 'vehicle_event_summary', 'vehicle_id'),
                   (42, 'vehicle_event_comp_exclusions', 'event_id')) r(rank, relation, row_key)
    ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;
  END IF;
END $w$;

-- Last, so the table's exclusive lock is held only until COMMIT.
ALTER POLICY vehicle_events_public_read ON public.vehicle_events
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_events.vehicle_id));
COMMENT ON POLICY vehicle_events_public_read ON public.vehicle_events IS
  'An event is readable when its car is: the lookup runs under the policies on vehicles.';

COMMIT;
