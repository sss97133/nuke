-- island: vessels heard around St Barth, their fixes, the stays folded from them, and what is publicly reported about
-- them. Same grammar as 20261209013000 / 20261210203000: service_role schema, RLS on, every row cites an
-- island.document, written only by public.island_land_* (SECURITY DEFINER, service_role).
--
-- Grain and keys
--   island.vessel           one row per hull. vessel_key = 'imo:<n>' (the hull's number for life), else 'mmsi:<n>' until
--                           an IMO number is heard, when the row is re-keyed in place. A name is an attribute, never a
--                           key: two yachts share a name, and a tender can broadcast its yacht's.
--   island.vessel_mmsi      edge radio identity (MMSI) -> vessel. An MMSI changes with the flag, so one hull has many.
--   island.vessel_source    rule rows: the feed a fix came through and the credit its terms require.
--   island.vessel_read      one row per poll of one box, failed ones included. A box with no read is unknown; a box with
--                           an ok read and no vessel is empty.
--   island.vessel_position  one row per (vessel, seen). seen is when the vessel was heard, never when we asked: the feed
--                           repeats an old fix until a newer one arrives, and the key makes that repeat a no-op.
--   island.vessel_claim     one row per (vessel, kind, value, source_url): what a named publication reports. Attached to
--                           the hull only when the length the source prints agrees with the length broadcast (3 percent,
--                           at least 3 m); otherwise it lands as held and no public view reads it.
--   island.v_vessel_stay    fold of vessel_position: a run of fixes near the island, broken by a fix elsewhere or by
--                           more than 72 hours of silence. Start and end are first and last heard, not arrival and
--                           departure.
-- Not island.unit (a thing somebody sells; a charter offer on a vessel belongs there) and not public.assets (an item
-- with its own ledger; a vessel gets an asset row when it has a sale to record, not because it was heard on the radio).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE FUNCTION island.imo_ok(n integer)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT n BETWEEN 1000000 AND 9999999
     AND ((n / 1000000) * 7 + (n / 100000 % 10) * 6 + (n / 10000 % 10) * 5 + (n / 1000 % 10) * 4
          + (n / 100 % 10) * 3 + (n / 10 % 10) * 2) % 10 = n % 10
$$;
COMMENT ON FUNCTION island.imo_ok(integer) IS 'True when a seven digit IMO number passes its check digit.';

CREATE TABLE island.vessel (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vessel_key   text NOT NULL UNIQUE CHECK (vessel_key ~ '^(imo|mmsi):[0-9]+$'),
  imo          integer UNIQUE CHECK (imo IS NULL OR island.imo_ok(imo)),
  name         text,
  ais_type     smallint,
  length_m     numeric(5,1) CHECK (length_m IS NULL OR length_m > 0),
  beam_m       numeric(5,1) CHECK (beam_m IS NULL OR beam_m > 0),
  flag         text CHECK (flag IS NULL OR flag ~ '^[A-Z]{2}$'),
  heard_at     timestamptz NOT NULL,
  document_id  uuid NOT NULL REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vessel_key_is_imo CHECK (imo IS NULL OR vessel_key = 'imo:' || imo)
);
COMMENT ON TABLE island.vessel IS 'A hull heard by radio (AIS) around St Barth. Keyed by IMO number, or by MMSI until an IMO number is heard. Name, type and size are as broadcast in the newest message.';
COMMENT ON COLUMN island.vessel.id IS 'Surrogate key.';
COMMENT ON COLUMN island.vessel.vessel_key IS 'imo:<number>, else mmsi:<number>.';
COMMENT ON COLUMN island.vessel.imo IS 'IMO hull number, check digit verified; null when none was broadcast.';
COMMENT ON COLUMN island.vessel.name IS 'Name as broadcast.';
COMMENT ON COLUMN island.vessel.ais_type IS 'AIS ship type code as broadcast (36 sailing, 37 pleasure craft).';
COMMENT ON COLUMN island.vessel.length_m IS 'Length in metres as broadcast.';
COMMENT ON COLUMN island.vessel.beam_m IS 'Beam in metres as broadcast.';
COMMENT ON COLUMN island.vessel.flag IS 'Flag state, two letters, as the feed derives it from the MMSI.';
COMMENT ON COLUMN island.vessel.heard_at IS 'When the message these attributes come from was heard.';
COMMENT ON COLUMN island.vessel.document_id IS 'Witness: the raw read these attributes come from.';
COMMENT ON COLUMN island.vessel.landed_at IS 'When the row was written.';

CREATE TABLE island.vessel_mmsi (
  mmsi         integer NOT NULL CHECK (mmsi BETWEEN 1 AND 999999999),
  vessel_id    uuid NOT NULL REFERENCES island.vessel(id),
  first_heard  timestamptz NOT NULL,
  last_heard   timestamptz NOT NULL,
  PRIMARY KEY (mmsi, vessel_id),
  CHECK (last_heard >= first_heard)
);
CREATE INDEX vessel_mmsi_vessel_idx ON island.vessel_mmsi (vessel_id);
COMMENT ON TABLE island.vessel_mmsi IS 'Edge: a radio identity (MMSI) and the hull that broadcast it, with the span heard. The newest edge of an MMSI is its current hull.';
COMMENT ON COLUMN island.vessel_mmsi.mmsi IS 'Maritime Mobile Service Identity.';
COMMENT ON COLUMN island.vessel_mmsi.vessel_id IS 'Hull that broadcast it.';
COMMENT ON COLUMN island.vessel_mmsi.first_heard IS 'First time heard together.';
COMMENT ON COLUMN island.vessel_mmsi.last_heard IS 'Last time heard together.';

CREATE TABLE island.vessel_source (
  code    text PRIMARY KEY CHECK (code ~ '^[a-z0-9_]+$'),
  credit  text NOT NULL CHECK (credit <> '')
);
COMMENT ON TABLE island.vessel_source IS 'Rule rows: the feeds fixes come through and the credit line each one''s terms require wherever its data is shown.';
COMMENT ON COLUMN island.vessel_source.code IS 'Feed code (aishub, aisstream, barentswatch, station).';
COMMENT ON COLUMN island.vessel_source.credit IS 'Credit line, as the feed states it.';

CREATE TABLE island.vessel_read (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  box          text NOT NULL CHECK (box ~ '^[a-z]+$'),
  fetched_at   timestamptz NOT NULL,
  bbox         numeric[] NOT NULL CHECK (cardinality(bbox) = 4),
  status       text NOT NULL CHECK (status IN ('ok', 'capped', 'error')),
  vessels      integer CHECK (vessels >= 0),
  newest_seen  timestamptz,
  error        text,
  document_id  uuid REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vessel_read_key UNIQUE (box, fetched_at),
  CONSTRAINT vessel_read_witness CHECK ((status = 'error') = (document_id IS NULL))
);
COMMENT ON TABLE island.vessel_read IS 'One poll of one box of sea. ok = complete, capped = the feed''s row limit was hit so vessels are missing, error = nothing was read.';
COMMENT ON COLUMN island.vessel_read.id IS 'Surrogate key.';
COMMENT ON COLUMN island.vessel_read.box IS 'Box name (bay is the island and its anchorages; the others are the approaches).';
COMMENT ON COLUMN island.vessel_read.fetched_at IS 'When we asked.';
COMMENT ON COLUMN island.vessel_read.bbox IS 'South, west, north, east in degrees.';
COMMENT ON COLUMN island.vessel_read.status IS 'ok | capped | error.';
COMMENT ON COLUMN island.vessel_read.vessels IS 'Vessels returned.';
COMMENT ON COLUMN island.vessel_read.newest_seen IS 'Newest time any returned vessel was heard: how old the feed is here.';
COMMENT ON COLUMN island.vessel_read.error IS 'Error when nothing was read.';
COMMENT ON COLUMN island.vessel_read.document_id IS 'Witness: the raw response.';
COMMENT ON COLUMN island.vessel_read.landed_at IS 'When the row was written.';

CREATE TABLE island.vessel_position (
  vessel_id    uuid NOT NULL REFERENCES island.vessel(id),
  seen         timestamptz NOT NULL,
  mmsi         integer NOT NULL,
  lat          numeric(8,5) NOT NULL CHECK (lat BETWEEN -90 AND 90),
  lon          numeric(8,5) NOT NULL CHECK (lon BETWEEN -180 AND 180),
  near_island  boolean GENERATED ALWAYS AS (lat BETWEEN 17.84 AND 17.98 AND lon BETWEEN -62.95 AND -62.77) STORED,
  speed_kn     numeric(4,1),
  nav_status   smallint,
  destination  text,
  source       text REFERENCES island.vessel_source(code),
  method       text NOT NULL CHECK (method IN ('poll', 'track')),
  document_id  uuid NOT NULL REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vessel_id, seen)
);
CREATE INDEX vessel_position_near_idx ON island.vessel_position (seen DESC) WHERE near_island;
COMMENT ON TABLE island.vessel_position IS 'One fix: a vessel heard at a place and time. Insert only. Track rows are the archive of vessels already known, so they never support a count of everything that was here.';
COMMENT ON COLUMN island.vessel_position.vessel_id IS 'Hull.';
COMMENT ON COLUMN island.vessel_position.seen IS 'When the vessel was heard (event time).';
COMMENT ON COLUMN island.vessel_position.mmsi IS 'MMSI that broadcast the fix.';
COMMENT ON COLUMN island.vessel_position.lat IS 'Latitude (WGS84).';
COMMENT ON COLUMN island.vessel_position.lon IS 'Longitude (WGS84).';
COMMENT ON COLUMN island.vessel_position.near_island IS 'Inside the bay box: St Barth and its anchorages, 17.84 to 17.98 N, 62.95 to 62.77 W.';
COMMENT ON COLUMN island.vessel_position.speed_kn IS 'Speed over ground in knots.';
COMMENT ON COLUMN island.vessel_position.nav_status IS 'AIS navigation status code as broadcast (1 anchored, 5 moored).';
COMMENT ON COLUMN island.vessel_position.destination IS 'Destination as typed by the crew.';
COMMENT ON COLUMN island.vessel_position.source IS 'Feed the fix came through (island.vessel_source); null when the archive does not say.';
COMMENT ON COLUMN island.vessel_position.method IS 'poll = live read of a box; track = the feed''s archive for one vessel.';
COMMENT ON COLUMN island.vessel_position.document_id IS 'Witness: the raw response.';
COMMENT ON COLUMN island.vessel_position.landed_at IS 'When the row was written.';

CREATE TABLE island.vessel_claim (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vessel_id        uuid NOT NULL REFERENCES island.vessel(id),
  kind             text NOT NULL CHECK (kind IN ('reported_owner', 'charter_company', 'manager', 'support_vessel_to', 'for_sale')),
  value            text NOT NULL CHECK (value <> ''),
  wording          text NOT NULL CHECK (wording IN ('stated', 'linked', 'associated')),
  source_class     text NOT NULL CHECK (source_class IN ('press', 'broker', 'fan_site')),
  source_name      text NOT NULL CHECK (source_name <> ''),
  source_url       text NOT NULL CHECK (source_url ~ '^https?://'),
  source_date      date NOT NULL,
  source_length_m  numeric(5,1),
  status           text NOT NULL CHECK (status IN ('attached', 'held', 'retracted')),
  status_reason    text,
  document_id      uuid NOT NULL REFERENCES island.document(id),
  landed_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vessel_claim_key UNIQUE (vessel_id, kind, value, source_url),
  CONSTRAINT vessel_claim_reason CHECK (status = 'attached' OR status_reason IS NOT NULL)
);
COMMENT ON TABLE island.vessel_claim IS 'What a publication reports about a vessel, in its own strength of wording. About the vessel only: it never says a person is aboard or on the island.';
COMMENT ON COLUMN island.vessel_claim.id IS 'Surrogate key.';
COMMENT ON COLUMN island.vessel_claim.vessel_id IS 'Hull the claim is about.';
COMMENT ON COLUMN island.vessel_claim.kind IS 'reported_owner | charter_company | manager | support_vessel_to | for_sale.';
COMMENT ON COLUMN island.vessel_claim.value IS 'The reported value, as printed.';
COMMENT ON COLUMN island.vessel_claim.wording IS 'How strongly the source says it: stated, linked ("reportedly linked to") or associated.';
COMMENT ON COLUMN island.vessel_claim.source_class IS 'press | broker | fan_site. Public views read press and broker.';
COMMENT ON COLUMN island.vessel_claim.source_name IS 'Publication.';
COMMENT ON COLUMN island.vessel_claim.source_url IS 'Page that says it.';
COMMENT ON COLUMN island.vessel_claim.source_date IS 'Date of the page.';
COMMENT ON COLUMN island.vessel_claim.source_length_m IS 'Length the source prints for the vessel: the identity check against the broadcast length.';
COMMENT ON COLUMN island.vessel_claim.status IS 'attached | held (identity not proven) | retracted.';
COMMENT ON COLUMN island.vessel_claim.status_reason IS 'Why it is held or retracted.';
COMMENT ON COLUMN island.vessel_claim.document_id IS 'Witness: the saved list the claim was read from.';
COMMENT ON COLUMN island.vessel_claim.landed_at IS 'When the row was written.';

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['vessel', 'vessel_mmsi', 'vessel_source', 'vessel_read', 'vessel_position', 'vessel_claim']
  LOOP
    EXECUTE format('ALTER TABLE island.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON island.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON island.%I TO service_role', t);
  END LOOP;
END
$$;

-- ---------------------------------------------------------------------------------------------------------- writers
CREATE FUNCTION public.island_land_vessel_reads(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_reads: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_reads', true);
  INSERT INTO island.vessel_read (box, fetched_at, bbox, status, vessels, newest_seen, error, document_id)
  SELECT x.box, x.fetched_at, x.bbox, x.status, x.vessels, x.newest_seen, x.error, x.document_id
  FROM jsonb_to_recordset(p) AS x(box text, fetched_at timestamptz, bbox numeric[], status text, vessels int,
                                  newest_seen timestamptz, error text, document_id uuid)
  ON CONFLICT ON CONSTRAINT vessel_read_key DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('reads_inserted', n, 'reads_seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_reads(jsonb) IS 'Sanctioned writer for island.vessel_read. p = [{box, fetched_at, bbox, status, vessels, newest_seen, error, document_id}]. Insert only. service_role only.';

CREATE FUNCTION public.island_land_vessels(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  r record;
  v_id uuid;
  v_imo int;
  n_new int := 0;
  n_rekeyed int := 0;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessels: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessels', true);
  FOR r IN
    SELECT * FROM jsonb_to_recordset(p) AS x(mmsi int, imo int, name text, ais_type smallint, length_m numeric,
                                             beam_m numeric, flag text, heard_at timestamptz, document_id uuid)
    ORDER BY x.heard_at, x.mmsi
  LOOP
    v_imo := CASE WHEN island.imo_ok(r.imo) THEN r.imo END;
    v_id := NULL;
    IF v_imo IS NOT NULL THEN
      SELECT v.id INTO v_id FROM island.vessel v WHERE v.imo = v_imo;
    END IF;
    IF v_id IS NULL THEN
      -- the MMSI's current hull: any hull when no IMO was heard, only a still unnumbered one when it was
      SELECT m.vessel_id INTO v_id
      FROM island.vessel_mmsi m JOIN island.vessel v ON v.id = m.vessel_id
      WHERE m.mmsi = r.mmsi AND (v_imo IS NULL OR v.imo IS NULL)
      ORDER BY m.last_heard DESC LIMIT 1;
      IF v_id IS NOT NULL AND v_imo IS NOT NULL THEN
        UPDATE island.vessel SET imo = v_imo, vessel_key = 'imo:' || v_imo WHERE id = v_id;
        n_rekeyed := n_rekeyed + 1;
      END IF;
    END IF;
    IF v_id IS NULL THEN
      INSERT INTO island.vessel (vessel_key, imo, name, ais_type, length_m, beam_m, flag, heard_at, document_id)
      VALUES (coalesce('imo:' || v_imo, 'mmsi:' || r.mmsi), v_imo, nullif(btrim(r.name), ''), r.ais_type,
              nullif(r.length_m, 0), nullif(r.beam_m, 0), r.flag, r.heard_at, r.document_id)
      RETURNING id INTO v_id;
      n_new := n_new + 1;
    ELSE
      UPDATE island.vessel v SET
        name = coalesce(nullif(btrim(r.name), ''), v.name), ais_type = coalesce(r.ais_type, v.ais_type),
        length_m = coalesce(nullif(r.length_m, 0), v.length_m), beam_m = coalesce(nullif(r.beam_m, 0), v.beam_m),
        flag = coalesce(r.flag, v.flag), heard_at = r.heard_at, document_id = r.document_id
      WHERE v.id = v_id AND r.heard_at > v.heard_at;
    END IF;
    INSERT INTO island.vessel_mmsi AS m (mmsi, vessel_id, first_heard, last_heard)
    VALUES (r.mmsi, v_id, r.heard_at, r.heard_at)
    ON CONFLICT (mmsi, vessel_id) DO UPDATE SET
      first_heard = least(m.first_heard, EXCLUDED.first_heard), last_heard = greatest(m.last_heard, EXCLUDED.last_heard)
    WHERE EXCLUDED.first_heard < m.first_heard OR EXCLUDED.last_heard > m.last_heard;
  END LOOP;
  RETURN jsonb_build_object('vessels_new', n_new, 'vessels_rekeyed', n_rekeyed, 'vessels_seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_vessels(jsonb) IS 'Sanctioned writer for island.vessel and island.vessel_mmsi. p = [{mmsi, imo, name, ais_type, length_m, beam_m, flag, heard_at, document_id}]. Resolves by IMO, then by the MMSI''s current hull; re-keys an unnumbered hull when its IMO is first heard; attributes follow the newest message. service_role only.';

CREATE FUNCTION public.island_land_vessel_positions(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; v_bad int;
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
  INSERT INTO island.vessel_position (vessel_id, seen, mmsi, lat, lon, speed_kn, nav_status, destination, source, method, document_id)
  SELECT m.vessel_id, x.seen, x.mmsi, x.lat, x.lon, x.speed_kn, x.nav_status, nullif(btrim(x.destination), ''), x.source,
         x.method, x.document_id
  FROM jsonb_to_recordset(p) AS x(mmsi int, seen timestamptz, lat numeric, lon numeric, speed_kn numeric,
                                  nav_status smallint, destination text, source text, method text, document_id uuid)
  CROSS JOIN LATERAL (SELECT e.vessel_id FROM island.vessel_mmsi e WHERE e.mmsi = x.mmsi
                      ORDER BY e.last_heard DESC LIMIT 1) m
  ON CONFLICT (vessel_id, seen) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('positions_inserted', n, 'positions_seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_positions(jsonb) IS 'Sanctioned writer for island.vessel_position (and island.vessel_source credits). p = [{mmsi, seen, lat, lon, speed_kn, nav_status, destination, source, credit, method, document_id}]. Insert only on (vessel, seen). service_role only.';

CREATE FUNCTION public.island_land_vessel_claims(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_bad int; n int; n_held int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_vessel_claims: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_vessel_claims', true);
  SELECT x.imo INTO v_bad FROM jsonb_to_recordset(p) AS x(imo int)
  WHERE NOT EXISTS (SELECT 1 FROM island.vessel v WHERE v.imo = x.imo) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_vessel_claims: unknown imo %', v_bad USING ERRCODE = '23503';
  END IF;
  WITH w AS (
    INSERT INTO island.vessel_claim AS c (vessel_id, kind, value, wording, source_class, source_name, source_url, source_date,
                                          source_length_m, status, status_reason, document_id)
    SELECT v.id, x.kind, x.value, x.wording, x.source_class, x.source_name, x.source_url, x.source_date, x.source_length_m,
           CASE WHEN x.retracted_reason IS NOT NULL THEN 'retracted' WHEN i.ok THEN 'attached' ELSE 'held' END,
           coalesce(x.retracted_reason,
                    CASE WHEN i.ok THEN NULL
                         WHEN v.length_m IS NULL OR x.source_length_m IS NULL THEN 'no length to check the identity with'
                         ELSE 'source prints ' || x.source_length_m || ' m, the vessel broadcasts ' || v.length_m || ' m' END),
           x.document_id
    FROM jsonb_to_recordset(p) AS x(imo int, kind text, value text, wording text, source_class text, source_name text,
                                    source_url text, source_date date, source_length_m numeric, retracted_reason text,
                                    document_id uuid)
    JOIN island.vessel v ON v.imo = x.imo
    CROSS JOIN LATERAL (SELECT coalesce(abs(x.source_length_m - v.length_m) <= greatest(3.0, 0.03 * v.length_m), false) AS ok) i
    ON CONFLICT ON CONSTRAINT vessel_claim_key DO UPDATE SET
      wording = EXCLUDED.wording, source_class = EXCLUDED.source_class, source_name = EXCLUDED.source_name,
      source_date = EXCLUDED.source_date, source_length_m = EXCLUDED.source_length_m, status = EXCLUDED.status,
      status_reason = EXCLUDED.status_reason, document_id = EXCLUDED.document_id
    WHERE (c.wording, c.source_class, c.source_name, c.source_date, c.source_length_m, c.status, c.status_reason)
      IS DISTINCT FROM (EXCLUDED.wording, EXCLUDED.source_class, EXCLUDED.source_name, EXCLUDED.source_date,
                        EXCLUDED.source_length_m, EXCLUDED.status, EXCLUDED.status_reason)
    RETURNING c.status)
  SELECT count(*), count(*) FILTER (WHERE status = 'held') INTO n, n_held FROM w;
  RETURN jsonb_build_object('claims_written', n, 'claims_held', n_held);
END
$$;
COMMENT ON FUNCTION public.island_land_vessel_claims(jsonb) IS 'Sanctioned writer for island.vessel_claim. p = [{imo, kind, value, wording, source_class, source_name, source_url, source_date, source_length_m, retracted_reason, document_id}]. By IMO only, never by name. Attached when the printed and broadcast lengths agree (3 percent, at least 3 m), else held. service_role only.';

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['island_land_vessel_reads', 'island_land_vessels', 'island_land_vessel_positions', 'island_land_vessel_claims']
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM PUBLIC', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(jsonb) TO service_role', f);
  END LOOP;
END
$$;

-- ------------------------------------------------------------------------------------------------------------ folds
CREATE VIEW island.v_vessel_stay WITH (security_invoker = true) AS
WITH f AS (
  SELECT p.vessel_id, p.seen, p.near_island,
         (p.near_island IS DISTINCT FROM lag(p.near_island) OVER w
          OR p.seen - lag(p.seen) OVER w > interval '72 hours')::int AS starts
  FROM island.vessel_position p
  WINDOW w AS (PARTITION BY p.vessel_id ORDER BY p.seen)
), g AS (
  SELECT f.*, sum(f.starts) OVER (PARTITION BY f.vessel_id ORDER BY f.seen) AS run FROM f
), r AS (
  SELECT g.vessel_id, g.run, g.near_island, min(g.seen) AS first_heard, max(g.seen) AS last_heard, count(*)::int AS fixes
  FROM g GROUP BY g.vessel_id, g.run, g.near_island
), n AS (
  SELECT r.*, lead(r.near_island) OVER w AS next_near, lead(r.first_heard) OVER w AS next_heard
  FROM r WINDOW w AS (PARTITION BY r.vessel_id ORDER BY r.run)
)
SELECT n.vessel_id, n.first_heard, n.last_heard, n.fixes,
       CASE WHEN n.next_near IS NULL THEN 'open' WHEN n.next_near THEN 'silence' ELSE 'left' END AS ended_by,
       CASE WHEN NOT n.next_near THEN n.next_heard END AS heard_elsewhere_at
FROM n WHERE n.near_island;
COMMENT ON VIEW island.v_vessel_stay IS 'One stay near St Barth per row, folded from island.vessel_position. ended_by: open (nothing heard since), left (next heard elsewhere), silence (more than 72 hours unheard, then heard here again).';
COMMENT ON COLUMN island.v_vessel_stay.vessel_id IS 'Hull.';
COMMENT ON COLUMN island.v_vessel_stay.first_heard IS 'First fix of the stay. The vessel may have arrived earlier.';
COMMENT ON COLUMN island.v_vessel_stay.last_heard IS 'Last fix of the stay.';
COMMENT ON COLUMN island.v_vessel_stay.fixes IS 'Fixes in the stay.';
COMMENT ON COLUMN island.v_vessel_stay.ended_by IS 'open | left | silence.';
COMMENT ON COLUMN island.v_vessel_stay.heard_elsewhere_at IS 'First fix away from the island after the stay, when it left.';
GRANT SELECT ON island.v_vessel_stay TO service_role;

-- Public readers for the concierge app. Yachts of 24 m and over only: smaller boats are mostly private people's.
CREATE VIEW public.v_island_vessel WITH (security_invoker = true) AS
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
SELECT v.id AS vessel_id, v.name, CASE v.ais_type WHEN 36 THEN 'sail' ELSE 'motor' END AS rig,
       v.length_m, v.beam_m, v.flag, p.lat, p.lon, s.first_heard, s.last_heard,
       CASE WHEN NOT s.is_last THEN 'left'
            WHEN s.last_heard > now() - interval '48 hours' THEN 'heard_here'
            ELSE 'not_heard_lately' END AS presence,
       o.value AS reported_owner, o.wording AS owner_wording, o.source_name AS owner_source,
       o.source_url AS owner_source_url, o.source_date AS owner_source_date,
       t.value AS support_vessel_to, src.credit AS position_credit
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
WHERE v.ais_type IN (36, 37) AND v.length_m BETWEEN 24 AND 200
  AND p.mmsi NOT BETWEEN 980000000 AND 989999999
  AND s.last_heard > now() - interval '120 days';
COMMENT ON VIEW public.v_island_vessel IS 'Yachts of 24 m and over heard near St Barth in the last 120 days, newest stay each, with where they were last heard and the owner a publication reports. A row says where the vessel is, never where a person is.';

CREATE VIEW public.v_island_vessel_day WITH (security_invoker = true) AS
WITH d AS (
  SELECT (r.newest_seen AT TIME ZONE 'America/St_Barthelemy')::date AS day, max(r.newest_seen) AS as_of
  FROM island.vessel_read r WHERE r.box = 'bay' AND r.status = 'ok' AND r.newest_seen IS NOT NULL GROUP BY 1
), h AS (
  SELECT DISTINCT (p.seen AT TIME ZONE 'America/St_Barthelemy')::date AS day, v.id, v.length_m
  FROM island.vessel_position p JOIN island.vessel v ON v.id = p.vessel_id
  WHERE p.near_island AND v.ais_type IN (36, 37) AND v.length_m BETWEEN 24 AND 200
    AND p.mmsi NOT BETWEEN 980000000 AND 989999999
)
SELECT d.day, count(h.id)::int AS yachts_24m, count(h.id) FILTER (WHERE h.length_m >= 40)::int AS yachts_40m,
       count(h.id) FILTER (WHERE h.length_m >= 60)::int AS yachts_60m, d.as_of
FROM d LEFT JOIN h ON h.day = d.day GROUP BY d.day, d.as_of;
COMMENT ON VIEW public.v_island_vessel_day IS 'Yachts heard near St Barth per local day, only for days a complete read of the bay covers. A day with no row was not read. Yachts that are silent or out of receiver range are not counted, so each figure is a floor.';

CREATE OR REPLACE VIEW public.v_island_changes WITH (security_invoker = true) AS
SELECT (SELECT max(landed_at) FROM island.booking_event) AS booking_event_landed_at,
       (SELECT max(fetched_at) FROM island.calendar_read) AS calendar_read_fetched_at,
       (SELECT max(observed_at) FROM island.unit_observation) AS unit_observation_observed_at,
       (SELECT max(created_at) FROM public.concierge_pulse) AS pulse_created_at,
       (SELECT max(computed_at) FROM island.fact) AS fact_computed_at,
       (SELECT max(seen) FROM island.vessel_position WHERE near_island) AS vessel_position_seen_at;

DO $$
DECLARE v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['v_island_vessel', 'v_island_vessel_day', 'v_island_changes']
  LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', v);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated, service_role', v);
    -- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
    EXECUTE format('ALTER VIEW public.%I RESET (security_invoker)', v);
  END LOOP;
END
$$;

COMMENT ON COLUMN public.v_island_changes.vessel_position_seen_at IS 'Newest time any vessel was heard near the island.';
COMMENT ON COLUMN public.v_island_vessel.vessel_id IS 'island.vessel id.';
COMMENT ON COLUMN public.v_island_vessel.name IS 'Name as broadcast.';
COMMENT ON COLUMN public.v_island_vessel.rig IS 'sail | motor, from the AIS type.';
COMMENT ON COLUMN public.v_island_vessel.length_m IS 'Length in metres as broadcast.';
COMMENT ON COLUMN public.v_island_vessel.beam_m IS 'Beam in metres as broadcast.';
COMMENT ON COLUMN public.v_island_vessel.flag IS 'Flag state, two letters.';
COMMENT ON COLUMN public.v_island_vessel.lat IS 'Latitude where last heard near the island.';
COMMENT ON COLUMN public.v_island_vessel.lon IS 'Longitude where last heard near the island.';
COMMENT ON COLUMN public.v_island_vessel.first_heard IS 'First fix of the newest stay. The yacht may have arrived earlier.';
COMMENT ON COLUMN public.v_island_vessel.last_heard IS 'Last fix of the newest stay. Show it with the position.';
COMMENT ON COLUMN public.v_island_vessel.presence IS 'heard_here (in the last 48 hours; the feed runs about a day behind) | not_heard_lately | left (since heard elsewhere).';
COMMENT ON COLUMN public.v_island_vessel.reported_owner IS 'Owner as a publication reports it. Show it with owner_source and owner_wording.';
COMMENT ON COLUMN public.v_island_vessel.owner_wording IS 'stated | linked | associated: how strongly the source says it.';
COMMENT ON COLUMN public.v_island_vessel.owner_source IS 'Publication.';
COMMENT ON COLUMN public.v_island_vessel.owner_source_url IS 'Page that says it.';
COMMENT ON COLUMN public.v_island_vessel.owner_source_date IS 'Date of the page.';
COMMENT ON COLUMN public.v_island_vessel.support_vessel_to IS 'Yacht this one is reported to support.';
COMMENT ON COLUMN public.v_island_vessel.position_credit IS 'Credit line the position''s feed requires. Show it wherever the position is shown.';
COMMENT ON COLUMN public.v_island_vessel_day.day IS 'Local day (America/St_Barthelemy).';
COMMENT ON COLUMN public.v_island_vessel_day.yachts_24m IS 'Yachts of 24 m and over heard that day.';
COMMENT ON COLUMN public.v_island_vessel_day.yachts_40m IS 'Of those, 40 m and over.';
COMMENT ON COLUMN public.v_island_vessel_day.yachts_60m IS 'Of those, 60 m and over.';
COMMENT ON COLUMN public.v_island_vessel_day.as_of IS 'Newest fix behind the day.';

COMMIT;

NOTIFY pgrst, 'reload schema';
