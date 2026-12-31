-- compose_vehicle_description: no price in a stored sentence.
--
-- The text is written once into vehicles.description and read by the page, its search data, the public API and the apps. It
-- printed vehicles.sale_price ("Sold Mar 2026 for $X.") or asking_price without asking whether that amount is trusted, and an
-- amount in stored text goes stale even when it was right. Prices have their own reader, vehicle_price_facts.
-- Only the two price branches go; identity, place and photo count stay as they were (20261103180000).
-- What changes when this lands: refresh-template-descriptions (:19 and :49) recomposes the rows it already owns, that is
-- composed_from_record rows of owners with financial documents, and keeps each original in provenance_metadata.
-- No row is written here. Revert: supabase/rollbacks/20261231121500_composed_description_no_price_down.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '3s';

CREATE OR REPLACE FUNCTION public.compose_vehicle_description(p_vehicle_id uuid)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v vehicles%ROWTYPE; head text; loc text; parts text[] := '{}';
BEGIN
  SELECT * INTO v FROM vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  -- the identity sentence(s) the template began with: year make model [series] [trim]
  head := regexp_replace(coalesce(v.description, ''), '\s*(listed at |Sold |Asking |[Ll]ocated in |sourced from |[0-9,]+ photos? on file).*$', '');
  IF head = '' THEN
    head := btrim(concat_ws(' ', v.year::text, v.make, v.model)) || '.';
  END IF;
  parts := parts || btrim(head);
  loc := coalesce(nullif(btrim(concat_ws(', ', nullif(v.city, ''), nullif(v.state, ''))), ''),
                  substring(v.description from '[Ll]ocated in ([^.]+)\.'));
  IF loc IS NOT NULL THEN parts := parts || ('Located in ' || loc || '.'); END IF;
  IF coalesce(v.image_count, 0) > 0 THEN
    parts := parts || (v.image_count || CASE WHEN v.image_count = 1 THEN ' photo' ELSE ' photos' END || ' on file.');
  END IF;
  RETURN array_to_string(parts, ' ');
END
$$;
COMMENT ON FUNCTION public.compose_vehicle_description(uuid) IS
  'Profile description from the vehicle''s own fields: identity, location, photo count. No price: stored text goes stale and cannot ask whether an amount is trusted; vehicle_price_facts is the price reader. Never prints an internal source token.';

COMMIT;
