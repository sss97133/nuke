-- Bring the two initial Explore pages through the current reader once. No new
-- evidence, recency bump, cursor change or background work. The normal job
-- keeps ownership of population snapshots and subsequent revalidation.
-- Contract: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL lock_timeout='500ms';
DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.classified_asks_live_compute(uuid[])'::regprocedure)
      IS DISTINCT FROM 'aa84707bba09de118a6741dbcd273c00' THEN
    RAISE EXCEPTION 'Classified reader changed';
  END IF;
END
$guard$;
WITH visible AS MATERIALIZED (
  SELECT (r->>'vehicle_id')::uuid vehicle_id, (r->>'event_id')::uuid event_id
  FROM jsonb_array_elements(public.classified_ask_finds(
    p_low_ask=>true,p_ebay_private=>false,p_hours=>72,p_sort=>'newest',p_limit=>160)->'rows') r
  UNION
  SELECT (r->>'vehicle_id')::uuid, (r->>'event_id')::uuid
  FROM jsonb_array_elements(public.classified_ask_board(
    p_hours=>720,p_sort=>'newest',p_limit=>40)->'rows') r
), picked AS MATERIALIZED (
  SELECT f.vehicle_id,f.event_id,f.card,f.folded_at,f.current_price,f.witnessed_at,f.source_platform
  FROM visible v JOIN public.classified_asks_live f USING(vehicle_id,event_id)
  WHERE f.source_platform IN ('ebay_motors','craigslist','facebook_marketplace')
    AND f.live_until>now()
  ORDER BY f.vehicle_id LIMIT 200
), fresh AS MATERIALIZED (
  SELECT c.* FROM public.classified_asks_live_compute(ARRAY(SELECT vehicle_id FROM picked)) c
), changed AS MATERIALIZED (
  SELECT c.* FROM fresh c JOIN picked p USING(vehicle_id,event_id,source_platform,witnessed_at)
  WHERE p.current_price IS NOT DISTINCT FROM c.current_price
    AND p.card->>'url'=c.card->>'url'
    AND (p.card->>'image' IS DISTINCT FROM c.card->>'image'
      OR (c.source_platform='ebay_motors' AND p.card#>'{position,asked}' IS DISTINCT FROM c.card#>'{position,asked}'))
)
UPDATE public.classified_asks_live f SET
  card=(CASE WHEN c.source_platform='ebay_motors' THEN f.card - 'image' - 'position' - 'merit'
             ELSE f.card - 'image' END) ||
       coalesce((SELECT jsonb_object_agg(k,v) FROM jsonb_each(c.card) AS j(k,v)
                 WHERE k='image' OR (c.source_platform='ebay_motors' AND k IN ('position','merit'))),'{}'::jsonb),
  sold_positioned=CASE WHEN c.source_platform='ebay_motors' THEN c.sold_positioned ELSE f.sold_positioned END,
  asked_positioned=CASE WHEN c.source_platform='ebay_motors' THEN c.asked_positioned ELSE f.asked_positioned END,
  position_share=CASE WHEN c.source_platform='ebay_motors' THEN c.position_share ELSE f.position_share END,
  exit7=CASE WHEN c.source_platform='ebay_motors' THEN c.exit7 ELSE f.exit7 END
FROM changed c JOIN picked p USING(vehicle_id,event_id)
WHERE f.vehicle_id=p.vehicle_id AND f.event_id=p.event_id AND f.folded_at=p.folded_at
  AND f.witnessed_at=p.witnessed_at AND f.current_price IS NOT DISTINCT FROM p.current_price
  AND f.family_id IS NOT DISTINCT FROM c.family_id AND f.card=p.card;
COMMIT;
