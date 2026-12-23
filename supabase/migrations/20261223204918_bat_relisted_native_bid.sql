-- Use the currency of a relisted reserve miss without relabeling the earlier sale.
-- Keep the existing auction, witness and duplicate checks, invoker and grants.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  prior_units constant text := $part$        o.source_identifier,o.content_hash,v.sale_date,v.sale_price
      FROM bat_lots q$part$;
  next_units constant text := $part$        o.source_identifier,o.content_hash,v.sale_date,v.sale_price,
        -- A historical sale can use a different unit from this bid. Only
        -- compare currencies from this appearance with its native comment.
        array_remove(ARRAY[e.currency_code,e.high_bid_currency,a.currency_code,
          t.sale_price_currency,CASE WHEN v.sale_price IS NULL OR a.outcome='sold' THEN v.sale_price_currency END],NULL) units,
        v.sale_price_currency sale_unit
      FROM bat_lots q$part$;
  prior_previous constant text := $part$        AND coalesce(e.currency_code,'USD')='USD' AND coalesce(a.currency_code,'USD')='USD'
        AND a.total_bids=e.bid_count$part$;
  next_previous constant text := $part$        AND a.total_bids=e.bid_count$part$;
  prior_native constant text := $part$      SELECT b.*,to_char(b.close_local,'YYYY-MM-DD') AS on_day
      FROM bat_unique b
      WHERE b.msg->>'post'=b.native_post$part$;
  next_native constant text := $part$      SELECT b.*,to_char(b.close_local,'YYYY-MM-DD') AS on_day,c.code AS native_unit
      FROM bat_unique b CROSS JOIN (VALUES ('USD','[$]'),('EUR','€'),('GBP','£')) c(code,symbol)
      WHERE c.code=ALL(b.units)
        AND (c.code='USD' OR (b.outcome='reserve_not_met' AND length(b.msg->>'id')<=19))
        AND b.msg->>'post'=b.native_post$part$;
  prior_report constant text := $part$||to_char(b.close_local,'MM/DD/YY')||CASE b.outcome WHEN 'sold' THEN ' for USD [$]' ELSE ' at USD [$]' END$part$;
  next_report constant text := $part$||to_char(b.close_local,'MM/DD/YY')||CASE b.outcome WHEN 'sold' THEN ' for ' ELSE ' at ' END
           ||c.code||' '||c.symbol$part$;
  prior_quote constant text := $part$SELECT b.*,jsonb_build_object('value',b.amount,'unit','USD','source',jsonb_build_object($part$;
  next_quote constant text := $part$SELECT b.*,jsonb_build_object('value',b.amount,'unit',b.native_unit,'source',jsonb_build_object($part$;
  prior_binding constant text := $part$            'tracker_id',b.tracker,'vehicle_id',b.car),$part$;
  next_binding constant text := $part$            'tracker_id',b.tracker,'vehicle_id',b.car)
            ||CASE WHEN b.native_unit='USD' THEN '{}'::jsonb
              ELSE jsonb_build_object('binding','bat_relisted_native_bid_v1','comment_id',b.msg->>'id') END,$part$;
  prior_item constant text := $part$'on',b.on_day,'at',b.ended_at,'amount',b.amount,'currency','USD'),$part$;
  next_item constant text := $part$'on',b.on_day,'at',b.ended_at,'amount',b.amount,'currency',b.native_unit),$part$;
  prior_prior constant text := $part$                AND prior.price_basis_conflict IS NOT TRUE AND coalesce(prior.currency_code,'USD')='USD'$part$;
  next_prior constant text := $part$                AND prior.price_basis_conflict IS NOT TRUE AND coalesce(prior.currency_code,'USD')='USD'
                AND coalesce(b.sale_unit,'USD')='USD'
                AND (b.native_unit='USD' OR prior.currency_code='USD')$part$;
  expected constant text := '0c04f5ac9b9b0147e4850c5c085ec9e10fe86b76f5ec133fa8f9be6eea0ea5f2';
  installed constant text := '70ae0444bfe290504146ad71218ec9396d57a43fbcd62f3354d5aa28a33b9bf7';
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  signature text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  IF pos=0 OR strpos(before_body,'-- bat_after_reserve_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before changing a bid unit';
  END IF;
  -- Match the complete BaT branch before editing only the bid currency.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=substr(before_body,pos);
  next_body:=replace(next_body,prior_units,next_units);
  next_body:=replace(next_body,prior_previous,next_previous);
  next_body:=replace(next_body,prior_native,next_native);
  next_body:=replace(next_body,prior_report,next_report);
  next_body:=replace(next_body,prior_quote,next_quote);
  next_body:=replace(next_body,prior_binding,next_binding);
  next_body:=replace(next_body,prior_item,next_item);
  next_body:=replace(next_body,prior_prior,next_prior);
  next_body:=left(before_body,pos-1)||next_body;
  IF encode(sha256(convert_to(substr(next_body,pos),'UTF8')),'hex')<>installed THEN
    RAISE EXCEPTION 'Unexpected change to the BaT header';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$patch$;
COMMIT;
