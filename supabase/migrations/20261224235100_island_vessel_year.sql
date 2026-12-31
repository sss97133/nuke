-- island: a yacht's year and its seasons at St Barth, and the picture its map pin uses.
--
-- Grain and keys
--   island.vessel_day       one row per (vessel, day): heard here, or heard only elsewhere. A day with no row is a day
--                           with no signal, which is not the same as away. No place is kept for elsewhere. One fix near
--                           the island makes the day 'here' and a later file cannot take that back.
--   island.vessel_season    one row per (vessel, season range, source): a publication that puts the vessel at the island.
--                           A season is named by the year it starts in (2025 = winter 2025-26). One season is an itemised
--                           row; "at least four of the last five years" is a range row. Attached only when the hull is
--                           proven, else held: yachts sell, rename and share names, so a name alone attaches nothing.
--   island.v_vessel_season  the fold: itemised seasons, plus November-to-April days heard here, plus what a range adds
--                           beyond them. Always "at least".
-- Changes: island.vessel_profile gains pin_url, its writer is replaced whole to carry it, and public.v_island_vessel
-- gains columns at the end. Touches island.* and that view only.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE island.vessel_day (
  vessel_id    uuid NOT NULL REFERENCES island.vessel(id),
  day          date NOT NULL,
  state        text NOT NULL CHECK (state IN ('here', 'elsewhere')),
  document_id  uuid NOT NULL REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vessel_id, day)
);
COMMENT ON TABLE island.vessel_day IS 'One yacht, one day: whether it was heard by radio, and whether that was at St Barth. No row = no signal that day, which is not "away". public.v_island_vessel_day is another thing: how many yachts were here per day.';
COMMENT ON COLUMN island.vessel_day.vessel_id IS 'Hull.';
COMMENT ON COLUMN island.vessel_day.day IS 'Calendar day in St Barth.';
COMMENT ON COLUMN island.vessel_day.state IS 'here (at least one fix near the island) | elsewhere (heard, never near the island). Where elsewhere is not kept.';
COMMENT ON COLUMN island.vessel_day.document_id IS 'Witness: the raw read or track archive.';
COMMENT ON COLUMN island.vessel_day.landed_at IS 'When the row was written.';

CREATE TABLE island.vessel_season (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vessel_id        uuid NOT NULL REFERENCES island.vessel(id),
  season_from      smallint NOT NULL CHECK (season_from BETWEEN 1950 AND 2100),
  season_to        smallint NOT NULL CHECK (season_to BETWEEN 1950 AND 2100),
  at_least         smallint NOT NULL DEFAULT 1,
  occasion         text,
  source_name      text NOT NULL,
  source_url       text NOT NULL CHECK (source_url ~ '^https?://'),
  source_date      date NOT NULL,
  printed_name     text NOT NULL,
  source_length_m  numeric(5,1),
  source_imo       integer,
  source_here_on   date,
  status           text NOT NULL CHECK (status IN ('attached', 'held')),
  status_reason    text,
  document_id      uuid NOT NULL REFERENCES island.document(id),
  landed_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vessel_season_key UNIQUE (vessel_id, season_from, season_to, source_url),
  CONSTRAINT vessel_season_range CHECK (season_to >= season_from AND at_least BETWEEN 1 AND season_to - season_from + 1),
  CONSTRAINT vessel_season_reason CHECK (status = 'attached' OR status_reason IS NOT NULL)
);
COMMENT ON TABLE island.vessel_season IS 'A publication that puts a vessel at St Barth in a season, or in at least so many of a range of seasons.';
COMMENT ON COLUMN island.vessel_season.id IS 'Surrogate key.';
COMMENT ON COLUMN island.vessel_season.vessel_id IS 'Hull.';
COMMENT ON COLUMN island.vessel_season.season_from IS 'First season, by the year it starts in: 2025 is winter 2025-26.';
COMMENT ON COLUMN island.vessel_season.season_to IS 'Last season of the range; the same as season_from for one season.';
COMMENT ON COLUMN island.vessel_season.at_least IS 'How many seasons of the range the source says, at the least.';
COMMENT ON COLUMN island.vessel_season.occasion IS 'What the source reports on, such as New Year''s Eve.';
COMMENT ON COLUMN island.vessel_season.source_name IS 'Publication.';
COMMENT ON COLUMN island.vessel_season.source_url IS 'The page.';
COMMENT ON COLUMN island.vessel_season.source_date IS 'Publication date, or the day it was read when it prints none.';
COMMENT ON COLUMN island.vessel_season.printed_name IS 'Vessel name as the source prints it.';
COMMENT ON COLUMN island.vessel_season.source_length_m IS 'Length the source prints: checked against the hull.';
COMMENT ON COLUMN island.vessel_season.source_imo IS 'IMO number the source prints, if any.';
COMMENT ON COLUMN island.vessel_season.source_here_on IS 'A day the source puts the vessel in the bay: proves the hull when we heard the only hull of that name here within three days of it.';
COMMENT ON COLUMN island.vessel_season.status IS 'attached | held (hull not proven, or not built yet).';
COMMENT ON COLUMN island.vessel_season.status_reason IS 'Why it is held.';
COMMENT ON COLUMN island.vessel_season.document_id IS 'Witness: the saved list the row was read into.';
COMMENT ON COLUMN island.vessel_season.landed_at IS 'When the row was written.';

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['vessel_day', 'vessel_season'] LOOP
    EXECUTE format('ALTER TABLE island.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON island.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON island.%I TO service_role', t);
  END LOOP;
END
$$;

ALTER TABLE island.vessel_profile ADD COLUMN pin_url text CHECK (pin_url ~ '^https://');
ALTER TABLE island.vessel_profile ADD CONSTRAINT vessel_profile_pin_credit CHECK (pin_url IS NULL OR photo_credit IS NOT NULL);
COMMENT ON COLUMN island.vessel_profile.pin_url IS 'The vessel cut out of one of the photos, for the map. photo_credit covers it.';

-- ---------------------------------------------------------------------------------------------------------- writers
CREATE FUNCTION public.island_land_vessel_days(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_bad text; n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_days: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_days', true);
  SELECT coalesce(x.mmsi::text, '(none)') INTO v_bad FROM jsonb_to_recordset(p) AS x(mmsi int)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel_mmsi e WHERE e.mmsi = x.mmsi) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_days: unknown MMSI %', v_bad USING ERRCODE = '23503';
  END IF;
  INSERT INTO island.vessel_day AS c (vessel_id, day, state, document_id)
  SELECT DISTINCT ON (e.vessel_id, x.day) e.vessel_id, x.day, x.state, x.document_id
  FROM jsonb_to_recordset(p) AS x(mmsi int, day date, state text, document_id uuid)
  CROSS JOIN LATERAL (SELECT m.vessel_id FROM island.vessel_mmsi m WHERE m.mmsi = x.mmsi ORDER BY m.last_heard DESC LIMIT 1) e
  ORDER BY e.vessel_id, x.day, x.state = 'here' DESC
  ON CONFLICT (vessel_id, day) DO UPDATE SET state = 'here', document_id = EXCLUDED.document_id
  WHERE c.state = 'elsewhere' AND EXCLUDED.state = 'here';
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('days_written', n, 'days_seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_days(jsonb) IS 'Sanctioned writer for island.vessel_day. p = [{mmsi, day, state, document_id}]. A day once here stays here. service_role only.';

CREATE FUNCTION public.island_land_vessel_seasons(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_bad text; n int; n_held int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_seasons: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_seasons', true);
  SELECT coalesce(x.vessel_key, '(none)') INTO v_bad FROM jsonb_to_recordset(p) AS x(vessel_key text)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel v WHERE v.vessel_key = x.vessel_key) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_seasons: unknown vessel %', v_bad USING ERRCODE = '23503';
  END IF;
  WITH w AS (
    INSERT INTO island.vessel_season AS c (vessel_id, season_from, season_to, at_least, occasion, source_name, source_url, source_date,
                                           printed_name, source_length_m, source_imo, source_here_on, status, status_reason, document_id)
    SELECT v.id, x.season_from, x.season_to, coalesce(x.at_least, 1), x.occasion, x.source_name, x.source_url, x.source_date,
           x.printed_name, x.source_length_m, x.source_imo, x.source_here_on,
           CASE WHEN i.ok AND b.ok THEN 'attached' ELSE 'held' END,
           CASE WHEN NOT i.ok THEN 'hull not proven: ' || CASE
                  WHEN x.source_imo IS NOT NULL AND v.imo IS NOT NULL THEN 'source prints IMO ' || x.source_imo
                  WHEN x.source_length_m IS NOT NULL THEN format('source prints %s m, the vessel is %s m', x.source_length_m, coalesce(pr.source_length_m, v.length_m))
                  WHEN x.source_here_on IS NOT NULL THEN 'not the only hull of that name, or not heard here around ' || x.source_here_on
                  ELSE 'no IMO number, length or day to check it with' END
                WHEN NOT b.ok THEN format('built %s: too new for %s of %s to %s', pr.built, coalesce(x.at_least, 1), x.season_from, x.season_to) END,
           x.document_id
    FROM jsonb_to_recordset(p) AS x(vessel_key text, season_from smallint, season_to smallint, at_least smallint, occasion text,
                                    source_name text, source_url text, source_date date, printed_name text, source_length_m numeric(5,1),
                                    source_imo integer, source_here_on date, document_id uuid)
    JOIN island.vessel v ON v.vessel_key = x.vessel_key
    LEFT JOIN LATERAL (SELECT q.built, q.source_length_m FROM island.vessel_profile q WHERE q.vessel_id = v.id AND q.status = 'attached'
                       ORDER BY q.read_date DESC, q.landed_at DESC LIMIT 1) pr ON true
    CROSS JOIN LATERAL (SELECT CASE
        WHEN x.source_imo IS NOT NULL AND v.imo IS NOT NULL THEN x.source_imo = v.imo
        WHEN x.source_length_m IS NOT NULL THEN
          coalesce(abs(x.source_length_m - coalesce(pr.source_length_m, v.length_m)) <= greatest(3.0, 0.03 * v.length_m), false)
        ELSE regexp_replace(upper(x.printed_name), '[^A-Z0-9]', '', 'g') = regexp_replace(upper(v.name), '[^A-Z0-9]', '', 'g')
             AND EXISTS (SELECT 1 FROM island.vessel_day d WHERE d.vessel_id = v.id AND d.state = 'here'
                           AND d.day BETWEEN x.source_here_on - 3 AND x.source_here_on + 3)
             AND NOT EXISTS (SELECT 1 FROM island.vessel o WHERE o.id <> v.id AND o.ais_type IN (36, 37)
                               AND regexp_replace(upper(o.name), '[^A-Z0-9]', '', 'g') = regexp_replace(upper(v.name), '[^A-Z0-9]', '', 'g'))
        END IS TRUE AS ok) i
    CROSS JOIN LATERAL (SELECT pr.built IS NULL OR x.season_to - greatest(x.season_from, pr.built) + 1 >= coalesce(x.at_least, 1) AS ok) b
    ON CONFLICT ON CONSTRAINT vessel_season_key DO UPDATE SET
      at_least = EXCLUDED.at_least, occasion = EXCLUDED.occasion, source_name = EXCLUDED.source_name, source_date = EXCLUDED.source_date,
      printed_name = EXCLUDED.printed_name, source_length_m = EXCLUDED.source_length_m, source_imo = EXCLUDED.source_imo,
      source_here_on = EXCLUDED.source_here_on, status = EXCLUDED.status, status_reason = EXCLUDED.status_reason,
      document_id = EXCLUDED.document_id
    WHERE (c.at_least, c.occasion, c.source_name, c.source_date, c.printed_name, c.source_length_m, c.source_imo, c.source_here_on, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.at_least, EXCLUDED.occasion, EXCLUDED.source_name, EXCLUDED.source_date, EXCLUDED.printed_name,
                        EXCLUDED.source_length_m, EXCLUDED.source_imo, EXCLUDED.source_here_on, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('seasons_written', n, 'seasons_held', n_held);
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_seasons(jsonb) IS 'Sanctioned writer for island.vessel_season. p = [{vessel_key, season_from, season_to, at_least, occasion, source_name, source_url, source_date, printed_name, source_length_m, source_imo, source_here_on, document_id}]. Attached when the IMO number agrees; else when the printed length does; else, with neither printed, when the only hull of that name was heard here within three days of source_here_on. Held too when the hull was built too late. Land days and profiles first. service_role only.';

CREATE OR REPLACE FUNCTION public.island_land_vessel_profiles(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_bad text; n int; n_held int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_profiles: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_profiles', true);
  SELECT coalesce(x.vessel_key, '(none)') INTO v_bad FROM jsonb_to_recordset(p) AS x(vessel_key text)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel v WHERE v.vessel_key = x.vessel_key) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_profiles: unknown vessel %', v_bad USING ERRCODE = '23503';
  END IF;
  WITH w AS (
    INSERT INTO island.vessel_profile AS c (vessel_id, source_name, source_url, read_date, source_length_m, source_beam_m, source_imo, rig, builder, built, refit,
                                            former_names, exterior_designer, interior_designer, gross_tons, guests, cabins, crew, top_speed_kn, range_nm,
                                            charter_status, rate_low, rate_high, rate_currency, rate_season, toys, tenders, photos, photo_credit, pin_url,
                                            status, status_reason, document_id)
    SELECT v.id, x.source_name, x.source_url, x.read_date, x.source_length_m, x.source_beam_m, x.source_imo, x.rig, x.builder,
           x.built, x.refit, x.former_names, x.exterior_designer, x.interior_designer, x.gross_tons, x.guests, x.cabins,
           x.crew, x.top_speed_kn, x.range_nm, x.charter_status, x.rate_low, x.rate_high, x.rate_currency, x.rate_season,
           x.toys, x.tenders, x.photos, x.photo_credit, x.pin_url,
           CASE WHEN i.ok THEN 'attached' ELSE 'held' END,
           CASE WHEN i.ok THEN NULL
                WHEN x.source_imo IS NOT NULL AND v.imo IS NOT NULL THEN 'page is about IMO ' || x.source_imo
                ELSE format('page prints %s x %s m, the vessel broadcasts %s x %s m', coalesce(x.source_length_m::text, '?'),
                            coalesce(x.source_beam_m::text, '?'), coalesce(v.length_m::text, '?'), coalesce(v.beam_m::text, '?')) END,
           x.document_id
    FROM jsonb_to_recordset(p) AS x(vessel_key text, source_name text, source_url text, read_date date, source_length_m numeric(5,1), source_beam_m numeric(5,1),
                                    source_imo integer, rig text, builder text, built smallint, refit smallint, former_names text[],
                                    exterior_designer text, interior_designer text, gross_tons integer, guests smallint, cabins smallint, crew
                                    smallint, top_speed_kn numeric(4,1), range_nm integer, charter_status text, rate_low integer, rate_high integer,
                                    rate_currency text, rate_season text, toys text[], tenders text[], photos text[], photo_credit text, pin_url text,
                                    document_id uuid)
    JOIN island.vessel v ON v.vessel_key = x.vessel_key
    CROSS JOIN LATERAL (SELECT CASE WHEN x.source_imo IS NOT NULL AND v.imo IS NOT NULL THEN x.source_imo = v.imo
                                    ELSE coalesce(abs(x.source_length_m - v.length_m) <= greatest(2.0, 0.03 * v.length_m)
                                                  AND abs(x.source_beam_m - v.beam_m) <= 1.5, false) END AS ok) i
    ON CONFLICT ON CONSTRAINT vessel_profile_key DO UPDATE SET
      source_name = EXCLUDED.source_name, read_date = EXCLUDED.read_date, source_length_m = EXCLUDED.source_length_m,
      source_beam_m = EXCLUDED.source_beam_m, source_imo = EXCLUDED.source_imo, rig = EXCLUDED.rig, builder =
      EXCLUDED.builder, built = EXCLUDED.built, refit = EXCLUDED.refit, former_names = EXCLUDED.former_names,
      exterior_designer = EXCLUDED.exterior_designer, interior_designer = EXCLUDED.interior_designer, gross_tons =
      EXCLUDED.gross_tons, guests = EXCLUDED.guests, cabins = EXCLUDED.cabins, crew = EXCLUDED.crew, top_speed_kn =
      EXCLUDED.top_speed_kn, range_nm = EXCLUDED.range_nm, charter_status = EXCLUDED.charter_status, rate_low =
      EXCLUDED.rate_low, rate_high = EXCLUDED.rate_high, rate_currency = EXCLUDED.rate_currency, rate_season =
      EXCLUDED.rate_season, toys = EXCLUDED.toys, tenders = EXCLUDED.tenders, photos = EXCLUDED.photos, photo_credit =
      EXCLUDED.photo_credit, pin_url = EXCLUDED.pin_url, status = EXCLUDED.status, status_reason = EXCLUDED.status_reason, document_id =
      EXCLUDED.document_id
    WHERE (c.source_name, c.read_date, c.source_length_m, c.source_beam_m, c.source_imo, c.rig, c.builder, c.built,
           c.refit, c.former_names, c.exterior_designer, c.interior_designer, c.gross_tons, c.guests, c.cabins, c.crew,
           c.top_speed_kn, c.range_nm, c.charter_status, c.rate_low, c.rate_high, c.rate_currency, c.rate_season, c.toys,
           c.tenders, c.photos, c.photo_credit, c.pin_url, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.source_name, EXCLUDED.read_date, EXCLUDED.source_length_m, EXCLUDED.source_beam_m, EXCLUDED.source_imo,
                        EXCLUDED.rig, EXCLUDED.builder, EXCLUDED.built, EXCLUDED.refit, EXCLUDED.former_names,
                        EXCLUDED.exterior_designer, EXCLUDED.interior_designer, EXCLUDED.gross_tons, EXCLUDED.guests, EXCLUDED.cabins,
                        EXCLUDED.crew, EXCLUDED.top_speed_kn, EXCLUDED.range_nm, EXCLUDED.charter_status, EXCLUDED.rate_low,
                        EXCLUDED.rate_high, EXCLUDED.rate_currency, EXCLUDED.rate_season, EXCLUDED.toys, EXCLUDED.tenders,
                        EXCLUDED.photos, EXCLUDED.photo_credit, EXCLUDED.pin_url, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('profiles_written', n, 'profiles_held', n_held);
END
$$;

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['island_land_vessel_days', 'island_land_vessel_seasons'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM PUBLIC', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(jsonb) TO service_role', f);
  END LOOP;
END
$$;

-- ------------------------------------------------------------------------------------------------------------- folds
-- runs as its owner: public.v_island_vessel reads it for anon, and an invoker view would check anon's own rights
CREATE VIEW island.v_vessel_season AS
WITH heard AS (
  SELECT DISTINCT d.vessel_id, (extract(year FROM d.day) - (extract(month FROM d.day) < 5)::int)::smallint AS season
  FROM island.vessel_day d WHERE d.state = 'here' AND extract(month FROM d.day) NOT BETWEEN 5 AND 10
), one AS (
  SELECT vessel_id, season FROM heard
  UNION
  SELECT c.vessel_id, c.season_from FROM island.vessel_season c WHERE c.status = 'attached' AND c.season_from = c.season_to
), n AS (
  SELECT vessel_id, count(*)::int AS known, array_agg(season ORDER BY season) AS seasons FROM one GROUP BY vessel_id
), ranged AS (
  SELECT c.vessel_id, max(c.at_least + (SELECT count(*) FROM one WHERE one.vessel_id = c.vessel_id
                                          AND one.season NOT BETWEEN c.season_from AND c.season_to))::int AS known
  FROM island.vessel_season c WHERE c.status = 'attached' AND c.season_from < c.season_to GROUP BY c.vessel_id
), src AS (
  SELECT u.vessel_id, jsonb_agg(u.j ORDER BY u.season_to DESC, u.name) AS sources FROM (
    SELECT c.vessel_id, c.season_to, c.source_name AS name,
           jsonb_build_object('from', c.season_from, 'to', c.season_to, 'at_least', c.at_least, 'occasion', c.occasion,
                              'source', c.source_name, 'url', c.source_url, 'date', c.source_date) AS j
    FROM island.vessel_season c WHERE c.status = 'attached'
    UNION ALL
    SELECT h.vessel_id, h.season, 'Heard by radio',
           jsonb_build_object('from', h.season, 'to', h.season, 'at_least', 1, 'source', 'Heard by radio') FROM heard h) u
  GROUP BY u.vessel_id
)
SELECT src.vessel_id, greatest(n.known, ranged.known) AS seasons_at_least, coalesce(n.seasons, '{}') AS seasons, src.sources
FROM src LEFT JOIN n USING (vessel_id) LEFT JOIN ranged USING (vessel_id);
REVOKE ALL ON island.v_vessel_season FROM PUBLIC, anon, authenticated;
GRANT SELECT ON island.v_vessel_season TO service_role;
COMMENT ON VIEW island.v_vessel_season IS 'Seasons at St Barth per vessel: published ones and those heard by radio (a day here from November to April). seasons lists the ones known by year; seasons_at_least also counts what a range such as "four of the last five" adds.';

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
       v.length_m, v.beam_m, v.flag, p.lat, p.lon, s.first_heard, s.last_heard,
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
       se.sources AS season_sources
FROM s
JOIN island.vessel v ON v.id = s.vessel_id
JOIN island.vessel_position p ON p.vessel_id = s.vessel_id AND p.seen = s.last_heard
LEFT JOIN island.vessel_source src ON src.code = p.source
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
REVOKE ALL ON public.v_island_vessel FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_vessel TO anon, authenticated, service_role;
ALTER VIEW public.v_island_vessel RESET (security_invoker);
COMMENT ON COLUMN public.v_island_vessel.pin_url IS 'The vessel cut out of a photo, for the map. Show photo_credit.';
COMMENT ON COLUMN public.v_island_vessel.year_marks IS '365 characters, one per day, the last one year_ends: h = heard here, e = heard only elsewhere, . = no signal (not "away").';
COMMENT ON COLUMN public.v_island_vessel.year_ends IS 'Today in St Barth: the day of the last mark.';
COMMENT ON COLUMN public.v_island_vessel.seasons_at_least IS 'Winters at St Barth, at the least; null when none is known.';
COMMENT ON COLUMN public.v_island_vessel.seasons IS 'The winters known by year, each by the year it starts in.';
COMMENT ON COLUMN public.v_island_vessel.season_sources IS 'What the count rests on: [{from, to, at_least, occasion, source, url, date}].';
COMMIT;

NOTIFY pgrst, 'reload schema';
