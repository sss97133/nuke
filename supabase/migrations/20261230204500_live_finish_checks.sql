-- An estimate that still stands stays on the screen.
--
-- The hourly estimator (scripts/market/live-finish.mjs) computes every open lot again and writes a new row only when
-- the bid changed, a horizon was crossed or the auction's identity changed. Both readers expire each lot's row two hours
-- after it was written (20261128160003, 20261128201510), so a lot whose bid stood still lost its estimate although the
-- estimator had just confirmed it. Measured 2026-12-30 14:16 UTC: 320 of the 398 Bring a Trailer lots with an estimate
-- made at the bid they still show were given to nobody; of the 123 cars closing that day 48 had none in the app.
--
-- live_finish_checks holds the missing fact: this prediction was computed again at checked_at and left standing. A
-- row's age counts from there. The two-hour rule itself stays: a lot the estimator stops computing still loses its
-- estimate, and an old row nobody confirmed is still never shown.
--
-- Both bodies are production's of 2026-12-30 (md5 of prosrc f7c460ed99ef104ec63ed75e739b3c6d and
-- 08c8c7053e69cec7986ef815c5041676) with three lines changed in each: the join, the age and the time returned. The second
-- also stops naming one house: its event is already fixed by the id the board gives and by the lot's own address (all 481
-- open events at a Bring a Trailer address carry that house's source, and none another's).

SET lock_timeout = '3s';

CREATE TABLE public.live_finish_checks (
  prediction_id uuid PRIMARY KEY REFERENCES public.hammer_predictions(id) ON DELETE CASCADE,
  checked_at timestamptz NOT NULL
);
COMMENT ON TABLE public.live_finish_checks IS
  'When the hourly finish estimator last computed an open lot again and left this prediction standing (same bid, same horizon, same auction). One row per confirmed prediction, moved forward each hour. Writer: scripts/market/live-finish.mjs, service key. Readers: live_finish_estimates, live_finish_episode_estimates.';
COMMENT ON COLUMN public.live_finish_checks.prediction_id IS 'The hammer_predictions row that was confirmed.';
COMMENT ON COLUMN public.live_finish_checks.checked_at IS 'The time of the source read the lot was computed from again: the board''s sync, or the other house''s last read. Never the machine''s clock.';
ALTER TABLE public.live_finish_checks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.live_finish_checks FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.live_finish_checks TO service_role;

CREATE OR REPLACE FUNCTION public.live_finish_estimates(p_vehicle_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH beat AS (
    SELECT (SELECT max(h.predicted_at) FROM public.hammer_predictions h WHERE h.model_version = 32) AS at32,
           (SELECT max(h.predicted_at) FROM public.hammer_predictions h
             WHERE h.model_version = 33 AND h.predicted_at > now() - interval '2 hours') AS at33
  ), fresh AS (
    SELECT b.at32, b.at33, false AS ok33, coalesce(b.at32 > now() - interval '2 hours' AND b.at32 <= now() + interval '1 minute', false) AS ok32 FROM beat b
  ), live AS (
    SELECT v.id
    FROM public.vehicles v
    WHERE v.is_public AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.sale_status = 'auction_live'
      AND (v.platform_source = 'bringatrailer'
           OR EXISTS (SELECT 1 FROM public.live_board_houses lh
                      WHERE lh.enabled AND (v.platform_source = lh.house OR v.listing_url ~* lh.host_pattern)))
      AND v.auction_end_date IS NOT NULL
      AND v.auction_end_date::timestamptz > now()
      AND (p_vehicle_ids IS NULL OR v.id = ANY (p_vehicle_ids))
  ), est AS (
    SELECT l.id, h.model_version, h.predicted_hammer, h.predicted_low, h.predicted_high, h.confidence_score, h.current_bid,
           h.predicted_at, CASE WHEN h.notes IS JSON OBJECT THEN h.notes::jsonb END AS n
    FROM live l
    CROSS JOIN fresh f
    CROSS JOIN LATERAL (
      -- the lot's latest row of each fresh model; model 33 unless the model 32 row is more than an hour newer
      SELECT y.* FROM (
        SELECT x.*, max(x.predicted_at) FILTER (WHERE x.model_version = 32) OVER () AS at32_lot
        FROM (
          SELECT DISTINCT ON (h.model_version) h.model_version, h.predicted_hammer, h.predicted_low, h.predicted_high,
                 h.confidence_score, h.current_bid, greatest(h.predicted_at, k.checked_at) AS predicted_at, h.notes
          FROM public.hammer_predictions h
          LEFT JOIN public.live_finish_checks k ON k.prediction_id = h.id
          WHERE h.vehicle_id = l.id
            AND ((h.model_version = 33 AND f.ok33) OR (h.model_version = 32 AND f.ok32))
            AND greatest(h.predicted_at, k.checked_at) > now() - interval '2 hours'
            AND greatest(h.predicted_at, k.checked_at) <= now() + interval '1 minute'
          ORDER BY h.model_version, h.predicted_at DESC
        ) x
      ) y
      ORDER BY (y.model_version = 33 AND (y.at32_lot IS NULL OR y.predicted_at >= y.at32_lot - interval '1 hour')) DESC,
               (y.model_version = 32) DESC
      LIMIT 1
    ) h
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'writer_at', (SELECT CASE WHEN ok33 THEN at33 ELSE at32 END FROM fresh),
    'fresh', (SELECT ok33 OR ok32 FROM fresh),
    'model', (SELECT CASE WHEN ok33 THEN 33 WHEN ok32 THEN 32 END FROM fresh),
    'writers', (SELECT jsonb_build_object('32', at32, '33', at33) FROM fresh),
    'columns', jsonb_build_array('vehicle_id', 'estimate', 'low', 'high', 'grade', 'coverage', 'sentence',
                                 'estimated_at', 'bid_at_estimate', 'comps_through', 'model', 'factors'),
    'rows', coalesce((
      SELECT jsonb_agg(jsonb_build_array(e.id, e.predicted_hammer, e.predicted_low, e.predicted_high, e.n->>'grade',
                                         e.confidence_score, CASE WHEN e.model_version = 32 THEN e.n->>'sentence' END,
                                         e.predicted_at, e.current_bid, e.n->>'comps_through', e.model_version,
                                         CASE WHEN e.model_version = 33 AND jsonb_typeof(e.n->'factors') = 'object'
                                              THEN e.n->'factors' END) ORDER BY e.id)
      FROM est e), '[]'::jsonb),
    'analogs', CASE WHEN (SELECT ok33 OR ok32 FROM fresh) AND p_vehicle_ids IS NOT NULL AND cardinality(p_vehicle_ids) <= 5 THEN coalesce((
      SELECT jsonb_object_agg(e.id, coalesce(e.n->'analogs', '[]'::jsonb)) FROM est e), '{}'::jsonb) END
  )
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;

COMMENT ON FUNCTION public.live_finish_estimates(uuid[]) IS
  'Vehicle-keyed live model-32 estimates for supported public auction lots while the writer runs and the lot was computed within two hours: estimated_at is the row''s own time or, when later, the time the estimator confirmed it (live_finish_checks). Model 33 is temporarily withheld because this vehicle-only interface cannot prove a current auction episode. Model-32 results here are vehicle-scoped; use the separate episode reader for exact-source estimates. Source predictions and writer metadata are not rewritten.';

CREATE OR REPLACE FUNCTION public.live_finish_episode_estimates(p_lots jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF jsonb_typeof(p_lots) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Expected an array of 1 to 40 lot references' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(p_lots) < 1 OR jsonb_array_length(p_lots) > 40 THEN
    RAISE EXCEPTION 'Expected an array of 1 to 40 lot references' USING ERRCODE = '22023';
  END IF;

  RETURN (
    WITH requested AS MATERIALIZED (
      SELECT DISTINCT
        CASE WHEN pg_input_is_valid(x->>'vehicle_id', 'uuid') THEN (x->>'vehicle_id')::uuid END AS vehicle_id,
        rtrim(x->>'listing_url', '/') AS listing_url
      FROM jsonb_array_elements(p_lots) x
      WHERE jsonb_typeof(x) = 'object'
        AND length(x->>'listing_url') <= 512
        AND x->>'listing_url' ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
    ), beat AS MATERIALIZED (
      SELECT max(predicted_at) AS at FROM public.hammer_predictions WHERE model_version = 32
    ), board AS MATERIALIZED (
      SELECT public.market_pulse_live() AS value
    ), board_clock AS MATERIALIZED (
      SELECT CASE WHEN pg_input_is_valid(value->>'synced_at', 'timestamp with time zone')
                  THEN (value->>'synced_at')::timestamptz END AS at FROM board
    ), board_columns AS MATERIALIZED (
      SELECT CASE WHEN count(*) FILTER (WHERE name = 'id') = 1
                  THEN min((pos-1)::integer) FILTER (WHERE name = 'id') END AS id_pos,
             CASE WHEN count(*) FILTER (WHERE name = 'listing_url') = 1
                  THEN min((pos-1)::integer) FILTER (WHERE name = 'listing_url') END AS url_pos,
             CASE WHEN count(*) FILTER (WHERE name = 'ends_at') = 1
                  THEN min((pos-1)::integer) FILTER (WHERE name = 'ends_at') END AS end_pos,
             CASE WHEN count(*) FILTER (WHERE name = 'current_bid') = 1
                  THEN min((pos-1)::integer) FILTER (WHERE name = 'current_bid') END AS bid_pos
      FROM board CROSS JOIN LATERAL jsonb_array_elements_text(
        CASE WHEN jsonb_typeof(board.value->'columns') = 'array' THEN board.value->'columns' ELSE '[]'::jsonb END
      ) WITH ORDINALITY AS columns(name, pos)
    ), board_rows AS MATERIALIZED (
      SELECT a->>c.id_pos AS vehicle_id, rtrim(a->>c.url_pos, '/') AS listing_url,
             CASE WHEN pg_input_is_valid(a->>c.end_pos, 'timestamp with time zone')
               THEN (a->>c.end_pos)::timestamptz END AS ends_at,
             CASE WHEN jsonb_typeof(a->c.bid_pos) = 'number' THEN (a->>c.bid_pos)::numeric END AS current_bid,
             count(*) OVER (PARTITION BY a->>c.id_pos) AS presentations
      FROM board CROSS JOIN board_columns c CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(board.value->'auctions') = 'array' THEN board.value->'auctions' ELSE '[]'::jsonb END
      ) a
      WHERE c.id_pos IS NOT NULL AND c.url_pos IS NOT NULL AND c.end_pos IS NOT NULL AND c.bid_pos IS NOT NULL
    ), candidates AS MATERIALIZED (
      SELECT v.id AS vehicle_id, b.listing_url, b.current_bid AS board_bid, e.id AS event_id
      FROM requested r
      JOIN board_rows b ON b.vehicle_id = r.vehicle_id::text AND b.listing_url = r.listing_url
      CROSS JOIN board
      CROSS JOIN LATERAL (SELECT board.value->'identity_links'->b.listing_url AS value) l
      CROSS JOIN LATERAL (SELECT board.value->'native_state'->b.vehicle_id AS value) n
      CROSS JOIN LATERAL (SELECT coalesce(l.value, n.value) AS value) evidence
      JOIN public.vehicles v ON v.id = r.vehicle_id
      JOIN public.auction_events_canonical e ON e.id = CASE
        WHEN pg_input_is_valid(evidence.value->>'auction_event_id', 'uuid')
          THEN (evidence.value->>'auction_event_id')::uuid END
      WHERE b.presentations = 1 AND b.ends_at > now() AND b.current_bid > 0
        AND ((l.value IS NOT NULL AND l.value->'applied' = 'true'::jsonb
              AND l.value->>'basis' = 'retained_native_current_episode'
              AND l.value->>'canonical_vehicle_id' = v.id::text)
          OR (l.value IS NULL AND n.value->>'basis' = 'canonical_native_fold'
              AND (n.value->'source_listing_claims' IS NULL OR n.value->'source_listing_claims' = 'null'::jsonb
                   OR (jsonb_typeof(n.value->'source_listing_claims') = 'object'
                       AND rtrim(n.value#>>'{source_listing_claims,source_url}', '/') = b.listing_url))))
        AND v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        -- the event the board names for this lot, at this lot's own address: which house it is follows from that
        AND e.vehicle_id = v.id AND e.outcome = 'live'
        AND rtrim(e.source_url, '/') = b.listing_url AND e.auction_end_date > now()
    ), chosen AS MATERIALIZED (
      SELECT c.*, h.predicted_hammer, h.predicted_low, h.predicted_high, h.confidence_score,
             h.current_bid, h.predicted_at, h.n
      FROM candidates c CROSS JOIN beat CROSS JOIN board_clock
      CROSS JOIN LATERAL (
        SELECT x.predicted_hammer, x.predicted_low, x.predicted_high, x.confidence_score,
               x.current_bid, greatest(x.predicted_at, k.checked_at) AS predicted_at,
               CASE WHEN x.notes IS JSON OBJECT THEN x.notes::jsonb ELSE '{}'::jsonb END AS n
        FROM public.hammer_predictions x
        LEFT JOIN public.live_finish_checks k ON k.prediction_id = x.id
        WHERE x.vehicle_id = c.vehicle_id AND x.model_version = 32
          AND x.current_bid = c.board_bid
          AND greatest(x.predicted_at, k.checked_at) > now() - interval '2 hours'
          AND greatest(x.predicted_at, k.checked_at) <= now() + interval '1 minute'
          AND CASE WHEN x.notes IS JSON OBJECT THEN x.notes::jsonb ELSE '{}'::jsonb END @>
              jsonb_build_object('source_event_id', c.event_id::text, 'source_listing_url', c.listing_url)
          AND CASE WHEN x.notes IS JSON OBJECT THEN x.notes::jsonb ELSE '{}'::jsonb END->>'source_identity_basis'
              IN ('retained_native_current_episode', 'canonical_native_fold')
          AND x.predicted_low > 0 AND x.predicted_low <= x.predicted_hammer AND x.predicted_hammer <= x.predicted_high
        ORDER BY x.predicted_at DESC
        LIMIT 1
      ) h
      WHERE beat.at > now() - interval '2 hours' AND beat.at <= now() + interval '1 minute'
        AND board_clock.at > now() - interval '2 hours' AND board_clock.at <= now() + interval '1 minute'
    )
    SELECT jsonb_build_object(
      'as_of', now(), 'writer_at', beat.at, 'board_at', board_clock.at,
      'fresh', coalesce(beat.at > now() - interval '2 hours' AND beat.at <= now() + interval '1 minute'
                        AND board_clock.at > now() - interval '2 hours' AND board_clock.at <= now() + interval '1 minute', false),
      'rows', coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'vehicle_id', c.vehicle_id, 'listing_url', c.listing_url, 'auction_event_id', c.event_id,
          'estimate', c.predicted_hammer, 'low', c.predicted_low, 'high', c.predicted_high,
          'grade', CASE WHEN c.n->>'grade' IN ('A', 'B', 'C') THEN c.n->>'grade' END,
          'coverage', c.confidence_score,
          'sentence', CASE WHEN jsonb_typeof(c.n->'sentence') = 'string' AND length(c.n->>'sentence') <= 512
                           THEN c.n->>'sentence' END,
          'estimated_at', c.predicted_at, 'bid_at_estimate', c.current_bid,
          'comps_through', CASE WHEN jsonb_typeof(c.n->'comps_through') = 'string'
                                     AND length(c.n->>'comps_through') <= 32 THEN c.n->>'comps_through' END,
          'model', 32, 'analogs', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
              'title', CASE WHEN jsonb_typeof(a->'title') = 'string' AND length(a->>'title') <= 512 THEN a->>'title' END,
              'url', CASE WHEN jsonb_typeof(a->'url') = 'string' AND length(a->>'url') <= 512
                                AND a->>'url' ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$' THEN a->>'url' END,
              'closed', CASE WHEN jsonb_typeof(a->'closed') = 'string' AND length(a->>'closed') <= 32 THEN a->>'closed' END,
              'bid', CASE WHEN jsonb_typeof(a->'bid') = 'number' THEN a->'bid' END,
              'final', CASE WHEN jsonb_typeof(a->'final') = 'number' THEN a->'final' END,
              'outcome', CASE WHEN jsonb_typeof(a->'outcome') = 'string' AND length(a->>'outcome') <= 80 THEN a->>'outcome' END))
            FROM (SELECT value AS a FROM jsonb_array_elements(
              CASE WHEN jsonb_typeof(c.n->'analogs') = 'array' THEN c.n->'analogs' ELSE '[]'::jsonb END
            ) LIMIT 5) analogs
          ), '[]'::jsonb)
        ) ORDER BY c.vehicle_id, c.listing_url) FROM chosen c
      ), '[]'::jsonb)
    ) FROM beat CROSS JOIN board_clock
  );
END;
$function$;

COMMENT ON FUNCTION public.live_finish_episode_estimates(jsonb) IS
  'Bounded public model 32 estimates and allowlisted analog fields for exact, uniquely verified current BaT episodes; matches the prediction receipt to the board and event, counts its age from the last confirmation (live_finish_checks), and withholds model 33 and ambiguous presentations.';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES (
  'live-lots-show-their-estimate',
  'An open lot whose latest estimate was made at the bid it shows now has that estimate in the app (one lot in twenty may lag).',
  $q$WITH board AS MATERIALIZED (SELECT public.market_pulse_live() AS v),
  at AS (SELECT max(ord) FILTER (WHERE name = 'id')::int - 1 AS id, max(ord) FILTER (WHERE name = 'current_bid')::int - 1 AS bid
         FROM board CROSS JOIN LATERAL jsonb_array_elements_text(board.v->'columns') WITH ORDINALITY c(name, ord)),
  lots AS (SELECT (a->>at.id)::uuid AS id, (a->>at.bid)::numeric AS bid
           FROM board CROSS JOIN at CROSS JOIN LATERAL jsonb_array_elements(board.v->'auctions') a),
  held AS (SELECT l.id FROM lots l
           CROSS JOIN LATERAL (SELECT h.current_bid FROM public.hammer_predictions h
                               WHERE h.vehicle_id = l.id AND h.model_version = 32 ORDER BY h.predicted_at DESC LIMIT 1) h
           WHERE h.current_bid = l.bid),
  shown AS (SELECT (r->>0)::uuid AS id FROM jsonb_array_elements(public.live_finish_estimates()->'rows') r),
  n AS (SELECT count(*) AS held, count(*) FILTER (WHERE s.id IS NULL) AS hidden FROM held h LEFT JOIN shown s ON s.id = h.id)
SELECT CASE WHEN hidden * 20 > held THEN hidden ELSE 0 END AS left_n, held AS of_n FROM n$q$,
  'fix(market): keep an estimate the hourly run confirmed on screen', 2)
ON CONFLICT (key) DO NOTHING;
