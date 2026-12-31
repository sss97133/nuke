-- Cite the admitted asking price on a first Craigslist visit. The board may
-- have chosen the later event creation time. Never use that as a sighting.
-- Changes only two existing invoker readers. No source or board writes.
-- Revert with supabase/rollbacks/20261223123844_classified_first_capture_down.sql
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
    ('public.vehicle_profile_read(uuid)'::regprocedure,'e9e169249aa8886d8408244414526307','30fb67c8f51e0d62f0a16bc9639ab8e5'),
    ('public.vehicle_price_facts(uuid[])'::regprocedure,'14254ea9d546a4a8c978a0bb7b704fb0','51c89e3005969784190e3eb9e15333fe')
  LOOP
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
$new$          e.metadata->>'snapshot_id' opening_page,
          CASE WHEN NOT (e.metadata ?| ARRAY['last_checked_at','last_check_status'])
                 AND isfinite(e.created_at) AND e.created_at<=now()
               THEN e.created_at END AS first_landing,
          e.metadata->>'source_observed_at' source_clock,$new$);
    patched := replace(patched,
$old$          -- An older capture can fill the gap between the last detail ingest$old$,
$new$          -- The ingest writes the captured amount before creating the listing.
          -- Only the opening page of this post can explain that gap.
          o.observed_at=a.checked AND o.ingested_at BETWEEN o.observed_at AND a.first_landing
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,observed_at}'=a.source_clock
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=a.opening_page
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=a.opening_page) AS opening_receipt,
          -- An older capture can fill the gap between the last detail ingest$new$);
    patched := replace(patched,
$old$               AND q.observation_id=r.id AND q.live_until>now() AND q.current_price=a.amount AND q.witnessed_at=a.checked)$old$,
$new$               AND q.observation_id=r.id AND q.live_until>now() AND q.current_price=a.amount
               AND (q.witnessed_at=a.checked OR (
                 -- On first publication only, the board can have selected the
                 -- event insertion time. Keep the earlier receipt as the sole
                 -- source clock and give it no extra lifetime for that delay.
                 r.opening_receipt AND a.first_landing>a.checked
                 AND q.seen_at=a.first_landing AND q.witnessed_at=a.first_landing
                 AND CASE WHEN isfinite(q.live_until)
                     THEN q.live_until-a.first_landing>now()-a.checked END)))$new$);
    IF md5(patched)<>after_hash THEN RAISE EXCEPTION 'Unexpected first capture patch in %',target; END IF;
    EXECUTE replace(original,prior,patched);
    IF pg_get_functiondef(target) IS DISTINCT FROM replace(original,prior,patched) THEN
      RAISE EXCEPTION 'Unexpected definition after first capture patch in %',target;
    END IF;
  END LOOP;
END
$change$;
COMMIT;
