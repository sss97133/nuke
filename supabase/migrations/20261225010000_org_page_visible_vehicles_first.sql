-- get_org_page: answer signed-out visitors, and read photos only for the vehicles the caller may see.
--
-- Defect, measured 2026-12-24 (read-only):
--   * anon: "permission denied for table vehicle_images". The page and org_vehicle_contact pass the whole photo row to
--     vehicle_image_gallery_eligible and read latitude/longitude; anon holds column grants without those columns.
--   * authenticated with no user: past the 10 s limit on the largest organizations. The cost was contact work for
--     organizations with no location, a sort of every link, and photo reads for vehicles the caller cannot see.
--
-- Change:
--   * org_vehicle_contact stops before any photo when the organization has no location. Same rows.
--   * get_org_page takes the newest 2,000 links per listing_status from idx_org_vehicles_listing_status, keeps the vehicles
--     the caller may see, then reads each one's latest photo once, through vehicle_images_public and its own gate.
--   * Coordinates are read only in statements that run when the caller holds the column grants. For visitors, contact is
--     events, contractor work and visible photos, and the "photos within 150 m" basis is not claimed.
--   * Visitors do not get vehicles.primary_image_url as a stand-in cover: it can be a photo the gate withholds.
--   * Vehicles equal in weight, last contact and link time had no fixed order; vehicle_id now decides.
-- No index, grant, table or SECURITY DEFINER function is added. The vehicle excluded by id stays excluded.
--
-- Buffers and time, authenticated with no user, warm, before -> after:
--   221,147 links   452,045 / 1,195 ms  ->  79,910 / 829 ms
--   192,740 links   164,869 /   580 ms  -> 124,779 / 543 ms
--     2,012 links 3,152,344 / 3,364 ms  ->  31,028 / 220 ms
-- With an empty cache the largest organizations still took about 11 s (16,000-18,000 blocks from disk), past the 10 s limit;
-- the next call took 0.2-0.3 s. Most of that is vehicles_total, which reads the vehicles behind up to 10,001 links.
--
-- Undo: supabase/sql/revert_20261225010000_org_page_visible_vehicles_first.sql
-- Contract: supabase/sql/test_org_page_visible_vehicles_first.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE r record; v_md5 text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', '99d64f7067c690e85575c7faf4bccca0', '4ad1cdfe4bf1464848fcd189a5c9f6e0'),
    ('public.get_org_page(uuid,timestamptz,integer)', 'bfbadbc90d1acc6dfb0ea6d0ceb1b2d3', 'f0afe799884604e6678fbf8451ccdd8b')
  ) x(fn, before_md5, after_md5) LOOP
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure(r.fn);
    IF v_md5 IS NULL OR v_md5 NOT IN (r.before_md5, r.after_md5) THEN
      RAISE EXCEPTION '% has a body this file was not written from (md5 %)', r.fn, coalesce(v_md5, 'missing');
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.org_vehicle_contact(p_org_id uuid, p_at timestamp with time zone DEFAULT now(), p_radius_m double precision DEFAULT 150, p_max_links integer DEFAULT 2000)
 RETURNS TABLE(vehicle_id uuid, last_at timestamp with time zone, hours_24h integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH here AS (
    SELECT ol.latitude::float8 AS lat, ol.longitude::float8 AS lon
    FROM organization_locations ol
    WHERE ol.organization_id = p_org_id
      AND ol.latitude IS NOT NULL
      AND ol.longitude IS NOT NULL
    UNION
    SELECT o.latitude::float8 AS lat, o.longitude::float8 AS lon
    FROM organizations o
    WHERE o.id = p_org_id
      AND o.latitude IS NOT NULL
      AND o.longitude IS NOT NULL
  ),
  links AS (
    SELECT DISTINCT l.vehicle_id
    FROM (
      SELECT ov.vehicle_id
      FROM organization_vehicles ov
      WHERE EXISTS (SELECT 1 FROM here)  -- no location, no photo can count
        AND ov.organization_id = p_org_id
        AND coalesce(ov.user_rejected, false) = false
        AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
      ORDER BY ov.created_at DESC
      LIMIT p_max_links
    ) l
  ),
  photos AS (
    SELECT l.vehicle_id, vi.taken_at AS at
    FROM links l
    JOIN LATERAL (
      SELECT x.taken_at, x.latitude::float8 AS lat, x.longitude::float8 AS lon
      FROM vehicle_images x
      WHERE x.vehicle_id = l.vehicle_id
        AND x.taken_at IS NOT NULL
        AND x.taken_at <= p_at
        AND coalesce(x.is_superseded, false) = false
      ORDER BY x.taken_at DESC
      LIMIT 50
    ) vi ON true
    WHERE vi.lat IS NOT NULL
      AND vi.lon IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM here h
        WHERE st_distancesphere(st_makepoint(h.lon, h.lat), st_makepoint(vi.lon, vi.lat)) <= p_radius_m
      )
  ),
  events AS (
    SELECT te.vehicle_id, (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' AS at
    FROM timeline_events te
    WHERE te.organization_id = p_org_id
      AND te.vehicle_id IS NOT NULL
      AND (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' <= p_at
    UNION ALL
    SELECT cw.vehicle_id, (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' AS at
    FROM contractor_work_contributions cw
    WHERE cw.organization_id = p_org_id
      AND cw.vehicle_id IS NOT NULL
      AND (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' <= p_at
  )
  SELECT
    e.vehicle_id,
    max(e.at) AS last_at,
    count(DISTINCT date_trunc('hour', e.at)) FILTER (WHERE e.at > p_at - interval '24 hours')::int AS hours_24h
  FROM (SELECT * FROM photos UNION ALL SELECT * FROM events) e
  GROUP BY e.vehicle_id
$function$;

CREATE OR REPLACE FUNCTION public.get_org_page(p_org_id uuid, p_at timestamp with time zone DEFAULT now(), p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  -- Visitors hold no grant on photo coordinates: for them contact is events plus the newest photo they may see.
  v_gps boolean := has_column_privilege('public.vehicle_images', 'latitude', 'SELECT')
                   AND has_column_privilege('public.vehicle_images', 'longitude', 'SELECT');
  v_contact jsonb;
  v_top jsonb;
  v_considered bigint;
  v_total bigint;
  v_near jsonb := '{}'::jsonb;
  _res jsonb;
BEGIN
  -- Two statements, not one with a switch: a statement that names a coordinate column is refused for visitors
  -- even when that part never runs.
  IF v_gps THEN
    SELECT coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) INTO v_contact
    FROM org_vehicle_contact(p_org_id, p_at) c;
  ELSE
    SELECT coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) INTO v_contact
    FROM (
      SELECT e.vehicle_id, max(e.at) AS last_at,
             count(DISTINCT date_trunc('hour', e.at)) FILTER (WHERE e.at > p_at - interval '24 hours')::int AS hours_24h
      FROM (
        SELECT te.vehicle_id, (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' AS at
        FROM timeline_events te
        WHERE te.organization_id = p_org_id AND te.vehicle_id IS NOT NULL
        UNION ALL
        SELECT cw.vehicle_id, (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC'
        FROM contractor_work_contributions cw
        WHERE cw.organization_id = p_org_id AND cw.vehicle_id IS NOT NULL
      ) e
      WHERE e.at <= p_at
      GROUP BY e.vehicle_id
    ) c;
  END IF;

  WITH RECURSIVE st(s) AS (
    -- each listing_status this organization uses, one index probe apiece
    (SELECT ov.listing_status FROM organization_vehicles ov
     WHERE ov.organization_id = p_org_id AND ov.listing_status IS NOT NULL
     ORDER BY ov.listing_status LIMIT 1)
    UNION ALL
    SELECT (SELECT ov.listing_status FROM organization_vehicles ov
            WHERE ov.organization_id = p_org_id AND ov.listing_status > st.s
            ORDER BY ov.listing_status LIMIT 1)
    FROM st WHERE st.s IS NOT NULL
  ),
  links AS MATERIALIZED (
    SELECT n.vehicle_id, n.relationship_type, n.created_at
    FROM (
      SELECT x.* FROM st CROSS JOIN LATERAL (
        SELECT ov.vehicle_id, ov.relationship_type, ov.created_at
        FROM organization_vehicles ov
        WHERE ov.organization_id = p_org_id AND ov.listing_status = st.s
          AND coalesce(ov.user_rejected, false) = false
          AND coalesce(ov.hidden_from_public, false) = false
          AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
        ORDER BY ov.created_at DESC
        LIMIT 2000) x
      UNION ALL
      (SELECT ov.vehicle_id, ov.relationship_type, ov.created_at
       FROM organization_vehicles ov
       WHERE ov.organization_id = p_org_id AND ov.listing_status IS NULL
         AND coalesce(ov.user_rejected, false) = false
         AND coalesce(ov.hidden_from_public, false) = false
         AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
       ORDER BY ov.created_at DESC
       LIMIT 2000)
    ) n
    ORDER BY n.created_at DESC
    LIMIT 2000
  ),
  shown AS MATERIALIZED (
    -- the vehicles this caller may see, before any photo is read
    SELECT DISTINCT ON (l.vehicle_id)
      l.vehicle_id, l.relationship_type, l.created_at, v.year, v.make, v.model, v.primary_image_url
    FROM links l
    JOIN vehicles v ON v.id = l.vehicle_id
    WHERE upper(coalesce(v.make, '')) <> 'UNRESOLVED'
    ORDER BY l.vehicle_id, l.created_at DESC, l.relationship_type
  ),
  contact AS MATERIALIZED (
    SELECT c.vehicle_id, c.last_at, c.hours_24h
    FROM jsonb_to_recordset(v_contact) AS c(vehicle_id uuid, last_at timestamptz, hours_24h integer)
  ),
  ranked AS MATERIALIZED (  -- otherwise the photo lookup runs once per sort key
    SELECT s.*,
      coalesce(
        c.last_at,
        (SELECT vi.taken_at
         FROM vehicle_images_public vi
         WHERE vi.vehicle_id = s.vehicle_id
           AND vi.taken_at IS NOT NULL
           AND vi.taken_at <= p_at
           AND vehicle_image_gallery_eligible(vi)
         ORDER BY vi.taken_at DESC
         LIMIT 1)
      ) AS last_at,
      coalesce(c.hours_24h, 0) AS hours_24h
    FROM shown s
    LEFT JOIN contact c ON c.vehicle_id = s.vehicle_id
  ),
  top AS (
    SELECT r.*,
      row_number() OVER (ORDER BY relation_weight(r.last_at, p_at) DESC, r.last_at DESC NULLS LAST,
                                  r.created_at DESC, r.vehicle_id) AS pos
    FROM ranked r
    ORDER BY pos
    LIMIT greatest(1, least(p_limit, 200))
  )
  SELECT
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY t.pos) FROM top t),
    (SELECT count(DISTINCT l.vehicle_id) FROM links l),
    (SELECT count(DISTINCT x.vehicle_id) FROM (
       SELECT ov.vehicle_id
       FROM organization_vehicles ov
       JOIN vehicles v ON v.id = ov.vehicle_id
       WHERE ov.organization_id = p_org_id
         AND coalesce(ov.user_rejected, false) = false
         AND coalesce(ov.hidden_from_public, false) = false
         AND upper(coalesce(v.make, '')) <> 'UNRESOLVED'
         AND v.id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
       ORDER BY ov.vehicle_id
       LIMIT 10001) x)
  INTO v_top, v_considered, v_total;

  IF v_gps AND v_top IS NOT NULL AND EXISTS (
    SELECT 1 FROM organization_locations ol
    WHERE ol.organization_id = p_org_id AND ol.latitude IS NOT NULL AND ol.longitude IS NOT NULL
  ) THEN
    -- a cover taken at the organization's own location comes before any newer photo
    SELECT coalesce(jsonb_object_agg(t.vehicle_id, n.image_url), '{}'::jsonb) INTO v_near
    FROM (SELECT (e->>'vehicle_id')::uuid AS vehicle_id FROM jsonb_array_elements(v_top) e) t
    CROSS JOIN LATERAL (
      SELECT vi.image_url
      FROM vehicle_images vi
      WHERE vi.vehicle_id = t.vehicle_id
        AND vi.taken_at IS NOT NULL
        AND vi.latitude IS NOT NULL AND vi.longitude IS NOT NULL
        AND nullif(btrim(vi.image_url), '') IS NOT NULL
        AND vehicle_image_gallery_eligible(vi)
        AND EXISTS (
          SELECT 1 FROM organization_locations h
          WHERE h.organization_id = p_org_id
            AND abs(vi.latitude::float8 - h.latitude::float8) < 0.003
            AND abs(vi.longitude::float8 - h.longitude::float8) < 0.003)
      ORDER BY vi.taken_at DESC
      LIMIT 1
    ) n;
  END IF;

  SELECT jsonb_build_object(
    'org', (
      SELECT jsonb_build_object(
        'id', b.id,
        'name', b.business_name,
        'type', b.business_type,
        'city', b.city,
        'state', b.state)
      FROM businesses b
      WHERE b.id = p_org_id
    ),
    'as_of', p_at,
    'half_life_hours', 6,
    'dormant_below', 0.0625,
    'basis', CASE WHEN v_gps THEN jsonb_build_array('photos within 150 m of the organization''s locations') ELSE '[]'::jsonb END
      || jsonb_build_array('organization images', 'timeline events', 'contractor work'),
    'you', (
      SELECT jsonb_build_object('role', r->>'role', 'relation', r->'relation')
      FROM jsonb_array_elements(user_org_relations(auth.uid(), p_at)->'relations') r
      WHERE auth.uid() IS NOT NULL AND r->>'organization_id' = p_org_id::text
      LIMIT 1
    ),
    'vehicles', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'vehicle_id', t.vehicle_id,
        'year', t.year,
        'make', t.make,
        'model', t.model,
        'relationship_type', t.relationship_type,
        'image_url', coalesce(
          v_near->>t.vehicle_id::text,
          -- an import stamps a whole batch with one time: find the newest time, then take the batch's first photo
          (SELECT vi.image_url
           FROM vehicle_images_public vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vi.taken_at = (
               SELECT n.taken_at
               FROM vehicle_images_public n
               WHERE n.vehicle_id = t.vehicle_id
                 AND n.taken_at IS NOT NULL
                 AND vehicle_image_gallery_eligible(n)
               ORDER BY n.taken_at DESC
               LIMIT 1)
             AND vehicle_image_gallery_eligible(vi)
           LIMIT 1),
          (SELECT vi.image_url
           FROM vehicle_images_public vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vehicle_image_gallery_eligible(vi)
           ORDER BY vi.created_at DESC
           LIMIT 1),
          -- the vehicle's stored cover may be a photo the gate withholds, and a visitor's read cannot tell
          CASE WHEN v_gps THEN t.primary_image_url END
        ),
        'relation', jsonb_build_object(
          'weight', relation_weight(t.last_at, p_at),
          'state', relation_state(relation_weight(t.last_at, p_at)),
          'last_contribution_at', t.last_at,
          'contributions_24h', t.hours_24h
        )
      ) ORDER BY t.pos)
      FROM jsonb_to_recordset(v_top) AS t(vehicle_id uuid, year integer, make text, model text, relationship_type text,
        primary_image_url text, last_at timestamptz, hours_24h integer, pos bigint)
    ), '[]'::jsonb),
    'vehicles_considered', v_considered,
    'vehicles_total', v_total
  ) INTO _res;
  RETURN _res;
END;
$function$;

COMMIT;
