-- A prior listing can belong to another lot or to another car. Carry a
-- screened sale's public house link into the same shared price used by
-- comparisons and the advisor. Preserve the subject, amount, day and kind.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='10s';

-- The live typed reader batches untrusted-price checks and caches its plan.
-- The earlier SQL definition has the same output expression. Preserve each
-- implementation and its original language, costs, settings and permissions.
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure
    AND NOT prosecdef AND provolatile='s' AND md5(prosrc) IN (
      '6cbd2928f051a51e081f9a438af3f56e','cc22b08c6713460768fa68a3219e1c50',
      '878f4386bcdadd69fc24560b5a66e18f','ae2e712819aac792ceb270d7c882e2aa'))
    OR NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.vehicle_sold_event_source(uuid,numeric)'::regprocedure
      AND NOT prosecdef AND provolatile='s' AND md5(prosrc)='14ccf58033719e2ab7daf44c40493174')
  THEN RAISE EXCEPTION 'Recheck the current typed price and sold event source before applying this change'; END IF;
END $guard$;

DO $patch$
DECLARE
  target regprocedure := 'public.vehicle_price_facts(uuid[])'::regprocedure;
  definition text := pg_get_functiondef(target);
  before_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  original constant text := $old$THEN coalesce(f.native_ask_url,f.source_url) ELSE f.source_url END$old$;
  replacement constant text := $new$THEN coalesce(f.native_ask_url,f.source_url)
         -- Only an admitted sale can use the correction journal. Other kinds
         -- keep their original listing, including when a sale was withheld.
         WHEN f.basis IS NOT NULL AND f.f_sold_from='sale_price' AND f.f_sold_amount>0
           AND f.f_sold_on IS NOT NULL AND f.is_public AND f.is_for_sale IS FALSE
           AND f.canonical_platform='barrett-jackson' AND f.canonical_outcome='sold'
           AND f.sale_status='sold' AND f.auction_outcome='sold'
         THEN coalesce((
           SELECT e.source_url
           FROM public.vehicles car
           CROSS JOIN LATERAL (
             -- The writer appends a receipt for each corrected field. Read
             -- the latest price or day change before checking its source.
             SELECT c AS change, c->'source' AS cite
             FROM jsonb_array_elements(CASE
               WHEN jsonb_typeof(car.provenance_metadata->'sale_provenance_corrections')='array'
               THEN car.provenance_metadata->'sale_provenance_corrections'
               ELSE '[]'::jsonb END) WITH ORDINALITY AS j(c,seq)
             WHERE c->>'field' IN ('sale_date','sale_price')
             ORDER BY seq DESC LIMIT 1
           ) last_sale
           JOIN public.vehicle_events e ON e.vehicle_id=car.id AND e.id::text=cite->>'event_id'
           WHERE car.id=f.id AND car.sale_price=f.f_sold_amount AND car.sale_date=f.f_sold_on
             AND car.sale_price_currency IS NULL AND car.sale_price_usd IS NULL
             AND change->>'corrected'=CASE change->>'field'
               WHEN 'sale_date' THEN to_char(car.sale_date,'YYYY-MM-DD') ELSE car.sale_price::text END
             AND cite @> jsonb_build_object(
               'basis','retained_bj_lot_run_day_v1','type','listing_page_snapshot',
               'run_day',car.sale_date,'reported_amount',f.f_sold_amount,'currency','USD',
               'amount_basis','house_published','lot_number',e.lot_number,'ref',e.source_url)
             AND cite->>'html_sha256' ~ '^[0-9a-f]{64}$' AND nullif(cite->>'snapshot_id','') IS NOT NULL
             AND e.event_status='sold' AND e.source_platform='barrettjackson'
             AND e.source_suspect IS NULL AND e.identity_check IS NULL AND e.duplicate_of_event_id IS NULL
             AND e.final_price=f.f_sold_amount AND e.currency_code='USD' AND nullif(e.lot_number,'') IS NOT NULL
             AND e.source_url IS DISTINCT FROM f.source_url
             AND e.source_url ~ '^https://barrett-jackson[.]com/[a-z0-9-]+/docket/vehicle/[a-z0-9-]+-[0-9]+$'
             AND e.source_url=public.vehicle_sold_event_source(f.id,f.f_sold_amount)->>'url'
         ),f.source_url)
         ELSE f.source_url END$new$;
BEGIN
  IF before_hash IN ('cc22b08c6713460768fa68a3219e1c50','ae2e712819aac792ceb270d7c882e2aa') THEN RETURN; END IF;
  IF cardinality(string_to_array(definition,original))<>2 THEN
    RAISE EXCEPTION 'Missing or repeated source expression';
  END IF;
  EXECUTE replace(definition,original,replacement);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND md5(prosrc)=CASE before_hash
      WHEN '6cbd2928f051a51e081f9a438af3f56e' THEN 'cc22b08c6713460768fa68a3219e1c50'
      WHEN '878f4386bcdadd69fc24560b5a66e18f' THEN 'ae2e712819aac792ceb270d7c882e2aa' END)
  THEN RAISE EXCEPTION 'Unexpected change to the typed price reader'; END IF;
END $patch$;
COMMIT;
