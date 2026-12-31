-- Only undo the two projections if the installed span still matches.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='10s';
DO $patch$
DECLARE
  definition text := pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure);
  original constant text := $original$price AS (
  SELECT p.price_kind, p.price_amount, p.price_as_of, p.price_live, p.platform, p.source_url,
         lower(regexp_replace(coalesce(p.platform, ''), '[_\-\s]+', '', 'g')) IN
           ('craigslist', 'facebookmarketplace', 'ksl', 'kslclassifieds', 'classiccars', 'autotrader', 'carscom', 'dealersite') AS classified
  FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p
  WHERE p.price_kind IN ('sold', 'bid', 'ask') AND p.price_amount > 0
  LIMIT 1
),
$original$;
  old_header constant text := $old$'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled))$old$;
  previous_header constant text := $previous$'header_form', (SELECT doc FROM header_form)$previous$;
  first_at int := strpos(definition,'prior_'||original);
  last_at int := strpos(definition,'price_claim AS (');
  projection text;
BEGIN
  IF first_at=0 AND strpos(definition,original)>0 AND strpos(definition,previous_header)>0 THEN RETURN; END IF;
  IF first_at=0 OR last_at<=first_at OR strpos(definition,old_header)=0 THEN
    RAISE EXCEPTION 'Profile appearance restore points changed'; END IF;
  projection:=substr(definition,first_at,last_at-first_at);
  IF encode(sha256(convert_to(projection,'UTF8')),'hex')<>'9cfbfff278e4e12b08448172589b1e0883ad84b8224fb2f17fe8bf7ccb500603' THEN
    RAISE EXCEPTION 'Profile price selection changed'; END IF;
  EXECUTE replace(replace(definition,projection,original),old_header,previous_header);
END
$patch$;
COMMIT;
