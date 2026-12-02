-- vehicle_graph_edges + cohort_sellers: the server-side aggregates behind the iOS vehicle graph
-- (keys, edges and folds; Duo phase 3). NOT APPLIED. Until they ship the app draws the edges it can
-- read directly (bounded samples, labelled as such) and shows "Needs data" for the rest:
-- organizations are not readable by visitors (organizations / organization_vehicles grant no anon
-- SELECT) and observation source names are readable only when signed in.
--
-- Only public, live vehicles. People are split into owners (counted, never named: vehicle_ownerships
-- carries identities) and contributors (public comment authors, already shown on listing pages).

CREATE OR REPLACE FUNCTION public.vehicle_graph_edges(p_vehicle_id uuid)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  WITH v AS (
    SELECT id FROM public.vehicles
    WHERE id = p_vehicle_id AND deleted_at IS NULL AND coalesce(is_public, true)
  ),
  src AS (
    SELECT o.source_id, coalesce(s.slug, 'unknown') AS slug, coalesce(s.display_name, s.slug, 'Unknown source') AS name,
           o.kind, count(*) AS n, max(o.observed_at) AS latest
    FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id AND o.is_superseded IS NOT TRUE
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    GROUP BY 1, 2, 3, 4
  ),
  ev AS (
    SELECT e.event_type, count(*) AS n, min(e.event_date) AS first_at, max(e.event_date) AS last_at
    FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id
    GROUP BY 1
  ),
  org AS (
    SELECT o.id, coalesce(o.business_name, o.name) AS name, o.logo_url, o.slug, ov.relationship_type,
           ov.status, ov.sale_date, ov.sale_price
    FROM v JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND coalesce(ov.hidden_from_public, false) = false
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
  ),
  own AS (
    SELECT count(*) AS n, count(*) FILTER (WHERE w.is_current) AS current_n,
           count(*) FILTER (WHERE w.verification_id IS NOT NULL) AS verified_n
    FROM v JOIN public.vehicle_ownerships w ON w.vehicle_id = v.id AND w.superseded_at IS NULL
  ),
  con AS (
    SELECT c.author_username AS username, count(*) AS n, max(c.posted_at) AS latest
    FROM v JOIN public.auction_comments c ON c.vehicle_id = v.id
    WHERE nullif(btrim(c.author_username), '') IS NOT NULL
    GROUP BY 1
  )
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL ELSE jsonb_build_object(
    'sources', (SELECT coalesce(jsonb_agg(to_jsonb(src) ORDER BY n DESC), '[]'::jsonb) FROM src),
    'events', (SELECT coalesce(jsonb_agg(to_jsonb(ev) ORDER BY n DESC), '[]'::jsonb) FROM ev),
    'organizations', (SELECT coalesce(jsonb_agg(to_jsonb(org)), '[]'::jsonb) FROM org),
    'owners', (SELECT to_jsonb(own) FROM own),
    'contributors', jsonb_build_object(
      'n', (SELECT count(*) FROM con),
      'comments', (SELECT coalesce(sum(n), 0) FROM con),
      'top', (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.n DESC), '[]'::jsonb)
              FROM (SELECT * FROM con ORDER BY n DESC LIMIT 12) t))
  ) END;
$fn$;

-- The organizations behind a cohort's recorded sales (the fold Year -> cohort -> sales -> sellers).
CREATE OR REPLACE FUNCTION public.cohort_sellers(p_make text, p_model text, p_year int DEFAULT NULL, p_limit int DEFAULT 20)
RETURNS TABLE (organization_id uuid, name text, logo_url text, relationship_type text, vehicles bigint, sold bigint, median_price numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT o.id, coalesce(o.business_name, o.name), o.logo_url, ov.relationship_type,
         count(DISTINCT v.id),
         count(DISTINCT v.id) FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0),
         percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(ov.sale_price, v.sale_price))
           FILTER (WHERE coalesce(ov.sale_price, v.sale_price) > 0)::numeric
  FROM public.vehicles v
  JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND coalesce(ov.hidden_from_public, false) = false
  JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
  WHERE v.deleted_at IS NULL AND coalesce(v.is_public, true)
    AND lower(v.make) = lower(p_make)
    AND (lower(v.model) = lower(p_model) OR lower(v.model) LIKE lower(p_model) || ' %')
    AND (p_year IS NULL OR v.year = p_year)
    AND ov.relationship_type IN ('consigner', 'sold_by', 'auction_platform', 'supplier_inventory')
  GROUP BY 1, 2, 3, 4
  ORDER BY 5 DESC
  LIMIT greatest(1, least(p_limit, 50));
$fn$;

COMMENT ON FUNCTION public.vehicle_graph_edges(uuid) IS
  'Exact edge groups for one public vehicle: sources, timeline events, public organizations, owner counts, comment contributors (iOS graph).';
COMMENT ON FUNCTION public.cohort_sellers(text, text, int, int) IS
  'Public organizations behind a make/model(/year) cohort''s vehicles, by relationship (iOS graph fold).';

GRANT EXECUTE ON FUNCTION public.vehicle_graph_edges(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cohort_sellers(text, text, int, int) TO anon, authenticated;
