-- Fresh disposable PG17 only. Start from the authenticated attach path and
-- the operation redaction contract. Simulate a missing clock by projection.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires a fresh disposable dm_ database';
  END IF;
END $$;
\ir test_job_evidence_operation_redaction.sql

CREATE TEMP VIEW reader_contract AS
 SELECT pg_get_functiondef(oid) AS body, proacl AS acl, prosecdef AS definer, proconfig AS config
 FROM pg_proc WHERE oid='public.work_order_evidence_read(uuid)'::regprocedure;
CREATE TEMP TABLE baseline AS SELECT * FROM reader_contract;

-- Project the same fixture twice. Preserve all image visibility predicates and
-- the real arrival timestamp. No testimony writes or artificial account grants.
ALTER TABLE public.vehicle_images RENAME TO evidence_fixture_images;
CREATE VIEW public.vehicle_images AS
 SELECT id,vehicle_id,CASE WHEN current_setting('fixture.no_capture',true)='yes' THEN NULL
                           ELSE taken_at END AS taken_at,
        is_external,user_id,image_url,created_at,is_sensitive,is_superseded,vision_gate_status
 FROM public.evidence_fixture_images;
SET fixture.no_capture='yes';
SET ROLE anon;
SELECT as_user(NULL);
SELECT evr()->'attachments' AS previous \gset
RESET ROLE;
SELECT t_assert(EXISTS (
 SELECT 1 FROM jsonb_array_elements(:'previous'::jsonb) a CROSS JOIN LATERAL
 jsonb_array_elements(a->'images') i JOIN public.vehicle_images vi ON vi.id=(i->>'image_id')::uuid
 WHERE vi.taken_at IS NULL AND (i->>'captured_at')::timestamptz=vi.created_at
), 'Reproduced creation time presented as a capture');

\ir ../migrations/20261213180400_evidence_capture_clock.sql
\ir ../migrations/20261213180400_evidence_capture_clock.sql

SET ROLE anon;
SELECT as_user(NULL);
SELECT evr()->'attachments' AS missing \gset
RESET ROLE;
SET ROLE authenticated;
SELECT as_user('10000000-0000-0000-0000-00000000000c');
SELECT evr()->'attachments' AS party \gset
RESET ROLE;
SELECT t_assert(jsonb_array_length(:'missing'::jsonb)=2
 AND :'missing'::jsonb @> '[{"images_withheld":1,"images":[]},{"images_withheld":0,"images":[{"captured_at":null}]}]'
 AND :'missing' !~* 'stainless|c1\.jpg|user_id|before photos|created_at|uploaded_at',
 'Unknown capture stays null. Party content and gated photo stay withheld');
SELECT t_assert((SELECT count(*)=2 AND bool_and(i @> '{"captured_at":null}' AND i ? 'image_url')
 FROM jsonb_array_elements(:'party'::jsonb) a, jsonb_array_elements(a->'images') i)
 AND :'party' ~* 'stainless' AND :'party' ~* 'before photos',
 'Customer still has both photos and the private operation. Neither gets a fabricated clock');

SET fixture.no_capture='no';
SET ROLE anon;
SELECT as_user(NULL);
SELECT evr()->'attachments' AS known \gset
RESET ROLE;
SELECT t_assert(EXISTS (
 SELECT 1 FROM jsonb_array_elements(:'known'::jsonb) a CROSS JOIN LATERAL
 jsonb_array_elements(a->'images') i JOIN public.vehicle_images vi ON vi.id=(i->>'image_id')::uuid
 WHERE (i->>'captured_at')::timestamptz=vi.taken_at
), 'Recorded capture survives');
SELECT t_assert((SELECT a.acl=b.acl AND a.definer=b.definer AND a.config=b.config
 FROM reader_contract a, baseline b), 'Reader grants and security configuration preserved');

\ir ../rollbacks/20261213180400_evidence_capture_clock_down.sql
\ir ../rollbacks/20261213180400_evidence_capture_clock_down.sql
SELECT t_assert((SELECT a=b FROM reader_contract a, baseline b), 'Exact reader rollback');
