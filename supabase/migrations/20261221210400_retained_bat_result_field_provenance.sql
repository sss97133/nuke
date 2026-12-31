-- Since 20261101003500 a public BaT html_match sale_result can be the
-- parent of a retained specification. Let that same admitted specification
-- cite its source in the vehicle profile after the auction closes.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $patch$
DECLARE
  target regprocedure := 'public.get_field_provenance(uuid,text)'::regprocedure;
  body text;
  def text;
  expected text;
  anchor constant text := $a$THEN public.retained_native_listing_source(a)
          AND public.retained_listing_property_result_matches(a.id,o.property_id,o.id)$a$;
  term constant text := $t$-- retained_bat_result_field_provenance_v1. The same six specifications
     -- can survive the publisher's change from listing to sale result.
     THEN (public.retained_native_listing_source(a) OR (
             a.kind='sale_result' AND a.extraction_method='html_match'
             AND a.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
             AND a.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'))
          AND public.retained_listing_property_result_matches(a.id,o.property_id,o.id)$t$;
BEGIN
  SELECT p.prosrc, pg_get_functiondef(p.oid) INTO STRICT body,def FROM pg_proc p WHERE p.oid=target;
  -- Preserve the reviewed SQL definition and the live PL/pgSQL plan-reuse
  -- version, including its bat_public_live_v1 exclusion. Fail on other drift.
  IF md5(body) IN ('d0bd1f623e9d41c10a85e148c16b6c25','5481b1f10af6659386cf839ced9143f0') THEN RETURN; END IF;
  expected := CASE md5(body)
    WHEN '240a6ee32e28c15af8985db60cded413' THEN 'd0bd1f623e9d41c10a85e148c16b6c25'
    WHEN 'c58efbb6eefc30b0cf167be66229fe9c' THEN '5481b1f10af6659386cf839ced9143f0' END;
  IF expected IS NULL OR length(body)-length(replace(body,anchor,''))<>length(anchor) THEN
    RAISE EXCEPTION 'Profile reader changed since review. Check the source, privacy and clock gates.';
  END IF;
  EXECUTE replace(def, anchor, term);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected profile definition after BaT result patch';
  END IF;
END
$patch$;
COMMIT;
