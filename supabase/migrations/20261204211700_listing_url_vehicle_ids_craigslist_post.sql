-- listing_url_vehicle_ids_v1: a pasted listing link resolves to the vehicles Nuke holds for it, Craigslist by post id.
--
-- WHY. universal-search (#4467) matched a pasted link only against vehicles.listing_url in canonical_listing_url
-- form. BaT links resolve that way. A Craigslist link does not: what a user pastes is the regional post page,
--   https://lasvegas.craigslist.org/cto/d/<slug>/<post id>.html
-- while the detail ingest stores the share link as listing_url (https://craigslist.org/view/d/<slug>/<token>),
-- whose token is not the post id and can differ between sightings of one post. Measured 2026-12-04 ~21:05Z on
-- vehicle_events WHERE source_platform = 'craigslist' (48,312 rows, newest 21:07Z):
--   36,923  source_listing_id = the 10-digit post id, source_url = www.craigslist.org/view/d share link
--    7,311  source_listing_id NULL, source_url = the regional post page (post id in the path), newest 2026-03-22
--    4,043  source_listing_id = 'card:<token>' (search-card sightings; no post id known yet)
--   44,240  rows carry a post id (all 10 digits); 500 post ids sit on more than one vehicle (duplicate vehicles,
--           all returned).
-- vehicles.source_listing_key is NULL on Craigslist rows, so the stable key lives on vehicle_events.
-- Also measured: 3,292 live vehicles hold only a regional discovery_url (listing_url NULL); 483 of them have no
-- Craigslist event, so the reader also matches discovery_url exactly (its unique index).
--
-- WHAT.
--   1. craigslist_post_id(url): the numeric post id of a Craigslist post page (any region, sub-area, category or
--      slug; query, fragment, www and trailing slash ignored), else NULL. IMMUTABLE; the index below depends on it,
--      so a changed body means rebuilding idx_vehicle_events_craigslist_post_id.
--   2. craigslist_event_post_id(source_listing_id, source_url): the post id an episode carries, from either column.
--   3. idx_vehicle_events_craigslist_post_id: btree on (2) WHERE source_platform = 'craigslist' (~44k entries),
--      built CONCURRENTLY. vehicle_events heap 1,544 MB, 1.16M rows (two passes, once). monitored_auctions showed
--      no lot ending 20:09Z-05:09Z when this was written.
--   4. listing_url_vehicle_ids(url): vehicle ids a pasted link names, ranked by how they matched
--      (listing_url, discovery_url, craigslist_post_id, craigslist_share_url). Every arm is an index lookup. It does
--      not judge public eligibility: universal-search reads the ids through its public filter. EXECUTE is granted to
--      service_role only, so it is no existence oracle for private vehicles.
-- Tables touched: vehicle_events (one index). No rows change.
-- REVERT: DROP FUNCTION public.listing_url_vehicle_ids(text); DROP INDEX CONCURRENTLY
--   public.idx_vehicle_events_craigslist_post_id; DROP FUNCTION public.craigslist_event_post_id(text, text),
--   public.craigslist_post_id(text).
DO $guard$
BEGIN
  IF to_regclass('public.vehicle_events') IS NULL OR to_regclass('public.vehicles') IS NULL THEN
    RAISE EXCEPTION 'listing_url_vehicle_ids_v1 needs public.vehicles and public.vehicle_events';
  END IF;
  IF to_regprocedure('public.canonical_listing_url(text)') IS NULL THEN
    RAISE EXCEPTION 'listing_url_vehicle_ids_v1 needs public.canonical_listing_url(text)';
  END IF;
END
$guard$;

SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.craigslist_post_id(u text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  select (regexp_match(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)),
    '^(?:https?://)?(?:[a-z0-9-]+\.)*craigslist\.org/(?:[a-z0-9-]+/)*([0-9]{6,12})\.html/*$'))[1]
$function$;

COMMENT ON FUNCTION public.craigslist_post_id(text) IS
  'Numeric post id of a Craigslist post page URL (any region/sub-area/category/slug; query, fragment, www, trailing slash ignored), else NULL. idx_vehicle_events_craigslist_post_id depends on this body.';

CREATE OR REPLACE FUNCTION public.craigslist_event_post_id(p_source_listing_id text, p_source_url text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  select case when p_source_listing_id ~ '^[0-9]{6,12}$' then p_source_listing_id
              else public.craigslist_post_id(p_source_url) end
$function$;

COMMENT ON FUNCTION public.craigslist_event_post_id(text, text) IS
  'Post id a Craigslist vehicle_events row carries: a numeric source_listing_id, else the post id in a regional source_url. Indexed by idx_vehicle_events_craigslist_post_id.';

-- 120 s is the apply step's own session timeout (scripts/ci/psql-session.sh 120s): not raised, only restated.
SET statement_timeout = '120s';
SET lock_timeout = '100s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_craigslist_post_id
  ON public.vehicle_events USING btree (public.craigslist_event_post_id(source_listing_id, source_url))
  WHERE source_platform = 'craigslist';
-- a failed concurrent build leaves an INVALID index that IF NOT EXISTS would then skip: refuse it
DO $valid$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_vehicle_events_craigslist_post_id')
                   AND i.indisvalid AND i.indisready) THEN
    RAISE EXCEPTION 'idx_vehicle_events_craigslist_post_id is missing or invalid; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END
$valid$;

SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.listing_url_vehicle_ids(p_url text)
 RETURNS TABLE(vehicle_id uuid, matched_by text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with k as (
    select t.typed,
           public.canonical_listing_url(t.typed) as canon,
           -- canonical but case kept: a Craigslist share token is case-sensitive, and listing_url keeps its case
           regexp_replace(regexp_replace(split_part(split_part(t.typed, '#', 1), '?', 1),
                          '^(https?://)?(www\.)?', 'https://', 'i'), '/+$', '') as cased,
           public.craigslist_post_id(t.typed) as post
    from (select nullif(btrim(p_url), '') as typed) t
    where t.typed is not null and length(t.typed) <= 2048
  ), keys as (
    select array_remove(array[k.typed, regexp_replace(k.typed, '/+$', ''), k.canon, k.cased], null) as urls,
           k.post,
           -- the detail ingest keeps the share link as Craigslist gives it, with www
           case when lower(k.cased) like 'https://craigslist.org/view/d/%'
                then 'https://www.' || substr(k.cased, 9) end as share
    from k
  ), hits as (
    select v.id as vehicle_id, 1 as rank, 'listing_url' as matched_by
    from public.vehicles v, keys where v.listing_url = any(keys.urls)
    union all
    select v.id, 2, 'discovery_url'
    from public.vehicles v, keys where v.discovery_url = any(keys.urls)
    union all
    select e.vehicle_id, 3, 'craigslist_post_id'
    from public.vehicle_events e, keys
    where keys.post is not null and e.source_platform = 'craigslist'
      and public.craigslist_event_post_id(e.source_listing_id, e.source_url) = keys.post
    union all
    select e.vehicle_id, 4, 'craigslist_share_url'
    from public.vehicle_events e, keys
    where keys.share is not null and e.source_platform = 'craigslist'
      and e.source_url = any(array[keys.share] || keys.urls)
  )
  select h.vehicle_id, (array_agg(h.matched_by order by h.rank))[1]
  from hits h
  where h.vehicle_id is not null
  group by h.vehicle_id
  order by min(h.rank), h.vehicle_id
  limit 50
$function$;

COMMENT ON FUNCTION public.listing_url_vehicle_ids(text) IS
  'Vehicle ids a pasted listing link names (listing_url / discovery_url in typed or canonical form, Craigslist post id, Craigslist share link), best match first. No public-eligibility judgment: callers read the ids through their public filter. service_role only.';

REVOKE ALL ON FUNCTION public.listing_url_vehicle_ids(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_url_vehicle_ids(text) TO service_role;
