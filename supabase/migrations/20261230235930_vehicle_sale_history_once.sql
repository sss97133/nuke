-- vehicle_sale_history: a sale appears once, whichever writers recorded it and however often.
--
-- The view kept every timeline sale row, so a sale stored seven times read as seven. One car read on 2026-12-30 gave
-- 12 rows for 3 offerings: seven of one lot, four of another, one of a third. The copies come from an import that ran
-- again; five of the seven state a lot number and an amount but no house and no address.
--
-- One row per car, sale date and lot number. This only reads: no stored row changes.
--   * A row that states no lot takes the lot of a row at the same address that day, else of a row at the same amount that
--     day when no two of those rows name different lots, addresses or houses. With no lot anywhere, the address, then the
--     amount, stand for it. A row with none of the three stays by itself.
--   * A row dated the day it was stored takes the date of the sold event at its own address (stored_event_date keeps the old
--     one). An import dated sales it re-read that way: 42 of 2,828 cars sampled on 2026-12-30 show one lot page under two dates.
--   * Different dates, different lots, different houses and a bid that did not sell stay separate rows.
--   * The row that states the most is kept (id, title, held_in); what it lacks is filled from the others, then from the
--     sold event of the same lot. The amount and its currency come together from one row: the one with its currency on
--     record, then the larger, the rule the view already had between events. same_sale_ids lists the rows folded in.
--   * The three-day rule between a timeline row and an event, or two events, no longer joins two lot numbers of one house.
--   * A foreign sale's dollars are the car's own when the car's row holds that sale (same amount and currency, within three
--     days), else the event's rate as before. The car's row converts at write time with the cited provider preferred for the
--     currency; events are filled once a weekday from the ECB alone. On 2026-12-30 that left 35 of 3,245 Collecting Cars sales with
--     dollars in the headline and none here (26 in NZD, for which no ECB rate was held, 9 sold that day), and 1,148 a little apart.
--     With neither, no dollars.
--   * An amount read from a title counts only when the title says the car sold for it, and carries price_read_from: title.
--     A dollar sign is not a recorded currency, so without one on record it is price_currency_unrecorded.
-- Columns, types, grants and row policies are as before; a reader needs no change.
-- Reverse with supabase/rollbacks/20261230235930_vehicle_sale_history_once_down.sql.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.sale_title_amount(p_title text) RETURNS numeric
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT CASE WHEN p_title !~* '\m(not|never) sold' THEN nullif(replace(substring(p_title FROM
    '(?i)\msold for (?:US)?[$€£] ?([0-9][0-9,]*(?:[.][0-9]+)?)(?![0-9,.]* ?(?:k|m|mm|mil|million|thousand)\M)'), ',', '')::numeric, 0) END
$$;
COMMENT ON FUNCTION public.sale_title_amount(text) IS
  'The amount in a title that says the car sold for it ("Sold for $29,000"), else null. The sign is not read as a currency.';
REVOKE ALL ON FUNCTION public.sale_title_amount(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.sale_title_amount(text) TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.vehicle_sale_history WITH (security_invoker = true) AS
WITH held AS (
  SELECT t.id, t.vehicle_id, t.event_type, dated.sold_on AS event_date, t.title,
         CASE WHEN nullif(t.metadata->>'platform', '') IS NULL AND coalesce(public.feed_source_label(t.source), lot.house) IS NOT NULL
              THEN jsonb_build_object('platform', coalesce(public.feed_source_label(t.source), lot.house)) ELSE '{}'::jsonb END
         || CASE WHEN coalesce(t.metadata->>'listing_url', t.metadata->>'source_url') IS NULL AND lot.url IS NOT NULL
                 THEN jsonb_build_object('listing_url', lot.url) ELSE '{}'::jsonb END
         || CASE WHEN paid.from_title THEN jsonb_build_object('price_read_from', 'title') ELSE '{}'::jsonb END
         || CASE WHEN dated.sold_on <> t.event_date THEN jsonb_build_object('stored_event_date', t.event_date) ELSE '{}'::jsonb END
         || CASE WHEN paid.amount IS NULL THEN coalesce(t.metadata, '{}'::jsonb)
                 WHEN lot.currency = 'USD' THEN coalesce(t.metadata, '{}'::jsonb)
                   || CASE WHEN paid.from_title THEN jsonb_build_object('final_price', paid.amount) ELSE '{}'::jsonb END
                 ELSE (coalesce(t.metadata, '{}'::jsonb) - ARRAY['final_price', 'sale_price', 'high_bid']) || jsonb_strip_nulls(jsonb_build_object(
                   'final_price', CASE WHEN lot.currency IS NOT NULL THEN coalesce((SELECT round(v.sale_price_usd) FROM public.vehicles v WHERE v.id = t.vehicle_id AND v.sale_price_usd > 0
            AND upper(v.sale_price_currency) = lot.currency AND v.sale_price = paid.amount AND abs(v.sale_date - dated.sold_on) <= 3),
                     CASE WHEN lot.fx > 0 THEN round(paid.amount * lot.fx) END) END,
                   'native_price', CASE WHEN lot.currency IS NOT NULL THEN paid.amount END,
                   'currency', lot.currency,
                   'price_currency_unrecorded', CASE WHEN lot.currency IS NULL THEN paid.amount END)) END AS metadata,
         'timeline_events'::text AS held_in, paid.amount, lot.currency,
         coalesce(public.feed_source_label(coalesce(nullif(t.metadata->>'platform', ''), t.source)), lower(nullif(t.metadata->>'platform', '')), lot.house) AS house,
         nullif(upper(btrim(t.metadata->>'lot_number', ' #')), '') AS lot,
         public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url', lot.url)) AS url,
         t.title ~* '\m(not sold|unsold|no sale|bid to|reserve not met)\M'
           OR (t.title !~* '\msold\M' AND coalesce(t.metadata->>'reserve_status', '') ~* 'not_met|no_sale') AS unsold
  FROM public.timeline_events t
  CROSS JOIN LATERAL (
    -- The amount the screen prints, in the order it looks for it.
    -- With none, the amount a title states as a sale ("Sold for $29,000").
    SELECT coalesce(m.amount, public.sale_title_amount(t.title)) AS amount,
           m.amount IS NULL AND public.sale_title_amount(t.title) IS NOT NULL AS from_title
    FROM (SELECT (SELECT (k.v #>> '{}')::numeric FROM unnest(ARRAY[t.metadata->'final_price', t.metadata->'sale_price', t.metadata->'high_bid'])
              WITH ORDINALITY k(v, n) WHERE jsonb_typeof(k.v) = 'number' ORDER BY k.n LIMIT 1) AS amount) m) paid
  CROSS JOIN LATERAL (
    SELECT coalesce(upper(nullif(t.metadata->>'currency', '')), CASE WHEN count(DISTINCT c.code) = 1 THEN max(c.code) END) AS currency,
           max(e.fx_to_usd) FILTER (WHERE c.code <> 'USD' AND c.code = coalesce(upper(nullif(t.metadata->>'currency', '')), c.code)) AS fx,
           -- Where the event states the house or the address and this row does not, once the events of the lot agree.
           CASE WHEN count(DISTINCT public.sale_read_url_key(e.source_url)) FILTER (WHERE e.event_status = 'sold') = 1
                THEN min(e.source_url) FILTER (WHERE e.event_status = 'sold' AND e.source_url ~* '^https?://') END AS url,
           CASE WHEN count(DISTINCT public.feed_source_label(e.source_platform)) FILTER (WHERE e.event_status = 'sold') = 1
                THEN min(public.feed_source_label(e.source_platform)) FILTER (WHERE e.event_status = 'sold') END AS house,
           CASE WHEN count(DISTINCT (e.sold_at AT TIME ZONE 'UTC')::date) FILTER (WHERE e.event_status = 'sold' AND isfinite(e.sold_at) AND page.same) = 1
                THEN min((e.sold_at AT TIME ZONE 'UTC')::date) FILTER (WHERE e.event_status = 'sold' AND isfinite(e.sold_at) AND page.same) END AS sold_on
    FROM public.vehicle_events e
    CROSS JOIN LATERAL (SELECT upper(coalesce(nullif(e.currency_code, ''), nullif(e.metadata->>'currency', ''),
      (SELECT nullif(v.origin_metadata->>'currency', '') FROM public.vehicles v WHERE v.id = e.vehicle_id
         AND public.sale_read_url_key(v.listing_url) = public.sale_read_url_key(e.source_url)))) AS code) c
    CROSS JOIN LATERAL (SELECT public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url'))
      = public.sale_read_url_key(e.source_url) AS same) page
    WHERE e.vehicle_id = t.vehicle_id AND e.identity_check IS DISTINCT FROM 'mismatch'
      AND (public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url'))
             = public.sale_read_url_key(e.source_url)
        OR (abs(t.event_date - (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date) <= 3
            AND paid.amount IN (e.final_price, e.hammer_price, e.gross_price, e.high_bid, e.current_price)
            AND ((upper(btrim(t.metadata->>'lot_number', ' #')) = upper(btrim(e.metadata->>'lot_number', ' #'))) IS NOT FALSE OR (public.feed_source_label(coalesce(nullif(t.metadata->>'platform', ''), t.source)) <> public.feed_source_label(e.source_platform)) IS TRUE))
        OR (t.event_date = (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date
            AND upper(btrim(t.metadata->>'lot_number', ' #')) IN (upper(btrim(e.metadata->>'lot_number', ' #')), upper(e.source_listing_id))
            AND (public.feed_source_label(coalesce(nullif(t.metadata->>'platform', ''), t.source)) <> public.feed_source_label(e.source_platform)) IS NOT TRUE))) lot
  CROSS JOIN LATERAL (
    -- A row dated the day it was stored, whose own address has a sold event on another day, takes that event's day.
    SELECT CASE WHEN t.event_date = (t.created_at AT TIME ZONE 'UTC')::date THEN coalesce(lot.sold_on, t.event_date) ELSE t.event_date END AS sold_on) dated
  WHERE t.event_type IN ('auction_sold', 'listing_sold', 'sale', 'sold')
  UNION ALL
  SELECT e.id, e.vehicle_id, 'auction_sold'::text, (e.sold_at AT TIME ZONE 'UTC')::date,
         'Sold: ' || label.name,
         jsonb_strip_nulls(jsonb_build_object(
           'final_price', CASE WHEN money.currency = 'USD' THEN e.final_price
                               WHEN money.currency IS NOT NULL THEN coalesce((SELECT round(v.sale_price_usd) FROM public.vehicles v WHERE v.id = e.vehicle_id AND v.sale_price_usd > 0
            AND upper(v.sale_price_currency) = money.currency AND v.sale_price = e.final_price AND abs(v.sale_date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3),
                                 CASE WHEN e.fx_to_usd > 0 THEN round(e.final_price * e.fx_to_usd) END) END,
           'native_price', CASE WHEN money.currency <> 'USD' THEN e.final_price END,
           'currency', money.currency,
           'price_currency_unrecorded', CASE WHEN money.currency IS NULL THEN e.final_price END,
           'price_basis', e.price_basis,
           'platform', label.name,
           'listing_url', CASE WHEN e.source_url ~* '^https?://' THEN e.source_url END,
           'lot_number', nullif(e.metadata->>'lot_number', ''),
           'bid_count', nullif(e.bid_count, 0))),
         'vehicle_events'::text, e.final_price, money.currency, label.name,
         nullif(upper(btrim(e.metadata->>'lot_number', ' #')), ''), public.sale_read_url_key(e.source_url), false
  FROM public.vehicle_events e
  CROSS JOIN LATERAL (SELECT coalesce(public.feed_source_label(e.source_platform),
                                      initcap(translate(e.source_platform, '-_', '  '))) AS name) label
  CROSS JOIN LATERAL (SELECT upper(coalesce(nullif(e.currency_code, ''), nullif(e.metadata->>'currency', ''),
    (SELECT nullif(v.origin_metadata->>'currency', '') FROM public.vehicles v WHERE v.id = e.vehicle_id
       AND public.sale_read_url_key(v.listing_url) = public.sale_read_url_key(e.source_url)))) AS currency) money
  WHERE e.event_status = 'sold' AND e.final_price > 0 AND e.sold_at <= now() AND isfinite(e.sold_at)
    AND e.duplicate_of_event_id IS NULL AND coalesce(cardinality(e.source_suspect), 0) = 0
    AND e.identity_check IS DISTINCT FROM 'mismatch' AND e.metadata->>'withdrawn_at' IS NULL
    AND (e.sale_outcome IS NULL OR e.sale_outcome = 'sold') AND e.price_basis_conflict IS NOT TRUE
    AND e.price_verification IS DISTINCT FROM 'contradicted'
    AND (e.sale_truth_role IS NULL OR e.sale_truth_role = 'hammer')
    AND NOT EXISTS (
      SELECT FROM public.timeline_events t
      WHERE t.vehicle_id = e.vehicle_id AND t.event_type IN ('auction_sold', 'listing_sold', 'sale', 'sold')
        AND (public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url'))
               = public.sale_read_url_key(e.source_url)
          OR (abs(t.event_date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3
              AND EXISTS (SELECT FROM unnest(ARRAY[e.final_price, e.hammer_price, e.gross_price]) p
                          WHERE t.cost_amount = p OR to_jsonb(p) IN
                            (t.metadata->'final_price', t.metadata->'sale_price', t.metadata->'high_bid')
                            OR public.sale_title_amount(t.title) = p)
              AND ((upper(btrim(t.metadata->>'lot_number', ' #')) = upper(btrim(e.metadata->>'lot_number', ' #'))) IS NOT FALSE OR (public.feed_source_label(coalesce(nullif(t.metadata->>'platform', ''), t.source)) <> public.feed_source_label(e.source_platform)) IS TRUE))
        OR (t.event_date = (e.sold_at AT TIME ZONE 'UTC')::date
            AND upper(btrim(t.metadata->>'lot_number', ' #')) IN (upper(btrim(e.metadata->>'lot_number', ' #')), upper(e.source_listing_id))
            AND (public.feed_source_label(coalesce(nullif(t.metadata->>'platform', ''), t.source)) <> public.feed_source_label(e.source_platform)) IS NOT TRUE)))
    AND NOT EXISTS (
      -- Of two rows for one sale keep the one that states its currency, then the larger price (the total paid), then the older.
      SELECT FROM public.vehicle_events o
      CROSS JOIN LATERAL (SELECT upper(coalesce(nullif(o.currency_code, ''), nullif(o.metadata->>'currency', ''),
        (SELECT nullif(v.origin_metadata->>'currency', '') FROM public.vehicles v WHERE v.id = o.vehicle_id
           AND public.sale_read_url_key(v.listing_url) = public.sale_read_url_key(o.source_url)))) AS currency) other
      WHERE o.vehicle_id = e.vehicle_id AND o.id <> e.id
        AND o.event_status = 'sold' AND o.final_price > 0 AND o.sold_at <= now() AND isfinite(o.sold_at)
        AND o.duplicate_of_event_id IS NULL AND coalesce(cardinality(o.source_suspect), 0) = 0
        AND o.identity_check IS DISTINCT FROM 'mismatch' AND o.metadata->>'withdrawn_at' IS NULL
        AND (o.sale_outcome IS NULL OR o.sale_outcome = 'sold') AND o.price_basis_conflict IS NOT TRUE
        AND o.price_verification IS DISTINCT FROM 'contradicted'
        AND (o.sale_truth_role IS NULL OR o.sale_truth_role = 'hammer')
        AND (public.sale_read_url_key(o.source_url) = public.sale_read_url_key(e.source_url)
          OR (abs((o.sold_at AT TIME ZONE 'UTC')::date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3
              AND coalesce(other.currency, money.currency, '') = coalesce(money.currency, other.currency, '')
              AND ARRAY[o.final_price, o.hammer_price, o.gross_price] && ARRAY[e.final_price, e.hammer_price, e.gross_price]
              AND ((upper(btrim(o.metadata->>'lot_number', ' #')) = upper(btrim(e.metadata->>'lot_number', ' #'))) IS NOT FALSE OR (public.feed_source_label(o.source_platform) <> public.feed_source_label(e.source_platform)) IS TRUE)))
        AND (other.currency IS NOT NULL, o.final_price, coalesce(e.created_at, 'infinity'), e.id)
          > (money.currency IS NOT NULL, e.final_price, coalesce(o.created_at, 'infinity'), o.id))
), day AS (
  -- What the rows of one car and one day agree on, at one address and at one amount.
  SELECT h.*,
         CASE WHEN h.url IS NOT NULL AND min(h.lot) OVER at_url = max(h.lot) OVER at_url THEN min(h.lot) OVER at_url END AS url_lot,
         h.amount IS NOT NULL AND (min(h.lot) OVER at_amount = max(h.lot) OVER at_amount) IS NOT FALSE
           AND (min(h.url) OVER at_amount = max(h.url) OVER at_amount) IS NOT FALSE
           AND (min(h.house) OVER at_amount = max(h.house) OVER at_amount) IS NOT FALSE AS one_sale_at_amount,
         min(h.lot) OVER at_amount AS amount_lot, min(h.url) OVER at_amount AS amount_url,
         (SELECT count(*) FROM jsonb_each_text(CASE WHEN jsonb_typeof(h.metadata) = 'object' THEN h.metadata ELSE '{}' END) j
           WHERE j.value <> '') AS stated
  FROM held h
  WINDOW at_url AS (PARTITION BY h.vehicle_id, h.event_date, h.unsold, h.url),
         at_amount AS (PARTITION BY h.vehicle_id, h.event_date, h.unsold, h.amount)
), keyed AS (
  SELECT d.*, CASE
      WHEN coalesce(d.lot, d.url_lot, CASE WHEN d.one_sale_at_amount THEN d.amount_lot END) IS NOT NULL
        THEN 'lot ' || coalesce(d.lot, d.url_lot, d.amount_lot)
      WHEN coalesce(d.url, CASE WHEN d.one_sale_at_amount THEN d.amount_url END) IS NOT NULL THEN 'url ' || coalesce(d.url, d.amount_url)
      WHEN d.one_sale_at_amount THEN 'amount ' || trim_scale(d.amount)
      ELSE 'row ' || d.id END AS sale
  FROM day d
), housed AS (
  -- A row that states no house belongs to the one house the sale states; of two, to neither.
  SELECT k.*, coalesce(k.house, CASE WHEN min(k.house) OVER s = max(k.house) OVER s THEN min(k.house) OVER s END, '') AS sale_house
  FROM keyed k WINDOW s AS (PARTITION BY k.vehicle_id, k.event_date, k.unsold, k.sale)
), once AS (
  SELECT h.vehicle_id, h.event_date,
         array_agg(h.id ORDER BY h.stated DESC, h.held_in, h.id) AS ids,
         array_agg(h.event_type ORDER BY h.stated DESC, h.held_in, h.id) AS types,
         array_agg(h.title ORDER BY h.stated DESC, h.held_in, h.id) AS titles,
         array_agg(h.held_in ORDER BY h.stated DESC, h.held_in, h.id) AS helds,
         array_agg(h.metadata ORDER BY h.stated DESC, h.held_in, h.id) AS metas,
         (array_agg(h.metadata ORDER BY h.amount IS NOT NULL DESC, h.currency IS NOT NULL DESC,
            h.metadata ?| ARRAY['final_price', 'sale_price', 'native_price'] DESC, h.amount DESC, h.stated DESC, h.held_in, h.id))[1] AS paid_meta
  FROM housed h
  GROUP BY h.vehicle_id, h.event_date, h.unsold, h.sale, h.sale_house
)
SELECT o.ids[1] AS id, o.vehicle_id, o.types[1] AS event_type, o.event_date, o.titles[1] AS title,
       CASE WHEN cardinality(o.ids) = 1 THEN o.metas[1] ELSE coalesce((
         SELECT jsonb_object_agg(j.key, j.value ORDER BY m.n DESC)
         FROM unnest(o.metas) WITH ORDINALITY m(meta, n)
         CROSS JOIN LATERAL jsonb_each(CASE WHEN jsonb_typeof(m.meta) = 'object' THEN m.meta ELSE '{}' END) j
         WHERE j.value NOT IN ('null', '""') AND j.key <> ALL (money.keys)), '{}')
         || (SELECT coalesce(jsonb_object_agg(j.key, j.value), '{}')
             FROM jsonb_each(CASE WHEN jsonb_typeof(o.paid_meta) = 'object' THEN o.paid_meta ELSE '{}' END) j WHERE j.key = ANY (money.keys))
         || jsonb_build_object('same_sale_ids', to_jsonb(o.ids[2:])) END AS metadata,
       o.helds[1] AS held_in
FROM once o
CROSS JOIN (SELECT ARRAY['final_price', 'sale_price', 'high_bid', 'native_price', 'currency', 'price_currency_unrecorded',
                         'price_basis', 'price_read_from'] AS keys) money;

COMMENT ON VIEW public.vehicle_sale_history IS
  'A car''s recorded sales, one row per car, sale date and lot: timeline sale rows plus sold vehicle_events, copies of one sale '
  'folded into the row that states the most (same_sale_ids in metadata lists them). '
  'final_price in metadata is US dollars on record; native_price and currency hold a foreign sale''s own amount; '
  'price_currency_unrecorded is an amount whose currency nobody recorded; price_read_from says title when only the title states it. '
  'Read only. Filter by vehicle_id. Read by the car screen''s SALE HISTORY section.';
COMMIT;
