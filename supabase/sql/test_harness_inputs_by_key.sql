-- A visitor's read of a harness looks each row up by its key (20261231181500): same answer as before, and no table read again for every wire.
\set ON_ERROR_STOP on
\i supabase/sql/test_harness_component_requirements.sql
\set guard `sed -n '/^DO \$guard\$/,/^END \$guard\$;/p' supabase/migrations/20261231181500_harness_inputs_by_key.sql`
\set body `sed -n '/^BEGIN;$/,$p' supabase/migrations/20261231181500_harness_inputs_by_key.sql`
\set undo `sed -n '/^BEGIN;$/,$p' supabase/rollbacks/20261231181500_harness_inputs_by_key_down.sql`

-- The row rules of the live tables: a wire is read through its overlay, that through its car, and a car only when it is public.
DO $$
DECLARE t text; p text;
BEGIN
 FOREACH t IN ARRAY ARRAY['vehicles','vehicle_wiring_overlays','vehicle_custom_circuits','wire_termination_specs','harness_segments','harness_designs','harness_endpoints'] LOOP
  FOR p IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP EXECUTE format('DROP POLICY %I ON public.%I',p,t); END LOOP;
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('GRANT SELECT ON public.%I TO anon',t);
 END LOOP;
END $$;
CREATE POLICY seen ON public.vehicles FOR SELECT USING (is_public IS TRUE);
CREATE POLICY seen ON public.vehicle_wiring_overlays FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id));
CREATE POLICY seen ON public.vehicle_custom_circuits FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicle_wiring_overlays o WHERE o.id=overlay_id));
CREATE POLICY seen ON public.wire_termination_specs FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id));
CREATE POLICY seen ON public.harness_segments FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id AND v.is_public));
CREATE POLICY seen ON public.harness_designs FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id AND v.is_public));
CREATE POLICY seen ON public.harness_endpoints FOR SELECT USING (EXISTS (SELECT 1 FROM public.harness_designs d JOIN public.vehicles v ON v.id=d.vehicle_id WHERE d.id=design_id AND v.is_public));

-- One car with 80 wires on a bus, each with two ends and a piece, and 80 plugs. Three more ends no piece uses: at a plug of another car, at a plug that was replaced, and
-- one in order.
DO $$
DECLARE v uuid:=md5('by key car')::uuid; o uuid:=md5('by key overlay')::uuid; d uuid:=md5('by key design')::uuid; net uuid:=md5('by key net')::uuid;
 other uuid:=md5('by key other car')::uuid; od uuid:=md5('by key other design')::uuid;
BEGIN
 INSERT INTO public.vehicles(id,is_public) VALUES(v,true),(other,true),(md5('by key private car')::uuid,false);
 INSERT INTO public.vehicle_wiring_overlays(id,vehicle_id) VALUES(o,v);
 INSERT INTO public.harness_designs(id,vehicle_id) VALUES(d,v),(od,other);
 INSERT INTO public.harness_endpoints(id,design_id,code,node_kind) VALUES(md5('by key bus')::uuid,d,'BUS','bus'),(md5('by key other plug')::uuid,od,'OTHER-CAR','terminals');
 INSERT INTO public.harness_endpoints(id,design_id,code,node_kind) SELECT md5('by key plug '||i)::uuid,d,'PLUG-'||i,'terminals' FROM generate_series(1,80) i;
 INSERT INTO public.harness_endpoints(id,design_id,code,node_kind,is_superseded,superseded_by) VALUES(md5('by key old plug')::uuid,d,'PLUG-OLD','terminals',true,md5('by key plug 1')::uuid);
 INSERT INTO public.harness_nets(id,vehicle_id,net_code,source,method,observed_at,trust) VALUES(net,v,'by key','disposable fixture','synthetic shared net',now(),'T3');
 INSERT INTO public.vehicle_custom_circuits(id,overlay_id,circuit_code,circuit_name,design_status,build_state,wire_type,wire_gauge_awg,wire_color,system_category)
  SELECT md5('by key wire '||i)::uuid,o,'KEY-'||i,'synthetic fixture','decided',CASE i WHEN 4 THEN 'cut' ELSE 'uncut' END,'M22759/32',20,'red',CASE i WHEN 3 THEN 'lighting' END FROM generate_series(1,80) i;
 INSERT INTO public.wire_termination_specs(id,vehicle_id,circuit_id,endpoint_id,cavity,connector_housing_pn)
  SELECT md5('by key end '||i||side)::uuid,v,md5('by key wire '||i)::uuid,CASE side WHEN 'from' THEN md5('by key bus')::uuid ELSE md5('by key plug '||i)::uuid END,'P'||i,CASE i WHEN 2 THEN 'HOUSING-1' END
  FROM generate_series(1,80) i CROSS JOIN (VALUES('from'),('to')) s(side);
 INSERT INTO public.harness_segments(id,vehicle_id,vehicle_custom_circuit_id,net_id,from_termination_id,to_termination_id,gauge_awg,colour,planned_length_ft,planned_length_method,build_state,design_status,source,method,observed_at,trust)
  SELECT md5('by key piece '||i)::uuid,v,md5('by key wire '||i)::uuid,net,md5('by key end '||i||'from')::uuid,md5('by key end '||i||'to')::uuid,20,'red',1,'synthetic fixture plan','uncut','decided','disposable fixture','synthetic population',now(),'T3'
  FROM generate_series(1,80) i;
 INSERT INTO public.wire_termination_specs(id,vehicle_id,circuit_id,endpoint_id,cavity) VALUES
  (md5('by key loose end')::uuid,v,md5('by key wire 1')::uuid,md5('by key other plug')::uuid,'9'),
  (md5('by key loose end 2')::uuid,v,md5('by key wire 2')::uuid,md5('by key plug 9')::uuid,'10'),
  (md5('by key loose end 3')::uuid,v,md5('by key wire 5')::uuid,md5('by key old plug')::uuid,'11');
END $$;
ANALYZE public.vehicles; ANALYZE public.vehicle_wiring_overlays; ANALYZE public.vehicle_custom_circuits; ANALYZE public.harness_endpoints; ANALYZE public.wire_termination_specs; ANALYZE public.harness_segments; ANALYZE public.harness_designs;

CREATE TABLE public.by_key_answers (as_ text, car uuid, said text, PRIMARY KEY (as_, car)); GRANT SELECT, INSERT ON public.by_key_answers TO anon;
CREATE TABLE public.by_key_cars AS SELECT id FROM public.vehicles; GRANT SELECT ON public.by_key_cars TO anon;
INSERT INTO public.by_key_answers SELECT 'owner', id, public.harness_model_inputs(id)::text FROM public.by_key_cars;
SET ROLE anon; INSERT INTO public.by_key_answers SELECT 'visitor', id, public.harness_model_inputs(id)::text FROM public.by_key_cars; RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.by_key_answers WHERE car=md5('by key car')::uuid AND jsonb_array_length(said::jsonb#>'{model,segments}')=80
     AND jsonb_array_length(said::jsonb#>'{model,unsegmented_end_records}')=3) <> 2 THEN RAISE EXCEPTION 'The fixture has no whole harness to ask for'; END IF;
END $$;

-- The migration replaces only the body it was written on.
\set ON_ERROR_STOP off
:guard
\set refused :ERROR
\set ON_ERROR_STOP on
SELECT :'refused' = 'true' AS ok \gset
\if :ok
\else
DO $$ BEGIN RAISE EXCEPTION 'A body it was not written on was let through'; END $$;
\endif

-- What one read costs a visitor: rows read from each table, in tables full. The planner gets no hash or merge join and keeps no copy in memory,
-- and a look by key costs it nothing (in a table this small it would otherwise read the whole of it by choice), so that a join it may not serve by a key shows.
-- Rows read in full count on the table, rows read through an index count on that index.
-- (An id taken out of JSON inside the lookup shows only on a newer server: 17.6 and 17.9 serve it by the key, 17.12 does not.)
CREATE FUNCTION public.by_key_rows(p_rel text) RETURNS bigint LANGUAGE sql VOLATILE AS $$
 SELECT pg_stat_get_xact_tuples_returned(c.oid)+pg_stat_get_xact_tuples_fetched(c.oid)+coalesce((SELECT sum(pg_stat_get_xact_tuples_fetched(i.indexrelid)) FROM pg_index i WHERE i.indrelid=c.oid),0)::bigint
 FROM pg_class c WHERE c.oid=('public.'||p_rel)::regclass
$$;
CREATE FUNCTION public.by_key_cost(p_car uuid) RETURNS TABLE(rel text, times numeric) LANGUAGE plpgsql AS $$
DECLARE names text[]:=ARRAY['vehicle_custom_circuits','wire_termination_specs','harness_segments','harness_endpoints']; a bigint[]; b bigint[];
BEGIN
 SELECT array_agg(public.by_key_rows(n) ORDER BY o) INTO a FROM unnest(names) WITH ORDINALITY u(n,o);
 PERFORM public.harness_model_inputs(p_car);
 SELECT array_agg(public.by_key_rows(n) ORDER BY o) INTO b FROM unnest(names) WITH ORDINALITY u(n,o);
 RETURN QUERY SELECT n, round((b[o]-a[o])::numeric/greatest(1,(SELECT c.reltuples FROM pg_class c WHERE c.oid=('public.'||n)::regclass))::numeric,1) FROM unnest(names) WITH ORDINALITY u(n,o);
END $$;
GRANT EXECUTE ON FUNCTION public.by_key_cost(uuid), public.by_key_rows(text) TO anon;

-- The body that ran before (it is the undo) reads whole tables again for every wire; the new one reads each a few times over.
:undo
SET enable_hashjoin=off; SET enable_mergejoin=off; SET enable_material=off; SET enable_memoize=off; SET random_page_cost=0; SET cpu_index_tuple_cost=0;
SET ROLE anon;
DO $$ BEGIN
 IF (SELECT max(times) FROM public.by_key_cost(md5('by key car')::uuid)) < 40 THEN RAISE EXCEPTION 'The fixture does not show what this repairs'; END IF;
END $$;
RESET ROLE;
:body
SET ROLE anon;
DO $$
DECLARE r record;
BEGIN
 FOR r IN SELECT * FROM public.by_key_cost(md5('by key car')::uuid) LOOP
  IF r.times > 8 THEN RAISE EXCEPTION 'One visitor reads % % times over', r.rel, r.times; END IF;
 END LOOP;
END $$;
RESET ROLE; RESET enable_hashjoin; RESET enable_mergejoin; RESET enable_material; RESET enable_memoize; RESET random_page_cost; RESET cpu_index_tuple_cost;

-- The same answer to the byte, for the owner of the tables and for a visitor, for every car, the private one too.
CREATE FUNCTION public.by_key_same() RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; who text:=CASE current_user WHEN 'anon' THEN 'visitor' ELSE 'owner' END;
BEGIN
 FOR r IN SELECT * FROM public.by_key_answers WHERE as_=who LOOP
  IF public.harness_model_inputs(r.car)::text IS DISTINCT FROM r.said THEN RAISE EXCEPTION 'The % is told something else about %', who, r.car; END IF;
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION public.by_key_same() TO anon;
SELECT public.by_key_same(); SET ROLE anon; SELECT public.by_key_same();
DO $$ BEGIN
 IF public.harness_model_inputs(md5('by key private car')::uuid) IS NOT NULL AND public.harness_model_inputs(md5('by key private car')::uuid)#>'{model,circuits}' IS NOT NULL
 THEN RAISE EXCEPTION 'A private car is told'; END IF;
END $$;
RESET ROLE;

-- Undone and done again.
:undo
SELECT public.by_key_same();
:guard
:body
SELECT public.by_key_same();
SELECT 'test_harness_inputs_by_key: PASS' AS result;
