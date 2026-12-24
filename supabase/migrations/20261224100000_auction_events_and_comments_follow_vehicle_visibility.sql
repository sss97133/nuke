-- auction_events, comment_discoveries, user_comments and vehicle_comments were readable by anyone for every car: their read
-- policies were USING (true). Live, 2026-12-23, first 3,000 rows of each: auction_events has 151 rows of cars that are not
-- public and 15 of deleted ones, comment_discoveries 19 and 2, user_comments 1 of 33, vehicle_comments 1 of 26.
--
-- What changes
--   1. A row is readable when its car is. The lookup runs under the policies on vehicles, so a visitor reads public cars
--      (merged ones included), a tied user also reads their own private cars, and service_role reads everything.
--   2. user_comments and vehicle_comments: an author always reads their own rows. The web inserts a vehicle comment and
--      reads its id back, and INSERT ... RETURNING needs the read policy to pass.
--   3. auction_events: a row whose car has no row in vehicles stays readable when the same lot (source and URL) also sits on
--      a public car, through auction_event_shares_public_lot. Every comment reader keeps a comment only when its lot row is
--      readable, and in two 2% samples 40 and 27 public cars have their thread keyed to such a leftover row.
--      Every other row without a car becomes service-only.
--   4. get_vehicle_engagement and card_cabinets run as their owner, so no policy reaches them. The first returned the
--      comments of any car whose id was given; it now tests the car, and an author still gets their own. The second listed
--      the ids of private cars with an open lot (3,483 ids, 3,431 public); it now lists public ones. The rest of each is
--      the live body, md5-guarded.
--   5. private_row_probes gets the four tables, so private-row-exposure-watch (hourly) fails if one reopens.
--
-- Tables touched: the four (policies only) and private_row_probes (four rows). No row is written, moved or deleted.
-- Contract: supabase/sql/test_auction_events_and_comments_follow_vehicle_visibility.sql
DO $g$
DECLARE bad text;
BEGIN
  SELECT string_agg(w.t || '.' || w.p, ', ') INTO bad FROM (VALUES
      ('comment_discoveries', 'comment_discovery_select'),
      ('user_comments', 'Anyone can view user comments'),
      ('vehicle_comments', 'Users can view vehicle comments'),
      ('auction_events', 'allow_anon_read_auction_events'),
      ('auction_events', 'allow_authenticated_read_auction_events')) w(t, p)
   WHERE NOT EXISTS (SELECT 1 FROM pg_policies x WHERE x.schemaname = 'public' AND x.tablename = w.t AND x.policyname = w.p
                        AND x.cmd = 'SELECT' AND x.permissive = 'PERMISSIVE' AND (x.qual = 'true' OR x.qual LIKE '%FROM vehicles v%'));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'read policy is not the one this migration was written for: %', bad; END IF;
  SELECT string_agg(x.tablename || '.' || x.policyname, ', ') INTO bad FROM pg_policies x
   WHERE x.schemaname = 'public' AND x.tablename IN ('auction_events', 'comment_discoveries', 'user_comments', 'vehicle_comments')
     AND x.permissive = 'PERMISSIVE' AND x.cmd IN ('SELECT', 'ALL') AND x.roles <> '{service_role}'
     AND (x.tablename, x.policyname) NOT IN (VALUES
      ('comment_discoveries', 'comment_discovery_select'),
      ('user_comments', 'Anyone can view user comments'),
      ('vehicle_comments', 'Users can view vehicle comments'),
      ('auction_events', 'allow_anon_read_auction_events'),
      ('auction_events', 'allow_authenticated_read_auction_events'))
     AND x.qual IS DISTINCT FROM '(auth.role() = ''service_role''::text)';
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'another read policy would keep rows open: %', bad; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.get_vehicle_engagement(uuid)')
                    AND md5(p.prosrc) IN ('12545802c1ef122006de3b4a1800cca5', 'e8e144b32e5e72aa858b8fa2ba6173ab')) THEN
    RAISE EXCEPTION 'get_vehicle_engagement is not the body this migration was built on';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.card_cabinets(integer,uuid[])')
                    AND md5(p.prosrc) IN ('261121a95c21c83b6d65ba73ef9e459d', 'dc3b5e9c47da832dd94d15ceb92edf2d')) THEN
    RAISE EXCEPTION 'card_cabinets is not the body this migration was built on';
  END IF;
END $g$;

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

-- Runs as its owner because the policy on auction_events cannot read auction_events. It takes the lot row's id and
-- answers only what the policy itself would show.
CREATE OR REPLACE FUNCTION public.auction_event_shares_public_lot(p_event_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $fn$
DECLARE v_car uuid; v_source text; v_lot text;
BEGIN
  SELECT e.vehicle_id, e.source, rtrim(e.source_url, '/') INTO v_car, v_source, v_lot FROM public.auction_events e WHERE e.id = p_event_id;
  -- a car that exists answers for itself: a private car's lot row stops here
  IF v_lot IS NULL OR EXISTS (SELECT 1 FROM public.vehicles g WHERE g.id = v_car) THEN RETURN false; END IF;
  RETURN EXISTS (
    SELECT 1
      FROM public.auction_events o
      JOIN public.vehicles v ON v.id = o.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
     WHERE o.source = v_source AND o.source_url = ANY (ARRAY[v_lot, v_lot || '/']) AND o.id <> p_event_id);
END $fn$;
COMMENT ON FUNCTION public.auction_event_shares_public_lot(uuid) IS
  'True when a lot row''s own car has no row in vehicles and the same lot (source and URL) also sits on a public car. Read by the auction_events policies.';
REVOKE ALL ON FUNCTION public.auction_event_shares_public_lot(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.auction_event_shares_public_lot(uuid) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_vehicle_engagement(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $fn$
DECLARE v_uid uuid := auth.uid(); v_follows int; v_amf boolean; v_comments int; v_contribs int; v_recent jsonb; v_readable boolean;
BEGIN
  -- This function runs as its owner, so it tests the car itself: public and not deleted, or a tied caller. On any
  -- other car the caller gets their own comments and nobody else's.
  v_readable := coalesce((SELECT v.is_public = true AND v.deleted_at IS NULL FROM vehicles v WHERE v.id = p_vehicle_id), false)
                OR coalesce(vehicle_viewer_tied(p_vehicle_id), false);
  SELECT count(*) INTO v_follows FROM user_interactions
   WHERE interaction_type='follow' AND target_type='vehicle' AND target_id=p_vehicle_id::text;
  SELECT EXISTS(SELECT 1 FROM user_interactions WHERE user_id=v_uid AND interaction_type='follow'
                  AND target_type='vehicle' AND target_id=p_vehicle_id::text) INTO v_amf;
  SELECT count(*) INTO v_comments FROM user_comments WHERE vehicle_id=p_vehicle_id AND (v_readable OR user_id = v_uid);
  -- Only LIVE contributions — exclude superseded (corrected/withdrawn) testimony.
  SELECT count(*) INTO v_contribs FROM vehicle_observations
   WHERE vehicle_id=p_vehicle_id AND structured_data->>'authored'='user_interaction'
     AND kind IN ('media','condition','specification','sighting')
     AND is_superseded IS NOT TRUE;
  SELECT coalesce(jsonb_agg(r ORDER BY (r->>'at') DESC), '[]'::jsonb) INTO v_recent FROM (
    SELECT jsonb_build_object('id', u.id, 'text', u.comment_text, 'at', u.created_at,
             'author', coalesce(p.username, p.full_name, 'someone'),
             'is_me', (u.user_id = v_uid), 'editable', (u.user_id = v_uid)) AS r
    FROM user_comments u LEFT JOIN profiles p ON p.id = u.user_id
    WHERE u.vehicle_id = p_vehicle_id AND (v_readable OR u.user_id = v_uid) ORDER BY u.created_at DESC LIMIT 30
  ) s;
  RETURN jsonb_build_object('following_count', coalesce(v_follows,0), 'is_following', coalesce(v_amf,false),
    'comment_count', coalesce(v_comments,0), 'contribution_count', coalesce(v_contribs,0), 'recent_comments', v_recent);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET statement_timeout TO '15s' AS $fn$
  WITH shelf AS MATERIALIZED (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
      FROM public.vehicle_card_cohort c
     ORDER BY c.vehicle_id, c.as_of DESC
  ), live AS (
    -- The lots the caller's live board holds, else every open lot on record (auction_events closing in the next 30
    -- days; idx_auction_events_end_date, ~0.2 s, where market_pulse_live takes ~2 s).
    -- Both arms keep public cars only: this function runs as its owner and hands the ids out.
    SELECT v.id AS vehicle_id FROM public.vehicles v WHERE v.id = ANY (p_live_ids) AND v.is_public = true AND v.deleted_at IS NULL
    UNION
    SELECT e.vehicle_id
      FROM public.auction_events e
      JOIN public.vehicles v ON v.id = e.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
     WHERE p_live_ids IS NULL AND e.duplicate_of IS NULL AND e.vehicle_id IS NOT NULL
       AND e.auction_end_date > now() AND e.auction_end_date < now() + interval '30 days'
  ), asks AS (
    SELECT DISTINCT f.vehicle_id
      FROM public.classified_asks_live f
     WHERE f.seen_at >= now() - make_interval(hours => least(greatest(coalesce(p_hours, 720), 1), 2160))
       AND f.live_until > now()
  ), board AS (
    SELECT coalesce(s.cabinet, 0)::smallint AS cabinet, 'live' AS kind, l.vehicle_id FROM live l LEFT JOIN shelf s USING (vehicle_id)
    UNION ALL
    SELECT coalesce(s.cabinet, 0)::smallint, 'ask', a.vehicle_id FROM asks a LEFT JOIN shelf s USING (vehicle_id)
  ), cabinets AS (
    (SELECT DISTINCT ON (t.cabinet) t.cabinet, t.cabinet_label, t.tier_key FROM public.card_dress_tiers t ORDER BY t.cabinet, t.min_points DESC)
    UNION ALL
    SELECT 0::smallint, 'Not shelved yet', NULL
  )
  SELECT c.cabinet, c.cabinet_label, c.tier_key,
         count(*) FILTER (WHERE b.kind = 'live')::integer AS live,
         count(*) FILTER (WHERE b.kind = 'ask')::integer AS asks,
         coalesce(array_agg(b.vehicle_id) FILTER (WHERE b.kind = 'live'), '{}') AS live_ids
    FROM cabinets c
    LEFT JOIN board b ON b.cabinet = c.cabinet
   GROUP BY c.cabinet, c.cabinet_label, c.tier_key
   ORDER BY CASE WHEN c.cabinet = 0 THEN 9 ELSE c.cabinet END
$fn$;

-- left out of the sample: merged public cars (readable by design) and rows whose car is gone (some stay readable, see 3)
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter)
SELECT p.*, 'EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND (m.is_public AND m.merged_into_vehicle_id IS NOT NULL) IS NOT TRUE)'
  FROM (VALUES
  (48, 'auction_events', 'id', 'vehicle', 'vehicle_id', 'profile-backfill', 'an auction lot is readable only when its car is; a gone car''s row stays readable when a public car holds the same lot'),
  (49, 'comment_discoveries', 'id', 'vehicle', 'vehicle_id', 'profile-backfill', 'what was read out of a car''s comments is readable only when the car is'),
  (50, 'user_comments', 'id', 'vehicle', 'vehicle_id', 'profile-backfill', 'a comment is readable when its car is, or by its author'),
  (51, 'vehicle_comments', 'id', 'vehicle', 'vehicle_id', 'profile-backfill', 'a comment is readable when its car is, or by its author')) p
ON CONFLICT (relation, subject_kind, subject_column, reader) DO UPDATE SET active = true;

-- last, so these locks are held only until the commit
ALTER POLICY comment_discovery_select ON public.comment_discoveries
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = comment_discoveries.vehicle_id));
ALTER POLICY "Anyone can view user comments" ON public.user_comments
  USING ((SELECT auth.uid()) = user_id
    OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = user_comments.vehicle_id));
ALTER POLICY "Users can view vehicle comments" ON public.vehicle_comments
  USING ((SELECT auth.uid()) = user_id
    OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_comments.vehicle_id));
ALTER POLICY allow_anon_read_auction_events ON public.auction_events
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = auction_events.vehicle_id)
    OR public.auction_event_shares_public_lot(id));
ALTER POLICY allow_authenticated_read_auction_events ON public.auction_events
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = auction_events.vehicle_id)
    OR public.auction_event_shares_public_lot(id));
COMMIT;
