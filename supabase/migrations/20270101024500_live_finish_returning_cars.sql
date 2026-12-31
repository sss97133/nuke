-- A car that was at auction before, and a lot in overtime, keep their price range.
--
-- live_finish_estimates() asked the car's own row (vehicles.sale_status, platform_source, auction_end_date) whether its lot
-- is open. Open Bring a Trailer lots that fail that question were estimated every hour and given to nobody:
-- * a car that was at auction before, or first seen on a site that is not a board house. Its row keeps the last sale and
--   address, and the open lot is a vehicle_events episode.
-- * a lot in overtime. A late bid moves the episode's end within a second and the car's row at the next board read, up to
--   15 minutes later. 3,405 of the 4,116 lots closed in the 30 days before ran past their scheduled minute.
-- Measured 2026-12-31 22:52 UTC, this body against the live one: 447 cars with an estimate instead of 383, none lost and
-- none changed. Returning cars are estimated as well as the others: of 462 closed in the 35 days before, 82.0% ended inside
-- the range (82.3% of the 3,755 others).
--
-- The body is production's of 2026-12-31 (md5 of prosrc 1f883455673044f27d481a7cc58ca719) with the UNION added.

SET lock_timeout = '3s';

DO $$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.live_finish_estimates(uuid[])'::regprocedure)
     NOT IN ('1f883455673044f27d481a7cc58ca719', '2f7c322b90236d145171909a215c377f') THEN
    RAISE EXCEPTION 'live_finish_estimates changed since this migration was written: rebuild it on the current body';
  END IF;
END $$;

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
    UNION
    -- The lot itself, whatever its car's row says: a car that was at auction before still reads as it left the last one,
    -- and a late bid moves this end at once.
    SELECT v.id
    FROM public.vehicle_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
    WHERE e.source_platform = 'bat' AND e.event_type = 'auction' AND e.event_status IN ('active', 'live')
      AND e.sold_at IS NULL AND e.duplicate_of_event_id IS NULL AND e.ended_at > now()
      AND v.is_public AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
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
  'Vehicle-keyed live model-32 estimates for supported public auction lots while the writer runs and the lot was computed within two hours. A lot is open by its car''s row or, at Bring a Trailer, by its own episode, so a car that was at auction before and a lot in overtime keep theirs: estimated_at is the row''s own time or, when later, the time the estimator confirmed it (live_finish_checks). Model 33 is temporarily withheld because this vehicle-only interface cannot prove a current auction episode. Model-32 results here are vehicle-scoped; use the separate episode reader for exact-source estimates. Source predictions and writer metadata are not rewritten.';
