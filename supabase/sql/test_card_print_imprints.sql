-- Two physical issues for the same card, a digital face and a withdrawn receipt.
-- Only run in an empty local CI contract database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty disposable PostgreSQL 17 database';
  END IF;
END $$;
BEGIN;
DO $$ BEGIN
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE TABLE public.card_frames(key text PRIMARY KEY);
INSERT INTO public.card_frames SELECT unnest(ARRAY['house','creature','battle','stages','tech','arcane','other']);
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,is_public bool,deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.vehicles(id),listing_kind text);
GRANT SELECT ON public.vehicles TO anon, authenticated,service_role;
CREATE TABLE public.card_frame_zones(frame_key text,zone_key text,ord smallint,school_element text,conversion text,
  reader text,reasoning text,run_id text,PRIMARY KEY(frame_key,zone_key));
CREATE TABLE public.card_frame_layers(frame_key text,layer_key text,ord smallint,zone_key text,material text,
  x_mm numeric,y_mm numeric,w_mm numeric,h_mm numeric,driven_by text,reasoning text,run_id text,
  PRIMARY KEY(frame_key,layer_key),FOREIGN KEY(frame_key,zone_key) REFERENCES public.card_frame_zones(frame_key,zone_key));
CREATE TABLE public.card_zone_doctrine(zone_key text PRIMARY KEY,purpose_class text,purpose text,shape text,label_role text,
  value_role text,palette_key text,capacity_lines smallint,capacity_figures smallint,overflow text,absence text,
  density_rank smallint,tap text,rule text,run_id text);
CREATE TABLE public.card_zone_datums(zone_key text REFERENCES public.card_zone_doctrine(zone_key),
  datum_key text UNIQUE,run_id text,PRIMARY KEY(zone_key,datum_key));
CREATE FUNCTION pg_temp.check_it(ok boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'Failed: %',label; END IF; RAISE NOTICE 'PASS %',label; END $$;
CREATE FUNCTION pg_temp.k(n int) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
INSERT INTO public.vehicles VALUES (pg_temp.k(1),true,NULL,NULL,NULL),(pg_temp.k(2),true,NULL,NULL,NULL);
COMMIT;
\ir ../migrations/20261205023812_card_print_imprints.sql
BEGIN;

SELECT pg_temp.check_it(count(*)=1,'imprint fits the common bottom margin of the physical frame')
FROM public.card_frame_layers WHERE zone_key='imprint' AND frame_key='*' AND y_mm+h_mm=88 AND x_mm+w_mm=63;
SELECT pg_temp.check_it(count(*)=2,'design credit and copy record each have a registered owner')
FROM public.card_zone_datums WHERE zone_key='imprint';
SET LOCAL ROLE anon;
SELECT pg_temp.check_it(count(*)=6 AND min(publication_year)=2026 AND max(rights_holder)='NUKE LTD','six released frames have design credits')
FROM public.card_design_imprints;
SELECT pg_temp.check_it(count(*)=0,'an unregistered design has no issuer mark') FROM public.card_print_credit('unknown','house',pg_temp.k(1));
SELECT pg_temp.check_it(count(*)=0,'an unregistered frame has no issuer mark') FROM public.card_print_credit('nuke-frame-2026-v1','other',pg_temp.k(1));
SELECT pg_temp.check_it(copy_id IS NULL AND first_edition IS NULL AND serial_no IS NULL,'digital frame has only its design credit')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1));
RESET ROLE;
SELECT pg_temp.check_it(NOT has_table_privilege('anon','private.card_print_copies','INSERT')
  AND NOT has_table_privilege('authenticated','private.card_print_copies','INSERT'),'only the issuer can register a physical copy');
SELECT pg_temp.check_it(NOT has_column_privilege('service_role','private.card_print_runs','run_size','UPDATE')
  AND NOT has_table_privilege('service_role','private.card_print_copies','DELETE'),'issuer cannot rewrite size or erase issues');
SET LOCAL ROLE service_role;
INSERT INTO private.card_print_editions(id,design_key,frame_key,set_code,edition_code,edition_name,first_edition,released_on,edition_source_url)
VALUES (pg_temp.k(11),'nuke-frame-2026-v1','house','road','E1','First printing',true,current_date-10,'https://example.org/edition-1'),
       (pg_temp.k(12),'nuke-frame-2026-v1','house','road','E2','Second printing',false,current_date-2,'https://example.org/edition-2');
INSERT INTO private.card_print_runs(id,edition_id,vehicle_id,run_code,run_size,printed_on,artwork_sha256,artwork_url,run_source_url)
VALUES (pg_temp.k(21),pg_temp.k(11),pg_temp.k(1),'R1',5,current_date-9,repeat('a',64),'https://example.org/face-1.png','https://example.org/run-1'),
       (pg_temp.k(22),pg_temp.k(12),pg_temp.k(1),'R2',NULL,current_date-1,repeat('b',64),'https://example.org/face-2.png','https://example.org/run-2');
INSERT INTO private.card_print_copies(id,run_id,serial_no,issued_on,issue_source_url)
VALUES (pg_temp.k(31),pg_temp.k(21),3,current_date-4,'https://example.org/issue-3'),
       (pg_temp.k(32),pg_temp.k(22),1,current_date,'https://example.org/issue-1');
DO $$ BEGIN
  BEGIN INSERT INTO private.card_print_copies(run_id,serial_no,issued_on,issue_source_url)
    VALUES (pg_temp.k(21),6,current_date,'https://example.org/outside'); RAISE EXCEPTION 'out-of-range admitted';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS serial upper bound'; END;
  BEGIN INSERT INTO private.card_print_copies(run_id,serial_no,issued_on,issue_source_url)
    VALUES (pg_temp.k(21),4,current_date-30,'https://example.org/before'); RAISE EXCEPTION 'backdated copy admitted';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS physical issuance date'; END;
  BEGIN INSERT INTO private.card_print_copies(run_id,serial_no,issued_on,issue_source_url)
    VALUES (pg_temp.k(21),3,current_date,'https://example.org/duplicate'); RAISE EXCEPTION 'duplicate serial admitted';
  EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS concurrent-safe duplicate serial'; END;
END $$;
RESET ROLE;
SET LOCAL ROLE anon;
SELECT pg_temp.check_it(first_edition AND serial_no=3 AND run_size=5 AND set_code='road'
  AND edition_source_url <> run_source_url AND issue_source_url='https://example.org/issue-3'
  AND artwork_sha256=repeat('a',64) AND artwork_url='https://example.org/face-1.png','numbered first edition links release, run, artwork and dated copy')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1),pg_temp.k(31));
SELECT pg_temp.check_it(NOT first_edition AND serial_no=1 AND run_size IS NULL,'serial one on second issue with unpublished run size')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1),pg_temp.k(32));
SELECT pg_temp.check_it(copy_id IS NULL,'same car and face without a copy ID gets no mark')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1));
SELECT pg_temp.check_it(copy_id IS NULL,'another frame cannot borrow the issue')
FROM public.card_print_credit('nuke-frame-2026-v1','battle',pg_temp.k(1),pg_temp.k(31));
SELECT pg_temp.check_it(copy_id IS NULL,'another vehicle cannot borrow the issue')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(2),pg_temp.k(31));
RESET ROLE;
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.k(1);
SET LOCAL ROLE authenticated;
SELECT pg_temp.check_it(copy_id IS NULL,'private vehicle withholds physical issue')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1),pg_temp.k(31));
RESET ROLE;
UPDATE public.vehicles SET is_public=true,merged_into_vehicle_id=pg_temp.k(2) WHERE id=pg_temp.k(1);
SELECT pg_temp.check_it(copy_id IS NULL,'merged vehicle withholds physical issue even for a privileged reader')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1),pg_temp.k(31));
UPDATE public.vehicles SET merged_into_vehicle_id=NULL WHERE id=pg_temp.k(1);
SET LOCAL ROLE service_role;
UPDATE private.card_print_editions SET withdrawn_at=now() WHERE id=pg_temp.k(11);
RESET ROLE;
SET LOCAL ROLE anon;
SELECT pg_temp.check_it(copy_id IS NULL AND edition_source_url IS NULL,'withdrawn release withholds its serial and sources')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1),pg_temp.k(31));
SELECT pg_temp.check_it(serial_no=1,'withdrawing one release preserves the other')
FROM public.card_print_credit('nuke-frame-2026-v1','house',pg_temp.k(1),pg_temp.k(32));
ROLLBACK;
