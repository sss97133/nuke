-- Only scripts/ci/run-db-contracts.sh test_org_image_eligibility.sql (empty disposable PG17).
-- Reuse the current profile, identity, parent-scope and linker fixtures. No client or network.
\set ON_ERROR_STOP on
\ir test_profile_deleted_redirect.sql
SET plpgsql.check_asserts = on;
SELECT public.t_claims('none');
-- Narrow the shared fixture default to the deployed role shape before taking the ACL snapshot.
REVOKE EXECUTE ON FUNCTION public.get_vehicle_profile_data(uuid) FROM PUBLIC;

-- Complete the fixture's image surface with the canonical gallery predicate and the
-- tied-link migration's policy/reader edits. Never take a function from a remote DB.
CREATE TYPE public.vision_gate_status AS ENUM ('pending','approved','rejected_personal','rejected_misattributed','review_needed');
ALTER TABLE public.vehicle_images ALTER COLUMN vision_gate_status TYPE public.vision_gate_status
  USING vision_gate_status::public.vision_gate_status;
ALTER TABLE public.auction_events_canonical ADD vehicle_id uuid, ADD source text, ADD source_url text;
CREATE SCHEMA private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
CREATE TABLE public.photo_extracted_fields(
 image_id uuid NOT NULL REFERENCES public.vehicle_images(id), field_name text, value text, user_id uuid);
ALTER TABLE public.photo_extracted_fields ENABLE ROW LEVEL SECURITY;
CREATE POLICY photo_extracted_fields_owner_read ON public.photo_extracted_fields FOR SELECT USING (user_id=auth.uid());
GRANT SELECT ON public.photo_extracted_fields TO authenticated,anon;
\set helpers `sed -n '165,178p' supabase/sql/test_gallery_plate_privacy_rule.sql`
:helpers
\set viewer `sed -n '69s/^.*CREATE/CREATE/;87s/;[$]ddl2[$];/;/;69,87p' supabase/migrations/20261125095500_viewer_tie_plpgsql.sql`
:viewer
\set pending `sed -n '2369,2389p' supabase/migrations/20261028121000_canonical_listing_readers.sql`
:pending
\set gallery `sed -n '44,147p' supabase/migrations/20261125135000_gallery_plate_privacy_rule.sql`
:gallery

-- Exercise image policies through actual public, private and anon-only parent RLS.
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING (false);
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT USING (false);
\set parent_policies `sed -n '72,78p' supabase/migrations/20261125225000_vehicles_policy_deleted_gate.sql`
:parent_policies
\set anon_parent `sed -n '/CREATE POLICY vehicles_anon_public_only/p' supabase/migrations/20261125174100_vehicles_anon_public_only.sql`
:anon_parent
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.vehicle_images, public.organization_contributors, public.auction_events_canonical TO authenticated;
GRANT SELECT (organization_id,vehicle_id,linked_by_user_id) ON public.organization_vehicles TO authenticated;
GRANT SELECT (id,user_id,vehicle_id,is_sensitive,is_superseded,vision_gate_status) ON public.vehicle_images TO anon;
GRANT SELECT (id,is_public,user_id,uploaded_by,owner_id) ON public.vehicles TO authenticated,anon;
\set policies `sed -n '125,132p' supabase/sql/test_org_link_reads_tied_linker.sql`
:policies
CREATE POLICY "Organization members can view org vehicle images" ON public.vehicle_images FOR SELECT TO authenticated USING(false);
\set tied `sed -n '/^ALTER POLICY "Organization members can view org vehicle images"/,/;$/p' supabase/migrations/20261126034500_org_link_reads_tied_linker.sql`
:tied
\ir ../migrations/20261021030500_vehicle_card_images_gate_for_everyone.sql
\set evidence `sed -n '254,263p' supabase/migrations/20261019220000_job_evidence_attach.sql`
:evidence
REVOKE EXECUTE ON FUNCTION public.work_order_evidence_image_visible(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.work_order_evidence_image_visible(uuid,uuid) TO service_role;
\set readers `sed -n '/^DO [$]readers[$]/,/^$readers$;/p' supabase/migrations/20261126034500_org_link_reads_tied_linker.sql`
:readers
\set registry `sed -n '280,301p' supabase/sql/test_org_link_reads_tied_linker.sql`
:registry
\ir ../migrations/20261203184500_private_row_policy_copy_hash_live_guard.sql
INSERT INTO public.private_row_policy_copies (relation,reader,policy_filter,owner_lane,note,recorded_hash)
SELECT 'vehicle_images',name,f,'fixture','before',h.policy_hash FROM (VALUES
 ('p.policyname = ''Organization members can view org vehicle images''',ARRAY['work_order_evidence_image_visible(uuid,uuid)',
  'vehicle_card_images(uuid[])','get_vehicle_profile_data(uuid)','caller_manages_tied_org_link(uuid)','user_associated_vehicle_ids(uuid)']),
 ('p.cmd IN (''SELECT'', ''ALL'')',ARRAY['get_image_deep_analysis(uuid)','intake_live_state(integer,integer)',
  'listing_work_plan_read(uuid)','vehicle_image_cover_class(uuid)','vehicle_image_scan_metadata(uuid)',
  'vehicle_deep_reading_feed(uuid, timestamp with time zone, integer, uuid)'])
) g(f,names),unnest(names) name, public.private_row_policy_hash('vehicle_images',f) h;

-- All synthetic rows are local. Parent reads apply the real policies, types and
-- stamped link gate. Build independent fixture children without modifying earlier cases.
CREATE FUNCTION pg_temp.key(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE n WHEN 1 THEN '11111111-1111-4111-8111-111111111111'::uuid
   WHEN 2 THEN '22222222-2222-4222-8222-222222222222'::uuid
   WHEN 3 THEN '33333333-3333-4333-8333-333333333333'::uuid
   ELSE md5('org fixture '||n)::uuid END
$$;
CREATE TEMP VIEW viewers(label,uid) AS VALUES
 ('anon',null::uuid),('owner','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'::uuid),
 ('delegate','dddddddd-dddd-4ddd-8ddd-dddddddddddd'::uuid),('member',pg_temp.key(10)),
 ('manager',pg_temp.key(11)),('inactive',pg_temp.key(12)),('other',pg_temp.key(13)),
 ('uploader',pg_temp.key(14)),('overlap',pg_temp.key(15)),('self_grant',pg_temp.key(16)),
 ('verified',pg_temp.key(17)),('admin',pg_temp.key(18)),('vehicle_uploader',pg_temp.key(19));

-- Required because the parent of an inheritance fixture and its child must
-- agree on every column. The existing profile fixture supplies the row types.
CREATE FUNCTION pg_temp.fixture(parent regclass, rows_sql text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE child text := 'sample_'||parent::text;
BEGIN
  EXECUTE format('CREATE TABLE %I AS SELECT (jsonb_populate_record(null::%s,to_jsonb(x))).* FROM (%s) x',
      child,parent,rows_sql);
  EXECUTE format('ALTER TABLE %I ALTER COLUMN id SET NOT NULL',child);
  EXECUTE format('ALTER TABLE %I INHERIT %s',child,parent);
END $$;
-- The fourth car retains the public flag after deletion. Its independent uploader is not a member.
SELECT pg_temp.fixture('vehicles',$rows$
 SELECT pg_temp.key(4) id,true is_public,now() deleted_at, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'::uuid owner_id,
   pg_temp.key(19) uploaded_by
$rows$);
SELECT pg_temp.fixture('organization_vehicles',$rows$
 SELECT pg_temp.key(30+n) id,pg_temp.key(20) organization_id,pg_temp.key(n) vehicle_id,'owner' relationship_type,
   'active' status, CASE n WHEN 1 THEN NULL WHEN 3 THEN pg_temp.key(13)
   ELSE 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'::uuid END linked_by_user_id
 FROM generate_series(1,4) n
$rows$);
SELECT pg_temp.fixture('organization_contributors',$rows$
 SELECT uid id,pg_temp.key(20) organization_id,uid user_id,
   CASE WHEN label IN ('member','uploader') THEN 'photographer' ELSE 'manager' END role,
   CASE WHEN label='inactive' THEN 'pending' ELSE 'active' END status
 FROM viewers WHERE label NOT IN ('anon','other','vehicle_uploader')
$rows$);
SELECT pg_temp.fixture('vehicle_user_permissions',$rows$
 SELECT uid id,uid user_id,pg_temp.key(2) vehicle_id,'mechanic' role,true is_active,
   CASE WHEN label='self_grant' THEN uid ELSE 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'::uuid END granted_by
 FROM viewers WHERE label IN ('overlap','self_grant')
$rows$);
SELECT pg_temp.fixture('ownership_verifications',$rows$
 SELECT pg_temp.key(17) id,pg_temp.key(17) user_id,pg_temp.key(2) vehicle_id,'approved' status
$rows$);
SELECT pg_temp.fixture('admin_users',$rows$
 SELECT pg_temp.key(18) id,pg_temp.key(18) user_id,true is_active
$rows$);
CREATE TEMP VIEW examples(n, token, gate) AS VALUES
 (1,'sensitive','approved'), (2,'pending','pending'), (3,'mismatch','approved'),
 (4,'unrelated','approved'), (5,'document','approved'), (6,'duplicate','approved'),
 (7,'personal','rejected_personal'), (8,'superseded','approved'), (9,'review','review_needed'),
 (10,'rejected','rejected_misattributed'), (11,'ordinary','approved'), (12,'legacy',NULL),
 (13,'listing','pending'), (14,'unverified','pending'), (15,'private_pending','pending');
SELECT pg_temp.fixture('vehicle_images',$rows$
 SELECT pg_temp.key(car*100+n) id, pg_temp.key(car) vehicle_id,
   CASE WHEN n<13 THEN pg_temp.key(14) END user_id,
   CASE WHEN n>=13 THEN 'https://fixture.invalid/' ELSE '' END || token image_url,
   n IN (1,15) is_sensitive, n=8 is_superseded, gate vision_gate_status,
   CASE WHEN n IN (3,4) THEN token END image_vehicle_match_status,
   n=5 is_document, n=6 is_duplicate, n=1 is_primary, '2020-01-01'::date+n created_at,
   n>=13 is_external,n>=13 is_approved,'approved' approval_status,
   CASE WHEN n<>14 THEN 'approved' END verification_status,'none' redaction_level
 FROM examples CROSS JOIN generate_series(1,4) car
$rows$);

CREATE TEMP TABLE results(phase text,label text,car int,parent_seen boolean,rows_seen int[],card text,profile jsonb,work int[],
 PRIMARY KEY(phase,label,car));
CREATE FUNCTION pg_temp.measure(p text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE a record; n int; v uuid; ids uuid[]; img_ids uuid[]; cover text; body jsonb; parent_visible boolean; work_ids int[];
BEGIN
 FOR a IN SELECT * FROM viewers LOOP
  PERFORM public.t_claims(coalesce(a.uid::text,''));
  FOR n IN 1..4 LOOP
   v := pg_temp.key(n);
   SELECT array_agg(pg_temp.key(n*100+i) ORDER BY i) INTO ids FROM generate_series(1,15) i;
   IF a.uid IS NULL THEN SET LOCAL ROLE anon; ELSE SET LOCAL ROLE authenticated; END IF;
   SELECT EXISTS (SELECT FROM public.vehicles WHERE id=v) INTO parent_visible;
   SELECT array_agg(id) INTO img_ids FROM public.vehicle_images WHERE vehicle_id=v;
   SELECT image_url INTO cover FROM public.vehicle_card_images(ARRAY[v]);
   SELECT public.get_vehicle_profile_data(v)::jsonb INTO body;
   RESET ROLE;
   -- The work helper is internal. Keep the synthetic caller context of the work readers.
   SET LOCAL ROLE service_role;
   SELECT array_agg(i ORDER BY i) INTO work_ids FROM generate_series(1,15) i
     WHERE public.work_order_evidence_image_visible(ids[i],a.uid);
   RESET ROLE;
   INSERT INTO results SELECT p,a.label,n,parent_visible,ARRAY(SELECT i FROM generate_series(1,15) i WHERE ids[i]=ANY(img_ids)),
     cover,body,coalesce(work_ids,'{}');
  END LOOP;
 END LOOP;
 PERFORM public.t_claims('none');
END $$;

-- Capture ACLs and security attributes independently of the definition hashes.
CREATE TEMP VIEW security_surface AS
 SELECT 'function' kind,oid,proowner,proacl,prosecdef,proconfig FROM pg_proc
 WHERE pronamespace='public'::regnamespace
 UNION ALL SELECT 'relation',oid,relowner,relacl,relrowsecurity,NULL FROM pg_class
 WHERE relnamespace='public'::regnamespace AND relkind IN ('r','v');
CREATE TEMP TABLE acl_before AS TABLE security_surface;
CREATE TEMP VIEW images AS
 SELECT r.*, ARRAY(SELECT e.n FROM jsonb_array_elements(r.profile->'images') x
   JOIN examples e ON x->>'id'=pg_temp.key(r.car*100+e.n)::text ORDER BY e.n) shown
 FROM results r;
SELECT pg_temp.measure('prior');
BEGIN; SELECT pg_temp.pd_capture('pre_org'); COMMIT;
DO $$ BEGIN
 ASSERT EXISTS (SELECT FROM images WHERE phase='prior' AND label='manager' AND car=2
   AND 1=ANY(rows_seen) AND 1=ANY(work) AND 1=ANY(shown) AND card='sensitive'),
   'precondition: trusted manager, approved sensitive primary on all four paths';
 ASSERT EXISTS (SELECT FROM images WHERE phase='prior' AND label='member' AND car=1 AND 1=ANY(shown)),
   'precondition: explicit org branch on a public parent';
 ASSERT EXISTS (SELECT FROM images WHERE phase='prior' AND label='manager' AND car=4
   AND parent_seen AND 2=ANY(rows_seen) AND 5=ANY(rows_seen) AND 6=ANY(rows_seen)),
   'precondition: trusted manager can privately read the deleted public-flagged parent';
 ASSERT EXISTS (SELECT FROM images WHERE phase='prior' AND label='other' AND car=4
   AND NOT parent_seen AND rows_seen='{}' AND card='pending' AND 2=ANY(work)),
   'precondition: parent RLS hides the deleted car but the old definers check only its flag';
END $$;
\ir ../migrations/20261213071000_org_image_eligibility.sql
CREATE TEMP TABLE first_copies AS TABLE public.private_row_policy_copies;
\ir ../migrations/20261213071000_org_image_eligibility.sql
SELECT pg_temp.measure('new');
BEGIN; SELECT pg_temp.pd_capture('post_org'); COMMIT;

-- The manager is vehicle_viewer_tied by organization alone. Caller RLS hides the keyed
-- reading from that manager. Also cover a short value and a synthetic external listing.
BEGIN;
CREATE TABLE fixture_plate AS
 SELECT pg_temp.key(n) image_id,'license_plate'::text field_name,val AS value, pg_temp.key(14) user_id
 FROM (VALUES (211,'TE-ST'),(212,'T-12'),(213,'TEST'),(111,'TEST')) f(n,val);
-- PostgreSQL does not inherit foreign keys. Validate the synthetic rows against
-- their actual image child as well as declaring the parent-to-parent reference.
ALTER TABLE sample_vehicle_images ADD PRIMARY KEY (id);
ALTER TABLE fixture_plate ALTER COLUMN image_id SET NOT NULL,
 ADD FOREIGN KEY (image_id) REFERENCES sample_vehicle_images(id);
ALTER TABLE fixture_plate INHERIT public.photo_extracted_fields;
SELECT public.t_claims(pg_temp.key(11)::text);
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 ASSERT public.vehicle_viewer_tied(pg_temp.key(2)), 'manager must have an organization-derived tie';
 ASSERT NOT EXISTS (SELECT FROM public.photo_extracted_fields WHERE image_id=pg_temp.key(211)),
   'manager must not see the reading directly';
 BEGIN
   PERFORM private.org_image_custody_allowed(pg_temp.key(211));
   RAISE EXCEPTION 'a client can invoke the private custody check directly';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
RESET ROLE;
SELECT pg_temp.measure('withheld');
SELECT phase,car,parent_seen,rows_seen,card,work,shown FROM images
 WHERE label='manager' AND ((phase='new' AND car=4) OR (phase='withheld' AND car=2));
DO $$ BEGIN
 ASSERT (SELECT count(*)=2 AND bool_and(rows_seen=ARRAY[12,13] AND work=rows_seen AND shown=rows_seen
   AND card IS NOT DISTINCT FROM 'legacy') FROM images WHERE phase='withheld' AND label IN ('manager','self_grant') AND car=2),
   'organization-derived viewer tie cannot waive the custody rule on any path';
 ASSERT EXISTS (SELECT FROM images WHERE phase='withheld' AND label='manager' AND car=1
   AND shown=ARRAY[12,13]), 'public profile must not use a manager tie to waive plate privacy';
 ASSERT (SELECT count(*)=5 AND bool_and(11=ANY(rows_seen) AND 11=ANY(work) AND 11=ANY(shown))
   FROM images WHERE phase='withheld' AND label IN ('owner','overlap','delegate','verified','admin') AND car=2),
   'independent gallery ties survive overlapping membership';
 ASSERT EXISTS (SELECT FROM images WHERE phase='withheld' AND label='member' AND car=2
   AND rows_seen=ARRAY[12,13] AND work=rows_seen AND card='legacy'), 'gallery privacy check missing';
 ASSERT EXISTS (SELECT FROM images WHERE phase='withheld' AND label='uploader' AND car=2
   AND 11=ANY(rows_seen) AND 11=ANY(work)), 'uploader bypass of plate withholding lost';
END $$;
ROLLBACK;

DO $check$
DECLARE x record; ordinary int[] := ARRAY[11,12,13]; owner_profile int[] := ARRAY[1,11,12,13];
BEGIN
 ASSERT EXISTS (SELECT FROM pg_proc p WHERE oid='private.org_image_custody_allowed(uuid)'::regprocedure
   AND p.prosecdef AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=pg_catalog, pg_temp']
   AND NOT has_schema_privilege('authenticated','private','USAGE')
   AND NOT has_schema_privilege('anon','private','USAGE')
   AND has_function_privilege('authenticated',p.oid,'EXECUTE')
   AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
   AND NOT has_function_privilege('service_role',p.oid,'EXECUTE')
   AND NOT EXISTS (SELECT FROM aclexplode(p.proacl) a WHERE a.grantee=0)), 'unexpected private helper privileges';
 ASSERT NOT EXISTS ((TABLE security_surface EXCEPT TABLE acl_before) UNION ALL
                    (TABLE acl_before EXCEPT TABLE security_surface)), 'owner, ACL, RLS or definer settings moved';
 ASSERT NOT EXISTS (
   SELECT FROM (VALUES
     ('get_vehicle_profile_data(uuid)',true,true),
     ('work_order_evidence_image_visible(uuid,uuid)',false,false),
     ('vehicle_card_images(uuid[])',true,true),
     ('organization_vehicle_link_grants(uuid,uuid)',false,true)
   ) f(sig,guest,member) JOIN pg_proc p ON p.oid=('public.'||sig)::regprocedure
   WHERE NOT p.prosecdef OR has_function_privilege('anon',p.oid,'EXECUTE') <> guest
      OR has_function_privilege('authenticated',p.oid,'EXECUTE') <> member
      OR NOT has_function_privilege('service_role',p.oid,'EXECUTE')
      OR EXISTS (SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
                 WHERE a.grantee=0 AND a.privilege_type='EXECUTE')
 ), 'unexpected function rights';
 ASSERT (SELECT count(*)=11 AND bool_and(c.recorded_hash=h.policy_hash AND c.note<>'before')
   FROM public.private_row_policy_copies c
   CROSS JOIN LATERAL public.private_row_policy_hash(c.relation,c.policy_filter) h)
   AND NOT EXISTS ((TABLE first_copies EXCEPT TABLE public.private_row_policy_copies) UNION ALL
                   (TABLE public.private_row_policy_copies EXCEPT TABLE first_copies)), 'registry drift or double edit';
 ASSERT (SELECT count(*)=52 FROM results WHERE phase='new'), 'incomplete sample';
 ASSERT NOT EXISTS (SELECT FROM images a JOIN images b USING(label,car)
   WHERE a.phase='new' AND b.phase='prior' AND (a.parent_seen<>b.parent_seen OR NOT a.rows_seen <@ b.rows_seen OR NOT a.work <@ b.work
     OR NOT a.shown <@ b.shown OR (a.profile-'images') IS DISTINCT FROM (b.profile-'images'))),
   'unexpected grant, parent, redirect, money, or non-image change';
 ASSERT NOT EXISTS (SELECT FROM pd_answers a JOIN pd_answers b USING(caller,vehicle)
   WHERE a.phase='post_org' AND b.phase='pre_org' AND (a.r-'images') IS DISTINCT FROM (b.r-'images')),
   'existing profile viewer/parent matrix changed outside images';
 ASSERT NOT EXISTS (SELECT FROM pd_answers a JOIN pd_answers b USING(caller,vehicle)
   WHERE a.phase='post_org' AND b.phase='pre_org' AND a.caller IN ('anon','service','owner') AND a.r IS DISTINCT FROM b.r),
   'anonymous, service or owner profile changed';
 FOR x IN SELECT * FROM images WHERE phase='new' LOOP
   ASSERT x.card IS NULL OR EXISTS (SELECT FROM examples e WHERE e.n=ANY(x.rows_seen)
     AND x.card=CASE WHEN e.n>=13 THEN 'https://fixture.invalid/' ELSE '' END || e.token),
     'card fallback picked a row invisible to its viewer';
   IF x.label='owner' OR (x.car<=2 AND x.label IN ('anon','other','inactive','vehicle_uploader')) THEN
     ASSERT EXISTS (SELECT FROM images b WHERE b.phase='prior' AND b.car=x.car AND b.label=x.label
       AND (x.rows_seen,x.card,x.profile,x.work) IS NOT DISTINCT FROM (b.rows_seen,b.card,b.profile,b.work)),
       'independent public, inactive, unrelated or owner path changed';
   END IF;
   IF x.car=2 THEN
     IF x.label IN ('anon','other','inactive','vehicle_uploader') THEN
       ASSERT x.rows_seen='{}' AND x.card IS NULL AND x.profile IS NULL AND x.work='{}', 'private parent';
     ELSIF x.label='owner' THEN
       ASSERT cardinality(x.rows_seen)=15 AND x.card='sensitive' AND x.shown=owner_profile AND x.work=x.rows_seen,
        'owner also a member retains existing access, without bypassing gallery gates';
     ELSIF x.label='uploader' THEN
       ASSERT x.rows_seen=ARRAY(SELECT generate_series(1,13)) AND x.card='sensitive' AND x.work=x.rows_seen
         AND x.profile IS NULL, 'uploader rights do not open a private profile';
     ELSE
       ASSERT x.rows_seen=ordinary AND x.card='ordinary' AND x.work=ordinary,
        'only ordinary, null legacy gate and qualified listing pending survive the org-only branch';
       IF x.label='member' THEN
         ASSERT x.profile IS NULL, 'active member is not automatically a profile insider';
       ELSIF x.label IN ('manager','self_grant') THEN
         ASSERT x.shown=ordinary, 'organization-derived insider, including ineffective self-grant';
       ELSE
         ASSERT x.shown=owner_profile, 'independent delegate, verification, administration or owner-issued permission';
       END IF;
     END IF;
   ELSIF x.car=1 THEN
     IF x.label IN ('member','manager') THEN
       ASSERT x.shown=ordinary AND EXISTS (SELECT FROM images a WHERE a.phase='new' AND a.label='anon' AND a.car=1
           AND (x.rows_seen,x.card,x.work) IS NOT DISTINCT FROM (a.rows_seen,a.card,a.work)),
         'an organization grant must not expand the public result';
     ELSIF x.label='uploader' THEN
       ASSERT x.shown=owner_profile AND x.card='sensitive' AND 1=ANY(x.rows_seen), 'independent uploader path';
     END IF;
   ELSIF x.car=3 AND x.label IN ('member','manager') THEN
     ASSERT x.profile IS NULL AND x.rows_seen='{}' AND x.work='{}' AND x.card IS NULL,
       'untied linker and deleted parent';
   ELSIF x.car=4 THEN
     IF x.label='manager' THEN
       ASSERT x.parent_seen AND x.rows_seen=ordinary AND x.card='ordinary' AND x.work=ordinary AND x.shown=ordinary,
         'a private parent grant cannot activate the independent public image fallback';
     ELSIF x.label IN ('anon','other','inactive') THEN
       ASSERT NOT x.parent_seen AND x.rows_seen='{}' AND x.card IS NULL AND x.work='{}' AND x.profile IS NULL,
         'deleted parent exposed via raw public flag';
     ELSIF x.label IN ('vehicle_uploader','owner') THEN
       ASSERT x.parent_seen AND cardinality(x.rows_seen)=15 AND x.card='sensitive'
         AND x.work=x.rows_seen AND x.shown=owner_profile, 'independent parent rights on deleted parent';
     ELSIF x.label='uploader' THEN
       ASSERT NOT x.parent_seen AND x.rows_seen=ARRAY(SELECT generate_series(1,13))
         AND x.card='sensitive' AND x.work=x.rows_seen AND x.profile IS NULL, 'image uploader on deleted parent';
     END IF;
   END IF;
 END LOOP;
 PERFORM public.t_claims(pg_temp.key(13)::text);
 ASSERT NOT public.work_order_evidence_image_visible(pg_temp.key(211),pg_temp.key(11)),
   'different ambient viewer cannot supply organization privacy context';
 PERFORM public.t_claims('none');
END $check$;

-- Synthetic-only fail-closed check. A missing stamp identity must also block the
-- general insider's private-parent image route, even when vehicle access remains.
BEGIN;
ALTER TRIGGER trg_stamp_organization_vehicle_linker ON public.organization_vehicles RENAME TO fixture_stamp;
SELECT pg_temp.measure('missing_stamp');
DO $$ BEGIN
 ASSERT EXISTS (SELECT FROM images WHERE phase='missing_stamp' AND label='manager' AND car=2
   AND rows_seen='{}' AND work='{}' AND card IS NULL AND profile IS NOT NULL AND shown='{}'), 'stamp fail-closed';
 ASSERT EXISTS (SELECT FROM images WHERE phase='missing_stamp' AND label='overlap' AND car=2
   AND 1=ANY(shown)), 'independent witnesses survive stamp loss';
END $$;
ROLLBACK;

-- A parallel profile edit or a changed registry must block a replay. Test the exact
-- atomic body, without committing either synthetic drift.
\set repair_body `sed -n '/^DO [$]repair[$]/,/^[$]repair[$];/p' supabase/migrations/20261213071000_org_image_eligibility.sql`
BEGIN;
CREATE FUNCTION pg_temp.must_refuse(body text, prefix text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
   EXECUTE body;
 EXCEPTION WHEN raise_exception THEN
   IF starts_with(SQLERRM,prefix) THEN RETURN; END IF;
   RAISE;
 END;
 RAISE EXCEPTION 'repair accepted drift: %',prefix;
END $$;
SAVEPOINT untouched;
DO $$ BEGIN
 EXECUTE replace(pg_get_functiondef('public.get_vehicle_profile_data(uuid)'::regprocedure),
    '  result json;', '  result json; -- independent edit');
END $$;
SELECT pg_temp.must_refuse(:'repair_body','Reconcile changed reader public.get_vehicle_profile_data');
ROLLBACK TO untouched;
ALTER FUNCTION private.org_image_custody_allowed(uuid) SECURITY INVOKER;
SELECT pg_temp.must_refuse(:'repair_body','Reconcile private custody predicate');
ROLLBACK TO untouched;
UPDATE public.private_row_policy_copies SET active=false WHERE reader='vehicle_card_images(uuid[])';
SELECT pg_temp.must_refuse(:'repair_body','Review vehicle image copy registry');
ROLLBACK;
