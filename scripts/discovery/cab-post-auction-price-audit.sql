-- C&B post-auction agreement: two independently retained native API controls.
-- Read-only. Exact keys preserve case and compare capture, auction, episode, and general sale rows.
-- A closing bid is not a hammer; a reported later agreement has no proved transaction time.
WITH fixtures(lot,snapshot_id,expected_status,expected_close_bid,expected_agreement) AS (
  VALUES ('3BL28b8d','6e55f255-0680-4fd7-a407-9a59a33fe989'::uuid,'sold',125000::numeric,125000::numeric),
         ('36VxWARO','3cc03267-371e-4697-a9a4-994ede32e1bc'::uuid,'sold_after',130000,135000),
         ('3BGz5JeE','f496d950-e797-4807-9e05-fa7f95f6a9b3'::uuid,'sold_after',27000,28000)
), capture AS MATERIALIZED (
  SELECT f.*,s.listing_url,s.fetched_at,s.html_sha256,
         CASE WHEN s.success AND s.platform='carsandbids' AND s.metadata->>'auction_id'=f.lot
           AND strpos(s.html,'<script id="cab-v2-json" type="application/json">')>0
           AND right(s.html,9)='</script>'
           THEN substring(s.html from strpos(s.html,'<script id="cab-v2-json" type="application/json">')
             +length('<script id="cab-v2-json" type="application/json">')
             for length(s.html)-9-(strpos(s.html,'<script id="cab-v2-json" type="application/json">')
             +length('<script id="cab-v2-json" type="application/json">')-1))
         END AS payload
  FROM fixtures f LEFT JOIN public.listing_page_snapshots s ON s.id=f.snapshot_id
), native AS (
  SELECT c.*,CASE WHEN pg_input_is_valid(payload,'jsonb') THEN payload::jsonb END AS doc
  FROM capture c
), witness AS (
  SELECT n.*,doc#>>'{detail,id}' AS native_lot,doc#>>'{detail,status}' AS native_status,
         (doc#>>'{detail,stats,current_bid,amount}')::numeric AS source_bid,
         (doc#>>'{detail,stats,sale_amount}')::numeric AS source_agreement,
         doc#>>'{detail,stats,auction_end}' AS source_close
  FROM native n
)
SELECT w.lot,w.snapshot_id,w.fetched_at,w.source_close,
       w.native_lot=w.lot AND w.native_status=w.expected_status
          AND w.source_bid=w.expected_close_bid AND w.source_agreement=w.expected_agreement AS exact_witness,
       w.native_status,w.source_bid,w.source_agreement,
       e.id AS episode_id,e.vehicle_id,e.event_status,e.current_price,e.final_price,e.price_basis,e.ended_at,e.sold_at,
       a.id AS auction_id,a.high_bid,a.winning_bid,a.hammer_price,a.sale_type,
       (SELECT count(*) FROM public.vehicle_sale_events v WHERE v.auction_event_id=a.id AND v.kind='post_auction_sale'
          AND v.status='confirmed') AS confirmed_later_rows
FROM witness w
LEFT JOIN public.vehicle_events e ON e.source_platform='cars_and_bids' AND e.source_listing_id=w.lot
  AND e.event_type='auction' AND e.duplicate_of_event_id IS NULL
LEFT JOIN public.auction_events a ON a.source='cars_and_bids' AND a.source_listing_id=w.lot
  AND a.vehicle_id=e.vehicle_id AND a.duplicate_of IS NULL
ORDER BY w.lot;
