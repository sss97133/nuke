-- During the gap between a successful unchanged revisit and the next board refresh,
-- preserve the original dated price. Only a matching board clock can confirm a later visit.
-- Both public invoker readers stay in sync. No offer or evidence rows change.
-- Revert with supabase/rollbacks/20261223233211_classified_revisit_receipt_down.sql
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='9s';

DO $change$
DECLARE
  target regprocedure;
  before_hash text;
  after_hash text;
  first_marker constant text := 'WITH ad AS MATERIALIZED (';
  last_marker constant text := '          AND NOT EXISTS (SELECT FROM reports later WHERE later.id<>r.id AND later.observed_at>=r.observed_at)
      )';
  original text;
  first_pos integer;
  last_pos integer;
  prior text;
  patched text;
BEGIN
  FOR target,before_hash,after_hash IN VALUES
    ('public.vehicle_profile_read(uuid)'::regprocedure,'30fb67c8f51e0d62f0a16bc9639ab8e5','c85162d92373641a8189c08c7674229f'),
    ('public.vehicle_price_facts(uuid[])'::regprocedure,'51c89e3005969784190e3eb9e15333fe','3a7267395364fcf6b18c88b005848198')
  LOOP
    IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s') THEN
      RAISE EXCEPTION 'Review changed reader settings in %',target;
    END IF;
    original := pg_get_functiondef(target);
    first_pos := strpos(original,first_marker);
    last_pos := strpos(original,last_marker);
    IF first_pos=0 OR last_pos<=first_pos
       OR strpos(substr(original,first_pos+1),first_marker)>0
       OR strpos(substr(original,last_pos+1),last_marker)>0 THEN
      RAISE EXCEPTION 'Missing or repeated classified ask reader in %',target;
    END IF;
    prior := substr(original,first_pos,last_pos-first_pos+length(last_marker));
    IF md5(prior)=after_hash THEN CONTINUE; END IF;
    IF md5(prior)<>before_hash THEN
      RAISE EXCEPTION 'Review changed classified ask reader in % before patching',target;
    END IF;
    patched := prior;
    patched := replace(patched,
$old$          e.metadata->>'snapshot_id' opening_page,$old$,
$new$          e.metadata->>'snapshot_id' opening_page,e.created_at landed,$new$);
    patched := replace(patched,
$old$'200'::jsonb) revisit_ok,$old$,
$new$'200'::jsonb) successful_check,$new$);
    patched := replace(patched,
$old$ AS opening_receipt,$old$,
$new$ AS opening_receipt,
          -- An unchanged event may be rechecked before the board advances.
          -- Only keep a directly dated capture for this exact post and price.
          o.ingested_at BETWEEN o.observed_at AND a.landed
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=a.opening_page
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=a.opening_page)
          AND o.observed_at=CASE
            WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
             AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
            THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END AS detail_receipt,$new$);
    patched := replace(patched,
$old$        SELECT a.*,r.id original,r.observed_at first_at$old$,
$new$        SELECT a.*,r.id original,r.observed_at first_at,
          -- Do not present an unconfirmed revisit as the board's check time.
          a.successful_check AND q.witnessed_at=a.checked AS revisit_ok$new$);
    patched := replace(patched,
$old$               AND (q.witnessed_at=a.checked OR ($old$,
$new$               AND (q.witnessed_at=a.checked OR (
                 -- Reuse the price receipt only for the same live board row.
                 -- A later visit cannot extend its lifetime. A failed visit,
                 -- a different event or price, or an expired receipt cannot qualify here.
                 a.successful_check AND r.detail_receipt AND isfinite(a.landed)
                 AND q.seen_at=a.landed AND q.ends_at IS NULL
                 AND q.witnessed_at>=q.seen_at AND q.witnessed_at<=q.folded_at
                 AND q.folded_at<a.checked AND isfinite(q.live_until)
                 AND CASE WHEN isfinite(q.live_until) AND isfinite(q.witnessed_at)
                     THEN q.live_until-q.witnessed_at>now()-r.observed_at END
               ) OR ($new$);
    IF md5(patched)<>after_hash THEN RAISE EXCEPTION 'Unexpected revisit patch in %',target; END IF;
    EXECUTE replace(original,prior,patched);
    IF pg_get_functiondef(target) IS DISTINCT FROM replace(original,prior,patched) THEN
      RAISE EXCEPTION 'Unexpected definition after revisit patch in %',target;
    END IF;
  END LOOP;
END
$change$;
COMMIT;
