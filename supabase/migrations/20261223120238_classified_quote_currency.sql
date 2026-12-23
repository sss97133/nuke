-- Annotate each dated Craigslist price only when the publisher recorded USD
-- on that same offer. Reads existing, public testimony as the invoker.
-- The listing event, price selection, sale status and search stay unchanged.
-- Revert with supabase/rollbacks/20261223120238_classified_quote_currency_down.sql
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='9s';

DO $change$
DECLARE
  target regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  before_hash constant text := 'e0735a2aafd82944d6bb0d4079b2ae1d';
  after_hash constant text := 'c3b64be264f8955fc181437d4067ac6a';
  marker constant text := '  -- end_craigslist_ask_v2.';
  original text := pg_get_functiondef(target);
  first_pos integer := strpos(original,'  -- craigslist_ask_v2.');
  last_pos integer := strpos(original,marker);
  prior text;
  patched text;
BEGIN
  IF first_pos=0 OR last_pos<=first_pos THEN RAISE EXCEPTION 'Missing classified ask reader'; END IF;
  prior := substr(original,first_pos,last_pos-first_pos+length(marker));
  IF md5(prior)=after_hash THEN RETURN; END IF;
  IF md5(prior)<>before_hash OR strpos(substr(original,first_pos+1),'  -- craigslist_ask_v2.')>0 THEN
    RAISE EXCEPTION 'Review changed classified ask reader before patching';
  END IF;
  patched := prior;
  patched := replace(patched,
$old$        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount,$old$,
$new$        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount, currency.proof AS usd_id,$new$);
  patched := replace(patched,
$old$        FROM ad a JOIN public.vehicle_observations o ON o.vehicle_id=a.car AND o.source_id=a.publisher$old$,
$new$        FROM ad a JOIN public.vehicle_observations o ON o.vehicle_id=a.car AND o.source_id=a.publisher
        -- A unit is testimony about one amount, never an additional offer.
        -- Bind both records to the same seller, capture, instant and amount.
        LEFT JOIN LATERAL (
          SELECT CASE WHEN count(*)=1 AND bool_and(
            u.extraction_method='craigslist_offer_currency_v1'
            AND u.observed_at=o.observed_at AND u.ingested_at<=now() AND isfinite(u.ingested_at)
            AND u.structured_data='{"price_currency":"USD","source_claims_only":true}'::jsonb
            AND u.citation_excerpt='"priceCurrency":"USD"'
            AND u.extraction_metadata#>>'{raw,field}'='Product.offers.priceCurrency'
            AND u.extraction_metadata#>>'{raw,price_observation_id}'=o.id::text
            AND u.extraction_metadata#>>'{raw,post_id}'=a.post
            AND u.extraction_metadata#>'{raw,price}'=o.structured_data->'listing_asking_price'
            AND u.extraction_metadata#>>'{raw,source_capture,observed_at}'=
                to_char(o.observed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
            AND u.extraction_metadata#>>'{raw,source_capture,html_sha256}' ~ '^[0-9a-f]{64}$'
            AND u.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=u.source_snapshot_id::text
            AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=u.source_snapshot_id::text
            AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id=u.source_snapshot_id)
            AND (o.extraction_metadata#>'{raw,source_capture,html_sha256}' IS NULL OR
                 o.extraction_metadata#>'{raw,source_capture,html_sha256}'=u.extraction_metadata#>'{raw,source_capture,html_sha256}')
            AND o.extraction_metadata#>>'{raw,post_id}'=a.post
            AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
            AND NOT (o.structured_data ? 'price_currency')
            AND o.observed_at=CASE
              WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
               AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
              THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END
          ) THEN min(u.id::text) END AS proof
          FROM public.vehicle_observations u
          WHERE u.vehicle_id=a.car AND u.source_id=a.publisher AND u.id<>o.id
            AND u.source_identifier=a.post AND u.source_url=a.url AND u.kind='listing'
            AND u.subject_type='vehicle' AND (u.subject_id IS NULL OR u.subject_id=a.car)
            AND u.is_superseded IS FALSE AND u.superseded_by IS NULL
            AND public.observation_is_public(u.kind,u.structured_data)
            AND (u.extraction_metadata#>>'{raw,price_observation_id}'=o.id::text
                 OR (u.observed_at=o.observed_at AND u.structured_data ? 'price_currency'))
        ) currency ON true$new$);
  patched := replace(patched,
$old$        SELECT a.*,r.id observation,r.observed_at,r.amount quote$old$,
$new$        SELECT a.*,r.id observation,r.observed_at,r.amount quote,r.usd_id$new$);
  patched := replace(patched,
$old$        'priceLabel',CASE WHEN a.status='ended' THEN 'Last ask · currency unrecorded' ELSE relist_head->>'priceLabel' END,$old$,
$new$        'priceLabel',CASE WHEN a.usd_id IS NOT NULL THEN CASE WHEN a.status='ended' THEN 'Last ask' ELSE 'Asking' END
                          WHEN a.status='ended' THEN 'Last ask · currency unrecorded' ELSE relist_head->>'priceLabel' END,$new$);
  patched := replace(patched,
$old$        'price',CASE WHEN a.status='ended' THEN jsonb_build_object($old$,
$new$        'price',(CASE WHEN a.status='ended' THEN jsonb_build_object($new$);
  patched := replace(patched,
$old$           'source',relist_head#>'{price,source}' || jsonb_build_object('id',a.observation,'url',a.url)) END,$old$,
$new$           'source',relist_head#>'{price,source}' || jsonb_build_object('id',a.observation,'url',a.url)) END)
          || CASE WHEN a.usd_id IS NOT NULL THEN '{"unit":"USD"}'::jsonb ELSE '{}'::jsonb END,$new$);
  patched := replace(patched,
$old$             SELECT jsonb_agg(jsonb_build_object('id',h.id,'observed_at',h.observed_at,'amount',h.amount)$old$,
$new$             SELECT jsonb_agg(jsonb_build_object('id',h.id,'observed_at',h.observed_at,'amount',h.amount)
                  || CASE WHEN h.usd_id IS NOT NULL THEN jsonb_build_object('unit','USD','unit_observation_id',h.usd_id)
                          ELSE '{}'::jsonb END$new$);
  IF md5(patched)<>after_hash THEN RAISE EXCEPTION 'Unexpected classified currency patch'; END IF;
  EXECUTE replace(original,prior,patched);
  IF pg_get_functiondef(target) IS DISTINCT FROM replace(original,prior,patched) THEN
    RAISE EXCEPTION 'Unexpected vehicle profile definition after currency patch';
  END IF;
END
$change$;
COMMIT;
