-- When auth.uid() is null (PostgREST anon, and any caller with no user JWT), market_sources_read()
-- returns only public market venues. owner_private rows, the "capture channels" footnote, the
-- owner's species group, and landing.sources keys for those rows are omitted so private capture
-- channel names (iMessage, Apple Photos, Claude Extension, K5 Owner Email Provenance, and the
-- rest of that group) never leave the reader. Authenticated sessions that present a user JWT
-- still see the full board. The unfiltered body is kept as market_sources_read_all(); EXECUTE is
-- revoked from anon and authenticated so it is not a PostgREST RPC, and granted to service_role
-- only. The public function keeps its existing grants (anon, authenticated, service_role).
-- Public species are the same allowlist as the signed-out Sources board (WEB-04): timed_auction,
-- block_house, dealer, classifieds, auth_walled_marketplace, aggregator, private_seller,
-- media_forum_video. This file is the contract; it is not applied to production by the PR that
-- introduces it. Contract: supabase/sql/test_market_sources_anon_public.sql.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $rename$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'market_sources_read'
      AND pg_get_function_identity_arguments(p.oid) = ''
  ) AND NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'market_sources_read_all'
      AND pg_get_function_identity_arguments(p.oid) = ''
  ) THEN
    ALTER FUNCTION public.market_sources_read() RENAME TO market_sources_read_all;
  END IF;
END
$rename$;

-- The rename keeps the previous ACL, including anon EXECUTE. Take that away before the wrapper exists.
REVOKE ALL ON FUNCTION public.market_sources_read_all() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.market_sources_read_all() FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_sources_read_all() TO service_role;
COMMENT ON FUNCTION public.market_sources_read_all() IS
  'Unfiltered Sources board body, formerly market_sources_read(). Not a public RPC: EXECUTE is service_role '
  'only. market_sources_read() wraps this and applies market_sources_public_board() when there is no user JWT '
  'subject (the same resolution as auth.uid()). 2026-12-01.';

CREATE OR REPLACE FUNCTION public.market_sources_public_board(p_board jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $fn$
DECLARE
  b jsonb := p_board;
  species_at int;
  category_at int;
  kept jsonb := '[]'::jsonb;
  slugs text[] := ARRAY[]::text[];
  landing jsonb;
BEGIN
  IF b IS NULL OR jsonb_typeof(b) <> 'object' THEN
    RETURN b;
  END IF;

  SELECT (ord - 1) INTO species_at
    FROM jsonb_array_elements_text(COALESCE(b->'columns', '[]'::jsonb)) WITH ORDINALITY AS c(val, ord)
   WHERE val = 'species';
  SELECT (ord - 1) INTO category_at
    FROM jsonb_array_elements_text(COALESCE(b->'columns', '[]'::jsonb)) WITH ORDINALITY AS c(val, ord)
   WHERE val = 'category';

  SELECT COALESCE(jsonb_agg(t.elem ORDER BY t.ord), '[]'::jsonb),
         COALESCE(array_agg(t.elem ->> 0 ORDER BY t.ord) FILTER (WHERE t.elem ->> 0 IS NOT NULL), ARRAY[]::text[])
    INTO kept, slugs
    FROM jsonb_array_elements(COALESCE(b->'rows', '[]'::jsonb)) WITH ORDINALITY AS t(elem, ord)
   WHERE jsonb_typeof(t.elem) = 'array'
     AND CASE
       WHEN species_at IS NOT NULL AND nullif(t.elem ->> species_at, '') IS NOT NULL
         THEN (t.elem ->> species_at) IN (
           'timed_auction', 'block_house', 'dealer', 'classifieds',
           'auth_walled_marketplace', 'aggregator', 'private_seller', 'media_forum_video')
       WHEN category_at IS NOT NULL
         THEN (t.elem ->> category_at) IN ('auction', 'marketplace', 'dealer', 'seller_cohort')
       ELSE false
     END;

  b := jsonb_set(b, '{rows}', kept, true);
  b := jsonb_set(b, '{not_ranked}', COALESCE(b->'not_ranked', '{}'::jsonb) - 'capture channels' - 'owner_private', true);

  IF b ? 'species_groups' AND jsonb_typeof(b->'species_groups') = 'array' THEN
    b := jsonb_set(b, '{species_groups}', COALESCE((
      SELECT jsonb_agg(g.elem ORDER BY g.ord)
      FROM jsonb_array_elements(b->'species_groups') WITH ORDINALITY AS g(elem, ord)
      WHERE g.elem ->> 'species' IN (
        'timed_auction', 'block_house', 'dealer', 'classifieds',
        'auth_walled_marketplace', 'aggregator', 'private_seller', 'media_forum_video')
    ), '[]'::jsonb), true);
  END IF;

  IF b ? 'landing' AND jsonb_typeof(b->'landing') = 'object' THEN
    landing := b->'landing';
    IF landing ? 'sources' AND jsonb_typeof(landing->'sources') = 'object' THEN
      landing := jsonb_set(landing, '{sources}', COALESCE((
        SELECT jsonb_object_agg(s.key, s.value)
        FROM jsonb_each(landing->'sources') AS s(key, value)
        WHERE s.key = ANY (slugs)
      ), '{}'::jsonb), true);
      b := jsonb_set(b, '{landing}', landing, true);
    END IF;
  END IF;

  RETURN b;
END
$fn$;

REVOKE ALL ON FUNCTION public.market_sources_public_board(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.market_sources_public_board(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_sources_public_board(jsonb) TO service_role;
COMMENT ON FUNCTION public.market_sources_public_board(jsonb) IS
  'Strips owner_private rows, the capture-channels footnote, the owner species group, and those sources'' '
  'landing keys from a market_sources_read() payload. Used by market_sources_read() when there is no user JWT. '
  'Not a public RPC. 2026-12-01.';

-- Resolves the caller the same way as auth.uid() (request.jwt.claim.sub, else request.jwt.claims.sub)
-- so disposable contract databases without the auth schema behave like PostgREST.
CREATE OR REPLACE FUNCTION public.market_sources_read()
RETURNS jsonb
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT CASE
    WHEN COALESCE(
      nullif(current_setting('request.jwt.claim.sub', true), ''),
      CASE
        WHEN nullif(current_setting('request.jwt.claims', true), '') IS NULL THEN NULL
        ELSE nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
      END
    ) IS NULL
    THEN public.market_sources_public_board(public.market_sources_read_all())
    ELSE public.market_sources_read_all()
  END;
$function$;

REVOKE ALL ON FUNCTION public.market_sources_read() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_sources_read() TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.market_sources_read() IS
  'The Sources board. When the caller has no user JWT subject (auth.uid() is null) the payload is passed through '
  'market_sources_public_board(): owner_private rows, the capture-channels footnote, the owner species group and '
  'those sources'' landing keys are omitted. A signed-in JWT still returns the full unfiltered board from '
  'market_sources_read_all(). SECURITY DEFINER, search_path public, pg_temp; EXECUTE for anon, authenticated and '
  'service_role. 2026-12-01.';

COMMIT;
