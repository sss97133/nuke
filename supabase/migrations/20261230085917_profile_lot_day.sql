-- Keep the event date with the sale link chosen for this amount. A vehicle
-- can have several sales at the same price. Keep the existing source choice,
-- raw sold_at and vehicle clock. No extra reads, writes or changes to grants.
-- Reverse with supabase/rollbacks/20261230085917_profile_lot_day_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $receipt$
DECLARE
  target constant regprocedure := 'public.vehicle_sold_event_source(uuid,numeric)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  body text := pg_get_functiondef(target);
  previous text := $old$'sold_at', e.sold_at)$old$;
  replacement text := $new$'sold_at', e.sold_at,
           'event_date', CASE
             WHEN isfinite(e.sold_at) AND e.sold_at <= statement_timestamp()
              AND coalesce(cardinality(e.source_suspect),0)=0
              AND e.identity_check IS DISTINCT FROM 'mismatch' AND e.metadata->>'withdrawn_at' IS NULL
              AND (e.sale_outcome IS NULL OR e.sale_outcome='sold')
              AND e.price_basis_conflict IS NOT TRUE AND (e.sale_truth_role IS NULL OR e.sale_truth_role='hammer')
             THEN CASE
               -- A corrected clock carries its own precision. Never borrow the old flag.
               WHEN CASE WHEN e.metadata ?| ARRAY['sold_at_precision','sold_at_method']
                         THEN e.metadata->>'sold_at_precision' ELSE e.sold_at_precision END
                    IN ('day','date','timestamp','exact')
                 THEN jsonb_build_object('on',(e.sold_at AT TIME ZONE 'UTC')::date,'precision','day')
               -- Unmarked is a date on file, without a claim about the exact day of sale.
               WHEN e.sold_at_precision IS NULL
                 AND (e.metadata ?| ARRAY['sold_at_precision','sold_at_method']) IS NOT TRUE
                 THEN jsonb_build_object('on',(e.sold_at AT TIME ZONE 'UTC')::date,'precision','unrecorded')
             END
           END)$new$;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef
                 AND provolatile='s' AND 'plan_cache_mode=force_generic_plan'=ANY(proconfig)) THEN
    RAISE EXCEPTION 'Unexpected % attributes',target;
  END IF;
  IF fingerprint='235b83e4f9e3519aff97d3d99e539be1' THEN RETURN; END IF;
  IF fingerprint<>'0e4f78b26501ca93b6a5f56b6fe32b3a' OR cardinality(string_to_array(body,previous))<>2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the event date',target;
  END IF;
  EXECUTE replace(body,previous,replacement);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '235b83e4f9e3519aff97d3d99e539be1' THEN
    RAISE EXCEPTION 'Unexpected % after changing the event date',target;
  END IF;
END
$receipt$;

DO $profile$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  body text := pg_get_functiondef(target);
  previous text := $old$THEN jsonb_build_object('kind', 'listing', 'url', ev.s->>'url', 'label', ev.s->>'label', 'method', p.price_kind)$old$;
  replacement text := $new$THEN jsonb_build_object('kind', 'listing', 'url', ev.s->>'url', 'label', ev.s->>'label', 'method', p.price_kind,
                                 -- The selected sale and the vehicle summary can describe different lots.
                                 'eventDate', ev.s->'event_date')$new$;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef
                 AND provolatile='s' AND 'TimeZone=UTC'=ANY(proconfig)) THEN
    RAISE EXCEPTION 'Unexpected % attributes',target;
  END IF;
  IF fingerprint='425890362318c1f1f0bb8a91eee6bb9d' THEN RETURN; END IF;
  IF fingerprint<>'f0b130149ee5d2e1cf8380c3d65d7362' OR cardinality(string_to_array(body,previous))<>2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the event date',target;
  END IF;
  EXECUTE replace(body,previous,replacement);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '425890362318c1f1f0bb8a91eee6bb9d' THEN
    RAISE EXCEPTION 'Unexpected % after changing the event date',target;
  END IF;
END
$profile$;
COMMIT;
