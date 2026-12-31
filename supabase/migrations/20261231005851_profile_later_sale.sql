-- vehicle_profile_read: a car sold at a later lot leads with that sale, not with the bid of the earlier lot that found no buyer.
--
-- The car's own row (sale_status, auction_outcome, high_bid) is written by the source that found the car, and stays at that lot.
-- Measured 2026-12-31: 372 public cars say "not sold" while a later row says sold, with price and day; 302 of them hold up here
-- (39 of the rest are Concept Carz rows marked as an ask and dated to a month only).
-- Of 21 looked at logged out, 12 lead with the earlier lot's high bid and 9 with no price at all.
--
--   vehicle_later_sales(ids)         the rule itself, once: the newest sold lot after the unsold one. Search cards read it too.
--   vehicle_recorded_sale_claim(id)  the header's price and label from it, or NULL.
-- There is no answer, and the header stays as it was, when the sale is not more than three days after the last unsold lot or has
-- the same address (one auction told twice), when the newest day has two prices, and when vehicle_sale_price_untrusted refuses
-- the price. A sale without a recorded currency says so. No row is changed. An open lot, a typed header, an asking price and a stated listing keep their place.
--   A car sold privately after the auction, without a stated price, gets the words "Sold privately" and no amount.
-- Undo: supabase/rollbacks/20261231005851_profile_later_sale_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_later_sales(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, amount numeric, currency_code text, sold_on date, source_url text, house text)
LANGUAGE sql STABLE SET search_path TO '' AS $f$
  -- Newest lot of each car that a source calls sold, with a price and a day, when it is after the lot its own row still shows.
  WITH car AS (
    SELECT v.id, (v.auction_end_date::timestamptz AT TIME ZONE 'UTC')::date AS own_day
    FROM public.vehicles v
    WHERE v.id = ANY (p_vehicle_ids) AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND (v.sale_status IN ('not_sold', 'unsold', 'bid_to') OR v.auction_outcome IN ('reserve_not_met', 'no_sale'))
  ), lots AS (
    -- One definition of sold: sale_outcome decides, event_status only where it is empty.
    -- One end day for a lot: ended_at, and where a house's row leaves it empty, sold_at (Mecum's bid-goes-on lots).
    SELECT e.vehicle_id, coalesce(e.sale_outcome::text, e.event_status) = 'sold' AS is_sold, e.final_price, e.currency_code,
           e.source_platform, rtrim(e.source_url, '/') AS source_url,
           e.sold_at_precision AS mark, d.said, d.said IN ('day', 'date', 'timestamp', 'exact') OR d.unmarked AS day_known,
           (e.sold_at AT TIME ZONE 'UTC')::date AS sold_on,
           (coalesce(e.ended_at, e.sold_at) AT TIME ZONE 'UTC')::date AS end_day
    FROM public.vehicle_events e JOIN car ON car.id = e.vehicle_id
    -- Which rows name the day of sale: the definition of vehicle_sold_event_source. A corrected clock carries its own precision.
    CROSS JOIN LATERAL (
      SELECT CASE WHEN c.corrected THEN e.metadata->>'sold_at_precision' ELSE e.sold_at_precision END AS said,
             NOT c.corrected AND e.sold_at_precision IS NULL AS unmarked
      FROM (SELECT (e.metadata ?| ARRAY['sold_at_precision', 'sold_at_method']) IS TRUE AS corrected) c) d
    WHERE e.event_type = 'auction' AND e.duplicate_of_event_id IS NULL
      AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect), 0) = 0
      AND e.sale_truth_role IS DISTINCT FROM 'duplicate' AND e.sale_truth_role IS DISTINCT FROM 'ask'
  ), sold AS (
    SELECT l.*, dense_rank() OVER (PARTITION BY l.vehicle_id ORDER BY l.sold_on DESC) AS nth FROM lots l
    WHERE l.is_sold AND l.final_price > 0 AND l.sold_on <= current_date
  ), last AS (
    SELECT s.vehicle_id, min(s.final_price) AS amount, min(s.sold_on) AS sold_on, bool_and(s.day_known) IS TRUE AS day_known,
           bool_or(s.day_known IS NOT TRUE AND (s.mark = 'month_placeholder' OR s.mark IS NULL AND s.said ~ '^month')) IS TRUE AS month_only,
           bool_or(s.day_known IS NOT TRUE AND s.mark IS NULL AND s.said ~ '^year') IS TRUE AS year_only,
           CASE WHEN min(s.currency_code) ~ '^[A-Z]{3}$' THEN min(s.currency_code) END AS unit,
           min(s.source_url) FILTER (WHERE s.source_url ~* '^https://') AS url, min(s.source_platform) AS house
    FROM sold s WHERE s.nth = 1 GROUP BY s.vehicle_id
    -- Two prices for the newest day: neither is chosen here.
    HAVING count(DISTINCT s.final_price) = 1 AND count(DISTINCT s.currency_code) <= 1
  )
  SELECT l.vehicle_id, l.amount, l.unit,
         -- No day where the source gives only the month or, as Barrett-Jackson's rows do (event_start), the auction's first day.
         CASE WHEN l.day_known THEN l.sold_on END, l.url, l.house
  FROM last l JOIN car ON car.id = l.vehicle_id
  CROSS JOIN LATERAL (
    SELECT coalesce(max(m.end_day), car.own_day) AS missed_on FROM lots m WHERE m.vehicle_id = l.vehicle_id AND m.is_sold IS FALSE) u
  -- A second lot, not the same one told twice: more than three days later (for a sale known by its month or year, a later
  -- one) and at another address.
  WHERE CASE WHEN l.year_only THEN date_trunc('year', l.sold_on) > date_trunc('year', u.missed_on)
             WHEN l.month_only THEN date_trunc('month', l.sold_on) > date_trunc('month', u.missed_on)
             ELSE l.sold_on > u.missed_on + 3 END
    AND NOT EXISTS (SELECT FROM lots m WHERE m.vehicle_id = l.vehicle_id AND m.is_sold IS FALSE AND m.source_url = l.url)
    AND NOT public.vehicle_sale_price_untrusted(l.vehicle_id, l.amount)
$f$;
COMMENT ON FUNCTION public.vehicle_later_sales(uuid[]) IS
  'The later-sale rule, once, for every reader (the profile header through vehicle_recorded_sale_claim, search cards directly): per public car whose own row says its lot did not sell, the newest lot recorded as sold after it. No row when nothing qualifies. sold_on is NULL when the source gives only the month, or only the first day of the auction (event_start), and returns by itself once the row''s day is corrected; currency_code is NULL when nobody recorded it, and then the amount is not dollars.';
REVOKE ALL ON FUNCTION public.vehicle_later_sales(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_later_sales(uuid[]) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.vehicle_recorded_sale_claim(p_vehicle_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $f$
  SELECT jsonb_build_object(
    'price', jsonb_build_object('value', l.amount, 'unit', coalesce(l.currency_code, ''), 'trust', 0.9,
      'observed_at', l.sold_on::timestamp AT TIME ZONE 'UTC',
      'source', coalesce(public.vehicle_sold_event_source(p_vehicle_id, l.amount)
          - CASE WHEN l.sold_on IS NULL THEN 'sold_at' ELSE '' END || '{"kind": "listing", "method": "sold"}'::jsonb,
        jsonb_build_object('kind', 'listing', 'method', 'sold', 'url', l.source_url, 'label', upper(translate(l.house, '-_', '  '))))),
    'priceLabel', CASE WHEN l.currency_code IS NULL THEN 'Last recorded sale · currency unrecorded' ELSE 'Last recorded sale' END)
  FROM public.vehicle_later_sales(ARRAY[p_vehicle_id]) l
  UNION ALL
  -- Sold after the auction, by private deal, price not stated: the word alone. It is the newest correction of the car's sale
  -- status that carries the house's own words.
  SELECT '{"price": null, "priceLabel": "Sold privately"}'::jsonb
  FROM public.vehicles v
  CROSS JOIN LATERAL (
    SELECT j.c FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v.provenance_metadata->'sale_provenance_corrections') = 'array'
      THEN v.provenance_metadata->'sale_provenance_corrections' ELSE '[]'::jsonb END) WITH ORDINALITY j(c, seq)
    WHERE j.c->>'field' = 'sale_status' ORDER BY j.seq DESC LIMIT 1) k
  WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.sale_status = 'sold' AND coalesce(v.sale_price, 0) = 0
    AND k.c#>>'{source,note}' ~* '\msold privately\M'
  LIMIT 1
$f$;
COMMENT ON FUNCTION public.vehicle_recorded_sale_claim(uuid) IS
  'The sale of a car whose own row says its lot did not sell, when a later lot is recorded as sold with a price and a day: the profile header''s price and priceLabel, or NULL. A car whose newest sale-status correction says "sold privately", without a price, gets that label and no price. Invoker rights: a visitor sees only what the tables let them see. Called by vehicle_profile_read.';
REVOKE ALL ON FUNCTION public.vehicle_recorded_sale_claim(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_recorded_sale_claim(uuid) TO anon, authenticated, service_role;

-- The rule is read once a day on 10 real cars, one row each for a different condition. Each was chosen because its answer changes
-- when that condition is taken out of the rule (2026-12-31). facts is a mark over the car's own row, its lots and the trust answer:
-- a car whose facts change leaves the first count and enters the second, so new data is not reported as a broken rule.
INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('later-sale-rule-holds', 'Known cars with unchanged facts still get the same later sale, or none, from vehicle_later_sales.', '#6013', 0,
   $q$WITH want(car, why, asked, amount, unit, sold_on, facts) AS (VALUES
        ('30671b0e-863e-419c-aa83-30f5f319087a'::uuid, 'a plain later sale, with its day'::text, 346000::numeric, 346000::numeric, 'USD'::text, '2024-08-17'::date, 'bb6139b26ac9a2355e7537304ecc70fc'::text),
        ('0f479678-3375-4f03-86d7-a5155d22a62c', 'own auction day when no unsold lot is dated', 175000, 175000, 'USD', '2024-05-05', 'ee578008cb98b0e0c68cceb01194315c'),
        ('33bba849-709a-4dd7-a961-c14bb53f7d73', 'no recorded currency', 47300, 47300, NULL, NULL, '3e26d704af761bed0a554b74e894ce00'),
        ('1451cf2b-ed28-4d11-b741-1b3dd21cad9a', 'no day where the row holds the first day of the auction', 902000, 902000, 'USD', NULL, '3d6d2b295d142b3312e99b49c85c966b'),
        ('98b0d3de-b085-4fd5-8fdb-b5c5cc6efe67', 'unsold lot dated only by sold_at', 192500, NULL, NULL, NULL, '8b53c47ac8ecd019b7db0fa1f1041878'),
        ('1184b909-6df5-448b-962a-86bdc7c60689', 'two prices on the newest day', 49500, NULL, NULL, NULL, '06e84b4c5a365b0652b9d7d854c9337c'),
        ('3ee59381-1d16-4ece-ad1f-ac26c38948b0', 'a row marked as an ask', 20600, NULL, NULL, NULL, '248b622f46d2b26df9b0dc9aa9e4fedb'),
        ('2b2d146f-19f2-4985-8a49-32d63a23f5b2', 'a row marked as a duplicate', 59000, NULL, NULL, NULL, '375bc6a01fc34ee5415752eba6645767'),
        ('076fe709-c185-4046-ba01-abc35eb85a91', 'a price the trust check refuses', 30800, NULL, NULL, NULL, '88cfaeb9261619dcad79fecdb9738695'),
        ('1a158c6f-cd0e-4e25-9c3b-a5d37e4739c7', 'a price with a low trust mark', 48500, NULL, NULL, NULL, 'c4c6acd54dcc2b95642bb5f48e925806')),
      now AS (SELECT w.*, w.facts = f.mark AS same, (a.amount, a.currency_code, a.sold_on) IS DISTINCT FROM (w.amount, w.unit, w.sold_on) AS other
        FROM want w CROSS JOIN LATERAL (SELECT md5(concat_ws('|', (SELECT jsonb_build_array(v.is_public, v.deleted_at IS NULL, v.merged_into_vehicle_id IS NULL, v.sale_status, v.auction_outcome,
                       to_char(v.auction_end_date::timestamptz AT TIME ZONE 'UTC', 'YYYY-MM-DD'))::text FROM public.vehicles v WHERE v.id = w.car),
                (SELECT string_agg(jsonb_build_array(e.event_type, e.sale_outcome::text, e.event_status, e.final_price, e.currency_code, rtrim(e.source_url, '/'), e.source_platform,
                       e.duplicate_of_event_id IS NULL, e.identity_check, e.source_suspect, e.sale_truth_role, e.sold_at_precision, e.metadata->>'sold_at_precision',
                       e.metadata ? 'sold_at_method', to_char(e.sold_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), to_char(e.ended_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                       (e.sold_at AT TIME ZONE 'UTC')::date > current_date)::text, chr(59) ORDER BY e.id) FROM public.vehicle_events e WHERE e.vehicle_id = w.car),
                public.vehicle_sale_price_untrusted(w.car, w.asked)::text)) AS mark) f
        LEFT JOIN public.vehicle_later_sales(ARRAY(SELECT car FROM want)) a ON a.vehicle_id = w.car)
      SELECT count(*) FILTER (WHERE other) AS left_n, count(*) AS of_n FROM now WHERE same$q$),
  ('later-sale-examples-current', 'The example cars of later-sale-rule-holds still have the facts they were chosen for; replace those that changed.', '#6013', 30,
   $q$WITH want(car, why, asked, amount, unit, sold_on, facts) AS (VALUES
        ('30671b0e-863e-419c-aa83-30f5f319087a'::uuid, 'a plain later sale, with its day'::text, 346000::numeric, 346000::numeric, 'USD'::text, '2024-08-17'::date, 'bb6139b26ac9a2355e7537304ecc70fc'::text),
        ('0f479678-3375-4f03-86d7-a5155d22a62c', 'own auction day when no unsold lot is dated', 175000, 175000, 'USD', '2024-05-05', 'ee578008cb98b0e0c68cceb01194315c'),
        ('33bba849-709a-4dd7-a961-c14bb53f7d73', 'no recorded currency', 47300, 47300, NULL, NULL, '3e26d704af761bed0a554b74e894ce00'),
        ('1451cf2b-ed28-4d11-b741-1b3dd21cad9a', 'no day where the row holds the first day of the auction', 902000, 902000, 'USD', NULL, '3d6d2b295d142b3312e99b49c85c966b'),
        ('98b0d3de-b085-4fd5-8fdb-b5c5cc6efe67', 'unsold lot dated only by sold_at', 192500, NULL, NULL, NULL, '8b53c47ac8ecd019b7db0fa1f1041878'),
        ('1184b909-6df5-448b-962a-86bdc7c60689', 'two prices on the newest day', 49500, NULL, NULL, NULL, '06e84b4c5a365b0652b9d7d854c9337c'),
        ('3ee59381-1d16-4ece-ad1f-ac26c38948b0', 'a row marked as an ask', 20600, NULL, NULL, NULL, '248b622f46d2b26df9b0dc9aa9e4fedb'),
        ('2b2d146f-19f2-4985-8a49-32d63a23f5b2', 'a row marked as a duplicate', 59000, NULL, NULL, NULL, '375bc6a01fc34ee5415752eba6645767'),
        ('076fe709-c185-4046-ba01-abc35eb85a91', 'a price the trust check refuses', 30800, NULL, NULL, NULL, '88cfaeb9261619dcad79fecdb9738695'),
        ('1a158c6f-cd0e-4e25-9c3b-a5d37e4739c7', 'a price with a low trust mark', 48500, NULL, NULL, NULL, 'c4c6acd54dcc2b95642bb5f48e925806')),
      now AS (SELECT w.*, w.facts = f.mark AS same, (a.amount, a.currency_code, a.sold_on) IS DISTINCT FROM (w.amount, w.unit, w.sold_on) AS other
        FROM want w CROSS JOIN LATERAL (SELECT md5(concat_ws('|', (SELECT jsonb_build_array(v.is_public, v.deleted_at IS NULL, v.merged_into_vehicle_id IS NULL, v.sale_status, v.auction_outcome,
                       to_char(v.auction_end_date::timestamptz AT TIME ZONE 'UTC', 'YYYY-MM-DD'))::text FROM public.vehicles v WHERE v.id = w.car),
                (SELECT string_agg(jsonb_build_array(e.event_type, e.sale_outcome::text, e.event_status, e.final_price, e.currency_code, rtrim(e.source_url, '/'), e.source_platform,
                       e.duplicate_of_event_id IS NULL, e.identity_check, e.source_suspect, e.sale_truth_role, e.sold_at_precision, e.metadata->>'sold_at_precision',
                       e.metadata ? 'sold_at_method', to_char(e.sold_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), to_char(e.ended_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                       (e.sold_at AT TIME ZONE 'UTC')::date > current_date)::text, chr(59) ORDER BY e.id) FROM public.vehicle_events e WHERE e.vehicle_id = w.car),
                public.vehicle_sale_price_untrusted(w.car, w.asked)::text)) AS mark) f
        LEFT JOIN public.vehicle_later_sales(ARRAY(SELECT car FROM want)) a ON a.vehicle_id = w.car)
      SELECT count(*) FILTER (WHERE same IS NOT TRUE) AS left_n, count(*) AS of_n FROM now$q$)
ON CONFLICT (key) DO NOTHING;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$  -- end_live_lot_v1.
  -- active_relist_v1.$a$;
  n1 text := $a$  -- end_live_lot_v1.
  -- later_sale_v1. A lot sold after the one that found no buyer beats its bid, or a blank.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND (relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL
       OR relist_head->>'priceLabel' LIKE 'High bid%' AND relist_head#>'{price,reported_agreement}' IS NULL
         AND relist_head#>'{price,qualification}' IS NULL) THEN
    relist_change := public.vehicle_recorded_sale_claim(p_vehicle_id);
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_later_sale_v1.
  -- active_relist_v1.$a$;
BEGIN
  IF position('later_sale_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before adding the later sale', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
