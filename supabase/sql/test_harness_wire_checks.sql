-- Every wire of a harness is checked by the evaluator (20261231200000): one made-up car whose wires each earn one verdict, folded by the real evaluator.
\set ON_ERROR_STOP on
\i supabase/sql/test_harness_check_lookup_scope.sql
\set guard `sed -n '/^DO \$guard\$/,/^END \$guard\$;/p' supabase/migrations/20261231200000_harness_wire_checks.sql`
\set body `sed -n '/^BEGIN;$/,$p' supabase/migrations/20261231200000_harness_wire_checks.sql`
\set undo `sed -n '/^BEGIN;$/,$p' supabase/rollbacks/20261231200000_harness_wire_checks_down.sql`

-- What live has and the contracts before this one did without.
CREATE TABLE IF NOT EXISTS public.pdm_units(id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), unit_name text, model text NOT NULL);
ALTER TABLE public.pdm_channels ADD COLUMN IF NOT EXISTS pdm_unit_id uuid REFERENCES public.pdm_units(id), ADD COLUMN IF NOT EXISTS channel_number integer, ADD COLUMN IF NOT EXISTS fuse_rating_amps numeric,
 ADD COLUMN IF NOT EXISTS trigger_logic text, ADD COLUMN IF NOT EXISTS max_current_setting_a numeric, ADD COLUMN IF NOT EXISTS load_a numeric, ADD COLUMN IF NOT EXISTS setting_status text;
CREATE TABLE IF NOT EXISTS public.device_pin_maps(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), device_family text NOT NULL, device_model text NOT NULL, firmware_version text, connector_name text NOT NULL,
 pin_number text NOT NULL, pin_function text NOT NULL);
CREATE TABLE IF NOT EXISTS public.document_pages(id uuid PRIMARY KEY, page_number integer NOT NULL, extracted_text text, topics text[]);
CREATE TABLE IF NOT EXISTS public.done_checks(key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text);
ALTER TABLE public.harness_model_rules ADD COLUMN IF NOT EXISTS citation text;
ALTER TABLE public.connector_cavity_layouts ADD COLUMN IF NOT EXISTS wire_gauge_range text;
ALTER TABLE public.vehicle_harness_landmarks ADD COLUMN IF NOT EXISTS from_node_id uuid, ADD COLUMN IF NOT EXISTS to_node_id uuid, ADD COLUMN IF NOT EXISTS is_superseded boolean NOT NULL DEFAULT false;
ALTER TABLE public.vehicle_custom_circuits ADD COLUMN IF NOT EXISTS routing_description text, ADD COLUMN IF NOT EXISTS fuse_type text, ADD COLUMN IF NOT EXISTS fuse_rating_amps numeric;

-- The migration replaces only the bodies it was written on: with the older ones of the contracts it refuses. The undo carries the live ones.
\set ON_ERROR_STOP off
:guard
\set refused :ERROR
\set ON_ERROR_STOP on
SELECT :'refused' = 'true' AS ok \gset
\if :ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Bodies it was not written on were let through'; END $$;
\endif
:undo

-- The row rules of the live tables, word for word where the evaluator's input reads them.
DO $$
DECLARE t text; p text;
BEGIN
 FOREACH t IN ARRAY ARRAY['vehicles','vehicle_wiring_overlays','vehicle_custom_circuits','wire_termination_specs','harness_segments','harness_designs','harness_endpoints','harness_nets','connector_cavity_layouts',
   'device_pin_maps','harness_topology_nodes','pdm_units','pdm_channels','vehicle_harness_landmarks','document_pages'] LOOP
  FOR p IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP EXECUTE format('DROP POLICY %I ON public.%I',p,t); END LOOP;
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated',t);
 END LOOP;
END $$;
CREATE POLICY seen ON public.vehicles FOR SELECT USING (is_public IS TRUE OR user_id=auth.uid() OR owner_id=auth.uid());
CREATE POLICY seen ON public.vehicle_wiring_overlays FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id));
CREATE POLICY seen ON public.vehicle_custom_circuits FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicle_wiring_overlays o WHERE o.id=overlay_id));
CREATE POLICY seen ON public.wire_termination_specs FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id));
CREATE POLICY seen ON public.harness_segments FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id AND (v.is_public OR v.user_id=auth.uid() OR v.owner_id=auth.uid())));
CREATE POLICY seen ON public.harness_designs FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id AND (v.is_public OR v.user_id=auth.uid() OR v.owner_id=auth.uid())));
CREATE POLICY seen ON public.harness_endpoints FOR SELECT USING (EXISTS (SELECT 1 FROM public.harness_designs d JOIN public.vehicles v ON v.id=d.vehicle_id WHERE d.id=design_id AND (v.is_public OR v.user_id=auth.uid() OR v.owner_id=auth.uid())));
CREATE POLICY seen ON public.harness_nets FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_id AND (v.is_public OR v.user_id=auth.uid() OR v.owner_id=auth.uid())));
CREATE POLICY "Public read" ON public.connector_cavity_layouts FOR SELECT USING (true);
CREATE POLICY "Public read" ON public.device_pin_maps FOR SELECT USING (true);
CREATE POLICY "Public read for public vehicles" ON public.harness_topology_nodes FOR SELECT USING (EXISTS (SELECT 1 FROM vehicles v WHERE ((v.id = harness_topology_nodes.vehicle_id) AND ((v.is_public = true) OR (v.user_id = auth.uid()) OR (v.owner_id = auth.uid())))));
CREATE POLICY "Public read for public vehicles" ON public.pdm_units FOR SELECT USING (EXISTS (SELECT 1 FROM vehicles v WHERE ((v.id = pdm_units.vehicle_id) AND ((v.is_public = true) OR (v.user_id = auth.uid()) OR (v.owner_id = auth.uid())))));
CREATE POLICY "Public read for public vehicles" ON public.vehicle_harness_landmarks FOR SELECT USING (EXISTS (SELECT 1 FROM vehicles v WHERE ((v.id = vehicle_harness_landmarks.vehicle_id) AND ((v.is_public = true) OR (v.user_id = auth.uid()) OR (v.owner_id = auth.uid())))));
CREATE POLICY "Public read for public vehicles" ON public.pdm_channels FOR SELECT USING (EXISTS (SELECT 1 FROM (pdm_units u JOIN vehicles v ON ((v.id = u.vehicle_id))) WHERE ((u.id = pdm_channels.pdm_unit_id) AND ((v.is_public = true) OR (v.user_id = auth.uid()) OR (v.owner_id = auth.uid())))));

-- The maker's page as it is stored (its table; the footnote signs stand behind the thick sizes), and an older page of the same document that must not be read.
INSERT INTO public.document_pages(id,page_number,extracted_text) VALUES
 ('5b962e61-ab64-44d3-855c-bd77c05997e9',51,E'Wire Specification\nM22759/16\n  Size   80°C   100°C   Diameter  Weight\n  24#    4.5    4      1.14   3.1\n  22#    6      5      1.27   4.2\n  20#    8      6      1.47   6.4\n  18#    11     9      1.78   9.8\n  16#    15     12     1.98   12.4\n  14#    22     18     2.36   18.6\n  6#     90‡    75‡    5.94   121.0\n  4#     120‡   100‡   7.37   189.0\n  2#     150‡   120‡   9.40   300.0\n*The current ratings above are an indication only.'),
 (md5('wire rules other page')::uuid,50,E'  18#    99     99     1.78   9.8\n');

-- One car, its loom's points and branches, two power boxes with a pin table and one without, and an engine computer.
CREATE FUNCTION public.wr(p text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5('wire rules '||p)::uuid $$;
INSERT INTO public.vehicles(id,is_public,owner_id) VALUES(wr('car'),true,wr('its owner')),(wr('plugs only'),true,NULL),(wr('private car'),false,wr('its owner')),(wr('never folded'),true,NULL);
INSERT INTO public.vehicle_wiring_overlays(id,vehicle_id) VALUES(wr('overlay'),wr('car')),(wr('private overlay'),wr('private car'));
INSERT INTO public.harness_designs(id,vehicle_id) VALUES(wr('design'),wr('car')),(wr('plug design'),wr('plugs only')),(wr('private design'),wr('private car'));
INSERT INTO public.harness_topology_nodes(id,vehicle_id,node_code,kind,source,method,observed_at,trust)
 SELECT wr('point '||c),wr('car'),c,k,'made-up car','contract',now(),'T3' FROM (VALUES('ENGINE','device'),('CAB','device'),('DOOR','device'),('REAR','device'),('FIREWALL','bulkhead'),('DOOR SLEEVE','bulkhead'),('FLOOR','grommet'),('OLD','device')) v(c,k);
INSERT INTO public.vehicle_harness_landmarks(id,vehicle_id,from_node_id,to_node_id)
 SELECT wr('branch '||a||b),wr('car'),wr('point '||a),wr('point '||b) FROM (VALUES('ENGINE','FIREWALL'),('FIREWALL','CAB'),('CAB','DOOR SLEEVE'),('DOOR SLEEVE','DOOR'),('CAB','DOOR'),('CAB','OLD'),('OLD','DOOR')) v(a,b);
-- The sleeve into the door sorts below the wall and both its own sides, so a hole taken for a place would make one place of cab and door.
DO $$ BEGIN IF NOT wr('point DOOR SLEEVE') < ALL (ARRAY[wr('point CAB'),wr('point DOOR'),wr('point FIREWALL')]) THEN RAISE EXCEPTION 'The sleeve no longer sorts below its sides'; END IF; END $$;
-- A way straight from the cab to the door that was replaced, and one over a point that no longer stands: neither counts.
UPDATE public.vehicle_harness_landmarks SET is_superseded=true WHERE id=wr('branch CABDOOR'); UPDATE public.harness_topology_nodes SET is_superseded=true WHERE id=wr('point OLD');
INSERT INTO public.harness_endpoints(id,design_id,code,node_kind,endpoint_type,location_zone,topology_node_id)
 SELECT wr('plug '||c),wr('design'),c,n,t,z,CASE WHEN p IS NOT NULL THEN wr('point '||p) END FROM (VALUES
  ('M130-A','terminals','ecu','cabin','CAB'),('PDM32-A','terminals','connector','engine','ENGINE'),('PDM30-A','terminals','connector','cabin','CAB'),('PDM99-A','terminals','connector','cabin','CAB'),
  ('SENSOR','terminals','sensor','engine','ENGINE'),('LAMP','terminals','actuator','engine','ENGINE'),('MOTOR','terminals','actuator','engine','ENGINE'),('RADIO','terminals','actuator','cabin','CAB'),
  ('DOOR-LAMP','terminals','actuator','cabin','DOOR'),('REAR-LAMP','terminals','actuator','rear','REAR'),('RELAY','terminals','relay','engine',NULL),('BATTERY','terminals','power_source','engine','ENGINE'),
  ('BLOCK','terminals','connector','cabin','CAB'),('FW-ENGINE','terminals','connector','firewall','FIREWALL'),('FW-CABIN','terminals','connector','firewall','FIREWALL'),('DOOR-PASS','terminals','connector','cabin','DOOR SLEEVE'),('FLOOR-PASS','terminals','connector','cabin','FLOOR'),
  ('GROUND-BAR','bus','ground','engine','ENGINE'),
  ('FUSE-1','terminals','fuse','engine',NULL),('RELAY-2','terminals','relay','engine',NULL),('RELAY-3','terminals','relay','engine',NULL),('RELAY-4','terminals','relay','engine',NULL),('SPLICE-1','bus','splice','engine',NULL),('SPLICE-2','bus','splice','engine',NULL)) v(c,n,t,z,p);
INSERT INTO public.harness_endpoints(id,design_id,code,node_kind) SELECT wr('lone plug '||i),wr('plug design'),'LONE-'||i,'terminals' FROM generate_series(1,3) i;
INSERT INTO public.connector_cavity_layouts(id,connector_model,cavity_id,wire_gauge_range) VALUES(wr('hole 9'),'made-up plug','9','16-20 AWG');
INSERT INTO public.device_pin_maps(device_family,device_model,firmware_version,connector_name,pin_number,pin_function) SELECT f,m,NULL,'Connector_A',p,d FROM (VALUES
  ('ecu','M130','A01','AT1'),('ecu','M130','A02','SEN_0V_A'),('ecu','M130','A03','IGN_LS1'),('ecu','M130','A04','Not Connected'),('ecu','M130','A05','SEN_5V0_A'),('ecu','M130','A06','BAT_NEG1'),('ecu','M130','A07','INJ_LS1'),
  ('pdm','PDM32','1','OUT1'),('pdm','PDM32','2','OUT2'),('pdm','PDM32','3','OUT3'),('pdm','PDM32','4','OUT4'),('pdm','PDM32','5','OUT5'),('pdm','PDM32','6','OUT6'),('pdm','PDM32','7','OUT7'),('pdm','PDM32','8','OUT8'),
  ('pdm','PDM32','9','OUT9'),('pdm','PDM32','10','OUT10'),('pdm','PDM32','11','OUT10'),('pdm','PDM32','12','OUT12'),('pdm','PDM32','13','OUT13'),('pdm','PDM32','14','OUT14'),('pdm','PDM32','15','OUT15'),('pdm','PDM32','16','OUT16'),('pdm','PDM32','17','OUT17'),('pdm','PDM32','18','OUT18'),('pdm','PDM32','19','OUT19'),('pdm','PDM32','20','OUT20'),('pdm','PDM32','21','OUT23'),('pdm','PDM32','22','OUT24'),
  ('pdm','PDM30','A-1','Output 1'),('gauge','CLUSTER','1','Speed signal')) v(f,m,p,d);
INSERT INTO public.device_pin_maps(device_family,device_model,firmware_version,connector_name,pin_number,pin_function) VALUES('ecu','M130','an older firmware','Connector_A','A01','CAN_HI'),('ecu','M130','an older firmware','Connector_A','A99','AT9');
INSERT INTO public.pdm_units(id,vehicle_id,unit_name,model) SELECT wr('box '||m),wr('car'),m,'MoTeC '||m FROM unnest(ARRAY['PDM32','PDM30','PDM99']) m;
INSERT INTO public.pdm_channels(id,pdm_unit_id,channel_number,load_a,max_current_setting_a,fuse_rating_amps,setting_status,trigger_logic)
 SELECT wr('output '||b||n),wr('box '||b),n,l,s,g,u,w FROM (VALUES
  ('PDM32',1,3,5,20,'set','light switch'),('PDM32',2,25,16,20,'set','engine computer'),('PDM32',3,5,25,20,'set','key'),('PDM32',4,NULL,4,20,'provisional','key'),('PDM32',5,3,5,20,'set',NULL),
  ('PDM32',6,4,5,20,'set','key'),('PDM32',7,8,10,20,'set','key'),('PDM32',8,9,12,20,'set','key'),('PDM32',9,2,3,8,'set','key'),('PDM32',10,15,20,20,'set','key'),('PDM32',12,12,15,20,'set','key'),
  ('PDM32',13,16,20,20,'set','key'),('PDM32',14,2,NULL,20,'set','key'),
  ('PDM32',15,10,12,20,'set','key'),('PDM32',16,2,3,8,'set','key'),('PDM32',17,2,NULL,8,'set','key'),('PDM32',18,2,3,8,'set','key'),('PDM32',19,2,3,8,'set','key'),('PDM32',20,4,5,20,'set','key'),('PDM32',23,9,12,20,'set','key'),('PDM32',24,2,3,8,'set','key'),('PDM30',1,8,10,20,'set','key')) v(b,n,l,s,g,u,w);
-- The same box in another car, set otherwise: its limits are not this car's.
INSERT INTO public.pdm_units(id,vehicle_id,unit_name,model) VALUES(wr('box of the other'),wr('plugs only'),'PDM32','MoTeC PDM32');
INSERT INTO public.pdm_channels(id,pdm_unit_id,channel_number,load_a,max_current_setting_a,fuse_rating_amps,setting_status,trigger_logic) VALUES(wr('output of the other'),wr('box of the other'),1,1,99,20,'set','key');

-- The wires. A path is the contacts a wire touches in turn; each pair of contacts is one piece. "uncut" is a hole it passes in one piece.
CREATE TABLE public.wr_wires(code text PRIMARY KEY, name text NOT NULL, awg integer, path text[] NOT NULL, run text, fuse text, fuse_a numeric, net text, uncut text, starts text, goes text);
INSERT INTO public.wr_wires(code,name,awg,path) VALUES
 ('SENSE','Oil temp signal',20,'{M130-A|A1,FW-CABIN|5,FW-ENGINE|5,SENSOR|A}'),
 ('ZERO','Oil temp 0 V',20,'{M130-A|A2,FW-CABIN|6,FW-ENGINE|6,SENSOR|B}'),
 ('WRONG JOB','Injector 1 driver',20,'{M130-A|A3,FW-CABIN|7,FW-ENGINE|7,LAMP|J}'),
 ('NO SUCH PIN','Dash light',20,'{M130-A|A99,RADIO|1}'),
 ('EMPTY PIN','Dash light 2',20,'{M130-A|A4,RADIO|2}'),
 ('NOT ON FILE','Radio feed',20,'{PDM99-A|1,RADIO|3}'),
 ('LAMP','Lamp feed',20,'{PDM32-A|1,LAMP|A}'),
 ('LOAD OVER LIMIT','Fan feed',14,'{PDM32-A|2,MOTOR|A}'),
 ('LIMIT OVER BOX','Pump feed',14,'{PDM32-A|3,MOTOR|B}'),
 ('NOT SETTLED','Horn feed',20,'{PDM32-A|4,LAMP|B}'),
 ('NO SWITCH','Wiper feed',20,'{PDM32-A|5,LAMP|C}'),
 ('NO LIMIT','Washer feed',20,'{PDM32-A|14,LAMP|D}'),
 ('TOO THIN','Coil supply',18,'{PDM32-A|7,LAMP|E}'),
 ('COOLER','Radio supply',18,'{PDM30-A|1,RADIO|4}'),
 ('NOT LISTED','Pump supply',12,'{PDM32-A|12,MOTOR|C}'),
 ('NOT LISTED, MORE','Starter signal',12,'{PDM32-A|13,MOTOR|D}'),
 ('LEAD 1','Fan supply',16,'{PDM32-A|10,MOTOR|E}'),
 ('LEAD 2','Fan supply, second lead',16,'{PDM32-A|11,MOTOR|E}'),
 ('TODO','Trailer feed',20,'{BATTERY|todo: which post,LAMP|F}'),
 ('OTHER CONTACT','Spare 1',20,'{FW-CABIN|7a,FW-ENGINE|8a}'),
 ('NO WAY','Spare 2',20,'{LAMP|G,RADIO|5}'),
 ('DOOR','Door lamp',20,'{RADIO|6,DOOR-PASS|3,DOOR-PASS|3,DOOR-LAMP|A}'),
 ('NO DOOR SLEEVE','Door lamp 2',20,'{RADIO|7,DOOR-LAMP|B}');
UPDATE public.wr_wires SET net='two leads' WHERE code LIKE 'LEAD %'; UPDATE public.wr_wires SET net='0 V' WHERE code='ZERO';
INSERT INTO public.wr_wires(code,name,awg,path,run,fuse,fuse_a,net,uncut,starts,goes) VALUES
 ('JOINED 5V','Sensor 5 V',20,'{M130-A|A5,RADIO|8}',NULL,NULL,NULL,'joined',NULL,NULL,NULL),
 ('JOINED GROUND','Sensor ground',20,'{M130-A|A6,RADIO|8}',NULL,NULL,NULL,'joined',NULL,NULL,NULL),
 ('TWO KINDS 6','Lamp pair',20,'{PDM32-A|6,LAMP|H}',NULL,NULL,NULL,'two kinds',NULL,NULL,NULL),
 ('TWO KINDS 9','Lamp pair',20,'{PDM32-A|9,LAMP|H}',NULL,NULL,NULL,'two kinds',NULL,NULL,NULL),
 ('OWN FUSE','Radio battery',16,'{BATTERY|+,FW-ENGINE|1,FW-CABIN|1,RADIO|9}',NULL,'ATO 10 A',10,NULL,NULL,NULL,NULL),
 ('NO FUSE','Winch battery',6,'{BATTERY|+ 2,MOTOR|F}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('NONE, AND WHY','Starter battery',2,'{BATTERY|+ 3,MOTOR|G}',NULL,'none: the maker of the starter allows no fuse in this cable',NULL,NULL,NULL,NULL,NULL),
 ('BATTERY RETURN','Battery ground',2,'{BATTERY|- ,GROUND-BAR|1}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('RELAY FEED','Relay feed',16,'{PDM32-A|8,RELAY|contact common}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('RELAY OUT','Relay to motor',18,'{RELAY|contact normally open,MOTOR|H}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('RELAY COIL','Relay coil ground',20,'{RELAY|coil ground,GROUND-BAR|2}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('SHARED 1','Amplifier plus',10,'{BLOCK|stud,RADIO|10}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('SHARED 2','Amplifier minus',10,'{BLOCK|stud,RADIO|11}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('SHIELD','Crank shield drain',24,'{M130-A|A2,FW-CABIN|2}',NULL,NULL,NULL,'0 V',NULL,NULL,'SENSOR'),
 ('ONE END','Spare 3',20,'{LAMP|K,MOTOR|K}',NULL,NULL,NULL,NULL,NULL,NULL,'RADIO'),
 ('GOES NOWHERE','Spare 4',20,'{LAMP|L,MOTOR|L}',NULL,NULL,NULL,NULL,NULL,NULL,'-'),
 ('TOO THICK FOR THE HOLE','Heater feed',12,'{LAMP|M,FW-ENGINE|9,FW-CABIN|9,RADIO|12}',NULL,NULL,NULL,NULL,NULL,NULL,NULL),
 ('OUTSIDE','Tail feed',20,'{LAMP|N,REAR-LAMP|A}','run 9, frame rail',NULL,NULL,NULL,NULL,NULL,NULL),
 ('IN ONE PIECE','Tail ground',20,'{LAMP|O,REAR-LAMP|B}',NULL,NULL,NULL,NULL,'FLOOR-PASS',NULL,NULL),
 ('NOT LAID OUT','Lamp feed 2',20,'{PDM32-A|1,LAMP|P}',NULL,NULL,NULL,'-',NULL,NULL,NULL);
-- Forks, pairs, relays that switch between two feeds or stand one behind the other, and a fuse in the line.
INSERT INTO public.wr_wires(code,name,awg,path,net) VALUES
 ('FORK 1','Twin lamp',16,'{PDM32-A|15,LAMP|Q}','fork'),('FORK 2','Twin motor',16,'{PDM32-A|15,MOTOR|Q}','fork'),
 ('FUSE FEED','Clock battery',16,'{BATTERY|+ 4,FUSE-1|line pigtail}',NULL),('FUSE LOAD','Clock feed',16,'{FUSE-1|load pigtail,LAMP|R}',NULL),
 ('PAIR 1','Pair feed 1',20,'{PDM32-A|16,SPLICE-1|1}','pair'),('PAIR 2','Pair feed 2',20,'{PDM32-A|17,SPLICE-1|2}','pair'),('PAIR OUT','Pair lamp',20,'{SPLICE-1|3,LAMP|S}','pair'),
 ('SUM 1','Sum feed 1',20,'{PDM32-A|18,SPLICE-2|1}','sum'),('SUM 2','Sum feed 2',20,'{PDM32-A|19,SPLICE-2|2}','sum'),('SUM OUT','Sum lamp',24,'{SPLICE-2|3,LAMP|T}','sum'),
 ('TURN 1','Turn battery',16,'{BATTERY|+ 5,RELAY-2|contact normally open}',NULL),('TURN 2','Turn output',16,'{PDM32-A|20,RELAY-2|contact normally closed}',NULL),('TURN OUT','Turn motor',16,'{RELAY-2|contact common,MOTOR|R}',NULL),
 ('EITHER 1','Either feed 1',16,'{PDM32-A|21,RELAY-4|contact first}',NULL),('EITHER 2','Either feed 2',16,'{PDM32-A|22,RELAY-4|contact second}',NULL),('EITHER OUT','Either motor',18,'{RELAY-4|contact common,MOTOR|T}',NULL),
 ('CHAIN','Relay to relay',16,'{RELAY|contact second,RELAY-3|contact common}',NULL),('CHAIN OUT','Second relay to motor',18,'{RELAY-3|contact normally open,MOTOR|S}',NULL);

INSERT INTO public.harness_nets(id,vehicle_id,net_code,source,method,observed_at,trust) SELECT DISTINCT wr('net '||coalesce(net,code)),wr('car'),coalesce(net,code),'made-up car','contract',now(),'T3' FROM public.wr_wires WHERE net IS DISTINCT FROM '-';
INSERT INTO public.vehicle_custom_circuits(id,overlay_id,circuit_code,circuit_name,design_status,build_state,wire_type,wire_gauge_awg,wire_color,from_endpoint_id,to_endpoint_id,routing_description,fuse_type,fuse_rating_amps)
 SELECT wr('wire '||code),wr('overlay'),code,name,'decided','uncut','M22759/16',awg,'red',wr('plug '||coalesce(starts,split_part(path[1],'|',1))),CASE goes WHEN '-' THEN NULL ELSE wr('plug '||coalesce(goes,split_part(path[cardinality(path)],'|',1))) END,run,fuse,fuse_a FROM public.wr_wires;
INSERT INTO public.wire_termination_specs(id,vehicle_id,circuit_id,endpoint_id,cavity,cavity_layout_id)
 SELECT wr('end '||w.code||p.nth),wr('car'),wr('wire '||w.code),wr('plug '||split_part(p.at,'|',1)),split_part(p.at,'|',2),CASE WHEN split_part(p.at,'|',2)='9' AND p.at LIKE 'FW-%' THEN wr('hole 9') END
 FROM public.wr_wires w CROSS JOIN LATERAL unnest(w.path) WITH ORDINALITY p(at,nth);
INSERT INTO public.wire_termination_specs(id,vehicle_id,circuit_id,endpoint_id) SELECT wr('hole of '||code),wr('car'),wr('wire '||code),wr('plug '||uncut) FROM public.wr_wires WHERE uncut IS NOT NULL;
INSERT INTO public.harness_segments(id,vehicle_id,vehicle_custom_circuit_id,net_id,from_termination_id,to_termination_id,gauge_awg,colour,build_state,design_status,source,method,observed_at,trust)
 SELECT wr('piece '||w.code||g),wr('car'),wr('wire '||w.code),wr('net '||coalesce(w.net,w.code)),wr('end '||w.code||g),wr('end '||w.code||g+1),w.awg,'red','uncut','decided','made-up car','contract',now(),'T3'
 FROM public.wr_wires w CROSS JOIN LATERAL generate_series(1,cardinality(w.path),2) g WHERE w.net IS DISTINCT FROM '-';
-- A private car with one wire, for its owner's eyes.
INSERT INTO public.harness_endpoints(id,design_id,code,node_kind) VALUES(wr('private plug 1'),wr('private design'),'P1','terminals'),(wr('private plug 2'),wr('private design'),'P2','terminals');
INSERT INTO public.vehicle_custom_circuits(id,overlay_id,circuit_code,circuit_name,design_status,build_state,wire_gauge_awg,from_endpoint_id,to_endpoint_id) VALUES(wr('private wire'),wr('private overlay'),'P','private','decided','uncut',20,wr('private plug 1'),wr('private plug 2'));

-- Before: the evaluator as it runs live. Its verdicts are kept to compare.
SELECT public.harness_model_fold(wr('car')) AS before \gset
CREATE TABLE public.wr_before AS SELECT k.rule_key,k.rule_version,k.segment_id,k.termination_id,k.circuit_id,k.component_requirement_id,k.result FROM public.harness_model_checks k JOIN public.harness_model_state s ON s.latest_evaluation_id=k.evaluation_id WHERE s.vehicle_id=wr('car');
DO $$ BEGIN IF (SELECT count(DISTINCT circuit_id) FROM public.wr_before WHERE circuit_id IS NOT NULL) <> (SELECT count(*) FROM public.wr_wires) THEN RAISE EXCEPTION 'The evaluator does not take the made-up wires'; END IF; END $$;

:guard
:body

-- After: the change of the rules alone makes every harness due again; one fold brings the verdicts.
DO $$ BEGIN IF (SELECT e.logic_key FROM public.harness_model_state s JOIN public.harness_model_evaluations e ON e.id=s.latest_evaluation_id WHERE s.vehicle_id=wr('car'))=public.harness_model_logic_key() THEN RAISE EXCEPTION 'New rules leave the harness as it was'; END IF; END $$;
SELECT public.harness_model_fold(wr('car')) AS after \gset
SELECT public.harness_model_fold(wr('plugs only')) AS bare \gset
CREATE VIEW public.wr_said AS
 SELECT c.circuit_code AS code,substr(k.rule_key,6) AS rule,k.result,k.note FROM public.harness_model_state s JOIN public.harness_model_checks k ON k.evaluation_id=s.latest_evaluation_id JOIN public.harness_model_rules r ON r.rule_key=k.rule_key AND r.version=k.rule_version
  JOIN public.vehicle_custom_circuits c ON c.id=k.circuit_id WHERE s.vehicle_id=wr('car') AND r.implementation='public.harness_wire_check(text,jsonb)'::regprocedure;
CREATE VIEW public.wr_line AS SELECT code,string_agg(rule||' '||CASE result WHEN 'pass' THEN 'right' WHEN 'hold' THEN 'OPEN ('||note||')' ELSE 'WRONG ('||note||')' END,', ' ORDER BY rule) AS says FROM public.wr_said GROUP BY code;
-- Every wire says what it was made for, in the words the page prints.
CREATE TABLE public.wr_expect(code text PRIMARY KEY, says text NOT NULL);
INSERT INTO public.wr_expect(code,says) VALUES
 ('BATTERY RETURN','both_ends right'),
 ('CHAIN','both_ends right, protection right'),
 ('CHAIN OUT','both_ends right, protection WRONG (PDM32 output 8 through RELAY, then RELAY-3 lets 12 A through; 18 AWG carries 9 A)'),
 ('COOLER','both_ends right, box_output right, pin_job right, protection right'),
 ('DOOR','both_ends right, crossing right'),
 ('EITHER 1','both_ends right, box_output right, pin_job right, protection right'),
 ('EITHER 2','both_ends right, box_output right, pin_job right, protection right'),
 ('EITHER OUT','both_ends right, protection WRONG (PDM32 output 23 through RELAY-4 lets 12 A through; 18 AWG carries 9 A)'),
 ('EMPTY PIN','both_ends right, pin_job WRONG (M130-A A4 is a contact the maker leaves empty)'),
 ('FORK 1','both_ends right, box_output right, pin_job right, protection right'),
 ('FORK 2','both_ends right, box_output right, pin_job right, protection right'),
 ('FUSE FEED','both_ends right, protection OPEN (fed from the battery side (BATTERY), and no fuse is recorded for it)'),
 ('FUSE LOAD','both_ends right, protection OPEN (fed from the battery side (FUSE-1), and no fuse is recorded for it)'),
 ('GOES NOWHERE','both_ends OPEN (where it goes is not recorded)'),
 ('IN ONE PIECE','both_ends right, crossing right'),
 ('JOINED 5V','both_ends right, pin_job WRONG (one net joins what must stay apart: M130-A A5 = SEN_5V0_A joined with M130-A A6 = BAT_NEG1)'),
 ('JOINED GROUND','both_ends right, pin_job WRONG (one net joins what must stay apart: M130-A A5 = SEN_5V0_A joined with M130-A A6 = BAT_NEG1)'),
 ('LAMP','both_ends right, box_output right, pin_job right, protection right'),
 ('LEAD 1','both_ends right, box_output right, pin_job right, protection right'),
 ('LEAD 2','both_ends right, box_output right, pin_job right, protection right'),
 ('LIMIT OVER BOX','both_ends right, box_output WRONG (PDM32 output 3: its limit of 25 A is over the 20 A it can give), pin_job right, protection WRONG (PDM32 output 3 lets 25 A through; 14 AWG carries 18 A)'),
 ('LOAD OVER LIMIT','both_ends right, box_output WRONG (PDM32 output 2: its load of 25 A is over the limit of 16 A), pin_job right, protection right'),
 ('NO DOOR SLEEVE','both_ends right, crossing OPEN (the way through is not recorded: RADIO to DOOR-LAMP, which the loom joins only through a hole or a sleeve)'),
 ('NO FUSE','both_ends right, protection OPEN (fed from the battery side (BATTERY), and no fuse is recorded for it)'),
 ('NO LIMIT','both_ends right, box_output OPEN (PDM32 output 14: no limit set), pin_job right, protection OPEN (fed from PDM32 output 14, and no limit is set there)'),
 ('NO SUCH PIN','both_ends right, pin_job WRONG (M130-A A99 is not a contact the maker lists)'),
 ('NO SWITCH','both_ends right, box_output OPEN (PDM32 output 5: what switches it is not recorded), pin_job right, protection right'),
 ('NO WAY','both_ends right, crossing OPEN (the way through is not recorded: LAMP (engine) to RADIO (cabin))'),
 ('NONE, AND WHY','both_ends right, protection right'),
 ('NOT LAID OUT','both_ends OPEN (it is not laid out in pieces yet, so what it hangs on cannot be followed), box_output right, pin_job right, protection right'),
 ('NOT LISTED','both_ends right, box_output right, pin_job right, protection right'),
 ('NOT LISTED, MORE','both_ends right, box_output right, pin_job right, protection OPEN (PDM32 output 13 lets 20 A through; 12 AWG has no rating on file, 14 AWG carries 18 A)'),
 ('NOT ON FILE','both_ends right, pin_job OPEN (the maker''s table of contacts is not on file for PDM99-A)'),
 ('NOT SETTLED','both_ends right, box_output OPEN (PDM32 output 4: limit 4 A for now, its load is not known), pin_job right, protection right'),
 ('ONE END','both_ends OPEN (no wire end recorded at RADIO)'),
 ('OTHER CONTACT','both_ends right, crossing WRONG (changes contact inside the plug: in at 7a and out at 8a (FW-CABIN, FW-ENGINE))'),
 ('OUTSIDE','both_ends right, crossing right'),
 ('OWN FUSE','both_ends right, crossing right, protection right'),
 ('PAIR 1','both_ends right, box_output OPEN (PDM32 output 17: no limit set), pin_job right, protection right'),
 ('PAIR 2','both_ends right, box_output OPEN (PDM32 output 17: no limit set), pin_job right, protection OPEN (fed from PDM32 output 17, and no limit is set there)'),
 ('PAIR OUT','both_ends right, box_output OPEN (PDM32 output 17: no limit set), pin_job right, protection OPEN (fed from PDM32 output 17, and no limit is set there)'),
 ('RELAY COIL','both_ends right'),
 ('RELAY FEED','both_ends right, box_output right, pin_job right, protection right'),
 ('RELAY OUT','both_ends right, protection WRONG (PDM32 output 8 through RELAY lets 12 A through; 18 AWG carries 9 A)'),
 ('SENSE','both_ends right, crossing right, pin_job right'),
 ('SHARED 1','both_ends OPEN (one contact is named for two nets, so which one is meant is not recorded: BLOCK (stud))'),
 ('SHARED 2','both_ends OPEN (one contact is named for two nets, so which one is meant is not recorded: BLOCK (stud))'),
 ('SHIELD','both_ends right, crossing right, pin_job right'),
 ('SUM 1','both_ends right, box_output right, pin_job right, protection right'),
 ('SUM 2','both_ends right, box_output right, pin_job right, protection right'),
 ('SUM OUT','both_ends right, box_output right, pin_job right, protection WRONG (PDM32 output 18 and PDM32 output 19 let 6 A through; 24 AWG carries 4 A)'),
 ('TODO','both_ends OPEN (contact not known at BATTERY (todo: which post)), protection OPEN (fed from the battery side (BATTERY), and no fuse is recorded for it)'),
 ('TOO THICK FOR THE HOLE','both_ends right, crossing WRONG (FW-CABIN takes 16-20 AWG, the wire is 12 AWG; FW-ENGINE takes 16-20 AWG, the wire is 12 AWG)'),
 ('TOO THIN','both_ends right, box_output right, pin_job right, protection WRONG (PDM32 output 7 lets 10 A through; 18 AWG carries 9 A)'),
 ('TURN 1','both_ends right, protection OPEN (fed from the battery side (BATTERY), and no fuse is recorded for it)'),
 ('TURN 2','both_ends right, box_output right, pin_job right, protection right'),
 ('TURN OUT','both_ends right, protection OPEN (fed from the battery side (BATTERY) through RELAY-2, and no fuse is recorded for it)'),
 ('TWO KINDS 6','both_ends right, box_output WRONG (outputs of two kinds joined in parallel, and the maker allows only one kind), pin_job right, protection right'),
 ('TWO KINDS 9','both_ends right, box_output WRONG (outputs of two kinds joined in parallel, and the maker allows only one kind), pin_job right, protection right'),
 ('WRONG JOB','both_ends right, crossing right, pin_job WRONG (named "Injector 1 driver", but it lands on M130-A A3 = IGN_LS1)'),
 ('ZERO','both_ends right, crossing right, pin_job right');
CREATE TABLE public.wr_right(code text, rule text, note text NOT NULL, PRIMARY KEY (code,rule));
INSERT INTO public.wr_right(code,rule,note) VALUES
 ('SENSE','both_ends','M130-A to SENSOR'),('SENSE','pin_job','M130-A A1 = AT1'),('SENSE','crossing','through FW-CABIN 5; through FW-ENGINE 5'),
 ('SHIELD','both_ends','a shield, tied to ground at one end; cut back at SENSOR'),
 ('COOLER','protection','PDM30 output 1 lets 10 A through; 18 AWG carries 11 A'),
 ('NOT LISTED','protection','PDM32 output 12 lets 15 A through; 12 AWG carries more than 14 AWG with its 18 A'),
 ('LAMP','protection','PDM32 output 1 lets 5 A through; 20 AWG carries 6 A'),
 ('LEAD 1','protection','PDM32 output 10 lets 10 A through; 16 AWG carries 12 A'),('LEAD 2','protection','PDM32 output 10 lets 10 A through; 16 AWG carries 12 A'),
 ('FORK 1','protection','PDM32 output 15 lets 12 A through; 16 AWG carries 12 A'),('FORK 2','protection','PDM32 output 15 lets 12 A through; 16 AWG carries 12 A'),
 ('PAIR 1','protection','PDM32 output 16 lets 3 A through; 20 AWG carries 6 A'),('TURN 2','protection','PDM32 output 20 lets 5 A through; 16 AWG carries 12 A'),
 ('CHAIN','protection','PDM32 output 8 through RELAY lets 12 A through; 16 AWG carries 12 A'),
 ('OWN FUSE','protection','ATO 10 A lets 10 A through; 16 AWG carries 12 A'),
 ('NONE, AND WHY','protection','none: the maker of the starter allows no fuse in this cable'),
 ('NOT SETTLED','protection','PDM32 output 4 lets 4 A through; 20 AWG carries 6 A'),
 ('RELAY FEED','box_output','PDM32 output 8, limit 12 A for 9 A, switched: key'),
 ('DOOR','crossing','through DOOR-PASS 3'),('OUTSIDE','crossing','outside the cab: run 9, frame rail'),('IN ONE PIECE','crossing','through FLOOR-PASS, uncut');
CREATE FUNCTION public.wr_as_expected(p_when text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d text;
BEGIN
 SELECT string_agg(coalesce(e.code,g.code)||': '||coalesce(g.says,'nothing'),E'\n') INTO d FROM public.wr_expect e FULL JOIN public.wr_line g USING (code) WHERE e.says IS DISTINCT FROM g.says;
 IF d IS NOT NULL THEN RAISE EXCEPTION '% a wire is told something else: %',p_when,d; END IF;
 SELECT string_agg(e.code||' '||e.rule||': '||coalesce(g.note,'nothing'),E'\n') INTO d FROM public.wr_right e LEFT JOIN public.wr_said g USING (code,rule) WHERE e.note IS DISTINCT FROM g.note;
 IF d IS NOT NULL THEN RAISE EXCEPTION '% a right wire says something else: %',p_when,d; END IF;
END $$;
SELECT public.wr_as_expected('After the first fold');

-- The rules on structure answer exactly as before, without words; every wire rule gives words; a harness of plugs without a wire is folded and gets no verdict on wires.
CREATE VIEW public.wr_now AS SELECT k.* FROM public.harness_model_checks k JOIN public.harness_model_state s ON s.latest_evaluation_id=k.evaluation_id WHERE s.vehicle_id=wr('car');
CREATE FUNCTION public.wr_structure_same() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF EXISTS ((SELECT rule_key,segment_id,termination_id,circuit_id,component_requirement_id,result FROM public.wr_before) EXCEPT ALL (SELECT rule_key,segment_id,termination_id,circuit_id,component_requirement_id,result FROM public.wr_now WHERE rule_key NOT LIKE 'wire\_%\_%' OR rule_key='wire_stock_key'))
  OR EXISTS ((SELECT rule_key,segment_id,termination_id,circuit_id,component_requirement_id,result FROM public.wr_now WHERE rule_key NOT IN ('wire_both_ends','wire_pin_job','wire_box_output','wire_protection','wire_crossing')) EXCEPT ALL (SELECT rule_key,segment_id,termination_id,circuit_id,component_requirement_id,result FROM public.wr_before))
 THEN RAISE EXCEPTION 'A rule on structure answers something else'; END IF;
END $$;
SELECT public.wr_structure_same();
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.wr_now k JOIN public.harness_model_rules r ON r.rule_key=k.rule_key AND r.version=k.rule_version WHERE (k.note IS NOT NULL) <> (r.implementation='public.harness_wire_check(text,jsonb)'::regprocedure)) THEN RAISE EXCEPTION 'A wire rule without words, or words from another rule'; END IF;
 IF (SELECT latest_evaluation_id FROM public.harness_model_state WHERE vehicle_id=wr('plugs only')) IS NULL OR (SELECT last_error_code FROM public.harness_model_state WHERE vehicle_id=wr('plugs only')) IS NOT NULL
  OR EXISTS (SELECT 1 FROM public.harness_model_checks k JOIN public.harness_model_state s ON s.latest_evaluation_id=k.evaluation_id WHERE s.vehicle_id=wr('plugs only') AND k.circuit_id IS NOT NULL) THEN RAISE EXCEPTION 'A harness of plugs alone is not folded as it should be'; END IF;
 IF (SELECT array_agg(awg||' '||amps_80c||' '||amps_100c ORDER BY awg) FROM public.harness_wire_ratings()) IS DISTINCT FROM ARRAY['2 150 120','4 120 100','6 90 75','14 22 18','16 15 12','18 11 9','20 8 6','22 6 5','24 4.5 4'] THEN RAISE EXCEPTION 'The maker''s table is read wrongly: %',(SELECT array_agg(awg||' '||amps_80c||' '||amps_100c ORDER BY awg) FROM public.harness_wire_ratings()); END IF;
END $$;

-- A visitor, a stranger who is signed in and the server read the same input, so the stored verdicts count for all three; and the page's reader tells them the same.
CREATE TABLE public.wr_read(who text PRIMARY KEY, hash text, page jsonb); GRANT SELECT, INSERT, DELETE ON public.wr_read TO anon, authenticated;
INSERT INTO public.wr_read SELECT 'server',md5(public.harness_model_inputs(wr('car'))::text),public.harness_wire_checks(wr('car'));
SET ROLE anon; INSERT INTO public.wr_read SELECT 'visitor',md5(public.harness_model_inputs(wr('car'))::text),public.harness_wire_checks(wr('car')); RESET ROLE;
SELECT set_config('test.auth_uid',wr('a stranger')::text,false); SET ROLE authenticated; INSERT INTO public.wr_read SELECT 'stranger',md5(public.harness_model_inputs(wr('car'))::text),public.harness_wire_checks(wr('car')); RESET ROLE; SELECT set_config('test.auth_uid','',false);
DO $$
DECLARE told jsonb:=(SELECT r.page FROM public.wr_read r WHERE r.who='visitor');
BEGIN
 IF (SELECT count(DISTINCT hash) FROM public.wr_read)<>1 OR (SELECT hash FROM public.wr_read WHERE who='visitor') IS DISTINCT FROM (SELECT e.input_hash FROM public.harness_model_state s JOIN public.harness_model_evaluations e ON e.id=s.latest_evaluation_id WHERE s.vehicle_id=wr('car'))
 THEN RAISE EXCEPTION 'Who reads changes the input, so a stored verdict would not count for everyone: %',(SELECT string_agg(who||' '||hash,', ') FROM public.wr_read); END IF;
 IF (SELECT count(DISTINCT page) FROM public.wr_read)<>1 OR told->>'state'<>'current' OR told->>'checked_at' IS NULL THEN RAISE EXCEPTION 'The page is told different things: %',(SELECT string_agg(who||' '||(page->>'state'),', ') FROM public.wr_read); END IF;
 IF (SELECT jsonb_agg(r->>'key') FROM jsonb_array_elements(told->'rules') r) IS DISTINCT FROM '["wire_both_ends","wire_pin_job","wire_box_output","wire_protection","wire_crossing"]'::jsonb THEN RAISE EXCEPTION 'The rules stand in another order: %',told->'rules'; END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(told->'rules') r WHERE coalesce(r->>'name','')='' OR coalesce(r->>'says','')='' OR coalesce(r->>'to_do','')='') THEN RAISE EXCEPTION 'A rule without its words'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(told->'wires'))<>(SELECT count(*) FROM public.wr_wires) OR told#>ARRAY['wires',wr('wire TOO THIN')::text,'wire_protection'] IS DISTINCT FROM '["fail","PDM32 output 7 lets 10 A through; 18 AWG carries 9 A"]'::jsonb THEN RAISE EXCEPTION 'The page misses a wire or its words'; END IF;
END $$;

-- What a visitor may not see stays shut: a car that turns private takes its verdicts along, its owner still reads them; a car never folded says so.
UPDATE public.vehicles SET is_public=false WHERE id=wr('car');
CREATE FUNCTION public.wr_page_says(p_car uuid, p_state text, p_wires boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE page jsonb:=public.harness_wire_checks(p_car);
BEGIN IF page->>'state' IS DISTINCT FROM p_state OR (page->'wires'<>'{}'::jsonb)<>p_wires OR (page->>'checked_at' IS NOT NULL)<>(p_state<>'none') THEN RAISE EXCEPTION '% is told % with % wires, checked %',current_user,page->>'state',(SELECT count(*) FROM jsonb_object_keys(page->'wires')),page->>'checked_at'; END IF; END $$;
GRANT EXECUTE ON FUNCTION public.wr_page_says(uuid,text,boolean) TO anon, authenticated;
SET ROLE anon; SELECT public.wr_page_says(wr('car'),'none',false), public.wr_page_says(wr('never folded'),'none',false), public.wr_page_says(wr('private car'),'none',false); RESET ROLE;
SELECT set_config('test.auth_uid',wr('a stranger')::text,false); SET ROLE authenticated; SELECT public.wr_page_says(wr('car'),'none',false); RESET ROLE;
SELECT set_config('test.auth_uid',wr('its owner')::text,false); SET ROLE authenticated;
DO $$ BEGIN IF public.harness_wire_checks(wr('car'))->'wires'='{}'::jsonb THEN RAISE EXCEPTION 'The owner no longer reads the verdicts on their own car'; END IF; END $$;
RESET ROLE; SELECT set_config('test.auth_uid','',false);
UPDATE public.vehicles SET is_public=true WHERE id=wr('car');
DO $$ BEGIN
 IF has_function_privilege('anon','public.harness_wire_facts(jsonb)','EXECUTE') OR has_function_privilege('authenticated','public.harness_wire_check(text,jsonb)','EXECUTE') OR has_function_privilege('anon','public.harness_contact_job(text)','EXECUTE')
  OR NOT has_function_privilege('anon','public.harness_wire_checks(uuid)','EXECUTE') OR NOT has_function_privilege('anon','public.harness_wire_ratings()','EXECUTE') THEN RAISE EXCEPTION 'The doors stand wrong'; END IF;
 IF has_table_privilege('anon','public.harness_model_checks','INSERT') OR has_table_privilege('authenticated','public.harness_model_checks','UPDATE') THEN RAISE EXCEPTION 'A visitor can write a verdict'; END IF;
END $$;

-- Whatever a rule reads marks the harness as changed; what no rule reads leaves it alone.
SELECT public.harness_model_fold(wr('car')) AS again \gset
CREATE PROCEDURE public.wr_try(p_what text, p_sql text, p_moves boolean, p_car text DEFAULT 'car') LANGUAGE plpgsql AS $$
DECLARE a bigint:=(SELECT source_epoch FROM public.harness_model_state WHERE vehicle_id=wr(p_car)); b bigint;
BEGIN
 EXECUTE p_sql; b:=(SELECT source_epoch FROM public.harness_model_state WHERE vehicle_id=wr(p_car));
 IF (b>a) IS DISTINCT FROM p_moves THEN RAISE EXCEPTION '% % the harness (% to %)',p_what,CASE WHEN p_moves THEN 'does not mark' ELSE 'marks' END,a,b; END IF;
END $$;
CALL public.wr_try('A point of the loom',$q$UPDATE public.harness_topology_nodes SET observed_at=now() WHERE id=wr('point REAR')$q$,true);
CALL public.wr_try('A new branch',$q$INSERT INTO public.vehicle_harness_landmarks(id,vehicle_id,from_node_id,to_node_id) VALUES(wr('branch new'),wr('car'),wr('point CAB'),wr('point FLOOR'))$q$,true);
CALL public.wr_try('A box',$q$UPDATE public.pdm_units SET unit_name='engine box' WHERE id=wr('box PDM32')$q$,true);
CALL public.wr_try('A new limit',$q$UPDATE public.pdm_channels SET max_current_setting_a=8 WHERE id=wr('output PDM321')$q$,true);
CALL public.wr_try('An output of another car',$q$UPDATE public.pdm_channels SET load_a=1 WHERE id=wr('no such output')$q$,false);
CALL public.wr_try('An output that moves to another car, on the car it leaves',$q$UPDATE public.pdm_channels SET pdm_unit_id=wr('box of the other') WHERE id=wr('output PDM3214')$q$,true);
CALL public.wr_try('That output coming back, on the car it leaves',$q$UPDATE public.pdm_channels SET pdm_unit_id=wr('box PDM32') WHERE id=wr('output PDM3214')$q$,true,'plugs only');
CALL public.wr_try('An output that moves to another car, on the car it goes to',$q$UPDATE public.pdm_channels SET pdm_unit_id=wr('box of the other') WHERE id=wr('output PDM3214')$q$,true,'plugs only');
CALL public.wr_try('That output coming back, on the car it goes to',$q$UPDATE public.pdm_channels SET pdm_unit_id=wr('box PDM32') WHERE id=wr('output PDM3214')$q$,true);
CALL public.wr_try('An output that goes',$q$DELETE FROM public.pdm_channels WHERE id=wr('output of the other')$q$,true,'plugs only');
CALL public.wr_try('A pin of a power box',$q$INSERT INTO public.device_pin_maps(device_family,device_model,connector_name,pin_number,pin_function) VALUES('pdm','PDM32','Connector_A','99','OUT21')$q$,true);
CALL public.wr_try('A pin that goes',$q$DELETE FROM public.device_pin_maps WHERE device_model='PDM32' AND pin_number='99'$q$,true);
CALL public.wr_try('A pin of a gauge',$q$UPDATE public.device_pin_maps SET pin_function='Speed' WHERE device_model='CLUSTER'$q$,false);
CALL public.wr_try('What a hole takes',$q$UPDATE public.connector_cavity_layouts SET wire_gauge_range='14-20 AWG' WHERE id=wr('hole 9')$q$,true);
CALL public.wr_try('The maker''s page',$q$UPDATE public.document_pages SET extracted_text=replace(extracted_text,'8      6      1.47','8      7      1.47') WHERE id='5b962e61-ab64-44d3-855c-bd77c05997e9'$q$,true);
CALL public.wr_try('The topics of that page',$q$UPDATE public.document_pages SET topics=ARRAY['wire'] WHERE id='5b962e61-ab64-44d3-855c-bd77c05997e9'$q$,false);
CALL public.wr_try('Another page',$q$UPDATE public.document_pages SET extracted_text='x' WHERE page_number=50$q$,false);
CALL public.wr_try('The run of a wire',$q$UPDATE public.vehicle_custom_circuits SET routing_description='run 1, firewall' WHERE id=wr('wire NO WAY')$q$,true);

-- Until it is folded the page says a newer check is on its way and still shows the last one; then the new limit and the new page count.
SET ROLE anon; SELECT public.wr_page_says(wr('car'),'pending',true); RESET ROLE;
SELECT public.harness_model_fold(wr('car')) AS moved \gset
SET ROLE anon; SELECT public.wr_page_says(wr('car'),'current',true); RESET ROLE;
DO $$ BEGIN
 IF (SELECT note FROM public.wr_said WHERE code='LAMP' AND rule='protection' AND result='fail') IS DISTINCT FROM 'PDM32 output 1 lets 8 A through; 20 AWG carries 7 A' THEN RAISE EXCEPTION 'A new limit or a new page does not count: %',(SELECT note FROM public.wr_said WHERE code='LAMP' AND rule='protection'); END IF;
END $$;
UPDATE public.pdm_channels SET max_current_setting_a=5 WHERE id=wr('output PDM321'); DELETE FROM public.vehicle_harness_landmarks WHERE id=wr('branch new');
UPDATE public.connector_cavity_layouts SET wire_gauge_range='16-20 AWG' WHERE id=wr('hole 9'); UPDATE public.vehicle_custom_circuits SET routing_description=NULL WHERE id=wr('wire NO WAY');
UPDATE public.document_pages SET extracted_text=replace(extracted_text,'8      7      1.47','8      6      1.47') WHERE id='5b962e61-ab64-44d3-855c-bd77c05997e9';
SELECT public.harness_model_fold(wr('car')) AS back \gset
SELECT public.wr_as_expected('Changed and changed back');
UPDATE public.harness_model_state SET last_error_code='XX000' WHERE vehicle_id=wr('car'); SET ROLE anon; SELECT public.wr_page_says(wr('car'),'error',true); RESET ROLE; UPDATE public.harness_model_state SET last_error_code=NULL WHERE vehicle_id=wr('car');

-- The follow-up (20261231213000): each fuse on the wire it protects, a stud bar cut into its feeds, the kind of cable, and numbers without a trailing zero.
\set guard_2 `sed -n '/^DO \$guard\$/,/^END \$guard\$;/p' supabase/migrations/20261231213000_harness_wire_fuses.sql`
\set body_2 `sed -n '/^BEGIN;$/,$p' supabase/migrations/20261231213000_harness_wire_fuses.sql`
\set undo_guard_2 `sed -n '/^DO \$guard\$/,/^END \$guard\$;/p' supabase/rollbacks/20261231213000_harness_wire_fuses_down.sql`
\set undo_2 `sed -n '/^BEGIN;$/,$p' supabase/rollbacks/20261231213000_harness_wire_fuses_down.sql`
CREATE TABLE IF NOT EXISTS public.agent_chat_change_targets(table_name text PRIMARY KEY, may_set text[] NOT NULL);
INSERT INTO public.agent_chat_change_targets(table_name,may_set) VALUES('vehicle_custom_circuits',ARRAY['notes','wire_type']),('harness_endpoints',ARRAY['name']);
CREATE TABLE public.wr_first AS SELECT code FROM public.wr_wires;
CREATE PROCEDURE public.wr_refused(p_what text, p_refused text) LANGUAGE plpgsql AS $$ BEGIN IF p_refused IS DISTINCT FROM 'true' THEN RAISE EXCEPTION '% was let through',p_what; END IF; END $$;
:guard_2
:body_2
SELECT public.harness_model_fold(wr('car')) AS second \gset
SELECT public.wr_as_expected('With the follow-up, on the wires from before');
-- A second time it finds another body and refuses, and the undo refuses one it was not written for.
\set ON_ERROR_STOP off
:guard_2
\set refused :ERROR
\set ON_ERROR_STOP on
CALL public.wr_refused('The follow-up on its own bodies',:'refused');

ALTER TABLE public.wr_wires ADD COLUMN kind text DEFAULT 'M22759/16';
INSERT INTO public.harness_endpoints(id,design_id,code,node_kind,endpoint_type,location_zone) SELECT wr('plug '||c),wr('design'),c,n,t,'engine' FROM (VALUES
  ('BAR','bus','fuse'),('POST','terminals','power_source'),('SPLICE-3','bus','splice'),('SPLICE-4','bus','splice'),('SPLICE-5','bus','splice'),('RELAY-5','terminals','relay'),('RELAY-6','terminals','relay'),('SPLICE-6','bus','splice'),('SPLICE-7','bus','splice'),('FUSE-2','terminals','fuse'),('ODD','terminals',NULL)) v(c,n,t);
INSERT INTO public.device_pin_maps(device_family,device_model,connector_name,pin_number,pin_function) VALUES('pdm','PDM32','Connector_A','25','OUT25');
INSERT INTO public.pdm_channels(id,pdm_unit_id,channel_number,load_a,max_current_setting_a,fuse_rating_amps,setting_status,trigger_logic) VALUES(wr('output PDM3225'),wr('box PDM32'),25,4,5,20,'set','key');
-- One stud bar with feeds that have a fuse and one cable that has none. Everything on it is one net, and each wire answers for the fuse it hangs behind.
INSERT INTO public.wr_wires(code,name,awg,path,fuse,fuse_a,net) VALUES
 ('BAR CABLE','Bar battery',2,'{BATTERY|+ 6,BAR|stud}',NULL,NULL,'bar'),
 ('BAR FEED','Blower feed',6,'{BAR|way 1,SPLICE-3|1}','MIDI 30',30,'bar'),
 ('BAR LOAD','Blower relay feed',6,'{SPLICE-3|2,RELAY-5|contact in}',NULL,NULL,'bar'),
 ('BAR THIN','Blower lamp',20,'{SPLICE-3|3,LAMP|U}',NULL,NULL,'bar'),
 ('BAR OUT','Blower motor',18,'{RELAY-5|contact out,MOTOR|U}',NULL,NULL,NULL),
 ('BAR OTHER','Radio feed 2',16,'{BAR|way 2,LAMP|V}','MIDI 10',10,'bar'),
 ('BAR TWO A','Pump feed a',16,'{BAR|way 3,SPLICE-4|1}','MIDI 5',5,'bar'),
 ('BAR TWO B','Pump feed b',16,'{BAR|way 4,SPLICE-4|2}','ATC 5',5,'bar'),
 ('BAR TWO OUT','Pump',18,'{SPLICE-4|3,MOTOR|V}',NULL,NULL,'bar'),
 ('BAR MIX A','Heater feed a',16,'{BAR|way 5,SPLICE-5|1}','MIDI 5',5,'bar'),
 ('BAR MIX B','Heater feed b',16,'{BAR|way 6,SPLICE-5|2}',NULL,NULL,'bar'),
 ('BAR MIX OUT','Heater',16,'{SPLICE-5|3,MOTOR|W}',NULL,NULL,'bar'),
 ('BAR POST','Second post',2,'{BAR|way 7,POST|stud}','MEGA 80',80,'bar'),
 ('BAR BEHIND POST','Clock feed 2',16,'{POST|stud,SPLICE-7|1}','ATC 10',10,'bar'),
 ('BAR FAR BEHIND','Clock 2',16,'{SPLICE-7|2,LAMP|W}',NULL,NULL,'bar'),
 ('POST UNNAMED','A lead on the battery, which post is not said',16,'{BATTERY|,MOTOR|AA}',NULL,NULL,NULL),
 ('BAR ODD','Feed to a plug of no kind',16,'{BAR|way 8,ODD|1}','ATC 10',10,'bar'),
 ('BAR ODD OUT','On from there',20,'{ODD|1,LAMP|X}',NULL,NULL,'bar'),
 ('BAR SAID SO','Said to hang on the bar',16,'{LAMP|Y,MOTOR|Y}',NULL,NULL,'bar'),
 ('POST RELAY','Horn relay feed',16,'{BAR|way 9,RELAY-6|contact in}','ATC 10',10,'bar'),
 ('POST RELAY OUT','Horn',20,'{RELAY-6|contact out,LAMP|Z}',NULL,NULL,NULL),
 ('BLOCK FEED','Feed of a fuse block, from somewhere else',16,'{MOTOR|Z,FUSE-2|feed stud}',NULL,NULL,NULL),
 ('MEET OUTPUT','Output that meets a fuse',16,'{PDM32-A|25,SPLICE-6|1}',NULL,NULL,'meet'),
 ('MEET FUSE','Fuse that meets an output',16,'{BATTERY|+ 12,SPLICE-6|2}','ATC 5',5,'meet'),
 ('MEET OUT','Fed by both',18,'{SPLICE-6|3,LAMP|EE}',NULL,NULL,'meet');
UPDATE public.wr_wires SET uncut='FLOOR-PASS' WHERE code IN ('BAR OTHER','BAR TWO OUT');
-- The maker's table is for Tefzel wire; any other cable is named and stays open.
INSERT INTO public.wr_wires(code,name,awg,path,fuse,fuse_a,net,kind) VALUES
 ('KIND CABLE','Winch battery 2',2,'{BATTERY|+ 7,MOTOR|X}','MEGA 200',200,NULL,'battery cable 600 V'),
 ('KIND TWISTED','Twisted lead',20,'{BATTERY|+ 8,LAMP|AA}','ATO 5',5,NULL,'M22759/16 twisted pair'),
 ('KIND SCREENED','Screened lead',20,'{BATTERY|+ 9,LAMP|BB}','ATO 7.5',7.5,NULL,'M27500-22TE2T14'),
 ('KIND NOT SAID','Old lead',16,'{BATTERY|+ 10,LAMP|CC}','ATO 5',5,NULL,NULL),
 ('KIND BLANK','Older lead',16,'{BATTERY|+ 11,LAMP|DD}','ATO 5',5,NULL,' ');
CREATE TABLE public.wr_second AS SELECT * FROM public.wr_wires WHERE code NOT IN (SELECT f.code FROM public.wr_first f);
INSERT INTO public.harness_nets(id,vehicle_id,net_code,source,method,observed_at,trust) SELECT DISTINCT wr('net '||coalesce(net,code)),wr('car'),coalesce(net,code),'made-up car','contract',now(),'T3' FROM public.wr_second;
INSERT INTO public.vehicle_custom_circuits(id,overlay_id,circuit_code,circuit_name,design_status,build_state,wire_type,wire_gauge_awg,wire_color,from_endpoint_id,to_endpoint_id,fuse_type,fuse_rating_amps)
 SELECT wr('wire '||code),wr('overlay'),code,name,'decided','uncut',kind,awg,'red',wr('plug '||split_part(path[1],'|',1)),wr('plug '||split_part(path[2],'|',1)),fuse,fuse_a FROM public.wr_second;
INSERT INTO public.wire_termination_specs(id,vehicle_id,circuit_id,endpoint_id,cavity)
 SELECT wr('end '||w.code||p.nth),wr('car'),wr('wire '||w.code),wr('plug '||split_part(p.at,'|',1)),split_part(p.at,'|',2) FROM public.wr_second w CROSS JOIN LATERAL unnest(w.path) WITH ORDINALITY p(at,nth);
INSERT INTO public.wire_termination_specs(id,vehicle_id,circuit_id,endpoint_id) SELECT wr('hole of '||code),wr('car'),wr('wire '||code),wr('plug '||uncut) FROM public.wr_second WHERE uncut IS NOT NULL;
INSERT INTO public.harness_segments(id,vehicle_id,vehicle_custom_circuit_id,net_id,from_termination_id,to_termination_id,gauge_awg,colour,build_state,design_status,source,method,observed_at,trust)
 SELECT wr('piece '||code||1),wr('car'),wr('wire '||code),wr('net '||coalesce(net,code)),wr('end '||code||1),wr('end '||code||2),awg,'red','uncut','decided','made-up car','contract',now(),'T3' FROM public.wr_second;
INSERT INTO public.wr_expect(code,says) VALUES
 ('BAR CABLE','both_ends right, protection OPEN (fed from the battery side (BAR, BATTERY), and no fuse is recorded for it)'),
 ('BAR FEED','both_ends right, protection right'),
 ('BAR LOAD','both_ends right, protection right'),
 ('BAR THIN','both_ends right, protection WRONG (MIDI 30 lets 30 A through; 20 AWG carries 6 A)'),
 ('BAR OUT','both_ends right, protection WRONG (MIDI 30 through RELAY-5 lets 30 A through; 18 AWG carries 9 A)'),
 ('BAR OTHER','both_ends right, crossing right, protection right'),
 ('BAR TWO A','both_ends right, protection right'),
 ('BAR TWO B','both_ends right, protection right'),
 ('BAR TWO OUT','both_ends right, crossing right, protection WRONG (ATC 5 and MIDI 5 let 10 A through; 18 AWG carries 9 A)'),
 ('BAR MIX A','both_ends right, protection right'),
 ('BAR MIX B','both_ends right, protection OPEN (fed from the battery side (BAR), and no fuse is recorded for it)'),
 ('BAR MIX OUT','both_ends right, protection OPEN (fed from the battery side (BAR), and no fuse is recorded for it)'),
 ('BAR POST','both_ends right, protection right'),
 ('BAR BEHIND POST','both_ends right, protection right'),
 ('BAR FAR BEHIND','both_ends right, protection right'),
 ('POST UNNAMED','both_ends OPEN (contact not known at BATTERY), protection OPEN (fed from the battery side (BATTERY), and no fuse is recorded for it)'),
 ('BAR ODD','both_ends right, protection right'),
 ('BAR ODD OUT','both_ends right, protection WRONG (ATC 10 lets 10 A through; 20 AWG carries 6 A)'),
 ('BAR SAID SO','both_ends right, protection OPEN (fed from the battery side (BAR, BATTERY), and no fuse is recorded for it)'),
 ('POST RELAY','both_ends right, protection right'),
 ('POST RELAY OUT','both_ends right, protection WRONG (ATC 10 through RELAY-6 lets 10 A through; 20 AWG carries 6 A)'),
 ('BLOCK FEED','both_ends right'),
 ('MEET OUTPUT','both_ends right, box_output right, pin_job right, protection right'),
 ('MEET FUSE','both_ends right, box_output right, pin_job right, protection right'),
 ('MEET OUT','both_ends right, box_output right, pin_job right, protection WRONG (ATC 5 and PDM32 output 25 let 10 A through; 18 AWG carries 9 A)'),
 ('KIND CABLE','both_ends right, protection OPEN (no rating on file for 2 AWG battery cable 600 V)'),
 ('KIND TWISTED','both_ends right, protection right'),
 ('KIND SCREENED','both_ends right, protection WRONG (ATO 7.5 lets 7.5 A through; 20 AWG carries 6 A)'),
 ('KIND NOT SAID','both_ends right, protection OPEN (no rating on file for 16 AWG wire of a kind not recorded)'),
 ('KIND BLANK','both_ends right, protection OPEN (no rating on file for 16 AWG wire of a kind not recorded)');
INSERT INTO public.wr_right(code,rule,note) VALUES
 ('BAR FEED','protection','MIDI 30 lets 30 A through; 6 AWG carries 75 A'),('BAR LOAD','protection','MIDI 30 lets 30 A through; 6 AWG carries 75 A'),('BAR POST','protection','MEGA 80 lets 80 A through; 2 AWG carries 120 A'),
 ('BAR FAR BEHIND','protection','ATC 10 lets 10 A through; 16 AWG carries 12 A'),('KIND TWISTED','protection','ATO 5 lets 5 A through; 20 AWG carries 6 A');
-- The same limit and load written with a trailing zero read the same.
UPDATE public.pdm_channels SET load_a=9.0,max_current_setting_a=12.0 WHERE id=wr('output PDM328'); UPDATE public.pdm_channels SET max_current_setting_a=4.0 WHERE id=wr('output PDM324');
UPDATE public.pdm_channels SET load_a=25.0,max_current_setting_a=16.0 WHERE id=wr('output PDM322'); UPDATE public.pdm_channels SET max_current_setting_a=25.0,fuse_rating_amps=20.0 WHERE id=wr('output PDM323');
SELECT public.harness_model_fold(wr('car')) AS third \gset
SELECT public.wr_as_expected('A stud bar and other kinds of cable');
SELECT set_config('test.auth_uid','',false); SET ROLE anon;
DO $$ BEGIN IF public.harness_wire_checks(wr('car'))#>ARRAY['wires',wr('wire BAR THIN')::text,'wire_protection'] IS DISTINCT FROM '["fail","MIDI 30 lets 30 A through; 20 AWG carries 6 A"]'::jsonb THEN RAISE EXCEPTION 'The page is told something else about a wire behind a fuse'; END IF; END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT array_agg(version ORDER BY version) FROM public.harness_model_rules WHERE rule_key='wire_protection' AND is_current) IS DISTINCT FROM ARRAY['2'] OR (SELECT superseded_at FROM public.harness_model_rules WHERE rule_key='wire_protection' AND version='1') IS NULL
  OR (SELECT count(*) FROM public.harness_model_rules WHERE is_current)<>21 THEN RAISE EXCEPTION 'The rule does not stand once, in its second version'; END IF;
 IF (SELECT may_set FROM public.agent_chat_change_targets WHERE table_name='vehicle_custom_circuits') IS DISTINCT FROM ARRAY['notes','wire_type','fuse_type','fuse_rating_amps'] OR (SELECT may_set FROM public.agent_chat_change_targets WHERE table_name='harness_endpoints') IS DISTINCT FROM ARRAY['name'] THEN RAISE EXCEPTION 'A chat may set something else than the two columns more'; END IF;
 IF has_function_privilege('anon','public.harness_wire_facts(jsonb)','EXECUTE') OR has_function_privilege('authenticated','public.harness_wire_check(text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'The follow-up opens a door'; END IF;
END $$;

-- What one read costs a visitor: no table is read again for every wire. (See test_harness_inputs_by_key.sql for the settings and why they show it.)
CREATE FUNCTION public.wr_rows(p_rel text) RETURNS bigint LANGUAGE sql VOLATILE AS $$
 SELECT pg_stat_get_xact_tuples_returned(c.oid)+pg_stat_get_xact_tuples_fetched(c.oid)+coalesce((SELECT sum(pg_stat_get_xact_tuples_fetched(i.indexrelid)) FROM pg_index i WHERE i.indrelid=c.oid),0)::bigint FROM pg_class c WHERE c.oid=('public.'||p_rel)::regclass
$$;
CREATE TABLE public.wr_tables AS SELECT n, 0::bigint AS a, 0::bigint AS b FROM unnest(ARRAY['vehicle_custom_circuits','wire_termination_specs','harness_segments','harness_endpoints','connector_cavity_layouts','harness_topology_nodes','vehicle_harness_landmarks','device_pin_maps','pdm_channels','pdm_units']) n;
GRANT SELECT, UPDATE ON public.wr_tables TO anon; GRANT EXECUTE ON FUNCTION public.wr_rows(text) TO anon;
ANALYZE public.vehicles; ANALYZE public.vehicle_wiring_overlays; ANALYZE public.vehicle_custom_circuits; ANALYZE public.wire_termination_specs; ANALYZE public.harness_segments; ANALYZE public.harness_designs; ANALYZE public.harness_endpoints; ANALYZE public.connector_cavity_layouts;
ANALYZE public.harness_topology_nodes; ANALYZE public.vehicle_harness_landmarks; ANALYZE public.device_pin_maps; ANALYZE public.pdm_channels; ANALYZE public.pdm_units; ANALYZE public.harness_nets;
SET enable_hashjoin=off; SET enable_mergejoin=off; SET enable_material=off; SET enable_memoize=off; SET random_page_cost=0; SET cpu_index_tuple_cost=0; SET ROLE anon;
DO $$
DECLARE r record;
BEGIN
 UPDATE public.wr_tables SET a=public.wr_rows(n); PERFORM public.harness_model_inputs(wr('car')); UPDATE public.wr_tables SET b=public.wr_rows(n);
 FOR r IN SELECT x.n, round((x.b-x.a)::numeric/greatest(1,c.reltuples::numeric),1) AS times FROM public.wr_tables x JOIN pg_class c ON c.oid=('public.'||x.n)::regclass LOOP
  IF r.times > 8 THEN RAISE EXCEPTION 'One visitor reads % % times over',r.n,r.times; END IF;
 END LOOP;
END $$;
RESET ROLE; RESET enable_hashjoin; RESET enable_mergejoin; RESET enable_material; RESET enable_memoize; RESET random_page_cost; RESET cpu_index_tuple_cost;

-- A change of any step of the rules makes every harness due again.
DO $$
DECLARE f regprocedure; d text; k text;
BEGIN
 FOREACH f IN ARRAY ARRAY['public.harness_wire_facts(jsonb)','public.harness_wire_check(text,jsonb)','public.harness_contact_job(text)','public.harness_wire_ratings()','public.harness_model_inputs(uuid)','public.harness_model_compute(jsonb)']::regprocedure[] LOOP
  d:=pg_get_functiondef(f); k:=public.harness_model_logic_key();
  EXECUTE replace(d,'AS $function$',E'AS $function$\n-- changed\n');
  IF public.harness_model_logic_key()=k THEN RAISE EXCEPTION 'A change of % leaves every harness as it was judged before',f; END IF;
  EXECUTE d;
 END LOOP;
END $$;

-- What is counted every day: the wires that go against a rule.
DO $$
DECLARE l bigint; o bigint; q text:=(SELECT count_sql FROM public.done_checks WHERE key='harness-wires-against-a-rule');
BEGIN
 EXECUTE q INTO l,o;
 IF l<>(SELECT count(*) FROM public.wr_expect WHERE says LIKE '%WRONG%') OR o<>(SELECT count(*) FROM public.wr_wires) THEN RAISE EXCEPTION 'The daily count says % of %',l,o; END IF;
END $$;

-- Taken back, the follow-up first: the bar is one net again, so a wire too thin for its fuse only stands open, and a battery cable is judged by a table that is not its own.
UPDATE public.pdm_channels SET load_a=9,max_current_setting_a=12 WHERE id=wr('output PDM328'); UPDATE public.pdm_channels SET max_current_setting_a=4 WHERE id=wr('output PDM324');
UPDATE public.pdm_channels SET load_a=25,max_current_setting_a=16 WHERE id=wr('output PDM322'); UPDATE public.pdm_channels SET max_current_setting_a=25,fuse_rating_amps=20 WHERE id=wr('output PDM323');
:undo_guard_2
:undo_2
SELECT public.harness_model_fold(wr('car')) AS stepped_back \gset
DO $$
DECLARE d text;
BEGIN
 SELECT string_agg(coalesce(e.code,g.code)||': '||coalesce(g.says,'nothing'),E'\n') INTO d FROM (SELECT * FROM public.wr_expect WHERE code IN (SELECT code FROM public.wr_first)) e FULL JOIN (SELECT * FROM public.wr_line WHERE code IN (SELECT code FROM public.wr_first)) g USING (code) WHERE e.says IS DISTINCT FROM g.says;
 IF d IS NOT NULL THEN RAISE EXCEPTION 'Taken back, a wire from before is told something else: %',d; END IF;
 IF (SELECT says FROM public.wr_line WHERE code='BAR THIN') IS DISTINCT FROM 'both_ends right, protection OPEN (fed from the battery side (BAR, BATTERY), and no fuse is recorded for it)' OR (SELECT says FROM public.wr_line WHERE code='KIND CABLE') NOT LIKE '%WRONG (MEGA 200 lets 200 A through; 2 AWG carries 120 A)'
  THEN RAISE EXCEPTION 'Taken back, the bar is not one net again: %',(SELECT string_agg(says,' / ') FROM public.wr_line WHERE code IN ('BAR THIN','KIND CABLE')); END IF;
 IF (SELECT version FROM public.harness_model_rules WHERE rule_key='wire_protection' AND is_current) IS DISTINCT FROM '1-again' OR (SELECT may_set FROM public.agent_chat_change_targets WHERE table_name='vehicle_custom_circuits') IS DISTINCT FROM ARRAY['notes','wire_type'] THEN RAISE EXCEPTION 'The undo of the follow-up leaves something behind'; END IF;
END $$;
\set ON_ERROR_STOP off
:undo_guard_2
\set refused :ERROR
\set ON_ERROR_STOP on
CALL public.wr_refused('The undo of the follow-up on bodies it was not written for',:'refused');
-- Its wires are retired from the car, so that the rules on structure can be held against the first fold.
UPDATE public.harness_segments SET is_superseded=true WHERE vehicle_custom_circuit_id IN (SELECT wr('wire '||code) FROM public.wr_second); UPDATE public.wire_termination_specs SET is_superseded=true WHERE circuit_id IN (SELECT wr('wire '||code) FROM public.wr_second);
UPDATE public.vehicle_custom_circuits SET is_superseded=true WHERE id IN (SELECT wr('wire '||code) FROM public.wr_second); UPDATE public.harness_nets SET is_superseded=true WHERE id IN (SELECT wr('net '||coalesce(net,code)) FROM public.wr_second);
UPDATE public.harness_endpoints SET is_superseded=true WHERE id IN (SELECT wr('plug '||c) FROM unnest(ARRAY['BAR','POST','SPLICE-3','SPLICE-4','SPLICE-5','RELAY-5','RELAY-6','SPLICE-6','SPLICE-7','FUSE-2','ODD']) c);

-- Undone: the rules step back, the evaluator answers as before, and nothing of it is left on the tables it read.
:undo
SELECT public.harness_model_fold(wr('car')) AS undone \gset
SELECT public.wr_structure_same();
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.wr_now WHERE note IS NOT NULL) OR to_regprocedure('public.harness_wire_checks(uuid)') IS NOT NULL OR to_regprocedure('public.harness_wire_facts(jsonb)') IS NOT NULL
  OR EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid IN ('public.pdm_channels'::regclass,'public.device_pin_maps'::regclass,'public.document_pages'::regclass,'public.harness_topology_nodes'::regclass) AND tgname LIKE 'harness_model_%_changed')
  OR (SELECT count(*) FROM public.harness_model_rules WHERE is_current)<>16 THEN RAISE EXCEPTION 'The undo leaves something behind'; END IF;
END $$;
:guard
SELECT 'test_harness_wire_checks: PASS' AS result;
