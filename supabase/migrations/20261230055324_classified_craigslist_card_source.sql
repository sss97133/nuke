-- Add the exact source to an equal, still live Craigslist search-card
-- ask. Only the original capture may supply an observation time. No
-- changes to vehicle URLs, ingestion, offers, currencies, roles or jobs.
-- Reads the same invoker-visible relations through vehicle_price_facts.
-- The preceding board index covers conflicting numeric Craigslist posts.
-- Revert with supabase/rollbacks/20261230055324_classified_craigslist_card_source_down.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])';
  src text;
  patched text;
  wanted text;
  settings jsonb;
  definition text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  -- Match the production PL/pgSQL reader or its original SQL contract.
  CASE md5(src)
    WHEN 'c03934a0b2995e20565ebd6812946dce' THEN wanted := 'f2a000a71ab4bb534308a3c313d9f4b8';
    WHEN '41e5d92544515e0f7ea5049c0f49140f' THEN wanted := '124d650cf03e8fec9789c4506148999a';
    WHEN 'f2a000a71ab4bb534308a3c313d9f4b8', '124d650cf03e8fec9789c4506148999a' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  patched := src;
  patched := replace(patched, $prior$native_ask.observed_at, opening.recorded_at) AS native_ask_at$prior$, $next$native_ask.observed_at, opening.recorded_at, revisit.quoted_at) AS native_ask_at$next$);
  patched := replace(patched, $prior$        coalesce(e.ended_at IS NULL AND e.event_status<>'ended'
          AND b.event_id=e.id AND b.source_platform=e.source_platform AND b.observation_id IS NULL
          AND b.card->>'url'=e.source_url AND b.card->>'vehicle_id'=e.vehicle_id::text
          AND b.card->>'source'=e.source_platform AND b.card->>'event_id'=e.id::text
          AND b.current_price=e.current_price AND b.card->'asking_price'=to_jsonb(e.current_price)
          AND b.witnessed_at BETWEEN e.created_at AND clocks.checked
          AND b.live_until>now() AND b.ends_at IS NULL, false) AS active$prior$, $next$        board.active,
        -- craigslist_card_source_v1: only the opening event still bound to its
        -- own capture dates this price. A later check can carry a price forward.
        CASE WHEN e.source_platform='craigslist' AND e.current_price=v.asking_price
               AND e.metadata->>'source_observed_at'=s.stamp THEN clocks.checked END AS quoted_at$next$);
  patched := replace(patched, $prior$             AND pg_input_is_valid(s.stamp,'timestamptz') THEN s.stamp::timestamptz END AS checked) clocks$prior$, $next$             AND pg_input_is_valid(s.stamp,'timestamptz') THEN s.stamp::timestamptz END AS checked) clocks
      CROSS JOIN LATERAL (SELECT CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{3}Z$'
             AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
             THEN (e.metadata->>'source_observed_at')::timestamptz END AS first_seen) origin
      -- A search page can be captured before the event is written. Its first
      -- board witness is the event creation time. Keep the old window on visits.
      CROSS JOIN LATERAL (SELECT
        coalesce(e.ended_at IS NULL AND e.event_status<>'ended'
          AND b.event_id=e.id AND b.source_platform=e.source_platform AND b.observation_id IS NULL
          AND b.card->>'url'=e.source_url AND b.card->>'vehicle_id'=e.vehicle_id::text
          AND b.card->>'source'=e.source_platform AND b.card->>'event_id'=e.id::text
          AND b.current_price=e.current_price AND b.card->'asking_price'=to_jsonb(e.current_price)
          AND b.witnessed_at BETWEEN e.created_at AND greatest(e.created_at,clocks.checked)
          AND b.live_until>now() AND b.ends_at IS NULL, false) AS active) board$next$);
  patched := replace(patched, $prior$AND e.extracted_at=e.created_at AND clocks.checked>e.created_at AND clocks.checked<=now()$prior$, $next$AND e.extracted_at=e.created_at AND clocks.checked<=now()$next$);
  patched := replace(patched, $prior$        AND (e.current_price<>v.asking_price OR e.event_status='ended')$prior$, $next$        AND ((clocks.checked>e.created_at AND (e.current_price<>v.asking_price OR e.event_status='ended'))
          OR (e.source_platform='craigslist' AND e.current_price=v.asking_price AND board.active
              AND (clocks.checked>e.created_at OR e.metadata->>'source_observed_at'=s.stamp)
              AND origin.first_seen<=car.created_at
              AND NOT (e.metadata ?| ARRAY['episode_supersessions','clock_locked_by_supersession'])
              AND (NOT (e.metadata ? 'source_observed_at_is_posted_at')
                   OR e.metadata->'source_observed_at_is_posted_at'='false'::jsonb)
              -- The same identifier may appear under a different URL and a
              -- detail page may have a numeric key. Check both indexes.
              -- Detail posts can change both their URL text and their event
              -- key. Reject the shared code while another vehicle shows it.
              AND NOT EXISTS (
                SELECT FROM public.classified_asks_live peer
                WHERE peer.source_platform='craigslist'
                  AND split_part(peer.card->>'url','/',7)=split_part(e.source_url,'/',7)
                  AND peer.vehicle_id<>e.vehicle_id AND peer.live_until>now()
                OFFSET 0)
              AND NOT EXISTS (
                SELECT FROM public.vehicle_events other
                WHERE other.source_listing_id=e.source_listing_id AND other.source_platform=e.source_platform
                  AND other.vehicle_id IS DISTINCT FROM e.vehicle_id AND other.duplicate_of_event_id IS NULL
                OFFSET 0)
              AND NOT EXISTS (
                SELECT FROM public.vehicle_events other
                WHERE other.source_url=e.source_url AND other.source_platform=e.source_platform
                  AND other.vehicle_id IS DISTINCT FROM e.vehicle_id AND other.duplicate_of_event_id IS NULL
                OFFSET 0)))$next$);
  patched := replace(patched, $prior$           AND CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{3}Z$'
             AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
             THEN (e.metadata->>'source_observed_at')::timestamptz END <= e.created_at$prior$, $next$           AND origin.first_seen<=e.created_at$next$);
  IF md5(patched) IS DISTINCT FROM wanted THEN
    RAISE EXCEPTION 'Incomplete % replacement',target;
  END IF;
  EXECUTE replace(definition,src,patched);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=patched AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings',target;
  END IF;
END
$guard$;
COMMIT;
