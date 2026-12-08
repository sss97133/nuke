-- Qualify the timing reader's own geography inputs. Production vehicles also contains zip_code.
BEGIN;
SET LOCAL lock_timeout='3s';
DO $repair$
DECLARE
 signature regprocedure:='public.map_sale_timing(jsonb,text,text,text,integer,integer,text,text)'::regprocedure;
 definition text:=pg_get_functiondef(signature);
BEGIN
 IF position('v_timing_input_zip text :=' IN definition)>0 THEN RETURN; END IF;
 IF position('zip_code text := nullif(p_query' IN definition)=0
    OR position('FROM public.map_listing_members(area_state,county,zip_code' IN definition)=0 THEN
   RAISE EXCEPTION 'Unrecognized map_sale_timing definition';
 END IF;
 definition:=regexp_replace(definition,'\mzip_code\M','v_timing_input_zip','g');
 definition:=regexp_replace(definition,'\mcounty\M','v_timing_input_county','g');
 definition:=regexp_replace(definition,'\marea_state\M','v_timing_input_state','g');
 definition:=regexp_replace(definition,'\mcoarse_only\M','v_timing_input_coarse','g');
 EXECUTE definition;
END $repair$;
NOTIFY pgrst,'reload schema';
COMMIT;
