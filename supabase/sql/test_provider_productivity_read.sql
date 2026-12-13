-- Disposable PG17 only. Synthetic fixtures; exercises the actual migrations.
-- provider_productivity_read: per-day signed rungs, labelled capture span, operations, specs, photos, accepted
-- completions; accepted day-rate terms vs signed days; public-only for others; no money beyond open rates.
\ir test_provider_profile_derived_capabilities.sql
-- Only this day-history contract needs the photo domain. Existing fixtures
-- represent cleared files. No gallery or file processing is invoked.
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS deleted_at timestamptz;
ALTER TABLE public.vehicle_images
  ADD COLUMN IF NOT EXISTS is_video boolean,
  ADD COLUMN IF NOT EXISTS is_document boolean,
  ADD COLUMN IF NOT EXISTS is_duplicate boolean,
  ADD COLUMN IF NOT EXISTS image_vehicle_match_status text,
  ADD COLUMN IF NOT EXISTS source text,
  ADD COLUMN IF NOT EXISTS file_hash text,
  ADD COLUMN IF NOT EXISTS image_identity_id uuid,
  ADD COLUMN IF NOT EXISTS work_session_id uuid,
  ALTER COLUMN image_url SET DEFAULT 'https://example.test/fixture';
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql AS
  $$ SELECT ($1).vision_gate_status IS NULL OR ($1).vision_gate_status = 'approved' $$;
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;


-- The two public examples must explicitly opt in. Keep a private comparison.
INSERT INTO profiles(id,is_public) VALUES
 ('10000000-0000-0000-0000-00000000000f',true),
 ('10000000-0000-0000-0000-000000000008',true),
 ('11111111-1111-1111-1111-111111111111',false)
 ON CONFLICT(id) DO UPDATE SET is_public=excluded.is_public;
-- P (..0f): March work days on WO1's vehicle (one confirmed) and one on the private vehicle 3; photos.
UPDATE work_sessions SET owner_confirmed_at='2026-03-15 20:00+00' WHERE id='54000000-0000-0000-0000-000000000001';
INSERT INTO work_sessions(id,user_id,vehicle_id,session_date,duration_minutes,image_count,owner_confirmed_at) VALUES
 ('54000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-00000000000f','40000000-0000-0000-0000-000000000003','2026-03-17',90,2,'2026-03-17 20:00+00');
INSERT INTO vehicle_images(vehicle_id,user_id,taken_at) VALUES
 ('40000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-00000000000f','2026-03-15 10:00+00'),
 ('40000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-00000000000f','2026-03-15 11:00+00'),
 ('40000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-00000000000f','2026-03-17 10:00+00');
CREATE FUNCTION public.prod(p_user uuid, p_actor uuid, p_from date, p_to date) RETURNS jsonb LANGUAGE sql AS $$ SELECT provider_productivity_read(p_user,p_actor,p_from,p_to) $$;
GRANT EXECUTE ON FUNCTION public.prod(uuid,uuid,date,date) TO anon, authenticated;

SET ROLE anon;
SELECT as_user(NULL);
SELECT prod(NULL,'60000000-0000-0000-0000-000000000001','2026-03-01','2026-03-31') AS pa \gset
SELECT prod('10000000-0000-0000-0000-00000000000f',NULL,'2026-03-01',current_date) AS pu_anon \gset
SELECT t_assert(t_refused_with($q$SELECT prod(NULL,NULL,NULL,NULL)$q$,'Name one subject') AND t_refused_with($q$SELECT prod(NULL,'60000000-0000-0000-0000-000000000001','2020-01-01','2026-01-01')$q$,'366 days'),
 'one subject and a bounded range required');
RESET ROLE;
SELECT t_assert((:'pa'::jsonb)->'days' @> '[{"day":"2026-03-15","operations_completed":1,"specs_reported_performed":2,"image_evidence":null},{"day":"2026-03-16","operations_completed":1,"specs_reported_performed":1}]'
 AND (:'pa'::jsonb)->'subject' @> '{"actor_id":"60000000-0000-0000-0000-000000000001"}','actor subject: operations and performed specs per day from attributed records; no photos without a user');
SELECT t_assert((:'pu_anon'::jsonb)->'days' @> '[{"day":"2026-03-15","signed":{"self_confirmed":true,"customer_accepted":true},"capture_span_minutes":240,"image_evidence":2}]'
 AND NOT (:'pu_anon'::jsonb)->'days' @> '[{"day":"2026-03-17"}]'
 AND (SELECT count(*) FROM jsonb_array_elements((:'pu_anon'::jsonb)->'days') x WHERE (x->>'completions_accepted')::int > 0) = 1
 AND (:'pu_anon'::jsonb)#>>'{basis,capture_span_minutes}' ~ 'not labor time'
 AND (:'pu_anon'::jsonb)#>'{basis,not_adopted}' @> '["equipment_usage_evidence minutes","technician_work_evidence durations"]'
 AND NOT (:'pu_anon'::jsonb)::text ~ '(40000000-0000-0000-0000-00000000000[13])',
 'anon: public-vehicle days only, rungs separate, capture span labelled, accepted completion counted, inferred minutes not adopted, no vehicle ids');
SET ROLE authenticated;
SELECT as_user('10000000-0000-0000-0000-00000000000f');
SELECT prod('10000000-0000-0000-0000-00000000000f',NULL,'2026-03-01','2026-03-31') AS pu_self \gset
RESET ROLE;
SELECT t_assert((:'pu_self'::jsonb)->'days' @> '[{"day":"2026-03-17","signed":{"self_confirmed":true,"customer_accepted":false},"capture_span_minutes":90,"image_evidence":1}]'
 AND (:'pu_self'::jsonb)->'viewer' @> '{"self":true}','self sees own private-vehicle day; a day outside an accepted job is self-confirmed only');

-- Day rate: L (..08, evidenced link to actor A) offers 3 days at 200 USD/day on a skill requirement; the customer accepts.
INSERT INTO vehicle_observations(id,vehicle_id,kind,source_id,observed_at,extraction_method,structured_data) VALUES
 ('55000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001','work_record','90000000-0000-0000-0000-000000000001','2026-03-02','requirement_interpretation_v1',
  jsonb_build_object('work_order_resource',jsonb_build_object('version',1,'event_type','requirement','work_order_id','30000000-0000-0000-0000-000000000001',
   'line_item_id','51000000-0000-0000-0000-000000000001','requirement_kind','skill','description','TIG fabrication','quantity',NULL,'unit',NULL)));
SET ROLE service_role;
SELECT project_work_order_resource_observation('55000000-0000-0000-0000-000000000001');
RESET ROLE;
INSERT INTO work_sessions(id,user_id,vehicle_id,session_date,duration_minutes,image_count,owner_confirmed_at) VALUES
 ('54000000-0000-0000-0000-000000000009','10000000-0000-0000-0000-000000000008','40000000-0000-0000-0000-000000000001',current_date,300,8,now());
SET ROLE authenticated;
SELECT as_user('10000000-0000-0000-0000-000000000008');
SELECT offer_on_requirement('55000000-0000-0000-0000-000000000001',
  '{"lines":[{"description":"Day rate, TIG fabrication","pricing_basis":"day_rate","amount":200,"currency":"USD","unit":"day","quantity":3}]}',NULL,NULL,NULL) AS od \gset
SELECT as_user('10000000-0000-0000-0000-00000000000c');
SELECT (SELECT a->'args' FROM jsonb_array_elements(work_order_offers_read('30000000-0000-0000-0000-000000000001')#>'{viewer,actions}') a
  WHERE a->>'action'='accept_offer' AND a#>>'{args,p_offer_id}' = (:'od'::jsonb)->>'offer_id') AS acc \gset
SELECT accept_offer(((:'acc'::jsonb)->>'p_offer_id')::uuid,(:'acc'::jsonb)->>'p_offer_hash');
RESET ROLE;
SET ROLE anon;
SELECT as_user(NULL);
SELECT prod('10000000-0000-0000-0000-000000000008',NULL,current_date - 30,current_date) AS pl \gset
RESET ROLE;
SELECT t_assert((:'pl'::jsonb)->'day_rate_jobs' @> jsonb_build_array(jsonb_build_object('work_order_id','30000000-0000-0000-0000-000000000001','days_agreed',3,
   'day_rate_terms',jsonb_build_array(jsonb_build_object('source','accepted_offer','rate',200,'currency','USD','quantity_days',3)),
   'signed_days',jsonb_build_object('self_confirmed',1,'customer_accepted',0))),
 'day-rate job: accepted day-rate terms (rate open) against days signed in the job window, by rung');
SELECT t_assert(NOT (:'pl'::jsonb)::text ~ '("total"|"payout|"payments?"|"paid|amount_paid|balance)' AND (:'pl'::jsonb)->>'payment_authorized'='false',
 'no totals, payouts or payments');
SELECT t_assert(has_function_privilege('anon','provider_productivity_read(uuid,uuid,date,date)','EXECUTE')
 AND NOT has_function_privilege('service_role','provider_productivity_read(uuid,uuid,date,date)','EXECUTE'),'reader open');

-- Independent current, repeated, metadata-only, withdrawn, unfiled and held
-- shapes. Test the public and self folds with a synthetic source relation.
BEGIN;
ALTER TABLE public.vehicle_images RENAME TO replay_original_files;
CREATE VIEW public.vehicle_images WITH (security_invoker=true) AS
 SELECT md5(k)::uuid id,CASE WHEN k='unfiled' THEN NULL ELSE '40000000-0000-0000-0000-000000000001'::uuid END vehicle_id,
        '10000000-0000-0000-0000-00000000000f'::uuid user_id,
        '2026-03-15 10:00+00'::timestamptz taken_at, k='external' is_external,
        CASE WHEN k='meta' THEN '' ELSE 'https://example.test/photo' END image_url,
        k='private' is_sensitive,k='retired' is_superseded,
        CASE WHEN k='pending' THEN 'pending' ELSE 'approved' END vision_gate_status,
        false is_video, k='paper' is_document, k='copy' is_duplicate,
        CASE WHEN k='unrelated' THEN 'unrelated' END image_vehicle_match_status,
        'capture_relay_ios'::text AS source, repeat(md5(CASE WHEN k='repeat' THEN 'one' ELSE k END),2) file_hash,NULL::uuid image_identity_id,
        '54000000-0000-0000-0000-000000000001'::uuid work_session_id
 FROM unnest(ARRAY['one','repeat','meta','copy','unfiled','retired','private','paper','pending','unrelated','external']) t(k);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql AS
  $$ SELECT ($1).vision_gate_status='approved' $$;
SET ROLE authenticated;
SELECT as_user('10000000-0000-0000-0000-00000000000f');
SELECT prod('10000000-0000-0000-0000-00000000000f',NULL,'2026-03-15','2026-03-15') AS evidence_self \gset
RESET ROLE;
SET ROLE anon;
SELECT as_user(NULL);
SELECT prod('10000000-0000-0000-0000-00000000000f',NULL,'2026-03-15','2026-03-15') AS evidence_visitor \gset
SELECT t_assert(t_refused_with($q$SELECT prod('11111111-1111-1111-1111-111111111111',NULL,NULL,NULL)$q$,'Provider unavailable'),
 'an absent public profile is never inferred from an absent viewer');
RESET ROLE;
SELECT t_assert((:'evidence_self'::jsonb)->'days' @> '[{"image_evidence":1,"vehicles_documented":1,"linked_photo_sessions":1}]',
 'one supported photo, one vehicle, one direct session. Repeats and invalid evidence add no work');
SELECT t_assert((:'evidence_visitor'::jsonb)->'days' @> '[{"image_evidence":1,"vehicles_documented":1,"linked_photo_sessions":null}]',
 'visitor gets no session link');
ROLLBACK;

-- No inference of photographer from the signed-in library. The old
-- uploader resolution and other intake channels keep their semantics.
CREATE TEMP TABLE simulated_inbox(source text, user_id uuid, documented_by_user_id uuid,
  submitted_by uuid, imported_by uuid, ghost_user_id uuid, is_external boolean);
CREATE TRIGGER resolve BEFORE INSERT ON simulated_inbox FOR EACH ROW
 EXECUTE FUNCTION public.vehicle_images_default_attribution();
INSERT INTO simulated_inbox(source, user_id, documented_by_user_id, submitted_by, is_external) VALUES
 ('capture_relay_ios',md5('sender')::uuid,NULL,NULL,false),
 ('capture_relay_ios',md5('sender')::uuid,md5('named')::uuid,NULL,false),
 ('capture_relay_ios',NULL,NULL,md5('submitter')::uuid,false),
 ('other',md5('sender')::uuid,NULL,NULL,false),
 ('other',md5('sender')::uuid,NULL,NULL,true);
SELECT t_assert(
 (SELECT count(*)=3 AND count(documented_by_user_id)=1 AND count(user_id)=3
  FROM simulated_inbox WHERE source='capture_relay_ios')
 AND EXISTS (SELECT FROM simulated_inbox WHERE documented_by_user_id=md5('named')::uuid)
 AND EXISTS (SELECT FROM simulated_inbox WHERE user_id=md5('submitter')::uuid)
 AND EXISTS (SELECT FROM simulated_inbox WHERE source='other' AND NOT is_external AND documented_by_user_id=user_id)
 AND EXISTS (SELECT FROM simulated_inbox WHERE source='other' AND is_external AND documented_by_user_id IS NULL),
 'library upload, named claim and account are separate');
