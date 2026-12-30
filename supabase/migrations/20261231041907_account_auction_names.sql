-- An account's auction names: find one, say it is yours, see it among your connections, take it back.
--
--   find_auction_name(text)                    new reader. The names stored at every house auction_source_identity_platforms
--                                              lists, the exact name first, each with what stands under it. Takes a name, an
--                                              @name or a member page's address; one row a name whatever its case.
--   auction_name_lots(uuid[])                  new, for the readers: lots listed, sold and won under a set of names.
--   request_external_identity_claim(...)       the existing writer. It made a second identity out of another spelling of a
--                                              house or a name, and let any signed-in caller fill the page address of a name
--                                              that had none. It now finds the identity that is there and writes nothing on it.
--   withdraw_external_identity_claim(uuid)     new. The account closes its own open claim; the row stays, marked expired.
--   v_user_connections                         its outside accounts came from user_external_profiles: 2 rows, the newest of
--                                              2026-06-11. Only the assistant connector's link_account writes there, and it
--                                              files the same claim in account_link_claims; the website files only there. They
--                                              now come from account_link_claims and from the names already linked to the
--                                              account. Both old rows are among them.
--
-- A claim proves nothing and is shown to the person who made it, nobody else. claimed_by_user_id is not set here: that
-- column hands over ownership rows, representation and lot alerts, and nothing undoes them yet.
-- Contract: supabase/sql/test_account_auction_names.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = "$user", public, extensions;

DO $guard$
BEGIN
  IF position('account_link_claims' IN pg_get_viewdef('public.v_user_connections'::regclass)) = 0
     AND md5(pg_get_viewdef('public.v_user_connections'::regclass)) <> '3912021c81ac0636bfff4e73d5826889' THEN
    RAISE EXCEPTION 'v_user_connections changed since this file was written (md5 %)', md5(pg_get_viewdef('public.v_user_connections'::regclass));
  END IF;
END $guard$;

-- One definition for every page that counts them. Plain SQL without settings, so the planner folds it into its caller.
CREATE OR REPLACE FUNCTION public.auction_name_lots(p_ids uuid[])
 RETURNS TABLE (listed bigint, sold bigint, won bigint)
 LANGUAGE sql
 STABLE
AS $function$
  SELECT s.listed, s.sold, w.won
    FROM (SELECT count(*) AS listed, count(*) FILTER (WHERE l.was_sold) AS sold
            FROM (SELECT bool_or(a.outcome = 'sold') AS was_sold FROM public.auction_events_canonical a
                   WHERE a.seller_external_identity_id = ANY (p_ids) AND a.source_url IS NOT NULL
                   GROUP BY lower(regexp_replace(regexp_replace(a.source_url, '[?#].*$', ''), '/+$', ''))) l) s
   CROSS JOIN (SELECT count(*) AS won FROM public.auction_events_canonical a
                WHERE a.winning_bidder_external_identity_id = ANY (p_ids) AND a.outcome = 'sold') w
$function$;
COMMENT ON FUNCTION public.auction_name_lots(uuid[]) IS
  'What stands under a set of auction names (external_identities ids): lots listed and sold, one per listing page, and lots won.';
REVOKE ALL ON FUNCTION public.auction_name_lots(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auction_name_lots(uuid[]) TO service_role;

CREATE OR REPLACE FUNCTION public.find_auction_name(p_text text, p_limit integer DEFAULT 8)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '5s'
AS $function$
DECLARE
  v_me uuid := (SELECT auth.uid());
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 20);
  -- .../member/<name>/ and .../user/<name> end in the name; so does an @name
  v_name text := lower(btrim(coalesce(substring(p_text FROM '(?i)/(?:member|user)s?/([^/?#[:space:]]+)'), ltrim(btrim(p_text), '@'))));
  v_names jsonb;
BEGIN
  IF v_name IS NULL OR length(v_name) < 2 OR length(v_name) > 80 THEN
    RETURN jsonb_build_object('as_of', now(), 'name', v_name, 'names', '[]'::jsonb);
  END IF;

  WITH houses AS MATERIALIZED (SELECT DISTINCT sp.platform FROM public.auction_source_identity_platforms sp),
  found AS (
    SELECT h.platform, v_name AS name, 0 AS far FROM houses h
     WHERE EXISTS (SELECT 1 FROM public.external_identities e WHERE e.platform = h.platform AND lower(e.handle) = v_name)
    UNION ALL
    -- names that begin the same: at each house the next ones in the alphabet, straight off the index
    SELECT h.platform, near.name, 1 FROM houses h CROSS JOIN LATERAL (
      SELECT DISTINCT n.name FROM (
        SELECT lower(e.handle) AS name FROM public.external_identities e
         WHERE e.platform = h.platform AND lower(e.handle) > v_name ORDER BY lower(e.handle) LIMIT 12) n
       WHERE starts_with(n.name, v_name)) near
     WHERE length(v_name) >= 3),
  picked AS (SELECT f.* FROM found f ORDER BY f.far, length(f.name), f.name, f.platform LIMIT v_limit),
  people AS (
    SELECT p.platform, p.name, p.far, i.ids, i.id, i.handle, i.holder
      FROM picked p CROSS JOIN LATERAL (
        SELECT array_agg(e.id) AS ids,
               (array_agg(e.id ORDER BY (e.claimed_by_user_id IS NULL), (e.profile_url IS NULL), e.created_at, e.id))[1] AS id,
               (array_agg(e.handle ORDER BY (e.claimed_by_user_id IS NULL), (e.profile_url IS NULL), e.created_at, e.id))[1] AS handle,
               (array_agg(e.claimed_by_user_id) FILTER (WHERE e.claimed_by_user_id IS NOT NULL))[1] AS holder
          FROM public.external_identities e WHERE e.platform = p.platform AND lower(e.handle) = p.name) i)
  SELECT jsonb_agg(jsonb_build_object(
           'id', p.id, 'house', p.platform, 'house_name', coalesce(os.display_name, p.platform), 'handle', p.handle, 'exact', p.far = 0,
           'listed', s.listed, 'sold', s.sold, 'won', s.won, 'posts', least(c.n, 5000), 'more', c.n > 5000,
           'yours', CASE WHEN v_me IS NULL THEN NULL WHEN p.holder = v_me THEN 'proven' ELSE mine.state END,
           'taken', p.holder IS NOT NULL AND p.holder IS DISTINCT FROM v_me)
         ORDER BY p.far, (s.listed + s.won + c.n) DESC, p.name, p.platform)
    INTO v_names
    FROM people p
    LEFT JOIN public.observation_sources os ON os.slug = p.platform
    CROSS JOIN LATERAL public.auction_name_lots(p.ids) s
    -- every house stores a bid as a comment row, so this is both, counted from the index alone
    CROSS JOIN LATERAL (
      SELECT count(*) AS n FROM (SELECT 1 FROM public.auction_comments x WHERE x.external_identity_id = ANY (p.ids) LIMIT 5001) y) c
    LEFT JOIN LATERAL (
      SELECT CASE WHEN k.status = 'rejected' THEN 'refused' ELSE 'claimed' END AS state FROM public.account_link_claims k
       WHERE k.user_id = v_me AND k.actor_id IS NULL AND k.external_identity_id = ANY (p.ids) AND k.status <> 'expired'
       ORDER BY k.created_at DESC LIMIT 1) mine ON true;

  RETURN jsonb_build_object('as_of', now(), 'name', v_name, 'names', coalesce(v_names, '[]'::jsonb));
END
$function$;
COMMENT ON FUNCTION public.find_auction_name(text, integer) IS
  'The names stored at the auction houses that match a text (a name, an @name or a member page''s address), the exact one first: listed and sold (one per listing page), won, and posts, its bids and comments together (counted to 5,000; "more" says it goes on). "yours" is the caller''s own standing with the name: proven, claimed, refused or null; "taken" says another account has proven it. Names on public pages only.';
REVOKE ALL ON FUNCTION public.find_auction_name(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.find_auction_name(text, integer) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.request_external_identity_claim(p_platform text, p_handle text, p_profile_url text DEFAULT NULL::text, p_proof_type text DEFAULT 'profile_link'::text, p_proof_url text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me uuid := auth.uid();
  v_platform text := lower(btrim(coalesce(p_platform, '')));
  v_handle text := btrim(coalesce(p_handle, ''));
  v_identity_id uuid;
  v_claim_id uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF v_platform = '' OR v_handle = '' OR length(v_handle) > 200 THEN
    RAISE EXCEPTION 'A name and the site it is on are needed' USING ERRCODE = '22023';
  END IF;

  -- A house is one platform however it is spelled.
  v_platform := coalesce((SELECT sp.platform FROM auction_source_identity_platforms sp WHERE sp.source = v_platform LIMIT 1), v_platform);

  -- The identity that is there: the same spelling first, then any other case of it. Nothing is written on it.
  SELECT e.id INTO v_identity_id FROM external_identities e
   WHERE e.platform = v_platform AND lower(e.handle) = lower(v_handle)
   ORDER BY (e.handle = v_handle) DESC, e.created_at, e.id LIMIT 1;

  IF (SELECT count(*) FROM account_link_claims c WHERE c.user_id = v_me AND c.actor_id IS NULL
        AND c.status IN ('pending', 'pending_review') AND c.external_identity_id IS DISTINCT FROM v_identity_id) >= 12 THEN
    RAISE EXCEPTION 'Twelve names are open already; take one back first' USING ERRCODE = '54000';
  END IF;

  IF v_identity_id IS NULL THEN
    INSERT INTO external_identities (platform, handle, profile_url, last_seen_at)
    VALUES (v_platform, v_handle, p_profile_url, NOW())
    ON CONFLICT (platform, handle) DO UPDATE SET last_seen_at = external_identities.last_seen_at
    RETURNING id INTO v_identity_id;
  END IF;

  INSERT INTO external_identity_claims (external_identity_id, requested_by_user_id, proof_type, proof_url, notes, status)
  VALUES (v_identity_id, v_me, p_proof_type, p_proof_url, p_notes, 'pending')
  RETURNING id INTO v_claim_id;

  RETURN v_claim_id;
END;
$function$;
COMMENT ON FUNCTION public.request_external_identity_claim(text, text, text, text, text, text) IS
  'The signed-in account says a name at an auction house or another site is its own. Files one pending claim in account_link_claims (the same one when asked again, reopened when it had been taken back) and returns its id. Proves nothing and links nothing.';

CREATE OR REPLACE FUNCTION public.withdraw_external_identity_claim(p_external_identity_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  UPDATE public.account_link_claims c
     SET status = 'expired', notes = concat_ws(E'\n', c.notes, 'taken back by the account on ' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD')), updated_at = now()
   WHERE c.user_id = v_me AND c.actor_id IS NULL AND c.external_identity_id = p_external_identity_id
     AND c.status IN ('pending', 'pending_review');
  RETURN FOUND;
END;
$function$;
COMMENT ON FUNCTION public.withdraw_external_identity_claim(uuid) IS
  'The signed-in account takes back its own open claim on a name: the claim is marked expired and stays on file. False when it has no open claim on that name. A name already proven is not undone here.';
REVOKE ALL ON FUNCTION public.withdraw_external_identity_claim(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.withdraw_external_identity_claim(uuid) TO authenticated, service_role;

CREATE OR REPLACE VIEW public.v_user_connections WITH (security_invoker = true) AS
 SELECT ak.user_id,
    'api_key'::text AS kind,
    ak.name AS counterparty_name,
    (ak.id)::text AS counterparty_id,
    array_to_string(ak.scopes, ' '::text) AS scope,
        CASE
            WHEN (NOT ak.is_active) THEN 'revoked'::text
            WHEN ((ak.expires_at IS NOT NULL) AND (ak.expires_at < now())) THEN 'expired'::text
            ELSE 'active'::text
        END AS status,
    ak.created_at AS granted_at,
    ak.expires_at,
        CASE
            WHEN (NOT ak.is_active) THEN 'dead'::text
            WHEN ((ak.expires_at IS NOT NULL) AND (ak.expires_at < now())) THEN 'dead'::text
            WHEN ((ak.expires_at IS NOT NULL) AND (ak.expires_at < (now() + '7 days'::interval))) THEN 'expiring'::text
            WHEN (ak.last_used_at IS NULL) THEN 'never_used'::text
            WHEN (ak.last_used_at < (now() - '30 days'::interval)) THEN 'stale'::text
            ELSE 'ok'::text
        END AS health
   FROM api_keys ak
  WHERE ((ak.agent_registration_id IS NULL) AND (ak.key_prefix <> 'oauth'::text) AND (ak.user_id = ( SELECT auth.uid() AS uid)))
UNION ALL
 SELECT ( SELECT auth.uid() AS uid) AS user_id,
    'assistant'::text AS kind,
        CASE
            WHEN (a.agent = 'other'::text) THEN concat(a.client_name, ' (', COALESCE(a.returns_to, 'unknown address'::text), ')')
            ELSE a.agent_name
        END AS counterparty_name,
    a.connection_id AS counterparty_id,
    a.scope,
    a.status,
    a.connected_at AS granted_at,
    a.expires_at,
        CASE
            WHEN (a.status <> 'connected'::text) THEN 'dead'::text
            WHEN (a.expires_at < (now() + '7 days'::interval)) THEN 'expiring'::text
            WHEN (a.last_seen_at < (now() - '30 days'::interval)) THEN 'stale'::text
            ELSE 'ok'::text
        END AS health
   FROM ( SELECT DISTINCT ON (c.agent,
                CASE
                    WHEN (c.agent = 'other'::text) THEN concat(c.client_name, ' ', c.returns_to)
                    ELSE NULL::text
                END) c.connection_id,
            c.agent,
            c.agent_name,
            c.client_name,
            c.returns_to,
            c.scope,
            c.status,
            c.connected_at,
            c.last_seen_at,
            c.expires_at
           FROM connected_assistants() c(connection_id, agent, agent_name, client_name, returns_to, scope, status, connected_at, last_seen_at, expires_at)
          WHERE (c.status <> 'disconnected'::text)
          ORDER BY c.agent,
                CASE
                    WHEN (c.agent = 'other'::text) THEN concat(c.client_name, ' ', c.returns_to)
                    ELSE NULL::text
                END, (c.status = 'connected'::text) DESC, c.last_seen_at DESC) a
UNION ALL
 SELECT ak.user_id,
    'agent'::text AS kind,
    COALESCE(ar.name, ak.name) AS counterparty_name,
    COALESCE(ar.id, ak.agent_registration_id) AS counterparty_id,
    array_to_string(ak.scopes, ' '::text) AS scope,
        CASE
            WHEN (NOT ak.is_active) THEN 'revoked'::text
            WHEN ((ak.expires_at IS NOT NULL) AND (ak.expires_at < now())) THEN 'expired'::text
            ELSE COALESCE(ar.status, 'active'::text)
        END AS status,
    ak.created_at AS granted_at,
    ak.expires_at,
        CASE
            WHEN (NOT ak.is_active) THEN 'dead'::text
            WHEN ((ak.expires_at IS NOT NULL) AND (ak.expires_at < now())) THEN 'dead'::text
            WHEN ((ak.expires_at IS NOT NULL) AND (ak.expires_at < (now() + '7 days'::interval))) THEN 'expiring'::text
            WHEN (COALESCE(ar.last_seen_at, ak.last_used_at) IS NULL) THEN 'never_used'::text
            WHEN (COALESCE(ar.last_seen_at, ak.last_used_at) < (now() - '30 days'::interval)) THEN 'stale'::text
            ELSE 'ok'::text
        END AS health
   FROM (api_keys ak
     LEFT JOIN agent_registrations ar ON ((ar.id = ak.agent_registration_id)))
  WHERE ((ak.agent_registration_id IS NOT NULL) AND (ak.user_id = ( SELECT auth.uid() AS uid)))
UNION ALL
 SELECT c.user_id,
    'external_account'::text AS kind,
    ((c.platform || ':'::text) || c.handle) AS counterparty_name,
    COALESCE((c.external_identity_id)::text, ((c.platform || ':'::text) || c.handle)) AS counterparty_id,
    c.platform AS scope,
        CASE
            WHEN (ei.claimed_by_user_id = c.user_id) THEN 'verified'::text
            WHEN (c.status = 'rejected'::text) THEN 'rejected'::text
            ELSE 'unverified'::text
        END AS status,
    c.created_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
        CASE
            WHEN (ei.claimed_by_user_id = c.user_id) THEN 'ok'::text
            WHEN (c.status = 'rejected'::text) THEN 'dead'::text
            ELSE 'unverified'::text
        END AS health
   FROM (account_link_claims c
     LEFT JOIN external_identities ei ON ((ei.id = c.external_identity_id)))
  WHERE ((c.actor_id IS NULL) AND (c.status <> 'expired'::text) AND (c.user_id = ( SELECT auth.uid() AS uid)))
UNION ALL
 SELECT ei.claimed_by_user_id AS user_id,
    'external_account'::text AS kind,
    ((ei.platform || ':'::text) || ei.handle) AS counterparty_name,
    (ei.id)::text AS counterparty_id,
    ei.platform AS scope,
    'verified'::text AS status,
    ei.claimed_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
    'ok'::text AS health
   FROM external_identities ei
  WHERE ((ei.claimed_by_user_id = ( SELECT auth.uid() AS uid)) AND (NOT (EXISTS ( SELECT 1
           FROM account_link_claims c
          WHERE ((c.external_identity_id = ei.id) AND (c.actor_id IS NULL) AND (c.status <> 'expired'::text) AND (c.user_id = ei.claimed_by_user_id))))))
UNION ALL
 SELECT oc.user_id,
    'organization'::text AS kind,
    COALESCE(o.business_name, o.name, ('organization '::text || "left"((oc.organization_id)::text, 8))) AS counterparty_name,
    (oc.organization_id)::text AS counterparty_id,
    oc.role AS scope,
    COALESCE(oc.status, 'active'::text) AS status,
    oc.created_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
        CASE
            WHEN (COALESCE(oc.status, 'active'::text) = 'active'::text) THEN 'ok'::text
            ELSE COALESCE(oc.status, 'ok'::text)
        END AS health
   FROM (organization_contributors oc
     LEFT JOIN organizations o ON ((o.id = oc.organization_id)))
  WHERE (oc.user_id = ( SELECT auth.uid() AS uid))
UNION ALL
 SELECT vup.user_id,
    'vehicle'::text AS kind,
    NULLIF(TRIM(BOTH FROM concat_ws(' '::text, (v.year)::text, v.make, v.model)), ''::text) AS counterparty_name,
    (vup.vehicle_id)::text AS counterparty_id,
    vup.role AS scope,
        CASE
            WHEN (vup.revoked_at IS NOT NULL) THEN 'revoked'::text
            WHEN ((vup.expires_at IS NOT NULL) AND (vup.expires_at < now())) THEN 'expired'::text
            WHEN COALESCE(vup.is_active, true) THEN 'active'::text
            ELSE 'inactive'::text
        END AS status,
    COALESCE(vup.granted_at, vup.created_at) AS granted_at,
    vup.expires_at,
        CASE
            WHEN (vup.revoked_at IS NOT NULL) THEN 'dead'::text
            WHEN ((vup.expires_at IS NOT NULL) AND (vup.expires_at < now())) THEN 'dead'::text
            WHEN ((vup.expires_at IS NOT NULL) AND (vup.expires_at < (now() + '7 days'::interval))) THEN 'expiring'::text
            ELSE 'ok'::text
        END AS health
   FROM (vehicle_user_permissions vup
     LEFT JOIN vehicles v ON ((v.id = vup.vehicle_id)))
  WHERE (vup.user_id = ( SELECT auth.uid() AS uid))
UNION ALL
 SELECT us.user_id,
    'site'::text AS kind,
    us.name AS counterparty_name,
    (us.id)::text AS counterparty_id,
    (((((round((us.lat)::numeric, 4) || ','::text) || round((us.lon)::numeric, 4)) || ' r'::text) || COALESCE((us.radius_m)::text, '?'::text)) || 'm'::text) AS scope,
        CASE
            WHEN (us.confirmed_at IS NOT NULL) THEN 'confirmed'::text
            ELSE 'suggested'::text
        END AS status,
    us.created_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
        CASE
            WHEN (us.confirmed_at IS NOT NULL) THEN 'ok'::text
            ELSE 'pending_confirm'::text
        END AS health
   FROM user_sites us
  WHERE (us.user_id = ( SELECT auth.uid() AS uid))
UNION ALL
 SELECT pc.user_id,
    'platform_login'::text AS kind,
    pc.platform AS counterparty_name,
    (pc.id)::text AS counterparty_id,
    NULL::text AS scope,
    COALESCE(pc.status, 'unknown'::text) AS status,
    pc.created_at AS granted_at,
    pc.session_expires_at AS expires_at,
        CASE
            WHEN (COALESCE(pc.status, ''::text) <> ALL (ARRAY[''::text, 'active'::text, 'valid'::text])) THEN COALESCE(pc.status, 'unknown'::text)
            WHEN ((pc.session_expires_at IS NOT NULL) AND (pc.session_expires_at < now())) THEN 'session_expired'::text
            WHEN (pc.validation_error IS NOT NULL) THEN 'error'::text
            ELSE 'ok'::text
        END AS health
   FROM platform_credentials pc
  WHERE (pc.user_id = ( SELECT auth.uid() AS uid));
COMMENT ON VIEW public.v_user_connections IS
  'The signed-in person''s connections, one row each: API keys, connected AI assistants, registered agents, outside accounts (names they claimed, from account_link_claims, and names linked to them; unverified until proven), organizations, vehicle grants, sites, platform logins. Runs as the caller; every branch is the caller''s own rows. A connected assistant is one row however often it signed in (connected_assistants lists each sign-in), not one per hourly token.';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES
  ('auction-name-claims-get-an-answer', 'No auction name an account has claimed waits longer than 14 days for proof or a refusal.',
   $q$SELECT count(*) FROM public.account_link_claims WHERE actor_id IS NULL AND status IN ('pending', 'pending_review') AND created_at < now() - interval '14 days'$q$,
   'supabase/migrations/20261231041907_account_auction_names.sql'),
  ('comment-counts-use-the-live-key', 'No view counts a person''s comments by author_external_identity_id, the key new comments no longer get.',
   $q$SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('v', 'm') AND pg_get_viewdef(c.oid) ~ '\mauthor_external_identity_id\M'$q$,
   'supabase/migrations/20261231041307_actor_profile_read_live_counts.sql')
ON CONFLICT (key) DO NOTHING;

NOTIFY pgrst, 'reload schema';
COMMIT;
