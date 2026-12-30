-- vehicle_sale_read: the sale's venue and page come from the sale event it already cites.
--
-- The reader takes the amount and date from vehicle_price_facts, whose platform and source_url are the vehicle row's
-- first listing. A car sold again keeps that first listing, so its newest sale was shown under the earlier listing's
-- house and page. Measured 2026-12-30: 397 of 4,155 public cars sold in the last 30 days carry another listing's page,
-- 90 of them another house's; in a sample of 45 of those 90 the reader named the wrong house (or none) in all 45.
-- The event (vehicle_events, status sold, within a day of the sale) is the one already returned as sale.event_id.
-- A sale with no event keeps the vehicle row's venue and page. Amount, date, verdict and rungs do not move.
-- Contract: supabase/sql/test_sale_read_venue_from_event.sql. Undo: supabase/rollbacks/20261230230500_sale_read_venue_from_event_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_sale_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$  SELECT e.id, e.ended_at, e.source_url INTO ev$a$;
  n1 text := $a$  SELECT e.id, e.ended_at, e.source_url, e.source_platform INTO ev$a$;
  o2 text := $a$  -- the close instant is the sold event's end timestamp.$a$;
  n2 text := $a$  -- sale_venue_from_event_v1: a car sold again keeps its first listing on the vehicle row; the event holds this sale's.
  IF nullif(btrim(ev.source_url), '') IS NOT NULL THEN
    v_sale_url := ev.source_url;
    IF nullif(btrim(ev.source_platform), '') IS NOT NULL THEN
      v_venue := coalesce(public.market_venue_label(ev.source_platform), public.feed_source_label(ev.source_platform),
                          CASE WHEN ev.source_platform = v_venue_slug THEN v_venue END);
      v_venue_slug := ev.source_platform;
    END IF;
  END IF;
  -- the close instant is the sold event's end timestamp.$a$;
  o3 text := $a$                               'venue', s.venue, 'event_id', ev.id,$a$;
  n3 text := $a$                               'venue', v_venue, 'event_id', ev.id,$a$;
  o4 text := $a$  v_venue_slug  text;$a$;
  n4 text := $a$  v_venue_slug  text;
  v_venue       text;$a$;
  o5 text := $a$  IF v_price IS NULL OR v_sold_on IS NULL THEN$a$;
  n5 text := $a$  v_venue := s.venue;
  IF v_price IS NULL OR v_sold_on IS NULL THEN$a$;
BEGIN
  IF position('sale_venue_from_event_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 OR cardinality(string_to_array(body, o2)) <> 2
     OR cardinality(string_to_array(body, o3)) <> 2 OR cardinality(string_to_array(body, o4)) <> 2
     OR cardinality(string_to_array(body, o5)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the sale venue', target;
  END IF;
  EXECUTE replace(replace(replace(replace(replace(body, o1, n1), o2, n2), o3, n3), o4, n4), o5, n5);
END
$patch$;
COMMIT;
