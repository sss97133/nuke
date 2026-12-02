-- Exact live predecessor from 20261111220000; disposable contract only.
CREATE OR REPLACE FUNCTION public.live_finish_estimates(p_vehicle_ids uuid[] DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH beat AS (
    SELECT (SELECT max(h.predicted_at) FROM public.hammer_predictions h WHERE h.model_version = 32) AS at32,
           (SELECT max(h.predicted_at) FROM public.hammer_predictions h
             WHERE h.model_version = 33 AND h.predicted_at > now() - interval '2 hours') AS at33
  ), fresh AS (
    SELECT b.at32, b.at33, b.at33 IS NOT NULL AS ok33, coalesce(b.at32 > now() - interval '2 hours', false) AS ok32 FROM beat b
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
                 h.confidence_score, h.current_bid, h.predicted_at, h.notes
          FROM public.hammer_predictions h
          WHERE h.vehicle_id = l.id
            AND ((h.model_version = 33 AND f.ok33) OR (h.model_version = 32 AND f.ok32))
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
  );
$$;
REVOKE ALL ON FUNCTION public.live_finish_estimates(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.live_finish_estimates(uuid[]) TO anon, authenticated, service_role;
