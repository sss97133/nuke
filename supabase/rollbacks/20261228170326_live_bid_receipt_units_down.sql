-- Reverse 20261228170326_live_bid_receipt_units only on the matching output.
-- Fingerprints cover the deployed plpgsql reader and its original SQL form in the disposable contracts.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.live_bid_tape(integer)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '90de219d29ca988b18596c4806d71619' THEN 'ad2d0027afdf15b27f59121d52b6078a'
    WHEN '934465f344488f59538752cf9222b715' THEN 'b61ebab4c855788b881ec1274ec9ef6d'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('ad2d0027afdf15b27f59121d52b6078a', 'b61ebab4c855788b881ec1274ec9ef6d') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$CASE WHEN source_identifier LIKE 'public-live:%'
         THEN public.external_auction_bid_currency(NULL,d#>>'{public_live_frame,data,comment,content}')
         ELSE d->>'currency' END currency,$a$,
     $b$CASE WHEN house='bringatrailer' THEN 'USD' ELSE d->>'currency' END currency,$b$)
  ) AS changes(previous, replacement) LOOP
    IF cardinality(string_to_array(body, edit.previous)) <> 2 THEN
      RAISE EXCEPTION 'Ambiguous or missing edit in %', target;
    END IF;
    body := replace(body, edit.previous, edit.replacement);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) <> expected THEN
    RAISE EXCEPTION 'Unexpected result for %', target;
  END IF;
END
$patch$;
COMMIT;
