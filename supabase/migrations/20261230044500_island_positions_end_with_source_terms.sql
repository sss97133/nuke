-- A yacht's position is shown only while the network that heard her lets it be passed on.
--
-- Missing link: island.vessel_source keeps the credit each radio network requires and nothing about how long it allows
-- its positions to be shown. From 1 January 2027 AISHub allows no redistribution
-- (https://openwaters.io/updates/ais-coverage-is-changing/, read 2026-12-30). On 2026-12-30 its positions stand behind 88 of the
-- 132 yachts in v_island_vessel, and behind 1 of the 30 heard near the island in the last day; a station's own receiver
-- heard the other 29.
--
-- vessel_source gains the day sharing ends and the notice that says so. From that day, by the island's clock, v_island_vessel
-- gives lat, lon and heading as null for a yacht last heard through that network. The row stays: name, page, 3D model, when
-- she was last heard, whether she left. Nothing kept is deleted, and a position heard later by another network shows again.
-- Reader: the St Barth app needs its build after 1798484727 to read a null position; an older one keeps its saved list.
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

ALTER TABLE island.vessel_source
  ADD COLUMN share_ends_on date,
  ADD COLUMN terms_url text,
  ADD CONSTRAINT vessel_source_end_has_a_notice CHECK (share_ends_on IS NULL OR (terms_url IS NOT NULL AND terms_url ~ '^https://'));
COMMENT ON COLUMN island.vessel_source.share_ends_on IS 'First day, island time, on which its positions may no longer be passed on. Null: no end is known.';
COMMENT ON COLUMN island.vessel_source.terms_url IS 'The notice or terms that say so.';
INSERT INTO island.vessel_source (code, credit, share_ends_on, terms_url)
VALUES ('aishub', 'Open Waters AIS (https://openwaters.io/ais/). AISHub (https://www.aishub.net)', '2027-01-01',
        'https://openwaters.io/updates/ais-coverage-is-changing/')
ON CONFLICT (code) DO UPDATE SET share_ends_on = EXCLUDED.share_ends_on, terms_url = EXCLUDED.terms_url;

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
       md.plan_beam_m AS model_plan_beam_m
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
WHERE v.ais_type IN (36, 37) AND v.length_m BETWEEN 24 AND 200
  AND p.mmsi NOT BETWEEN 980000000 AND 989999999
  AND s.last_heard > now() - interval '120 days';
-- replacing the view with (security_invoker = true) set the option again: it reads island.* as its owner, read-only
ALTER VIEW public.v_island_vessel RESET (security_invoker);
REVOKE ALL ON public.v_island_vessel FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_vessel TO anon, authenticated, service_role;
COMMENT ON COLUMN public.v_island_vessel.lat IS 'Where she was last heard. Null once the network that heard her no longer lets it be passed on (island.vessel_source.share_ends_on).';
COMMENT ON COLUMN public.v_island_vessel.lon IS 'As lat.';
COMMENT ON COLUMN public.v_island_vessel.heading IS 'Degrees from true north the bow pointed at last_heard; null when not broadcast, or as lat.';
COMMIT;
