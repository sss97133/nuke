-- Back to 20261103180000's compose_vehicle_description, with the sold and asking price in the text.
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
  IF v.sale_status = 'sold' AND v.sale_price IS NOT NULL THEN
    parts := parts || ('Sold' || CASE WHEN v.sale_date IS NOT NULL THEN ' ' || to_char(v.sale_date, 'Mon YYYY') ELSE '' END
                       || ' for $' || trim(to_char(v.sale_price, 'FM999,999,999')) || '.');
  ELSIF v.sale_status IN ('for_sale', 'available', 'listed') AND v.asking_price IS NOT NULL THEN
    parts := parts || ('Asking $' || trim(to_char(v.asking_price, 'FM999,999,999')) || '.');
  END IF;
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
  'Profile description from the vehicle''s own fields: identity, sold price and date when sold, location, photo count. Never prints an internal source token.';

COMMIT;
