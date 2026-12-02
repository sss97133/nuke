-- Run on an empty disposable database. The existing reader is installed by
-- its contract fixture, reverted by that fixture, then installed again here.
\set ON_ERROR_STOP on
\ir test_receipt_work_context_reader.sql
\ir ../migrations/20261113090000_receipt_work_context_reader.sql
\ir ../migrations/20261114120002_evidence_judgment_candidate_set_equality.sql

ALTER TABLE public.vehicle_images ADD COLUMN user_id uuid;
CREATE TABLE public.organization_vehicles(organization_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), linked_by_user_id uuid);
CREATE TABLE public.organization_contributors(organization_id uuid, user_id uuid, status text);
CREATE FUNCTION public.organization_vehicle_link_grants(p_vehicle_id uuid, p_linker uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.user_id = p_linker)
$$;
CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(i public.vehicle_images)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce(i.is_sensitive, false) = false
     AND coalesce(i.ai_scan_metadata ->> 'fixture_withheld', 'false') <> 'true'
     AND i.image_url IS NOT NULL
$$;
-- Production's existing work-order image visibility owner, including its
-- trusted organization-link check, represented against these fixture tables.
CREATE FUNCTION public.work_order_evidence_image_visible(p_image_id uuid, p_viewer uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_images vi JOIN public.vehicles v ON v.id = vi.vehicle_id WHERE vi.id = p_image_id AND (
    (COALESCE(vi.is_sensitive, false) = false AND COALESCE(vi.is_superseded, false) = false
      AND (vi.vision_gate_status IS NULL OR vi.vision_gate_status::text NOT IN ('rejected_personal','rejected_misattributed','review_needed'))
      AND v.is_public = true)
    OR (p_viewer IS NOT NULL AND (vi.user_id = p_viewer OR v.user_id = p_viewer OR v.uploaded_by = p_viewer OR v.owner_id = p_viewer
      OR EXISTS (SELECT 1 FROM public.organization_vehicles ov JOIN public.organization_contributors oc ON oc.organization_id = ov.organization_id
        WHERE ov.vehicle_id = vi.vehicle_id AND oc.user_id = p_viewer AND oc.status = 'active'
          AND public.organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id) /* org_link_reads_tied_linker_v1 */)))))
$$;
REVOKE ALL ON FUNCTION public.work_order_evidence_image_visible(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.work_order_evidence_image_visible(uuid,uuid) TO service_role;
\ir ../migrations/20261128160000_receipt_context_photo_viewer.sql
-- Reapplication is safe and retains the same reader and grants.
\ir ../migrations/20261128160000_receipt_context_photo_viewer.sql

DO $$
DECLARE
  v constant uuid := '30000000-0000-0000-0000-000000000001';
  owner_id constant uuid := '30000000-0000-0000-0000-000000000002';
  viewer constant uuid := '30000000-0000-0000-0000-000000000003';
  r constant uuid := '30000000-0000-0000-0000-000000000004';
  item constant uuid := '30000000-0000-0000-0000-000000000005';
  link constant uuid := '30000000-0000-0000-0000-000000000006';
  f1 constant uuid := '30000000-0000-0000-0000-000000000007';
  f2 constant uuid := '30000000-0000-0000-0000-000000000008';
  e constant uuid := '30000000-0000-0000-0000-000000000009';
  q constant uuid := '30000000-0000-0000-0000-00000000000a';
  org constant uuid := '30000000-0000-0000-0000-00000000000b';
  ids jsonb := jsonb_build_array(f1, f2);
  fixture_params jsonb;
  result jsonb;
BEGIN
  ASSERT NOT has_function_privilege('anon', 'public.receipt_context_frame_visible(public.vehicle_images)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.receipt_context_frame_visible(public.vehicle_images)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.receipt_context_question_visible(uuid,jsonb)', 'EXECUTE')
     AND has_function_privilege('service_role', 'public.receipt_context_question_visible(uuid,jsonb)', 'EXECUTE'),
    'viewer helpers must not become client APIs';

  INSERT INTO vehicles VALUES(v, owner_id, owner_id, owner_id, false, NULL);
  INSERT INTO vehicle_grants VALUES(v, viewer);
  INSERT INTO receipts(id,user_id,vendor_name,document_kind,receipt_date,is_superseded)
    VALUES(r,owner_id,'Fixture supplier','parts_service','2025-01-01',false);
  INSERT INTO receipt_items(id,receipt_id,line_number,description,part_number,total_price)
    VALUES(item,r,1,'radiator','R1',100);
  INSERT INTO receipt_vehicle_links(id,receipt_id,vehicle_id,user_id,status,basis,confidence,page_date)
    VALUES(link,r,v,owner_id,'linked','cited_document',0.9,'2025-01-01');
  INSERT INTO vehicle_images(id,vehicle_id,user_id,taken_at,vision_gate_status,is_sensitive,redaction_level,vehicle_zone,image_url) VALUES
    (f1,v,owner_id,'2025-01-02 12:00Z','approved',false,'none','mech_engine_bay','https://fixture.invalid/owner.jpg'),
    (f2,v,viewer,'2025-01-03 12:00Z','approved',false,'none','mech_engine_bay','https://fixture.invalid/viewer.jpg');
  INSERT INTO garage_derivation_evidence(id,kind,vehicle_id,user_id,subject_key,conclusion,evidence,image_ids,conclusion_detail)
    VALUES(e,'receipt_work_correlation',v,owner_id,'receipt_item:'||item,'install_window_photographed',
      jsonb_build_object('receipt_id',r,'item_id',item,'link_id',link,'description','radiator','part_number','R1',
                         'total_price',100,'line_number',1), ARRAY[f1,f2], '{}');
  fixture_params := jsonb_build_object('candidate_image_ids', ids, 'context', jsonb_build_object('candidate_image_ids', ids));
  INSERT INTO evidence_judgment_requests(id,department,question_kind,subject_table,subject_id,vehicle_id,user_id,params,
      answer_schema,status,dedupe_key,question_hash,producer_agent,producer_script,producer_version,run_id,answer,created_at)
    VALUES(q,'receipt_work_reconciliation','receipt_part_visible','receipt_items',item,v,owner_id,fixture_params,
      '{}','answered','viewer-test','viewer-test','test','test','1',gen_random_uuid(),
      jsonb_build_object('visible','yes','installed','yes','image_id',f2,'quote','fixture reading'),now());

  PERFORM set_config('test.role','authenticated',true);
  PERFORM set_config('test.uid',owner_id::text,true);
  result := get_vehicle_receipt_work_context(v);
  ASSERT jsonb_array_length(result #> '{lines,0,frames}') = 2
     AND result #>> '{lines,0,judgment,answer,quote}' = 'fixture reading', 'owner lost eligible frames or reading';

  PERFORM set_config('test.uid',viewer::text,true);
  result := get_vehicle_receipt_work_context(v);
  ASSERT jsonb_array_length(result #> '{lines,0,frames}') = 1
     AND result #>> '{lines,0,frames,0,image_id}' = f2::text
     AND (result #>> '{lines,0,frames_hidden}')::int = 1
     AND result #> '{lines,0,judgment}' = 'null'::jsonb,
     'vehicle access and one own photo must not expose another photo or a reading derived from it';

  UPDATE vehicles SET is_public = true WHERE id = v;
  result := get_vehicle_receipt_work_context(v);
  ASSERT jsonb_array_length(result #> '{lines,0,frames}') = 2
     AND result #>> '{lines,0,judgment,answer,quote}' = 'fixture reading', 'eligible public frames should remain visible';
  UPDATE vehicle_images SET ai_scan_metadata = '{"fixture_withheld":true}' WHERE id = f1;
  result := get_vehicle_receipt_work_context(v);
  ASSERT jsonb_array_length(result #> '{lines,0,frames}') = 1
     AND result #> '{lines,0,judgment}' = 'null'::jsonb, 'gallery privacy withdrawal must hide its derived reading';
  UPDATE vehicle_images SET ai_scan_metadata = NULL WHERE id = f1;

  UPDATE vehicles SET is_public = false WHERE id = v;
  INSERT INTO organization_vehicles VALUES(org,v,viewer);
  INSERT INTO organization_contributors VALUES(org,viewer,'active');
  result := get_vehicle_receipt_work_context(v);
  ASSERT result #> '{lines,0,judgment}' = 'null'::jsonb, 'untrusted organization link must not grant the reading';
  UPDATE organization_vehicles SET linked_by_user_id = owner_id WHERE organization_id = org;
  UPDATE organization_contributors SET status = 'inactive' WHERE organization_id = org;
  result := get_vehicle_receipt_work_context(v);
  ASSERT result #> '{lines,0,judgment}' = 'null'::jsonb, 'inactive membership must not grant the reading';
  UPDATE organization_contributors SET status = 'active' WHERE organization_id = org;
  result := get_vehicle_receipt_work_context(v);
  ASSERT jsonb_array_length(result #> '{lines,0,frames}') = 2
     AND result #>> '{lines,0,judgment,answer,quote}' = 'fixture reading', 'trusted active organization should see eligible frames';

  -- Unknown, inconsistent, malformed, or wrong-vehicle inputs do not prove
  -- that all frames informing an answer are visible.
  UPDATE evidence_judgment_requests SET params = '{}' WHERE id = q;
  ASSERT get_vehicle_receipt_work_context(v) #> '{lines,0,judgment}' = 'null'::jsonb, 'missing context';
  UPDATE evidence_judgment_requests SET params = '{"candidate_image_ids":"bad","context":{"candidate_image_ids":[]}}' WHERE id = q;
  ASSERT get_vehicle_receipt_work_context(v) #> '{lines,0,judgment}' = 'null'::jsonb, 'non-array context';
  UPDATE evidence_judgment_requests SET params = '{"candidate_image_ids":["not-a-uuid"],"context":{"candidate_image_ids":["not-a-uuid"]}}' WHERE id = q;
  ASSERT get_vehicle_receipt_work_context(v) #> '{lines,0,judgment}' = 'null'::jsonb, 'invalid candidate';
  UPDATE evidence_judgment_requests SET params = jsonb_build_object('candidate_image_ids',ids,
    'context',jsonb_build_object('candidate_image_ids',jsonb_build_array(f2))) WHERE id = q;
  ASSERT get_vehicle_receipt_work_context(v) #> '{lines,0,judgment}' = 'null'::jsonb, 'inconsistent candidates';
  SELECT jsonb_agg(f1) INTO fixture_params FROM generate_series(1,101);
  UPDATE evidence_judgment_requests SET params = jsonb_build_object('candidate_image_ids',fixture_params,
    'context',jsonb_build_object('candidate_image_ids',fixture_params)) WHERE id = q;
  ASSERT get_vehicle_receipt_work_context(v) #> '{lines,0,judgment}' = 'null'::jsonb, 'oversized candidate set';
  UPDATE evidence_judgment_requests SET params = params || jsonb_build_object('candidate_image_ids',ids,
    'context',jsonb_build_object('candidate_image_ids',ids)) WHERE id = q;
  UPDATE vehicle_images SET vehicle_id = '00000000-0000-0000-0000-0000000000a1' WHERE id = f1;
  ASSERT get_vehicle_receipt_work_context(v) #> '{lines,0,judgment}' = 'null'::jsonb, 'other vehicle candidate';
  UPDATE vehicle_images SET vehicle_id = v WHERE id = f1;
  PERFORM set_config('test.role','service_role',true);
  PERFORM set_config('test.uid','',true);
  result := get_vehicle_receipt_work_context(v);
  ASSERT jsonb_array_length(result #> '{lines,0,frames}') = 2
     AND result #>> '{lines,0,judgment,answer,quote}' = 'fixture reading', 'service reader lost eligible frames';
  PERFORM set_config('test.uid','',true);
  PERFORM set_config('test.role','anon',true);
  ASSERT NOT (get_vehicle_receipt_work_context(v) ->> 'visible')::boolean, 'anonymous access';
  RAISE NOTICE 'receipt context photo viewer cases passed';
END $$;

-- Reproduce the live image SELECT policy paths in a separate RLS-enabled
-- fixture. The definer-side check must never grant an image that a direct
-- authenticated SELECT cannot read. Receipt/gallery rules may be stricter.
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_image_own ON public.vehicle_images FOR SELECT USING (user_id = auth.uid());
CREATE POLICY fixture_image_vehicle_owner ON public.vehicle_images FOR SELECT USING (
  EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_images.vehicle_id
           AND auth.uid() IN (v.user_id,v.owner_id,v.uploaded_by)));
CREATE POLICY fixture_image_public ON public.vehicle_images FOR SELECT USING (
  coalesce(is_sensitive,false) = false AND coalesce(is_superseded,false) = false
  AND (vision_gate_status IS NULL OR vision_gate_status NOT IN ('rejected_personal','rejected_misattributed','review_needed'))
  AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_images.vehicle_id AND v.is_public IS TRUE));
CREATE POLICY fixture_image_org ON public.vehicle_images FOR SELECT TO authenticated USING (
  EXISTS (SELECT 1 FROM public.organization_vehicles ov JOIN public.organization_contributors oc USING(organization_id)
           WHERE ov.vehicle_id = vehicle_images.vehicle_id AND oc.user_id = auth.uid() AND oc.status = 'active'
             AND public.organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id)));
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT SELECT ON public.vehicle_images, public.vehicles, public.organization_vehicles, public.organization_contributors TO authenticated;
CREATE FUNCTION public.fixture_definer_frame_visible(p_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT public.receipt_context_frame_visible(i) FROM public.vehicle_images i WHERE i.id = p_id
$$;

UPDATE organization_contributors SET status = 'inactive' WHERE organization_id = '30000000-0000-0000-0000-00000000000b';
SELECT set_config('test.role','authenticated',false);
SELECT set_config('test.uid','30000000-0000-0000-0000-000000000003',false);
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT NOT EXISTS(SELECT 1 FROM public.vehicle_images WHERE id = '30000000-0000-0000-0000-000000000007')
     AND public.fixture_definer_frame_visible('30000000-0000-0000-0000-000000000007') IS NOT TRUE,
     'grant-only viewer must be denied by both the direct policy and definer check';
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_images WHERE id = '30000000-0000-0000-0000-000000000008')
     AND public.fixture_definer_frame_visible('30000000-0000-0000-0000-000000000008') IS TRUE,
     'own image should pass both checks';
END $$;
RESET ROLE;
SELECT set_config('test.uid','30000000-0000-0000-0000-000000000002',false);
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_images WHERE id = '30000000-0000-0000-0000-000000000007')
     AND public.fixture_definer_frame_visible('30000000-0000-0000-0000-000000000007') IS TRUE,
     'vehicle owner should pass both checks';
END $$;
RESET ROLE;
UPDATE vehicles SET is_public = true WHERE id = '30000000-0000-0000-0000-000000000001';
SELECT set_config('test.uid','30000000-0000-0000-0000-000000000003',false);
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_images WHERE id = '30000000-0000-0000-0000-000000000007')
     AND public.fixture_definer_frame_visible('30000000-0000-0000-0000-000000000007') IS TRUE,
     'eligible public photo should pass both checks';
END $$;
RESET ROLE;
UPDATE vehicles SET is_public = false WHERE id = '30000000-0000-0000-0000-000000000001';
UPDATE organization_contributors SET status = 'active' WHERE organization_id = '30000000-0000-0000-0000-00000000000b';
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT EXISTS(SELECT 1 FROM public.vehicle_images WHERE id = '30000000-0000-0000-0000-000000000007')
     AND public.fixture_definer_frame_visible('30000000-0000-0000-0000-000000000007') IS TRUE,
     'trusted active organization should pass both checks';
END $$;
RESET ROLE;
