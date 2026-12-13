-- Bounded BaT listing result on the existing public lot reader. Rollback.
-- Keep its existing gates, default bid requests, configuration, owner and ACL.
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='5s';
DO $patch$
DECLARE
 target constant regprocedure:='public.lot_order_book_read(uuid,jsonb)'::regprocedure;
 ddl text; prior text; acl aclitem[]; owner_id oid;
BEGIN
 SELECT pg_get_functiondef(oid),md5(prosrc),proacl,proowner INTO STRICT ddl,prior,acl,owner_id
 FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
   AND proconfig @> ARRAY['search_path=public, pg_temp','TimeZone=UTC'];
 IF prior='46be016b759b6e044820c6e3488788b3' THEN RETURN; END IF;
 IF prior<>'09bd5f4d8071327b1ead51293fcbfaf3' THEN RAISE EXCEPTION 'Unexpected lot reader body %',prior; END IF;
 ddl:=replace(ddl,$a$jsonb_object_keys(p_request) k WHERE p_request<>'{"read":"listing_sale"}'::jsonb AND k NOT IN$a$,$b$jsonb_object_keys(p_request) k WHERE k NOT IN$b$);
 ddl:=overlay(ddl placing '' from strpos(ddl,' -- listing_sale_v1:') for
   strpos(ddl,$at$ IF v_mode='recorded_input_reconstruction' THEN$at$)-strpos(ddl,' -- listing_sale_v1:'));
 EXECUTE ddl;
 IF NOT EXISTS(SELECT FROM pg_proc WHERE oid=target AND md5(prosrc)='46be016b759b6e044820c6e3488788b3'
   AND NOT prosecdef AND proacl IS NOT DISTINCT FROM acl AND proowner=owner_id)
 THEN RAISE EXCEPTION 'Lot reader definition or access drift'; END IF;
END $patch$;
COMMIT;
