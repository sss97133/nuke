-- The ways into an account: what is connected, what it has given so far, and the one question to ask next.
--
--   account_paths                      rule rows, one per way: its name, its question, what it fills, what it counts, and why
--                                      nobody can take it yet when it is closed. Order and words change here, not in an app.
--   my_account_paths()                 reader, signed in. A state per open way, worked out from the rows the account already has
--                                      (v_user_connections, its own cars, user_image_counts). Nobody types in a state.
--   account_own_cars(uuid)             which cars are an account's own, by the Garage's rule. The reader lists them; file_my_photos
--                                      takes a photo onto any of them (it knew only a car's user_id and owner_id, and refused 2 of
--                                      the 5 cars the Garage showed as owned on 2026-12-30).
--   account_path_passes                "not me": one row per account and way, its own only. A row that arrives beats it.
--   pass_account_path(text, boolean)   the only writer of account_path_passes; answers with the new list, so an answer brings
--                                      the next question.
--
-- On 2026-12-30, 12 of the 13 accounts that signed in within 60 days had none of the ways on.
-- Contract: supabase/sql/test_account_paths.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
BEGIN
  IF md5(pg_get_functiondef(to_regprocedure('public.file_my_photos(uuid,uuid[])'))) NOT IN ('edebadb9c64eb3b5eb20cd1af16ad246', 'fec57fa988f6833e84522e262f834d58') THEN
    RAISE EXCEPTION 'file_my_photos is not the version this migration changes: rebuild on the live one';
  END IF;
END
$guard$;

CREATE TABLE IF NOT EXISTS public.account_paths (
  path text PRIMARY KEY CHECK (path ~ '^[a-z_]{3,30}$'),
  name text NOT NULL,
  asks text NOT NULL,
  asks_again text,
  gives text NOT NULL,
  counts text,
  needs text REFERENCES public.account_paths (path),
  is_open boolean NOT NULL,
  closed_because text,
  sort smallint NOT NULL UNIQUE,
  CHECK (is_open OR closed_because IS NOT NULL)
);
COMMENT ON TABLE public.account_paths IS
  'One row per way an account gets filled. name: what a page calls it. asks: the question while nothing is there. asks_again: the question when what was there ran out. gives: what it fills; {houses} in it becomes the houses whose names are stored. counts: the unit of its number, null when it has none. needs: the way that has to be on before this one is asked. A closed way is never asked, and shown only to an account that has something there; closed_because says what it waits for. sort: the order of asking. Read through my_account_paths().';
ALTER TABLE public.account_paths ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.account_paths FROM PUBLIC, anon, authenticated;

INSERT INTO public.account_paths (path, name, asks, asks_again, gives, counts, needs, is_open, closed_because, sort) VALUES
  ('car', 'Cars', 'Which car is yours?', NULL, 'Its own page: record, photos and what cars like it sell for', 'cars', NULL, true, NULL, 10),
  ('auction_name', 'Auction name', 'Which auction name is yours?', NULL, 'The lots you listed and won, your bids and your comments at {houses}', 'lots', NULL, true, NULL, 20),
  ('photos', 'Photos', 'Which photos show your cars?', NULL, 'Each photo on its car, on the day it was taken', 'photos', 'car', true, NULL, 30),
  ('assistant', 'Assistant', 'Do you use Claude or ChatGPT?', 'Your assistant''s access ran out. Connect it again?', 'It reads your cars and files what you tell it', NULL, NULL, true, NULL, 40),
  ('shop', 'Shop', 'Which shop do you work for?', NULL, 'Its jobs, and your part in them', NULL, NULL, false,
   'A request to join is answered by the shop''s owner, and 2 of 5,774 organizations had one on Nuke on 2026-12-30.', 50),
  ('ai_plan', 'AI plan', 'Which AI plan should read your photos?', NULL, 'Your photos read on a plan you already pay for', NULL, 'photos', false,
   'Nuke has not applied to OpenAI to let people sign in with their ChatGPT plan, and Anthropic lets no other app use a Claude plan (both read 2026-12-30).', 60),
  ('mail', 'Mail', 'Where do your receipts arrive?', NULL, 'Each receipt on the car it was for', NULL, NULL, false,
   'gmail-books-poller reads one mailbox, not one per account, and Google reviews an app before it may read other people''s mail.', 70),
  ('books', 'Books', 'Do you keep your books in QuickBooks?', NULL, 'What each job cost and earned', NULL, NULL, false,
   'quickbooks-connect holds one company, on parent_company, not one per account.', 80)
ON CONFLICT (path) DO UPDATE SET name = EXCLUDED.name, asks = EXCLUDED.asks, asks_again = EXCLUDED.asks_again, gives = EXCLUDED.gives, counts = EXCLUDED.counts,
  needs = EXCLUDED.needs, is_open = EXCLUDED.is_open, closed_because = EXCLUDED.closed_because, sort = EXCLUDED.sort;

CREATE TABLE IF NOT EXISTS public.account_path_passes (
  user_id uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  path text NOT NULL REFERENCES public.account_paths (path),
  is_passed boolean NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, path)
);
COMMENT ON TABLE public.account_path_passes IS
  'An account said "not me" to a way in, or took that back (is_passed false). It only stops the question; anything that arrives by that way still counts. Written by pass_account_path().';
ALTER TABLE public.account_path_passes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.account_path_passes FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.account_own_cars(p_user uuid)
 RETURNS TABLE (vehicle_id uuid, since timestamptz)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH tie AS (
    SELECT p.vehicle_id, CASE WHEN p.role IN ('owner', 'co_owner') THEN 1 ELSE 2 END AS rank, coalesce(p.granted_at, p.created_at) AS at
      FROM public.vehicle_user_permissions p
     WHERE p.user_id = p_user AND p.revoked_at IS NULL AND coalesce(p.is_active, true) AND p.role IN ('owner', 'co_owner', 'previously_owned', 'consigned')
    UNION ALL
    SELECT o.vehicle_id, 1, coalesce(o.approved_at, o.created_at) AT TIME ZONE 'UTC' FROM public.ownership_verifications o
     WHERE o.user_id = p_user AND o.status = 'approved'
    UNION ALL SELECT w.vehicle_id, 1, w.created_at FROM public.vehicle_ownerships w WHERE w.owner_profile_id = p_user AND w.is_current
    UNION ALL SELECT d.vehicle_id, 2, NULL FROM public.discovered_vehicles d WHERE d.user_id = p_user AND d.is_active AND d.relationship_type = 'previously_owned'
    UNION ALL SELECT v.id, 3, v.created_at FROM public.vehicles v
     WHERE v.user_id = p_user AND v.profile_origin = 'owner_typed' AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL)
  SELECT v.id, min(t.at)
    FROM tie t
    JOIN public.vehicles t0 ON t0.id = t.vehicle_id
    LEFT JOIN public.vehicles t1 ON t1.id = t0.merged_into_vehicle_id
    LEFT JOIN public.vehicles t2 ON t2.id = t1.merged_into_vehicle_id
    JOIN public.vehicles v ON v.id = coalesce(t2.id, t1.id, t0.id) AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   GROUP BY v.id HAVING min(t.rank) <> 2
$function$;
COMMENT ON FUNCTION public.account_own_cars(uuid) IS
  'The cars that are an account''s own, one row per car, by the Garage''s rule (get_user_garage; test_account_paths.sql holds the two equal): a permission as owner, an approved title, a current ownership, or a car it typed in, unless a past or a selling role says otherwise. A merged record counts as the car it became. since: when the first of those began.';
REVOKE ALL ON FUNCTION public.account_own_cars(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.account_own_cars(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.my_account_paths()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '5s'
AS $function$
DECLARE
  v_me uuid := auth.uid();
  v_paths jsonb;
  v_houses text;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Sign in to see your account' USING ERRCODE = '42501';
  END IF;

  -- "One, Two and Three"
  SELECT regexp_replace(string_agg(h.name, ', ' ORDER BY h.name COLLATE "C"), ', ([^,]+)$', ' and \1') INTO v_houses
    FROM (SELECT DISTINCT coalesce(os.display_name, sp.platform) AS name FROM public.auction_source_identity_platforms sp
            LEFT JOIN public.observation_sources os ON os.slug = sp.platform) h;

  WITH link AS MATERIALIZED (
    -- its own connections under their way; an outside name counts here when it is one at an auction house
    SELECT CASE v.kind WHEN 'assistant' THEN 'assistant' WHEN 'organization' THEN 'shop' ELSE 'auction_name' END AS path,
           v.counterparty_id AS id, v.granted_at AS since, v.expires_at AS ends,
           CASE v.kind WHEN 'external_account' THEN substr(v.counterparty_name, length(v.scope) + 2) ELSE v.counterparty_name END AS name,
           CASE v.kind WHEN 'external_account' THEN coalesce(os.display_name, v.scope) WHEN 'organization' THEN v.scope END AS detail,
           CASE WHEN v.kind = 'assistant' THEN CASE WHEN v.health = 'dead' THEN 'ended' ELSE 'on' END
                WHEN v.kind = 'organization' THEN CASE v.status WHEN 'active' THEN 'on' WHEN 'pending' THEN 'waiting' ELSE 'left' END
                ELSE CASE v.status WHEN 'verified' THEN 'on' WHEN 'rejected' THEN 'refused' ELSE 'waiting' END END AS state
      FROM public.v_user_connections v
      LEFT JOIN public.observation_sources os ON v.kind = 'external_account' AND os.slug = v.scope
     WHERE v.kind IN ('assistant', 'organization')
        OR (v.kind = 'external_account' AND v.scope IN (SELECT sp.platform FROM public.auction_source_identity_platforms sp))),
  seen AS (SELECT max(a.last_seen_at) AS last_at FROM public.connected_assistants() a WHERE a.status = 'connected'),
  -- what stands under its names, each in every spelling, counted as the lookup counts it
  lots AS (SELECT l.listed + l.won AS n FROM public.auction_name_lots((
             SELECT array_agg(DISTINCT same.id) FROM link k
               JOIN public.external_identities e ON e.id = CASE WHEN k.id ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN k.id::uuid END
               JOIN public.external_identities same ON same.platform = e.platform AND lower(same.handle) = lower(e.handle)
              WHERE k.path = 'auction_name' AND k.state <> 'refused')) l),
  car AS (
    SELECT count(*) AS n, min(c.since) AS since, max(c.since) AS last_at,
           jsonb_agg(jsonb_build_object('id', c.vehicle_id, 'name', concat_ws(' ', v.year, v.make, v.model),
                                        'detail', CASE WHEN v.is_public THEN 'Public page' ELSE 'Private page' END, 'state', 'on', 'since', c.since)
                     ORDER BY c.k) FILTER (WHERE c.k <= 200) AS has
      FROM (SELECT o.*, row_number() OVER (ORDER BY o.since DESC NULLS LAST, o.vehicle_id) AS k FROM public.account_own_cars(v_me) o) c
      JOIN public.vehicles v ON v.id = c.vehicle_id),
  title AS (SELECT min(o.created_at) AT TIME ZONE 'UTC' AS since FROM public.ownership_verifications o
             WHERE o.user_id = v_me AND o.status IN ('pending', 'documents_uploaded', 'ai_processing', 'human_review')),
  photo AS (
    SELECT coalesce((SELECT sum(c.n_all) FROM public.user_image_counts c WHERE c.user_id = v_me), 0) AS n,
           (SELECT min(i.created_at) FROM public.vehicle_images i WHERE i.user_id = v_me) AS since,
           (SELECT max(i.created_at) FROM public.vehicle_images i WHERE i.user_id = v_me) AS last_at),
  stand AS (
    SELECT 'car' AS path, c.n, CASE WHEN c.n > 0 THEN 'on' WHEN t.since IS NOT NULL THEN 'waiting' END AS state,
           coalesce(c.since, t.since) AS since, c.last_at, NULL::timestamptz AS ended, c.has
      FROM car c CROSS JOIN title t
    UNION ALL
    SELECT 'photos', p.n, CASE WHEN p.n > 0 THEN 'on' END, p.since, p.last_at, NULL, NULL FROM photo p
    UNION ALL
    SELECT k.path, CASE WHEN k.path = 'auction_name' THEN (SELECT l.n FROM lots l) END,
           CASE WHEN bool_or(k.state = 'on') THEN 'on' WHEN bool_or(k.state = 'waiting') THEN 'waiting' WHEN bool_or(k.state = 'ended') THEN 'stopped' END,
           min(k.since) FILTER (WHERE k.state IN ('on', 'waiting')), CASE WHEN k.path = 'assistant' THEN (SELECT s.last_at FROM seen s) END,
           max(k.ends) FILTER (WHERE k.state = 'ended'),
           jsonb_agg(jsonb_build_object('id', k.id, 'name', k.name, 'detail', k.detail, 'state', k.state, 'since', k.since)
                     ORDER BY array_position(ARRAY['on', 'waiting', 'ended', 'refused', 'left'], k.state), k.since, k.id)
      FROM link k GROUP BY k.path)
  SELECT jsonb_agg(jsonb_build_object(
           'path', p.path, 'name', p.name, 'asks', CASE WHEN s.state = 'stopped' THEN coalesce(p.asks_again, p.asks) ELSE p.asks END, 'gives', replace(p.gives, '{houses}', coalesce(v_houses, 'auction')), 'open', p.is_open,
           -- "not me" gives way to whatever is there; to an access that ended only when it was said before the end
           'state', CASE WHEN no.is_passed AND (s.state IS NULL OR s.state = 'stopped' AND no.changed_at > coalesce(s.ended, '-infinity')) THEN 'passed'
                         ELSE coalesce(s.state, 'off') END,
           'since', s.since, 'last_at', s.last_at, 'count', CASE WHEN s.state IS NOT NULL AND p.counts IS NOT NULL THEN s.n END, 'counts', p.counts, 'needs', p.needs,
           'has', coalesce(s.has, '[]'::jsonb)) ORDER BY p.sort)
    INTO v_paths
    FROM public.account_paths p
    LEFT JOIN stand s ON s.path = p.path
    LEFT JOIN public.account_path_passes no ON no.path = p.path AND no.user_id = v_me
   WHERE p.is_open OR s.state IS NOT NULL;

  RETURN jsonb_build_object('as_of', now(), 'paths', coalesce(v_paths, '[]'::jsonb),
    -- what stopped comes back first, then the first way that has nothing and has what it needs
    'next', (SELECT w.p ->> 'path' FROM jsonb_array_elements(v_paths) WITH ORDINALITY w(p, o)
              WHERE w.p ->> 'state' IN ('stopped', 'off') AND (w.p ->> 'open')::boolean
                AND (w.p ->> 'needs' IS NULL OR v_paths @> jsonb_build_array(jsonb_build_object('path', w.p -> 'needs', 'state', 'on')))
              ORDER BY (w.p ->> 'state' = 'stopped') DESC, w.o LIMIT 1));
END
$function$;
COMMENT ON FUNCTION public.my_account_paths() IS
  'The signed-in account''s setup: one entry per open way in account_paths, and per closed one that has something, in the order of asking. state: on (it works), waiting (said, not proven or approved yet), stopped (an assistant whose access ran out), passed ("not me"), off. count is in the unit "counts": its own cars as the Garage counts them, lots under its auction names, photos in the account. "has" names each connection with its own state. "next" is the way to ask about now, null when none is left. Own rows only.';
REVOKE ALL ON FUNCTION public.my_account_paths() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_account_paths() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.pass_account_path(p_path text, p_passed boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN RAISE EXCEPTION 'Sign in first' USING ERRCODE = '42501'; END IF;
  IF p_passed IS NULL OR NOT EXISTS (SELECT 1 FROM public.account_paths p WHERE p.path = p_path AND p.is_open) THEN
    RAISE EXCEPTION 'There is no such way in' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.account_path_passes (user_id, path, is_passed) VALUES (v_me, p_path, p_passed)
  ON CONFLICT (user_id, path) DO UPDATE SET is_passed = EXCLUDED.is_passed, changed_at = now();
  RETURN public.my_account_paths();
END;
$function$;
COMMENT ON FUNCTION public.pass_account_path(text, boolean) IS
  'The signed-in account says "not me" to a way in, or takes that back with false. Answers with my_account_paths(), so the next question follows.';
REVOKE ALL ON FUNCTION public.pass_account_path(text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pass_account_path(text, boolean) TO authenticated, service_role;

-- The live writer with one more way to be a car of theirs; nothing else in it changes.
CREATE OR REPLACE FUNCTION public.file_my_photos(p_vehicle_id uuid, p_image_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '2s'
AS $function$
DECLARE uid uuid := auth.uid(); r record; v_res jsonb; v_status text; v_out jsonb := '[]'::jsonb;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'sign in first' USING ERRCODE = '42501'; END IF;
  IF p_image_ids IS NULL OR cardinality(p_image_ids) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION '1 to 100 photos a call' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
                  AND v.status IS DISTINCT FROM 'merged' AND (v.user_id = uid OR v.owner_id = uid OR v.id IN (SELECT c.vehicle_id FROM public.account_own_cars(uid) c))) THEN
    RAISE EXCEPTION 'that is not a car of yours' USING ERRCODE = '42501';
  END IF;
  -- Hold each photo before reading where it is, so a filer working on the same one cannot be overwritten.
  PERFORM 1 FROM vehicle_images i WHERE i.id = ANY (p_image_ids) AND i.user_id = uid ORDER BY i.id FOR UPDATE;
  FOR r IN SELECT i.id, x.id AS asked, i.user_id, i.vehicle_id, i.is_superseded
             FROM (SELECT DISTINCT unnest(p_image_ids) AS id) x LEFT JOIN vehicle_images i ON i.id = x.id ORDER BY x.id LOOP
    v_status := CASE
      WHEN r.id IS NULL OR r.user_id IS DISTINCT FROM uid OR r.is_superseded IS TRUE THEN 'not_found'
      WHEN r.vehicle_id = p_vehicle_id THEN 'already'
      WHEN r.vehicle_id IS NOT NULL THEN 'on_another_car' END;
    IF v_status IS NULL THEN
      v_res := public.attribute_testimony('image', r.id, p_vehicle_id, 'picked by the photo''s owner', uid, 1, 'owner_pick');
      v_status := CASE WHEN (v_res ->> 'success')::boolean THEN 'filed'
                       WHEN v_res ->> 'error' = 'file_hash_exists_on_target' THEN 'already' ELSE 'on_another_car' END;
    END IF;
    -- The photo gate puts a rejected photo back without an error: say what the row says, not what the call said.
    IF v_status = 'filed' AND NOT EXISTS (SELECT 1 FROM vehicle_images i WHERE i.id = r.id AND i.vehicle_id = p_vehicle_id) THEN
      v_status := 'refused';
    END IF;
    -- A pick of a photo that some filer had already put here is the person's confirmation of it: same audit, same signal.
    IF v_status = 'already' AND r.vehicle_id = p_vehicle_id AND NOT public.owner_confirmed_photo(r.id, p_vehicle_id, uid) THEN
      INSERT INTO reattribution_audit (observation_type, old_observation_id, old_vehicle_id, new_observation_id, new_vehicle_id, reason, actor_user_id)
      VALUES ('image', r.id, p_vehicle_id, r.id, p_vehicle_id, 'confirms existing filing: picked by the photo''s owner; signal=owner_pick', uid);
    END IF;
    v_out := v_out || jsonb_build_object('image_id', r.asked, 'status', v_status);
  END LOOP;
  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'photos', v_out);
END $function$;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('active-accounts-have-something-connected', 'Every account that signed in within 60 days has at least one way in: a car, an auction name, photos, an assistant or a shop.',
   $q$SELECT count(*) FROM auth.users u WHERE u.deleted_at IS NULL AND u.last_sign_in_at > now() - interval '60 days'
        AND NOT EXISTS (SELECT 1 FROM public.user_image_counts c WHERE c.user_id = u.id AND c.n_all > 0)
        AND NOT EXISTS (SELECT 1 FROM public.account_link_claims c WHERE c.user_id = u.id AND c.actor_id IS NULL AND c.status NOT IN ('expired', 'rejected'))
        AND NOT EXISTS (SELECT 1 FROM public.external_identities e WHERE e.claimed_by_user_id = u.id)
        AND NOT EXISTS (SELECT 1 FROM public.vehicle_user_permissions p WHERE p.user_id = u.id AND p.role IN ('owner', 'co_owner') AND p.revoked_at IS NULL)
        AND NOT EXISTS (SELECT 1 FROM public.ownership_verifications o WHERE o.user_id = u.id AND o.status = 'approved')
        AND NOT EXISTS (SELECT 1 FROM public.vehicle_ownerships w WHERE w.owner_profile_id = u.id AND w.is_current)
        AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.user_id = u.id AND v.profile_origin = 'owner_typed' AND v.deleted_at IS NULL)
        AND NOT EXISTS (SELECT 1 FROM public.organization_contributors o WHERE o.user_id = u.id AND coalesce(o.status, 'active') = 'active')
        AND NOT EXISTS (SELECT 1 FROM public.oauth_login_sessions s WHERE s.user_id = u.id AND s.completed_at IS NOT NULL AND s.revoked_at IS NULL)$q$,
   'supabase/migrations/20261231042707_account_paths.sql', 30)
ON CONFLICT (key) DO NOTHING;

NOTIFY pgrst, 'reload schema';
COMMIT;
