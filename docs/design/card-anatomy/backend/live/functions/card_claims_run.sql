-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_claims_run(p_batch integer DEFAULT 10000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  st public.card_claim_state;
  got integer;
  n_folded integer;
  last_at timestamptz;
  last_id uuid;
  shapes jsonb[];
  n_asks integer := 0;
  n_ref integer := 0;
  cur_at timestamptz;
  cur_id uuid;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_claims_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_claim_state WHERE id FOR UPDATE;
  SELECT coalesce(array_agg(s.structured_match), '{}') INTO shapes
    FROM public.vehicle_observation_private_shapes s WHERE s.active;

  CREATE TEMP TABLE IF NOT EXISTS _claim_batch (
    id uuid, ingested_at timestamptz, vehicle_id uuid, source_url text, observed_at timestamptz, trust numeric,
    extraction_method text, is_superseded boolean, sd jsonb, txt text, cond text, spec jsonb,
    refold boolean NOT NULL DEFAULT false) ON COMMIT DROP;
  TRUNCATE _claim_batch;
  INSERT INTO _claim_batch
  SELECT o.id, o.ingested_at, o.vehicle_id, o.source_url, o.observed_at, o.confidence_score,
         o.extraction_method, o.is_superseded, o.structured_data,
         CASE WHEN o.extraction_method IN ('html_parse', 'ebay_browse_api_v1', 'ebay_browse_search_v1') THEN o.content_text END,
         -- getItem's condition, as eBay returned it, kept on the observation (extraction_metadata.raw.condition)
         CASE WHEN o.extraction_method = 'ebay_browse_api_v1' THEN o.extraction_metadata->'raw'->>'condition' END,
         -- getItem's item specifics, as eBay returned them (extraction_metadata.raw.specifics: name/value pairs)
         CASE WHEN o.extraction_method = 'ebay_browse_api_v1'
               AND jsonb_typeof(o.extraction_metadata->'raw'->'specifics') = 'array'
              THEN o.extraction_metadata->'raw'->'specifics' END
    FROM public.vehicle_observations o
   WHERE o.kind = 'listing'
     AND o.ingested_at >= st.watermark_at
     AND NOT (o.ingested_at = st.watermark_at AND o.id <= st.watermark_id)
     -- A row that commits late with an earlier ingested_at would fall behind the watermark: walk only settled rows.
     AND o.ingested_at < now() - interval '2 minutes'
   ORDER BY o.ingested_at, o.id
   LIMIT greatest(1, least(p_batch, 20000));
  GET DIAGNOSTICS got = ROW_COUNT;

  -- The eBay refold, once: the board's eBay asks newest seen first, 500 a run (keyset on seen_at, vehicle_id), and the
  -- getItem observations they hold (idx_vo_vehicle_source_kind), so specifics captured before this fold read them
  -- reach the card. getItem rows that land later arrive through the walk above.
  IF st.ebay_refold_done_at IS NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS _ebay_asks (vehicle_id uuid, seen_at timestamptz) ON COMMIT DROP;
    TRUNCATE _ebay_asks;
    INSERT INTO _ebay_asks
    SELECT a.vehicle_id, a.seen_at FROM public.classified_asks_live a
     WHERE a.source_platform = 'ebay_motors'
       AND a.seen_at <= st.ebay_cursor_seen_at
       AND (a.seen_at, a.vehicle_id) < (st.ebay_cursor_seen_at, st.ebay_cursor_id)
     ORDER BY a.seen_at DESC, a.vehicle_id DESC
     LIMIT 500;
    GET DIAGNOSTICS n_asks = ROW_COUNT;
    SELECT e.seen_at, e.vehicle_id INTO cur_at, cur_id FROM _ebay_asks e ORDER BY e.seen_at, e.vehicle_id LIMIT 1;
    INSERT INTO _claim_batch
    SELECT o.id, o.ingested_at, o.vehicle_id, o.source_url, o.observed_at, o.confidence_score,
           o.extraction_method, o.is_superseded, o.structured_data, o.content_text,
           o.extraction_metadata->'raw'->>'condition',
           CASE WHEN jsonb_typeof(o.extraction_metadata->'raw'->'specifics') = 'array'
                THEN o.extraction_metadata->'raw'->'specifics' END,
           true
      FROM _ebay_asks e
      JOIN public.vehicle_observations o ON o.vehicle_id = e.vehicle_id
     WHERE o.kind = 'listing' AND o.extraction_method = 'ebay_browse_api_v1' AND o.is_superseded IS NOT TRUE;
    GET DIAGNOSTICS n_ref = ROW_COUNT;
    UPDATE public.card_claim_state
       SET ebay_cursor_seen_at = coalesce(cur_at, ebay_cursor_seen_at),
           ebay_cursor_id = coalesce(cur_id, ebay_cursor_id),
           ebay_refolded = ebay_refolded + n_ref,
           ebay_refold_done_at = CASE WHEN n_asks < 500 THEN now() END
     WHERE id;
  END IF;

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

  -- W78A (2026-12-23): Removed one-time 2026-12-03 bare eBay "used" retirement DELETE+UPDATE
  -- (0 rows remaining, card_claims_run is the sole writer and never writes 'used'; the unindexed
  -- UPDATE WHERE condition = 'used' did a full 1,464-page Seq Scan 360x/day = ~400k-525k reads/day).

  IF got = 0 AND n_ref = 0 THEN
    UPDATE public.card_claim_state SET caught_up_at = coalesce(caught_up_at, now()), last_run_at = now() WHERE id;
    RETURN 0;
  END IF;

  WITH c AS (
    SELECT b.vehicle_id, b.id, b.source_url, b.observed_at, b.trust,
           CASE WHEN jsonb_typeof(b.sd->'cylinders') = 'number'
                 AND (b.sd->>'cylinders') ~ '^[0-9]{1,2}$'
                 AND (b.sd->>'cylinders')::int BETWEEN 1 AND 16
                THEN (b.sd->>'cylinders')::smallint
                -- eBay's "Number of Cylinders" item specific, as the seller set it
                ELSE (SELECT CASE WHEN btrim(x->>'value') ~ '^[0-9]{1,2}$' THEN btrim(x->>'value')::smallint END
                        FROM jsonb_array_elements(b.spec) x
                       WHERE x->>'name' = 'Number of Cylinders'
                         AND CASE WHEN btrim(x->>'value') ~ '^[0-9]{1,2}$'
                                  THEN btrim(x->>'value')::int BETWEEN 1 AND 16 ELSE false END
                       LIMIT 1) END AS cylinders,
           -- eBay's "Vehicle Title" (clean, salvage, rebuilt...) and "For Sale By" (dealer, private seller), the
           -- seller's words lower-cased; UNSPECIFIED states nothing and stays blank
           (SELECT lower(btrim(x->>'value')) FROM jsonb_array_elements(b.spec) x
             WHERE x->>'name' = 'Vehicle Title' AND length(btrim(x->>'value')) BETWEEN 2 AND 60
               AND lower(btrim(x->>'value')) NOT IN ('unspecified', 'n/a', 'na', 'none', '--')
             LIMIT 1) AS title_status,
           (SELECT lower(btrim(x->>'value')) FROM jsonb_array_elements(b.spec) x
             WHERE x->>'name' = 'For Sale By' AND length(btrim(x->>'value')) BETWEEN 2 AND 40
               AND lower(btrim(x->>'value')) NOT IN ('unspecified', 'n/a', 'na', 'none', '--')
             LIMIT 1) AS seller_type,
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
        OR title_status IS NOT NULL OR seller_type IS NOT NULL
     ORDER BY vehicle_id,
              2 * (cylinders IS NOT NULL)::int + (condition IS NOT NULL)::int + 2 * (eng IS NOT NULL)::int
              + (title_status IS NOT NULL)::int + (seller_type IS NOT NULL)::int DESC,
              observed_at DESC, id DESC
  ), up AS (
    INSERT INTO public.vehicle_card_claims AS k
           (vehicle_id, observation_id, source_url, observed_at, trust, cylinders, condition, engine_text,
            engine_text_liters, title_status, seller_type, folded_at)
    SELECT n.vehicle_id, n.id, n.source_url, n.observed_at, n.trust, n.cylinders, n.condition, n.eng->>'phrase',
           (n.eng->>'liters')::numeric, n.title_status, n.seller_type, now()
      FROM newest n
      JOIN public.vehicles v ON v.id = n.vehicle_id
    ON CONFLICT (vehicle_id) DO UPDATE
       SET observation_id = excluded.observation_id, source_url = excluded.source_url,
           observed_at = excluded.observed_at, trust = excluded.trust,
           cylinders = excluded.cylinders, condition = excluded.condition, engine_text = excluded.engine_text,
           engine_text_liters = excluded.engine_text_liters, title_status = excluded.title_status,
           seller_type = excluded.seller_type, folded_at = now(), checked_at = now()
     WHERE 2 * (excluded.cylinders IS NOT NULL)::int + (excluded.condition IS NOT NULL)::int + 2 * (excluded.engine_text IS NOT NULL)::int
             + (excluded.title_status IS NOT NULL)::int + (excluded.seller_type IS NOT NULL)::int
           > 2 * (k.cylinders IS NOT NULL)::int + (k.condition IS NOT NULL)::int + 2 * (k.engine_text IS NOT NULL)::int + (k.title_status IS NOT NULL)::int + (k.seller_type IS NOT NULL)::int
        OR (2 * (excluded.cylinders IS NOT NULL)::int + (excluded.condition IS NOT NULL)::int + 2 * (excluded.engine_text IS NOT NULL)::int
             + (excluded.title_status IS NOT NULL)::int + (excluded.seller_type IS NOT NULL)::int
            = 2 * (k.cylinders IS NOT NULL)::int + (k.condition IS NOT NULL)::int + 2 * (k.engine_text IS NOT NULL)::int + (k.title_status IS NOT NULL)::int + (k.seller_type IS NOT NULL)::int
            AND excluded.observed_at >= k.observed_at)
    RETURNING 1
  )
  SELECT count(*) INTO n_folded FROM up;

  SELECT ingested_at, id INTO last_at, last_id FROM _claim_batch WHERE NOT refold ORDER BY ingested_at DESC, id DESC LIMIT 1;
  UPDATE public.card_claim_state
     SET watermark_at = coalesce(last_at, watermark_at), watermark_id = CASE WHEN last_at IS NULL THEN watermark_id ELSE last_id END,
         walked = walked + got, folded = folded + n_folded,
         last_run_at = now(),
         caught_up_at = CASE WHEN got < p_batch THEN coalesce(caught_up_at, now()) ELSE caught_up_at END
   WHERE id;
  RETURN got;
END;
$function$
