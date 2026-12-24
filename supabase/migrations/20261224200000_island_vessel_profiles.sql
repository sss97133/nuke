-- island: what a yacht is, and the stories told about it, for the vessels 20261224180000 hears on the radio.
--
--   island.vessel_profile   one row per (vessel, source_url): the typed facts one page prints about a hull. Facts only; the
--                           page's own prose is never stored. Attached when the page's IMO number is the hull's, or, when no
--                           IMO number is at hand, when the printed length (3 percent, at least 2 m) and beam (1.5 m) both
--                           agree with what the hull broadcasts. Anything else lands held and no public view reads it: a
--                           dozen names here belong to two or more yachts.
--   island.vessel_claim     gains kind 'story' (one sentence, our words, one source), source_imo, and vessel_key for the
--                           small yachts that have no IMO number.
--   public.v_island_vessel  same rows and columns, with the profile, stories and previous visit appended.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE island.vessel_profile (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vessel_id uuid NOT NULL REFERENCES island.vessel(id),
  source_name text NOT NULL,
  source_url text NOT NULL CHECK (source_url ~ '^https?://'),
  read_date date NOT NULL,
  source_length_m numeric(5,1),
  source_beam_m numeric(5,1),
  source_imo integer,
  rig text CHECK (rig IN ('sail', 'motor')),
  builder text,
  built smallint CHECK (built BETWEEN 1850 AND 2100),
  refit smallint CHECK (refit BETWEEN 1850 AND 2100),
  former_names text[],
  exterior_designer text,
  interior_designer text,
  gross_tons integer CHECK (gross_tons > 0),
  guests smallint CHECK (guests > 0),
  cabins smallint CHECK (cabins > 0),
  crew smallint CHECK (crew > 0),
  top_speed_kn numeric(4,1),
  range_nm integer,
  charter_status text CHECK (charter_status IN ('offered', 'not_offered')),
  rate_low integer CHECK (rate_low > 0),
  rate_high integer CHECK (rate_high > 0),
  rate_currency text CHECK (rate_currency IN ('EUR', 'USD', 'GBP')),
  rate_season text CHECK (rate_season IN ('winter', 'summer')),
  toys text[],
  tenders text[],
  photos text[],
  photo_credit text,
  status text NOT NULL CHECK (status IN ('attached', 'held')),
  status_reason text,
  document_id uuid NOT NULL REFERENCES island.document(id),
  landed_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vessel_profile_key UNIQUE (vessel_id, source_url),
  CONSTRAINT vessel_profile_reason CHECK (status = 'attached' OR status_reason IS NOT NULL),
  CONSTRAINT vessel_profile_rate CHECK (coalesce(rate_low, rate_high) IS NULL OR (rate_currency IS NOT NULL AND rate_season IS NOT NULL)),
  CONSTRAINT vessel_profile_photo_credit CHECK (photos IS NULL OR photo_credit IS NOT NULL)
);
COMMENT ON TABLE island.vessel_profile IS 'What one page prints about a vessel: who built it, when, its size, crew, charter rate, toys and photo addresses. One row per vessel and page.';
COMMENT ON COLUMN island.vessel_profile.id IS 'Surrogate key.';
COMMENT ON COLUMN island.vessel_profile.vessel_id IS 'Hull the page is about.';
COMMENT ON COLUMN island.vessel_profile.source_name IS 'Publication.';
COMMENT ON COLUMN island.vessel_profile.source_url IS 'The page.';
COMMENT ON COLUMN island.vessel_profile.read_date IS 'Day the page was read.';
COMMENT ON COLUMN island.vessel_profile.source_length_m IS 'Length the page prints: checked against the broadcast length.';
COMMENT ON COLUMN island.vessel_profile.source_beam_m IS 'Beam the page prints: checked against the broadcast beam.';
COMMENT ON COLUMN island.vessel_profile.source_imo IS 'IMO number the page, or a page about the same hull, prints. Settles identity on its own.';
COMMENT ON COLUMN island.vessel_profile.rig IS 'sail | motor when the page says so; yachts often broadcast the wrong type.';
COMMENT ON COLUMN island.vessel_profile.builder IS 'Yard.';
COMMENT ON COLUMN island.vessel_profile.built IS 'Year built.';
COMMENT ON COLUMN island.vessel_profile.refit IS 'Year of the last refit.';
COMMENT ON COLUMN island.vessel_profile.former_names IS 'Earlier names of the hull.';
COMMENT ON COLUMN island.vessel_profile.exterior_designer IS 'Exterior designer.';
COMMENT ON COLUMN island.vessel_profile.interior_designer IS 'Interior designer.';
COMMENT ON COLUMN island.vessel_profile.gross_tons IS 'Gross tonnage.';
COMMENT ON COLUMN island.vessel_profile.guests IS 'Overnight guests.';
COMMENT ON COLUMN island.vessel_profile.cabins IS 'Guest cabins.';
COMMENT ON COLUMN island.vessel_profile.crew IS 'Crew.';
COMMENT ON COLUMN island.vessel_profile.top_speed_kn IS 'Top speed, knots.';
COMMENT ON COLUMN island.vessel_profile.range_nm IS 'Range, nautical miles.';
COMMENT ON COLUMN island.vessel_profile.charter_status IS 'Whether the page offers it for charter.';
COMMENT ON COLUMN island.vessel_profile.rate_low IS 'Printed weekly rate, low season, before expenses.';
COMMENT ON COLUMN island.vessel_profile.rate_high IS 'Printed weekly rate, high season.';
COMMENT ON COLUMN island.vessel_profile.rate_currency IS 'Currency of the rate.';
COMMENT ON COLUMN island.vessel_profile.rate_season IS 'Half of the year the rate is for.';
COMMENT ON COLUMN island.vessel_profile.toys IS 'Water toys listed.';
COMMENT ON COLUMN island.vessel_profile.tenders IS 'Tenders listed.';
COMMENT ON COLUMN island.vessel_profile.photos IS 'Addresses of the photos on the page. Linked, not copied.';
COMMENT ON COLUMN island.vessel_profile.photo_credit IS 'Whose page the photos are on.';
COMMENT ON COLUMN island.vessel_profile.status IS 'attached | held (identity not proven).';
COMMENT ON COLUMN island.vessel_profile.status_reason IS 'Why it is held.';
COMMENT ON COLUMN island.vessel_profile.document_id IS 'Witness: the saved list the facts were read into.';
COMMENT ON COLUMN island.vessel_profile.landed_at IS 'When the row was written.';
ALTER TABLE island.vessel_profile ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.vessel_profile FROM PUBLIC, anon, authenticated;
GRANT SELECT ON island.vessel_profile TO service_role;

ALTER TABLE island.vessel_claim ADD COLUMN source_imo integer;
COMMENT ON COLUMN island.vessel_claim.source_imo IS 'IMO number the source prints. Settles identity on its own, for or against.';
ALTER TABLE island.vessel_claim DROP CONSTRAINT vessel_claim_kind_check;
ALTER TABLE island.vessel_claim ADD CONSTRAINT vessel_claim_kind_check
  CHECK (kind IN ('reported_owner', 'charter_company', 'manager', 'support_vessel_to', 'for_sale', 'story'));
ALTER TABLE island.vessel_claim ADD CONSTRAINT vessel_claim_story_length CHECK (kind <> 'story' OR length(value) <= 200);
COMMENT ON COLUMN island.vessel_claim.kind IS 'reported_owner | charter_company | manager | support_vessel_to | for_sale | story (one sentence about the vessel, in our words).';

CREATE OR REPLACE FUNCTION public.island_land_vessel_claims(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_bad text; n int; n_held int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_claims: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_claims', true);
  SELECT coalesce(x.vessel_key, 'imo:' || x.imo, '(none)') INTO v_bad FROM jsonb_to_recordset(p) AS x(imo int, vessel_key text)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel v WHERE v.vessel_key = coalesce(x.vessel_key, 'imo:' || x.imo)) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_claims: unknown vessel %', v_bad USING ERRCODE = '23503';
  END IF;
  WITH w AS (
    INSERT INTO island.vessel_claim AS c (vessel_id, kind, value, wording, source_class, source_name, source_url, source_date,
                                          source_length_m, source_imo, status, status_reason, document_id)
    SELECT v.id, x.kind, x.value, x.wording, x.source_class, x.source_name, x.source_url, x.source_date, x.source_length_m, x.source_imo,
           CASE WHEN x.retracted_reason IS NOT NULL THEN 'retracted' WHEN i.ok THEN 'attached' ELSE 'held' END,
           coalesce(x.retracted_reason,
                    CASE WHEN i.ok THEN NULL
                         WHEN x.source_imo IS NOT NULL AND v.imo IS NOT NULL AND x.source_imo <> v.imo THEN 'source prints IMO ' || x.source_imo
                         WHEN v.length_m IS NULL OR x.source_length_m IS NULL THEN 'no length to check the identity with'
                         ELSE 'source prints ' || x.source_length_m || ' m, the vessel broadcasts ' || v.length_m || ' m' END),
           x.document_id
    FROM jsonb_to_recordset(p) AS x(imo int, vessel_key text, source_imo int, kind text, value text, wording text, source_class text, source_name text,
                                    source_url text, source_date date, source_length_m numeric, retracted_reason text,
                                    document_id uuid)
    JOIN island.vessel v ON v.vessel_key = coalesce(x.vessel_key, 'imo:' || x.imo)
    CROSS JOIN LATERAL (SELECT CASE WHEN x.source_imo IS NOT NULL AND v.imo IS NOT NULL THEN x.source_imo = v.imo
                                    ELSE coalesce(abs(x.source_length_m - v.length_m) <= greatest(3.0, 0.03 * v.length_m), false) END AS ok) i
    ON CONFLICT ON CONSTRAINT vessel_claim_key DO UPDATE SET
      wording = EXCLUDED.wording, source_class = EXCLUDED.source_class, source_name = EXCLUDED.source_name,
      source_date = EXCLUDED.source_date, source_length_m = EXCLUDED.source_length_m,
      source_imo = EXCLUDED.source_imo, status = EXCLUDED.status,
      status_reason = EXCLUDED.status_reason, document_id = EXCLUDED.document_id
    WHERE (c.wording, c.source_class, c.source_name, c.source_date, c.source_length_m, c.source_imo, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.wording, EXCLUDED.source_class, EXCLUDED.source_name, EXCLUDED.source_date,
                        EXCLUDED.source_length_m, EXCLUDED.source_imo, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('claims_written', n, 'claims_held', n_held);
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_claims(jsonb) IS 'Sanctioned writer for island.vessel_claim. p = [{imo or vessel_key, kind, value, wording, source_class, source_name, source_url, source_date, source_length_m, source_imo, retracted_reason, document_id}]. Never by name. Attached when the printed IMO number is the vessel''s, or, with none to compare, when the printed and broadcast lengths agree (3 percent, at least 3 m); else held. service_role only.';

CREATE FUNCTION public.island_land_vessel_profiles(p jsonb)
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
                                            charter_status, rate_low, rate_high, rate_currency, rate_season, toys, tenders, photos, photo_credit,
                                            status, status_reason, document_id)
    SELECT v.id, x.source_name, x.source_url, x.read_date, x.source_length_m, x.source_beam_m, x.source_imo, x.rig, x.builder,
           x.built, x.refit, x.former_names, x.exterior_designer, x.interior_designer, x.gross_tons, x.guests, x.cabins,
           x.crew, x.top_speed_kn, x.range_nm, x.charter_status, x.rate_low, x.rate_high, x.rate_currency, x.rate_season,
           x.toys, x.tenders, x.photos, x.photo_credit,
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
                                    rate_currency text, rate_season text, toys text[], tenders text[], photos text[], photo_credit text,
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
      EXCLUDED.photo_credit, status = EXCLUDED.status, status_reason = EXCLUDED.status_reason, document_id =
      EXCLUDED.document_id
    WHERE (c.source_name, c.read_date, c.source_length_m, c.source_beam_m, c.source_imo, c.rig, c.builder, c.built,
           c.refit, c.former_names, c.exterior_designer, c.interior_designer, c.gross_tons, c.guests, c.cabins, c.crew,
           c.top_speed_kn, c.range_nm, c.charter_status, c.rate_low, c.rate_high, c.rate_currency, c.rate_season, c.toys,
           c.tenders, c.photos, c.photo_credit, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.source_name, EXCLUDED.read_date, EXCLUDED.source_length_m, EXCLUDED.source_beam_m, EXCLUDED.source_imo,
                        EXCLUDED.rig, EXCLUDED.builder, EXCLUDED.built, EXCLUDED.refit, EXCLUDED.former_names,
                        EXCLUDED.exterior_designer, EXCLUDED.interior_designer, EXCLUDED.gross_tons, EXCLUDED.guests, EXCLUDED.cabins,
                        EXCLUDED.crew, EXCLUDED.top_speed_kn, EXCLUDED.range_nm, EXCLUDED.charter_status, EXCLUDED.rate_low,
                        EXCLUDED.rate_high, EXCLUDED.rate_currency, EXCLUDED.rate_season, EXCLUDED.toys, EXCLUDED.tenders,
                        EXCLUDED.photos, EXCLUDED.photo_credit, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('profiles_written', n, 'profiles_held', n_held);
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_profiles(jsonb) IS 'Sanctioned writer for island.vessel_profile. p = [{vessel_key, source_name, source_url, read_date, source_length_m, source_beam_m, source_imo, the typed facts, document_id}]. Attached when the IMO number agrees, or, with none to compare, when length and beam both do; else held. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_vessel_profiles(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_land_vessel_profiles(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_vessel_profiles(jsonb) TO service_role;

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
       pv.last_heard AS previous_visit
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
WHERE v.ais_type IN (36, 37) AND v.length_m BETWEEN 24 AND 200
  AND p.mmsi NOT BETWEEN 980000000 AND 989999999
  AND s.last_heard > now() - interval '120 days';
-- replacing the view with (security_invoker = true) set the option again: it reads island.* as its owner, read-only
REVOKE ALL ON public.v_island_vessel FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_vessel TO anon, authenticated, service_role;
ALTER VIEW public.v_island_vessel RESET (security_invoker);
COMMENT ON COLUMN public.v_island_vessel.rig IS 'sail | motor: from the profile page, else from the AIS type.';
COMMENT ON COLUMN public.v_island_vessel.builder IS 'Yard that built it, as the profile page prints it.';
COMMENT ON COLUMN public.v_island_vessel.built IS 'Year built.';
COMMENT ON COLUMN public.v_island_vessel.refit IS 'Year of the last refit the page prints.';
COMMENT ON COLUMN public.v_island_vessel.former_names IS 'Earlier names of the same hull.';
COMMENT ON COLUMN public.v_island_vessel.exterior_designer IS 'Exterior designer.';
COMMENT ON COLUMN public.v_island_vessel.interior_designer IS 'Interior designer.';
COMMENT ON COLUMN public.v_island_vessel.profile_length_m IS 'Length the profile page prints: measured, where length_m is as broadcast.';
COMMENT ON COLUMN public.v_island_vessel.gross_tons IS 'Gross tonnage.';
COMMENT ON COLUMN public.v_island_vessel.guests IS 'Overnight guests.';
COMMENT ON COLUMN public.v_island_vessel.cabins IS 'Guest cabins.';
COMMENT ON COLUMN public.v_island_vessel.crew IS 'Crew carried.';
COMMENT ON COLUMN public.v_island_vessel.top_speed_kn IS 'Top speed in knots.';
COMMENT ON COLUMN public.v_island_vessel.range_nm IS 'Range in nautical miles.';
COMMENT ON COLUMN public.v_island_vessel.charter_status IS 'offered | not_offered on the profile page on profile_read_date; null when the page does not say.';
COMMENT ON COLUMN public.v_island_vessel.rate_low IS 'Weekly charter rate the page prints, low season of rate_season, before expenses.';
COMMENT ON COLUMN public.v_island_vessel.rate_high IS 'The same, high season.';
COMMENT ON COLUMN public.v_island_vessel.rate_currency IS 'EUR | USD | GBP.';
COMMENT ON COLUMN public.v_island_vessel.rate_season IS 'winter | summer: the half of the year the rate is for.';
COMMENT ON COLUMN public.v_island_vessel.toys IS 'Water toys the page lists.';
COMMENT ON COLUMN public.v_island_vessel.tenders IS 'Tenders the page lists.';
COMMENT ON COLUMN public.v_island_vessel.photos IS 'Photo addresses on the profile page. Show photo_credit with them.';
COMMENT ON COLUMN public.v_island_vessel.photo_credit IS 'Whose page the photos are on.';
COMMENT ON COLUMN public.v_island_vessel.profile_source IS 'Publication of the profile page.';
COMMENT ON COLUMN public.v_island_vessel.profile_source_url IS 'The profile page.';
COMMENT ON COLUMN public.v_island_vessel.profile_read_date IS 'Day the profile page was read.';
COMMENT ON COLUMN public.v_island_vessel.charter_company IS 'Company a publication or broker names for charter.';
COMMENT ON COLUMN public.v_island_vessel.charter_source_url IS 'Page that says it.';
COMMENT ON COLUMN public.v_island_vessel.stories IS '[{text, source, url}]: what publications say about the vessel, in our words.';
COMMENT ON COLUMN public.v_island_vessel.previous_visit IS 'Last fix of an earlier visit, with a fix elsewhere in between. Null is unknown: the archive starts 2025-12-25.';

COMMIT;

NOTIFY pgrst, 'reload schema';
