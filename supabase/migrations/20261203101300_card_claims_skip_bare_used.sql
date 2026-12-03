-- A bare eBay "used" is not a condition claim; the fold retires the ones it made.
--
-- #4385 folded eBay's listing condition from the episode (vehicle_events.metadata.page.condition) and took bare "Used":
-- 921 claims on 2026-12-03 10:00Z. On a used-car listing "Used" states nothing about the car, so it filled the
-- condition zone with noise where the card should show the honest blank (lead's call, 2026-12-03 09:27Z).
--   1. card_claims_run takes from eBay only conditions that state something: new, certified pre-owned, for parts or not
--      working. The CHECK keeps admitting 'used' (no constraint churn); the fold just never writes it.
--   2. getItem rows (ebay_browse_api_v1) give their condition too: eBay's answer is already kept on the observation,
--      extraction_metadata->'raw'->>'condition' ("Used" 957, "New" 2 of 959 in the 20 h to 10:03Z), so no lander change is
--      needed; the same rule applies (new, certified pre-owned, for parts or not working; never bare "used"). The walk
--      is rewound 24 hours once so the getItem rows already passed are read.
--   3. The fold's own retire step, every run: a folded "used" is cleared, and a claim row that held nothing else leaves the
--      fold (vehicle_card_claims is a derived fold, not testimony; its source observations are untouched). After the first
--      run it finds nothing.
--
-- Tables touched: vehicle_card_claims (rows retired by the fold), card_claim_state (watermark rewound); function card_claims_run.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.card_claims_run(p_batch integer DEFAULT 10000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  st public.card_claim_state;
  got integer;
  n_folded integer;
  last_at timestamptz;
  last_id uuid;
  shapes jsonb[];
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_claims_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_claim_state WHERE id FOR UPDATE;
  SELECT coalesce(array_agg(s.structured_match), '{}') INTO shapes
    FROM public.vehicle_observation_private_shapes s WHERE s.active;

  CREATE TEMP TABLE IF NOT EXISTS _claim_batch (
    id uuid, ingested_at timestamptz, vehicle_id uuid, source_url text, observed_at timestamptz, trust numeric,
    extraction_method text, is_superseded boolean, sd jsonb, txt text, cond text) ON COMMIT DROP;
  TRUNCATE _claim_batch;
  INSERT INTO _claim_batch
  SELECT o.id, o.ingested_at, o.vehicle_id, o.source_url, o.observed_at, o.confidence_score,
         o.extraction_method, o.is_superseded, o.structured_data,
         CASE WHEN o.extraction_method IN ('html_parse', 'ebay_browse_api_v1', 'ebay_browse_search_v1') THEN o.content_text END,
         -- getItem's condition, as eBay returned it, kept on the observation (extraction_metadata.raw.condition)
         CASE WHEN o.extraction_method = 'ebay_browse_api_v1' THEN o.extraction_metadata->'raw'->>'condition' END
    FROM public.vehicle_observations o
   WHERE o.kind = 'listing'
     AND o.ingested_at >= st.watermark_at
     AND NOT (o.ingested_at = st.watermark_at AND o.id <= st.watermark_id)
     -- A row that commits late with an earlier ingested_at would fall behind the watermark: walk only settled rows.
     AND o.ingested_at < now() - interval '2 minutes'
   ORDER BY o.ingested_at, o.id
   LIMIT greatest(1, least(p_batch, 20000));
  GET DIAGNOSTICS got = ROW_COUNT;

  -- Recheck: a folded claim whose observation was superseded or moved to another vehicle (a merge or unmerge) leaves
  -- the fold; 100 rows a run (each claim about once an hour), oldest check first (the fold is derived, not testimony).
  WITH due AS (
    SELECT k.vehicle_id FROM public.vehicle_card_claims k ORDER BY k.checked_at NULLS FIRST LIMIT 100
  ), gone AS (
    DELETE FROM public.vehicle_card_claims k
     USING due
     WHERE k.vehicle_id = due.vehicle_id
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations o
                        WHERE o.id = k.observation_id AND o.vehicle_id = k.vehicle_id AND o.is_superseded IS NOT TRUE)
    RETURNING k.vehicle_id
  )
  UPDATE public.vehicle_card_claims k SET checked_at = now()
    FROM due WHERE k.vehicle_id = due.vehicle_id AND k.vehicle_id NOT IN (SELECT vehicle_id FROM gone);

  -- Retire bare eBay "used": it states nothing about the car (2026-12-03). A claim row with nothing else leaves the fold.
  DELETE FROM public.vehicle_card_claims k
   WHERE k.condition = 'used' AND k.cylinders IS NULL AND k.engine_text IS NULL;
  UPDATE public.vehicle_card_claims k SET condition = NULL, folded_at = now()
   WHERE k.condition = 'used';

  IF got = 0 THEN
    UPDATE public.card_claim_state SET caught_up_at = coalesce(caught_up_at, now()), last_run_at = now() WHERE id;
    RETURN 0;
  END IF;

  WITH c AS (
    SELECT b.vehicle_id, b.id, b.source_url, b.observed_at, b.trust,
           CASE WHEN jsonb_typeof(b.sd->'cylinders') = 'number'
                 AND (b.sd->>'cylinders') ~ '^[0-9]{1,2}$'
                 AND (b.sd->>'cylinders')::int BETWEEN 1 AND 16
                THEN (b.sd->>'cylinders')::smallint END AS cylinders,
           CASE WHEN b.extraction_method = 'ebay_browse_search_v1' THEN (
                  -- eBay's condition, as the seller set it, from this listing's episode
                  SELECT lower(btrim(e.metadata->'page'->>'condition'))
                    FROM public.vehicle_events e
                   WHERE e.vehicle_id = b.vehicle_id AND e.source_platform = 'ebay_motors'
                     AND lower(btrim(e.metadata->'page'->>'condition')) IN ('new', 'certified pre-owned', 'for parts or not working')
                   ORDER BY (e.metadata->>'observation_id' = b.id::text) DESC NULLS LAST, e.created_at DESC
                   LIMIT 1)
                WHEN b.extraction_method = 'ebay_browse_api_v1' THEN
                  CASE regexp_replace(lower(btrim(b.cond)), '[^a-z]+', ' ', 'g')
                    WHEN 'new' THEN 'new'
                    WHEN 'certified pre owned' THEN 'certified pre-owned'
                    WHEN 'for parts or not working' THEN 'for parts or not working' END
                WHEN lower(btrim(b.sd->>'condition')) IN ('new', 'like new', 'excellent', 'good', 'fair', 'salvage')
                THEN lower(btrim(b.sd->>'condition')) END AS condition,
           public.card_listing_engine_phrase(b.txt, v.model) AS eng
      FROM _claim_batch b
      JOIN public.vehicles v ON v.id = b.vehicle_id
     WHERE b.extraction_method IN ('html_parse', 'ebay_browse_api_v1', 'ebay_browse_search_v1')
       AND b.vehicle_id IS NOT NULL
       AND b.is_superseded IS NOT TRUE
       AND b.observed_at IS NOT NULL AND isfinite(b.observed_at)
       AND NOT (b.sd @> ANY (shapes))
  ), newest AS (
    SELECT DISTINCT ON (vehicle_id) *
      FROM c
     WHERE cylinders IS NOT NULL OR condition IS NOT NULL OR eng IS NOT NULL
     ORDER BY vehicle_id,
              2 * (cylinders IS NOT NULL)::int + (condition IS NOT NULL)::int + 2 * (eng IS NOT NULL)::int DESC,
              observed_at DESC, id DESC
  ), up AS (
    INSERT INTO public.vehicle_card_claims AS k
           (vehicle_id, observation_id, source_url, observed_at, trust, cylinders, condition, engine_text,
            engine_text_liters, folded_at)
    SELECT n.vehicle_id, n.id, n.source_url, n.observed_at, n.trust, n.cylinders, n.condition, n.eng->>'phrase',
           (n.eng->>'liters')::numeric, now()
      FROM newest n
      JOIN public.vehicles v ON v.id = n.vehicle_id
    ON CONFLICT (vehicle_id) DO UPDATE
       SET observation_id = excluded.observation_id, source_url = excluded.source_url,
           observed_at = excluded.observed_at, trust = excluded.trust,
           cylinders = excluded.cylinders, condition = excluded.condition, engine_text = excluded.engine_text,
           engine_text_liters = excluded.engine_text_liters, folded_at = now(), checked_at = now()
     WHERE 2 * (excluded.cylinders IS NOT NULL)::int + (excluded.condition IS NOT NULL)::int + 2 * (excluded.engine_text IS NOT NULL)::int
           > 2 * (k.cylinders IS NOT NULL)::int + (k.condition IS NOT NULL)::int + 2 * (k.engine_text IS NOT NULL)::int
        OR (2 * (excluded.cylinders IS NOT NULL)::int + (excluded.condition IS NOT NULL)::int + 2 * (excluded.engine_text IS NOT NULL)::int
            = 2 * (k.cylinders IS NOT NULL)::int + (k.condition IS NOT NULL)::int + 2 * (k.engine_text IS NOT NULL)::int
            AND excluded.observed_at >= k.observed_at)
    RETURNING 1
  )
  SELECT count(*) INTO n_folded FROM up;

  SELECT ingested_at, id INTO last_at, last_id FROM _claim_batch ORDER BY ingested_at DESC, id DESC LIMIT 1;
  UPDATE public.card_claim_state
     SET watermark_at = last_at, watermark_id = last_id, walked = walked + got, folded = folded + n_folded,
         last_run_at = now(),
         caught_up_at = CASE WHEN got < p_batch THEN coalesce(caught_up_at, now()) ELSE caught_up_at END
   WHERE id;
  RETURN got;
END;
$function$;

UPDATE public.card_claim_state SET watermark_at = least(watermark_at, now() - interval '24 hours'),
       watermark_id = '00000000-0000-0000-0000-000000000000', caught_up_at = NULL
 WHERE id AND watermark_at > now() - interval '24 hours';
