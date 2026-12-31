-- A ship can declare AIS 90, 99, 89 or omit the type and still be a yacht.
-- The 30 Dec bay read contained eight such yachts. A tender with a valid IMO
-- and several passenger ships in the same read are not classification evidence.
-- Keep the broadcast type. Accept only the reviewed ship-type document through
-- the existing profile writer, attached to the same IMO. No match by name.
-- Both the St Barth chart and its day totals apply the same qualification.
-- Keep 24-200 m, tender radio exclusions, last stays and source expiry intact.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '8s';

-- The radio can be heard long after the last position. Retain the time
-- and the reference point from this observation, never from another visit,
-- an AIS namesake, or a changing hull profile. No backfill on old rows.
ALTER TABLE island.vessel_position
  ADD COLUMN position_at timestamptz,
  ADD COLUMN to_bow smallint,
  ADD COLUMN to_stern smallint,
  ADD COLUMN to_port smallint,
  ADD COLUMN to_starboard smallint,
  ADD CONSTRAINT vessel_position_clock CHECK (
    position_at IS NULL OR (method = 'poll' AND isfinite(position_at) AND position_at <= seen)),
  ADD CONSTRAINT vessel_position_antenna CHECK (
    num_nonnulls(to_bow, to_stern, to_port, to_starboard) = 0 OR
    (method = 'poll' AND num_nonnulls(to_bow, to_stern, to_port, to_starboard) = 4
     AND to_bow BETWEEN 0 AND 510 AND to_stern BETWEEN 0 AND 510
     AND to_port BETWEEN 0 AND 62 AND to_starboard BETWEEN 0 AND 62
     AND (to_bow > 0 OR to_port > 0)
     AND to_port + to_starboard BETWEEN 1 AND (to_bow + to_stern - 1)));
COMMENT ON COLUMN island.vessel_position.position_at IS 'Time of the actual AIS position, if supplied. seen is when any message from this vessel was last heard.';
COMMENT ON COLUMN island.vessel_position.to_bow IS 'AIS A, metres from the reported point to the bow.';
COMMENT ON COLUMN island.vessel_position.to_stern IS 'AIS B, metres from the reported point to the stern.';
COMMENT ON COLUMN island.vessel_position.to_port IS 'AIS C, metres from the reported point to port.';
COMMENT ON COLUMN island.vessel_position.to_starboard IS 'AIS D, metres from the reported point to starboard.';

CREATE OR REPLACE FUNCTION public.island_land_vessel_positions(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; n_heading int; v_bad int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_positions: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_positions', true);
  SELECT x.mmsi INTO v_bad FROM jsonb_to_recordset(p) AS x(mmsi int)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel_mmsi m WHERE m.mmsi = x.mmsi) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_positions: unknown mmsi %', v_bad USING ERRCODE = '23503';
  END IF;
  INSERT INTO island.vessel_source (code, credit)
  SELECT DISTINCT ON (x.source) x.source, x.credit
  FROM jsonb_to_recordset(p) AS x(source text, credit text)
  WHERE x.source IS NOT NULL AND x.credit IS NOT NULL
  ORDER BY x.source, x.credit
  ON CONFLICT (code) DO NOTHING;
  INSERT INTO island.vessel_position (vessel_id, seen, mmsi, lat, lon, speed_kn, nav_status, destination, source, method, document_id, heading,
      position_at, to_bow, to_stern, to_port, to_starboard)
  SELECT m.vessel_id, x.seen, x.mmsi, x.lat, x.lon, x.speed_kn, x.nav_status, nullif(btrim(x.destination), ''), x.source,
         x.method, x.document_id, x.heading,
         x.position_at, x.to_bow, x.to_stern, x.to_port, x.to_starboard
  FROM jsonb_to_recordset(p) AS x(mmsi int, seen timestamptz, lat numeric, lon numeric, speed_kn numeric,
                                  nav_status smallint, destination text, source text, method text, document_id uuid, heading numeric,
                                  position_at timestamptz, to_bow smallint, to_stern smallint, to_port smallint, to_starboard smallint)
  CROSS JOIN LATERAL (SELECT e.vessel_id FROM island.vessel_mmsi e WHERE e.mmsi = x.mmsi
                      ORDER BY e.last_heard DESC LIMIT 1) m
  ON CONFLICT (vessel_id, seen) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  -- fixes landed before the heading was kept: a repeat read of the same fix fills it, and never changes one that is there
  UPDATE island.vessel_position c SET heading = x.heading
  FROM jsonb_to_recordset(p) AS x(mmsi int, seen timestamptz, heading numeric), island.vessel_mmsi m
  WHERE x.heading IS NOT NULL AND m.mmsi = x.mmsi AND c.vessel_id = m.vessel_id AND c.mmsi = x.mmsi AND c.seen = x.seen AND c.heading IS NULL;
  GET DIAGNOSTICS n_heading = ROW_COUNT;
  RETURN jsonb_build_object('positions_inserted', n, 'headings_filled', n_heading, 'positions_seen', jsonb_array_length(p));
END
$$;

COMMENT ON FUNCTION public.island_land_vessel_positions(jsonb) IS
'Sanctioned position writer. One observed row per vessel and seen time. A poll can include position_at and four antenna offsets in metres. Only missing heading is filled on replay. service_role only.';

CREATE OR REPLACE VIEW public.v_island_vessel WITH (security_invoker = true) AS
WITH f AS (
  SELECT p.vessel_id, p.seen, p.near_island,
         (p.near_island IS DISTINCT FROM lag(p.near_island) OVER w
          OR p.seen - lag(p.seen) OVER w > interval '72 hours')::int AS starts
  FROM island.vessel_position p
  WINDOW w AS (PARTITION BY p.vessel_id ORDER BY p.seen)
), g AS (
  SELECT f.*, sum(f.starts) OVER (PARTITION BY f.vessel_id ORDER BY f.seen) AS run FROM f
), r AS (
  SELECT g.vessel_id, g.run, min(g.seen) AS first_heard, max(g.seen) AS last_heard,
         g.run = max(max(g.run)) OVER (PARTITION BY g.vessel_id) AS is_last, g.near_island
  FROM g GROUP BY g.vessel_id, g.run, g.near_island
), s AS (
  SELECT DISTINCT ON (r.vessel_id) r.vessel_id, r.first_heard, r.last_heard, r.is_last
  FROM r WHERE r.near_island ORDER BY r.vessel_id, r.run DESC
)
SELECT v.id AS vessel_id, v.name, coalesce(pr.rig, CASE v.ais_type WHEN 36 THEN 'sail' ELSE 'motor' END) AS rig,
       v.length_m, v.beam_m, v.flag,
       (CASE WHEN sh.shown THEN p.lat END)::numeric(8,5) AS lat, (CASE WHEN sh.shown THEN p.lon END)::numeric(8,5) AS lon, s.first_heard, s.last_heard,
       CASE WHEN NOT s.is_last THEN 'left'
            WHEN s.last_heard > now() - interval '48 hours' THEN 'heard_here'
            ELSE 'not_heard_lately' END AS presence,
       o.value AS reported_owner, o.wording AS owner_wording, o.source_name AS owner_source,
       o.source_url AS owner_source_url, o.source_date AS owner_source_date,
       t.value AS support_vessel_to, src.credit AS position_credit,
       pr.builder,
       pr.built,
       pr.refit,
       pr.former_names,
       pr.exterior_designer,
       pr.interior_designer,
       pr.source_length_m AS profile_length_m,
       pr.gross_tons,
       pr.guests,
       pr.cabins,
       pr.crew,
       pr.top_speed_kn,
       pr.range_nm,
       pr.charter_status,
       pr.rate_low,
       pr.rate_high,
       pr.rate_currency,
       pr.rate_season,
       pr.toys,
       pr.tenders,
       pr.photos,
       pr.photo_credit,
       pr.source_name AS profile_source,
       pr.source_url AS profile_source_url,
       pr.read_date AS profile_read_date,
       ch.value AS charter_company,
       ch.source_url AS charter_source_url,
       st.stories,
       pv.last_heard AS previous_visit,
       pr.pin_url,
       yr.marks AS year_marks,
       yr.ends AS year_ends,
       se.seasons_at_least,
       se.seasons,
       se.sources AS season_sources,
       (CASE WHEN sh.shown THEN p.heading END)::numeric(4,1) AS heading,
       md.model_url,
       md.model_bytes,
       md.pin_url AS model_pin_url,
       md.plan_url AS model_plan_url,
       md.plan_length_m AS model_plan_length_m,
       md.plan_beam_m AS model_plan_beam_m,
       CASE WHEN s.is_last AND sh.shown AND src.credit IS NOT NULL THEN p.position_at END AS fix_at,
       CASE WHEN s.is_last AND sh.shown AND src.credit IS NOT NULL AND p.heading IS NOT NULL
              AND p.to_bow + p.to_stern = v.length_m AND p.to_port + p.to_starboard = v.beam_m
            THEN ARRAY[p.to_bow, p.to_stern, p.to_port, p.to_starboard] END AS ais_reference_m
FROM s
JOIN island.vessel v ON v.id = s.vessel_id
JOIN island.vessel_position p ON p.vessel_id = s.vessel_id AND p.seen = s.last_heard
LEFT JOIN island.vessel_source src ON src.code = p.source
CROSS JOIN LATERAL (
  SELECT src.share_ends_on IS NULL OR (now() AT TIME ZONE 'America/St_Barthelemy')::date < src.share_ends_on AS shown) sh
LEFT JOIN LATERAL (
  SELECT c.* FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'reported_owner' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')
  ORDER BY c.source_date DESC, c.landed_at DESC LIMIT 1) o ON true
LEFT JOIN LATERAL (
  SELECT c.value FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'support_vessel_to' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')
  ORDER BY c.source_date DESC, c.landed_at DESC LIMIT 1) t ON true
LEFT JOIN LATERAL (
  SELECT q.* FROM island.vessel_profile q WHERE q.vessel_id = v.id AND q.status = 'attached'
  ORDER BY q.read_date DESC, q.landed_at DESC LIMIT 1) pr ON true
LEFT JOIN LATERAL (
  SELECT c.value, c.source_url FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'charter_company' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')
  ORDER BY c.source_date DESC, c.landed_at DESC LIMIT 1) ch ON true
LEFT JOIN LATERAL (
  SELECT jsonb_agg(jsonb_build_object('text', c.value, 'source', c.source_name, 'url', c.source_url) ORDER BY c.source_date DESC, c.id) AS stories
  FROM island.vessel_claim c
  WHERE c.vessel_id = v.id AND c.kind = 'story' AND c.status = 'attached' AND c.source_class IN ('press', 'broker')) st ON true
LEFT JOIN LATERAL (
  SELECT max(e.last_heard) AS last_heard FROM r e
  WHERE e.vessel_id = v.id AND e.near_island AND e.last_heard < s.first_heard
    AND EXISTS (SELECT 1 FROM r away WHERE away.vessel_id = v.id AND NOT away.near_island
                  AND away.first_heard > e.last_heard AND away.last_heard < s.first_heard)) pv ON true
LEFT JOIN island.vessel_model md ON md.vessel_id = v.id AND md.status = 'attached' AND md.grade IN ('good', 'fair')
  AND md.photos_used >= 2
LEFT JOIN island.v_vessel_season se ON se.vessel_id = v.id
CROSS JOIN LATERAL (
  SELECT t.today AS ends,
         string_agg(CASE d.state WHEN 'here' THEN 'h' WHEN 'elsewhere' THEN 'e' ELSE '.' END, '' ORDER BY n.n DESC) AS marks
  FROM (SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS today) t
  CROSS JOIN generate_series(0, 364) AS n(n)
  LEFT JOIN island.vessel_day d ON d.vessel_id = v.id AND d.day = t.today - n.n
  GROUP BY t.today) yr
WHERE (v.ais_type IN (36, 37) OR EXISTS (
        SELECT 1 FROM island.vessel_profile y
        JOIN island.document doc ON doc.id = y.document_id
        WHERE y.vessel_id = v.id AND y.source_imo = v.imo AND y.status = 'attached'
          AND y.source_length_m BETWEEN 24 AND 200 AND y.rig IN ('sail', 'motor')
          AND doc.path = 'scripts/island/reviewed_yacht_types.json')) AND v.length_m BETWEEN 24 AND 200
  AND p.mmsi NOT BETWEEN 980000000 AND 989999999
  AND s.last_heard > now() - interval '120 days';
-- replacing the view with (security_invoker = true) set the option again: it reads island.* as its owner, read-only
ALTER VIEW public.v_island_vessel RESET (security_invoker);
REVOKE ALL ON public.v_island_vessel FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_vessel TO anon, authenticated, service_role;
COMMENT ON COLUMN public.v_island_vessel.fix_at IS 'Time of the last reported coordinate when supplied by the feed, independent of last_heard. Never pass on after a departure or source expiry.';
COMMENT ON COLUMN public.v_island_vessel.ais_reference_m IS 'Distances from the broadcast reference to bow, stern, port and starboard in metres, only for a matching, shareable oriented fix.';
COMMENT ON COLUMN public.v_island_vessel.lat IS 'Where she was last heard. Null once the network that heard her no longer lets it be passed on (island.vessel_source.share_ends_on).';
COMMENT ON COLUMN public.v_island_vessel.lon IS 'As lat.';
COMMENT ON COLUMN public.v_island_vessel.heading IS 'Degrees from true north the bow pointed at last_heard; null when not broadcast, or as lat.';

CREATE OR REPLACE VIEW public.v_island_vessel_day WITH (security_invoker = true) AS
WITH d AS (
  SELECT (r.newest_seen AT TIME ZONE 'America/St_Barthelemy')::date AS day, max(r.newest_seen) AS as_of
  FROM island.vessel_read r WHERE r.box = 'bay' AND r.status = 'ok' AND r.newest_seen IS NOT NULL GROUP BY 1
), h AS (
  SELECT DISTINCT (p.seen AT TIME ZONE 'America/St_Barthelemy')::date AS day, v.id, v.length_m
  FROM island.vessel_position p JOIN island.vessel v ON v.id = p.vessel_id
  WHERE p.near_island AND (v.ais_type IN (36, 37) OR EXISTS (
        SELECT 1 FROM island.vessel_profile y
        JOIN island.document doc ON doc.id = y.document_id
        WHERE y.vessel_id = v.id AND y.source_imo = v.imo AND y.status = 'attached'
          AND y.source_length_m BETWEEN 24 AND 200 AND y.rig IN ('sail', 'motor')
          AND doc.path = 'scripts/island/reviewed_yacht_types.json')) AND v.length_m BETWEEN 24 AND 200
    AND p.mmsi NOT BETWEEN 980000000 AND 989999999
)
SELECT d.day, count(h.id)::int AS yachts_24m, count(h.id) FILTER (WHERE h.length_m >= 40)::int AS yachts_40m,
       count(h.id) FILTER (WHERE h.length_m >= 60)::int AS yachts_60m, d.as_of
FROM d LEFT JOIN h ON h.day = d.day GROUP BY d.day, d.as_of;
ALTER VIEW public.v_island_vessel_day RESET (security_invoker);
REVOKE ALL ON public.v_island_vessel_day FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_vessel_day TO anon, authenticated, service_role;
COMMIT;
