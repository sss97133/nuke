-- Undo 20261225010000_org_page_visible_vehicles_first: put back the two bodies that were live before it.
-- The page then fails again for visitors and for the largest organizations.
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

CREATE OR REPLACE FUNCTION public.get_org_page(p_org_id uuid, p_at timestamp with time zone DEFAULT now(), p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH org AS (
    SELECT b.id, b.business_name, b.business_type, b.city, b.state
    FROM businesses b
    WHERE b.id = p_org_id
  ),
  here AS (
    SELECT ol.latitude::float8 AS lat, ol.longitude::float8 AS lon
    FROM organization_locations ol
    WHERE ol.organization_id = p_org_id
      AND ol.latitude IS NOT NULL
      AND ol.longitude IS NOT NULL
  ),
  links AS (
    SELECT ov.vehicle_id, ov.relationship_type, ov.created_at
    FROM organization_vehicles ov
    WHERE ov.organization_id = p_org_id
      AND coalesce(ov.user_rejected, false) = false
      AND coalesce(ov.hidden_from_public, false) = false
      AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
    ORDER BY ov.created_at DESC
    LIMIT 2000
  ),
  contact AS (
    SELECT c.vehicle_id, c.last_at, c.hours_24h
    FROM org_vehicle_contact(p_org_id, p_at) c
  ),
  ranked AS (
    SELECT DISTINCT ON (l.vehicle_id)
      l.vehicle_id,
      l.relationship_type,
      l.created_at,
      coalesce(
        c.last_at,
        (SELECT vi.taken_at
         FROM vehicle_images vi
         WHERE vi.vehicle_id = l.vehicle_id
           AND vi.taken_at IS NOT NULL
           AND vi.taken_at <= p_at
           AND vehicle_image_gallery_eligible(vi)
         ORDER BY vi.taken_at DESC
         LIMIT 1)
      ) AS last_at,
      coalesce(c.hours_24h, 0) AS hours_24h
    FROM links l
    LEFT JOIN contact c USING (vehicle_id)
    ORDER BY l.vehicle_id, c.last_at DESC NULLS LAST, l.created_at DESC
  ),
  top AS (
    SELECT r.*, v.year, v.make, v.model, v.primary_image_url
    FROM ranked r
    JOIN vehicles v ON v.id = r.vehicle_id
    WHERE upper(coalesce(v.make, '')) <> 'UNRESOLVED'
      AND v.id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
    ORDER BY
      relation_weight(r.last_at, p_at) DESC,
      r.last_at DESC NULLS LAST,
      r.created_at DESC
    LIMIT greatest(1, least(p_limit, 200))
  )
  SELECT jsonb_build_object(
    'org', (
      SELECT jsonb_build_object(
        'id', o.id,
        'name', o.business_name,
        'type', o.business_type,
        'city', o.city,
        'state', o.state
      )
      FROM org o
    ),
    'as_of', p_at,
    'half_life_hours', 6,
    'dormant_below', 0.0625,
    'basis', jsonb_build_array(
      'photos within 150 m of the organization''s locations',
      'organization images',
      'timeline events',
      'contractor work'
    ),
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
          (SELECT vi.image_url
           FROM vehicle_images vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vi.taken_at IS NOT NULL
             AND vehicle_image_gallery_eligible(vi)
             AND nullif(vi.image_url, '') IS NOT NULL
           ORDER BY
             (CASE WHEN vi.latitude IS NOT NULL AND vi.longitude IS NOT NULL AND EXISTS (
                SELECT 1 FROM here h
                WHERE abs(vi.latitude::float8 - h.lat) < 0.003
                  AND abs(vi.longitude::float8 - h.lon) < 0.003
              ) THEN 1 ELSE 0 END) DESC,
             vi.taken_at DESC
           LIMIT 1),
          (SELECT vi.image_url
           FROM vehicle_images vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vehicle_image_gallery_eligible(vi)
             AND nullif(vi.image_url, '') IS NOT NULL
           ORDER BY vi.created_at DESC
           LIMIT 1),
          t.primary_image_url
        ),
        'relation', jsonb_build_object(
          'weight', relation_weight(t.last_at, p_at),
          'state', relation_state(relation_weight(t.last_at, p_at)),
          'last_contribution_at', t.last_at,
          'contributions_24h', t.hours_24h
        )
      ) ORDER BY
        relation_weight(t.last_at, p_at) DESC,
        t.last_at DESC NULLS LAST,
        t.created_at DESC)
      FROM top t
    ), '[]'::jsonb),
    'vehicles_considered', (SELECT count(DISTINCT vehicle_id) FROM links),
    'vehicles_total', (
      SELECT count(DISTINCT x.vehicle_id)
      FROM (
        SELECT ov.vehicle_id
        FROM organization_vehicles ov
        JOIN vehicles v ON v.id = ov.vehicle_id
        WHERE ov.organization_id = p_org_id
          AND coalesce(ov.user_rejected, false) = false
          AND coalesce(ov.hidden_from_public, false) = false
          AND upper(coalesce(v.make, '')) <> 'UNRESOLVED'
          AND v.id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
        LIMIT 10001
      ) x
    )
  )
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;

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
      WHERE ov.organization_id = p_org_id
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

COMMIT;
