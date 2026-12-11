-- Island audit gap F (2026-12-10): stored stay folds and rolling week views.
--
-- island.season_weeks(): the 20 weeks (Saturday to Saturday) from the island week holding today. v_listing_week and
-- v_villa_week (and through them v_island_beds_week) read it instead of the hard-coded 2026-12-19..2027-04-17 series,
-- so the window moves with the island date. Same columns.
--
-- island.fact gains typed grain columns: villa_id -> island.villa, host -> island.host, area, week_start. Readers filter
-- on them; subject_key stays the uniqueness label.
--
-- public.island_fold_stays(): for every week of season_weeks(), from the newest read of each listing (spans / open)
-- and its taken spans (the v_unit_nights kinds):
--   stay_nights      taken villa-nights                 (villa, area and host grain; host = the listings'' host)
--   bedroom_nights   taken nights x villa bedrooms       (villas with a bedroom count)
--   stay_value_usd   taken nights priced by island.night_rate_picks, median across rate keys (villa and area grain)
-- A villa-week is written when one of its reads covers the week. computed_at = the newest input clock (calendar read,
-- unit edge, rate period); a row is inserted only when its value differs from the newest one of its grain.
-- pg_cron 'island-fold-stays' runs it hourly, then the stay value, source and header folds.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

CREATE FUNCTION island.season_weeks()
RETURNS TABLE (week_start date)
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT (t.ws + 7 * g)::date
  FROM (SELECT d - ((extract(isodow FROM d)::int + 1) % 7) AS ws
        FROM (SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d) x) t
  CROSS JOIN generate_series(0, 19) g
$$;
COMMENT ON FUNCTION island.season_weeks() IS 'The 20 island weeks (Saturday start) from the week holding today''s island date.';

CREATE OR REPLACE VIEW island.v_listing_week WITH (security_invoker = true) AS
WITH weeks AS (
         SELECT sw.week_start FROM island.season_weeks() sw
        ), lr AS (
         SELECT l.property_id,
            l.host,
            l.upstream_host,
            l.calendar_quality,
            l.upstream_calendar_quality,
            l.listing_key,
            l.listing_type,
            l.name,
            l.source_url,
            l.discovered_via,
            l.villa_id,
            l.identity_method,
            l.identity_confidence,
            l.identity_counts,
            r.fetched_at,
            r.status AS read_status,
            r.horizon_start,
            r.horizon_end
           FROM (island.v_listing l
             JOIN island.v_calendar_latest r ON ((r.property_id = l.property_id)))
          WHERE (l.listing_type = 'rental'::text)
        )
 SELECT lr.property_id,
    lr.host,
    lr.upstream_host,
    lr.upstream_calendar_quality,
    lr.villa_id,
    lr.identity_counts,
    lr.fetched_at,
    w.week_start,
        CASE
            WHEN (lr.read_status = ANY (ARRAY['stale'::text, 'empty_unmaintained'::text])) THEN 'unknown'::text
            WHEN (lr.read_status = 'blocked_all'::text) THEN 'booked'::text
            WHEN ((lr.horizon_end IS NOT NULL) AND ((w.week_start + 7) > lr.horizon_end)) THEN 'unknown'::text
            WHEN ((lr.horizon_start IS NOT NULL) AND (w.week_start < lr.horizon_start)) THEN 'unknown'::text
            WHEN (EXISTS ( SELECT 1
               FROM (island.calendar_span s
                 JOIN island.calendar_kind k ON ((k.kind = s.kind)))
              WHERE ((s.property_id = lr.property_id) AND (s.fetched_at = lr.fetched_at) AND (k.class = ANY (ARRAY['booked'::text, 'held'::text, 'closed'::text])) AND (s.start_on < (w.week_start + 7)) AND (s.end_exclusive > w.week_start)))) THEN 'booked'::text
            WHEN (EXISTS ( SELECT 1
               FROM (island.calendar_span s
                 JOIN island.calendar_kind k ON ((k.kind = s.kind)))
              WHERE ((s.property_id = lr.property_id) AND (s.fetched_at = lr.fetched_at) AND (k.class = 'unclear'::text) AND (s.start_on < (w.week_start + 7)) AND (s.end_exclusive > w.week_start)))) THEN 'unknown'::text
            ELSE 'open'::text
        END AS state
   FROM (lr
     CROSS JOIN weeks w);

CREATE OR REPLACE VIEW island.v_villa_week AS
WITH weeks AS (
         SELECT sw.week_start FROM island.season_weeks() sw
        ), src0 AS (
         SELECT lw.villa_id,
            lw.upstream_host,
            lw.week_start,
                CASE
                    WHEN bool_or((lw.state = 'booked'::text)) THEN 'booked'::text
                    WHEN bool_or((lw.state = 'open'::text)) THEN 'open'::text
                    ELSE 'unknown'::text
                END AS state
           FROM island.v_listing_week lw
          WHERE ((lw.villa_id IS NOT NULL) AND lw.identity_counts AND (lw.upstream_calendar_quality = 'live'::text))
          GROUP BY lw.villa_id, lw.upstream_host, lw.week_start
        ), src AS (
         SELECT s.villa_id,
            s.upstream_host,
            s.week_start,
            s.state
           FROM src0 s
          WHERE ((s.upstream_host <> 'airbnb'::text) OR (NOT (EXISTS ( SELECT 1
                   FROM src0 o
                  WHERE ((o.villa_id = s.villa_id) AND (o.week_start = s.week_start) AND (o.upstream_host <> 'airbnb'::text) AND (o.state <> 'unknown'::text))))))
        ), agg AS (
         SELECT src.villa_id,
            src.week_start,
            count(*) FILTER (WHERE (src.state = 'open'::text)) AS n_open,
            count(*) FILTER (WHERE (src.state = 'booked'::text)) AS n_booked,
            count(*) FILTER (WHERE (src.state = 'unknown'::text)) AS n_unknown,
            array_agg(src.upstream_host ORDER BY src.upstream_host) FILTER (WHERE (src.state = 'open'::text)) AS sources_open,
            array_agg(src.upstream_host ORDER BY src.upstream_host) FILTER (WHERE (src.state = 'booked'::text)) AS sources_booked
           FROM src
          GROUP BY src.villa_id, src.week_start
        )
 SELECT v.id AS villa_id,
    v.villa_key,
    v.canonical_name,
    v.area,
    v.bedrooms,
    w.week_start,
        CASE
            WHEN ((a.n_booked > 0) AND (a.n_open > 0)) THEN 'conflict'::text
            WHEN (a.n_booked > 0) THEN 'booked'::text
            WHEN (a.n_open >= 2) THEN 'open_confirmed'::text
            WHEN (a.n_open = 1) THEN 'open_one_source'::text
            ELSE 'unknown'::text
        END AS status,
    COALESCE(a.n_open, (0)::bigint) AS n_sources_open,
    COALESCE(a.n_booked, (0)::bigint) AS n_sources_booked,
    COALESCE(a.n_unknown, (0)::bigint) AS n_sources_unknown,
    COALESCE(a.sources_open, '{}'::text[]) AS sources_open,
    COALESCE(a.sources_booked, '{}'::text[]) AS sources_booked
   FROM ((island.villa v
     CROSS JOIN weeks w)
     LEFT JOIN agg a ON (((a.villa_id = v.id) AND (a.week_start = w.week_start))));

ALTER TABLE island.fact ADD COLUMN villa_id uuid REFERENCES island.villa(id) ON DELETE RESTRICT;
ALTER TABLE island.fact ADD COLUMN host text REFERENCES island.host(code);
ALTER TABLE island.fact ADD COLUMN area text;
ALTER TABLE island.fact ADD COLUMN week_start date;
CREATE INDEX fact_key_week_idx ON island.fact (key, week_start, computed_at DESC);
CREATE INDEX fact_villa_idx ON island.fact (villa_id) WHERE villa_id IS NOT NULL;
COMMENT ON COLUMN island.fact.villa_id IS 'Grain: the villa the fact is about (island.villa), when villa grain.';
COMMENT ON COLUMN island.fact.host IS 'Grain: the agency / listing host (island.host), when host grain.';
COMMENT ON COLUMN island.fact.area IS 'Grain: the island area, when area grain (also set on villa grain).';
COMMENT ON COLUMN island.fact.week_start IS 'Grain: the island week (Saturday start), when week grain.';

CREATE FUNCTION public.island_fold_stays(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_at timestamptz; v_doc uuid; n int;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_stays', true);
  SELECT greatest((SELECT max(fetched_at) FROM island.calendar_read), (SELECT max(landed_at) FROM island.unit_property),
                  (SELECT max(landed_at) FROM island.rate_period)) INTO v_at;
  SELECT cr.document_id INTO v_doc FROM island.calendar_read cr ORDER BY cr.fetched_at DESC LIMIT 1;
  IF v_doc IS NULL THEN
    RETURN jsonb_build_object('facts_inserted', 0, 'reason', 'no calendar read');
  END IF;

  CREATE TEMP TABLE _w ON COMMIT DROP AS SELECT week_start FROM island.season_weeks();
  -- newest read per listing, its villa and host
  CREATE TEMP TABLE _rd ON COMMIT DROP AS
  SELECT c.property_id, c.fetched_at, c.horizon_start, c.horizon_end, pr.listing_host AS host, lv.villa_id
  FROM (SELECT DISTINCT ON (cr.property_id) cr.property_id, cr.fetched_at, cr.status, cr.horizon_start, cr.horizon_end
        FROM island.calendar_read cr ORDER BY cr.property_id, cr.fetched_at DESC) c
  JOIN public.properties pr ON pr.id = c.property_id
  JOIN island.listing_villa lv ON lv.property_id = c.property_id AND lv.superseded_by IS NULL AND lv.villa_id IS NOT NULL
  WHERE c.status IN ('spans', 'open');
  -- taken nights of each read inside the window and its horizon
  CREATE TEMP TABLE _tn ON COMMIT DROP AS
  SELECT DISTINCT rd.villa_id, rd.host, d::date AS night
  FROM _rd rd
  JOIN island.calendar_span s ON s.property_id = rd.property_id AND s.fetched_at = rd.fetched_at
   AND s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')
  CROSS JOIN LATERAL generate_series(
      greatest(s.start_on, (SELECT min(week_start) FROM _w), coalesce(rd.horizon_start, s.start_on)),
      least(coalesce(s.end_exclusive, s.start_on + 1), (SELECT max(week_start) + 7 FROM _w), coalesce(rd.horizon_end, 'infinity'::date)) - 1,
      interval '1 day') d;
  CREATE TEMP TABLE _vn ON COMMIT DROP AS
  SELECT DISTINCT tn.villa_id, tn.night, w.week_start FROM _tn tn
  JOIN _w w ON tn.night >= w.week_start AND tn.night < w.week_start + 7;
  -- villa-weeks some read covers
  CREATE TEMP TABLE _vw ON COMMIT DROP AS
  SELECT DISTINCT rd.villa_id, w.week_start FROM _rd rd JOIN _w w
    ON (rd.horizon_start IS NULL OR rd.horizon_start <= w.week_start)
   AND (rd.horizon_end IS NULL OR rd.horizon_end >= w.week_start + 7);
  ANALYZE _rd; ANALYZE _tn; ANALYZE _vn; ANALYZE _vw;
  -- price each taken villa-night through the villa's stay unit
  CREATE TEMP TABLE _q ON COMMIT DROP AS
  SELECT row_number() OVER () AS rn, vn.villa_id, vn.night, u.id AS unit_id, coalesce(v.bedrooms, 0)::int AS bed
  FROM _vn vn JOIN island.villa v ON v.id = vn.villa_id
  JOIN island.unit u ON u.unit_key = v.villa_key AND u.kind = 'stay';
  CREATE TEMP TABLE _pv ON COMMIT DROP AS
  SELECT q.villa_id, q.night, percentile_cont(0.5) WITHIN GROUP (ORDER BY pk.usd) AS usd
  FROM (SELECT array_agg(unit_id ORDER BY rn) AS u, array_agg(night ORDER BY rn) AS d, array_agg(bed ORDER BY rn) AS b FROM _q) a
  CROSS JOIN LATERAL island.night_rate_picks(a.u, a.d, a.b) pk
  JOIN _q q ON q.rn = pk.i
  GROUP BY q.villa_id, q.night;

  CREATE TEMP TABLE _f (key text, subject_key text, week_start date, villa_id uuid, host text, area text,
                        value numeric, unit text, method text, sources text) ON COMMIT DROP;
  -- villa grain
  INSERT INTO _f
  SELECT k.key, 'villa:' || v.villa_key, vw.week_start, v.id, NULL, v.area,
         CASE k.key WHEN 'stay_nights' THEN x.nights WHEN 'bedroom_nights' THEN x.nights * v.bedrooms ELSE x.value END,
         CASE k.key WHEN 'stay_value_usd' THEN 'USD' ELSE 'nights' END, k.method,
         CASE WHEN k.key = 'stay_value_usd' THEN 'priced ' || x.priced || ' of ' || x.nights || ' taken nights' END
  FROM _vw vw JOIN island.villa v ON v.id = vw.villa_id
  LEFT JOIN (SELECT vn.villa_id, vn.week_start, count(*)::numeric AS nights, count(pv.usd) AS priced0,
                    round(coalesce(sum(pv.usd), 0)) AS value0
             FROM _vn vn LEFT JOIN _pv pv ON pv.villa_id = vn.villa_id AND pv.night = vn.night
             GROUP BY 1, 2) x0 ON x0.villa_id = vw.villa_id AND x0.week_start = vw.week_start
  CROSS JOIN LATERAL (SELECT coalesce(x0.nights, 0) AS nights, coalesce(x0.priced0, 0) AS priced, coalesce(x0.value0, 0) AS value) x
  CROSS JOIN (VALUES ('stay_nights', 'taken nights in the week across the villa''s newest listing reads'),
                     ('bedroom_nights', 'taken nights x the villa''s bedrooms'),
                     ('stay_value_usd', 'taken nights x median across rate keys of the shortest covering agency period (island.night_rate_picks); list price before fees')) k(key, method)
  WHERE k.key <> 'bedroom_nights' OR v.bedrooms IS NOT NULL;
  -- area grain: the sum of its villas
  INSERT INTO _f
  SELECT key, 'area:' || area, week_start, NULL, NULL, area, sum(value), min(unit), min(method), NULL
  FROM _f WHERE villa_id IS NOT NULL AND area IS NOT NULL GROUP BY key, area, week_start;
  -- host grain: taken villa-nights its listings show
  INSERT INTO _f
  SELECT k.key, 'host:' || tn.host, w.week_start, NULL, tn.host, NULL,
         CASE k.key WHEN 'stay_nights' THEN count(*) ELSE sum(v.bedrooms) END, 'nights',
         CASE k.key WHEN 'stay_nights' THEN 'taken villa-nights its listings'' newest reads show'
                    ELSE 'taken villa-nights its listings show x the villa''s bedrooms' END, NULL
  FROM _tn tn JOIN _w w ON tn.night >= w.week_start AND tn.night < w.week_start + 7
  JOIN island.villa v ON v.id = tn.villa_id
  CROSS JOIN (VALUES ('stay_nights'), ('bedroom_nights')) k(key)
  WHERE tn.host IN (SELECT code FROM island.host)
  GROUP BY k.key, tn.host, w.week_start;

  INSERT INTO island.fact (key, subject_key, subject_date, value, low, high, unit, is_estimate, method, sources,
                           computed_at, document_id, villa_id, host, area, week_start)
  SELECT f.key, f.subject_key, f.week_start, f.value, NULL, NULL, f.unit, f.key = 'stay_value_usd', f.method, f.sources,
         v_at, v_doc, f.villa_id, f.host, f.area, f.week_start
  FROM _f f
  WHERE f.value IS NOT NULL
    AND f.value IS DISTINCT FROM (SELECT x.value FROM island.fact x
                                  WHERE x.key = f.key AND x.subject_key = f.subject_key AND x.subject_date = f.week_start
                                  ORDER BY x.computed_at DESC LIMIT 1)
  ON CONFLICT ON CONSTRAINT fact_key DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('computed_at', v_at, 'villa_weeks', (SELECT count(*) FROM _vw),
                            'taken_villa_nights', (SELECT count(*) FROM _vn), 'priced_villa_nights', (SELECT count(*) FROM _pv),
                            'facts_inserted', n);
END
$$;
COMMENT ON FUNCTION public.island_fold_stays(jsonb) IS 'Fold: stay_nights, bedroom_nights and stay_value_usd per villa, area and host for each island.season_weeks() week, into island.fact (changed values only). Hourly by pg_cron island-fold-stays. service_role only.';
REVOKE ALL ON FUNCTION public.island_fold_stays(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_fold_stays(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_fold_stays(jsonb) TO service_role;

COMMIT;

DO $$ BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'island-fold-stays';
  PERFORM cron.schedule('island-fold-stays', '17 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '5min'; SET lock_timeout = '5s'; SELECT public.island_fold_stays(); SELECT public.island_fold_booking_values(); SELECT public.island_fold_booking_sources(); SELECT public.island_fold_header_facts()$cmd$);
END $$;

NOTIFY pgrst, 'reload schema';
