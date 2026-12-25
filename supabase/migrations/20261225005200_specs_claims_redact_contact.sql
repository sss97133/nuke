-- get_vehicle_specs(uuid[], boolean, jsonb) stops showing contact details quoted from an ad.
--
-- Defect, read 2026-12-24: each typed claim returns words copied from the reading as they are (source_value, limitation
--   and the claim's own text value), to signed-out visitors too, so a phone number or email in ad text could show.
-- Change: those words go through public.jsonb_redact_contact, as the description and the two-argument version's quotes do.
--   Covered: value and alternative_readings.value of text properties, source_value, limitation, claim_role,
--   observed_at_basis, normalization_version, independent_source. A VIN value is left alone, and so is a source_value
--   equal to it. Numbers and option-code lists are values, not quotes, and are left alone.
--   native_listing_history needs nothing: every field is an id, a number, a time, a word from a fixed list, or a URL held
--   to a fixed shape.
-- Same rows, order, paging, settings, owner, grants and comment.
-- Undo: supabase/rollbacks/20261225005200_specs_claims_redact_contact_down.sql
-- Contract: supabase/sql/test_specs_claims_redact_contact.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE FUNCTION pg_temp.swap_once(p_text text, p_from text, p_to text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
  IF (length(p_text) - length(replace(p_text, p_from, ''))) <> length(p_from) THEN
    RAISE EXCEPTION 'expected one place holding: %', left(p_from, 60);
  END IF;
  RETURN replace(p_text, p_from, p_to);
END $f$;

DO $mig$
DECLARE
  fn   constant regprocedure := 'public.get_vehicle_specs(uuid[],boolean,jsonb)';
  was  constant text := '326797cee778d682867f79cfc6551da7';
  now_ constant text := '43b0889e59c8dc0520a87000ed5d5ae9';
  has  text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = fn);
  d    text := pg_get_functiondef(fn);
BEGIN
  IF has = now_ THEN RETURN; END IF;  -- a replay
  IF has <> was THEN RAISE EXCEPTION 'get_vehicle_specs is not the definition this migration was written from'; END IF;
  d := pg_temp.swap_once(d, $a$a.structured_data->s.property_key,
     'confidence_score',a.confidence_score$a$,
    $b$CASE WHEN s.data_type IN ('string','enum') THEN
      public.jsonb_redact_contact(jsonb_build_object('value',a.structured_data->s.property_key))->'value'
      ELSE a.structured_data->s.property_key END,
     'confidence_score',a.confidence_score$b$);
  d := pg_temp.swap_once(d, $a$'value',structured_data->property_key,'status','current_canonical_claim'$a$,
    $b$'value',shown.value,'status','current_canonical_claim'$b$);
  d := pg_temp.swap_once(d, $a$jsonb_build_object('claim_role',structured_data->'claim_role',
   'observed_at_basis',coalesce(structured_data->'observed_at_basis',structured_data->'source_observed_at_basis'),
   'source_value',structured_data->'source_value','normalization_version',structured_data->'normalization_version',
   'independent_source',structured_data->'independent_source',$a$,
    $b$jsonb_build_object('claim_role',words->'claim_role',
   'observed_at_basis',words->'observed_at_basis',
   -- A quote that is the value itself is shown as the value is: a ten-digit VIN looks like a phone number.
   'source_value',CASE WHEN structured_data->'source_value'=structured_data->property_key THEN shown.value ELSE words->'source_value' END,
   'normalization_version',words->'normalization_version','independent_source',words->'independent_source',$b$);
  d := pg_temp.swap_once(d, $a$coalesce(structured_data->>'limitation',$a$,
    $b$coalesce(words->>'limitation',$b$);
  d := pg_temp.swap_once(d, $a$INTO claims,image_unresolved FROM selected;$a$,
    $b$INTO claims,image_unresolved FROM selected
  -- specs_claims_contact_v1: words copied from the reading can quote an ad, so email addresses and phone numbers are
  -- taken out. One call per claim. A bare string would come back untouched, so the words go in as an object.
  CROSS JOIN LATERAL (SELECT public.jsonb_redact_contact(jsonb_build_object(
    'value',CASE WHEN data_type IN ('string','enum') AND property_key<>'vin' THEN structured_data->property_key END,
    'claim_role',structured_data->'claim_role',
    'observed_at_basis',coalesce(structured_data->'observed_at_basis',structured_data->'source_observed_at_basis'),
    'source_value',structured_data->'source_value','normalization_version',structured_data->'normalization_version',
    'independent_source',structured_data->'independent_source','limitation',structured_data->'limitation')) AS words) quoted
  CROSS JOIN LATERAL (SELECT CASE WHEN data_type IN ('string','enum') AND property_key<>'vin' THEN words->'value'
    ELSE structured_data->property_key END AS value) shown;$b$);
  EXECUTE d;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = fn) <> now_ THEN
    RAISE EXCEPTION 'get_vehicle_specs did not become the reviewed definition';
  END IF;
END $mig$;

COMMIT;
