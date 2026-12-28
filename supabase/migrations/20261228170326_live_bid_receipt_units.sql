-- Read the native currency from the public bid receipt with the existing parser.
-- Never send a symbol inferred from the house. The amount, time and admission checks stay in place.
-- Reverse with supabase/rollbacks/20261228170326_live_bid_receipt_units_down.sql.
-- Fingerprints cover the deployed plpgsql reader and its original SQL form in the disposable contracts.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.live_bid_tape(integer)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN 'ad2d0027afdf15b27f59121d52b6078a' THEN '90de219d29ca988b18596c4806d71619'
    WHEN 'b61ebab4c855788b881ec1274ec9ef6d' THEN '934465f344488f59538752cf9222b715'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('90de219d29ca988b18596c4806d71619', '934465f344488f59538752cf9222b715') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$CASE WHEN house='bringatrailer' THEN 'USD' ELSE d->>'currency' END currency,$a$,
     $b$CASE WHEN source_identifier LIKE 'public-live:%'
         THEN public.external_auction_bid_currency(NULL,d#>>'{public_live_frame,data,comment,content}')
         ELSE d->>'currency' END currency,$b$)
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
