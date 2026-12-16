-- Run only in an empty, disposable dm_* database with PostgreSQL 17.
-- Reuse the production writer, the original private summary and its ACL checks.
\set ON_ERROR_STOP on
\ir test_photo_work_ledger.sql
ALTER TABLE public.vehicle_images ADD COLUMN image_vehicle_match_status text, ADD COLUMN created_at timestamptz, ADD COLUMN is_video boolean, ADD COLUMN is_duplicate boolean, ADD COLUMN duplicate_of uuid,
  ADD COLUMN is_document boolean, ADD COLUMN doc_flag boolean, ADD COLUMN is_superseded boolean,
  ADD COLUMN superseded_by uuid, ADD COLUMN superseded_at timestamptz;
-- guardrail-allow(center-key-fk): work_sessions.vehicle_id: disposable test fixture; the test database has no vehicles table to reference
CREATE TABLE public.work_sessions (
  id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid, session_date date,
  session_type text, start_image_id uuid REFERENCES public.vehicle_images(id), end_image_id uuid REFERENCES public.vehicle_images(id), created_at timestamptz
);
\ir ../migrations/20261216170100_stack_condition_matches.sql

SELECT t_assert(stack_match_conditions('[["a","b"],["a","c"]]',ARRAY['b','c'])
  @> '{"state":"unresolved","opens_with":["a"],"relies_on":[]}', 'one new key suffices for two alternatives');
SELECT t_assert(stack_match_conditions('[["a","b"],["a","c"]]',ARRAY['a','b','c'])
  @> '{"state":"supported","relies_on":["a"],"opens_with":[]}', 'only the shared key can close all routes');
SELECT t_assert(stack_match_conditions('[["a","b"],["c"]]',ARRAY['a','b','c'])
  ->'relies_on'='[]', 'independent alternative survives a withdrawal');
SELECT t_assert(stack_match_conditions('[["a","a","b"],["c","d"]]',ARRAY['a','a'],ARRAY['c'])
  @> '{"opens_with":["b"],"routes":[{"n":1,"met":["a"],"missing":["b"]},{"n":2,"state":"opposed"}]}',
  'repeated support is one key and an opposed route is not one step away');
SELECT t_assert(stack_match_conditions('[["a","b"]]',ARRAY['a'],ARRAY['a'])
  @> '{"state":"disputed","opens_with":[],"routes":[{"disputed":["a"],"missing":["b"]}]}','conflict is distinct from absence');
SELECT t_assert(stack_match_conditions('[["a","b"]]',ARRAY['a'],ARRAY['b'])
  @> '{"state":"opposed","opens_with":[]}', 'explicit counterevidence');
SELECT t_assert(stack_match_conditions('[["a","b"]]',ARRAY[]::text[])
  @> '{"state":"unresolved","opens_with":[]}', 'two missing conditions cannot be resolved by adding one');

-- A dataset can itself be the basis of another. The third witness shares a
-- project but does not belong to a qualifying visit. Its offer cannot leak in.
\set stages '[{"grain":"visit","routes":[["tool","operator"]]},{"grain":"project","routes":[["offer"],["appointment"]]},{"grain":"source","routes":[["tool"]]}]'
\set records '[{"id":"a","subjects":{"visit":"one","project":"p","source":"1"},"keys":["tool"]},{"id":"b","subjects":{"visit":"one","project":"p","source":"2"},"keys":["operator"]},{"id":"c","subjects":{"visit":"two","project":"p","source":"3"},"keys":["offer"]},{"id":"d","subjects":{"visit":null,"project":"p","source":"4"},"keys":["appointment"]}]'
SELECT t_assert((SELECT count(*)=3 AND count(*) FILTER(WHERE step_no=3)=0 AND
  bool_or(step_no=2 AND members=ARRAY['a','b'] AND verdict @> '{"state":"unresolved","opens_with":["appointment","offer"]}')
  FROM stack_match_cohorts(:'stages',:'records')), 'only the prior witnesses can enter the second calculation');
SELECT t_assert((SELECT count(*) FILTER(WHERE step_no=3)=2 AND
  bool_or(step_no=3 AND subject='1' AND members=ARRAY['a'] AND verdict->>'state'='supported')
  FROM stack_match_cohorts(:'stages',jsonb_set(:'records','{1,keys}','["operator","appointment"]'))),
  'an additional fact on an existing member opens a downstream route');
SELECT t_assert((SELECT count(*) FILTER(WHERE step_no>1)=0 AND
  bool_or(subject='one' AND verdict->>'state'='disputed')
  FROM stack_match_cohorts(:'stages',jsonb_set(:'records','{1,opposed}','["tool"]'))),
  'contradictory witnesses in one visit cannot silently advance any of its members');
SELECT t_assert(NOT EXISTS(SELECT FROM stack_match_cohorts(:'stages','[]')), 'no invented subjects in an empty scope');
SELECT t_assert((SELECT count(*) FILTER(WHERE step_no=3)=2 AND
  bool_or(step_no=2 AND selected AND verdict->>'state'='unresolved' AND members=ARRAY['a','b'])
  FROM stack_match_cohorts(jsonb_set(:'stages','{1,carry}','"one_missing"'),:'records')),
  'follow a gap without turning the source into a match or admitting a sibling');
SELECT t_assert(NOT EXISTS(SELECT FROM stack_match_cohorts(jsonb_set(:'stages','{0,carry}','"one_missing"'),:'records')
  WHERE step_no>1), 'two missing terms do not pass through a one-term gap');
SELECT t_assert((SELECT count(*) FILTER(WHERE step_no=2)=1 AND
  bool_or(step_no=1 AND selected AND verdict->>'state'='disputed')
  FROM stack_match_cohorts(jsonb_set(:'stages','{0,carry}','"disputed"'),jsonb_set(:'records','{1,opposed}','["tool"]'))),
  'explicitly follow disputed evidence without giving it positive support');
DO $$
BEGIN
  PERFORM stack_match_cohorts('[{"grain":"one","routes":[["x"]],"carry":"unseen"}]','[]');
  RAISE EXCEPTION 'expected unknown branch rejection';
EXCEPTION WHEN invalid_parameter_value THEN NULL;
END $$;
DO $$
DECLARE r jsonb;
BEGIN
  FOREACH r IN ARRAY ARRAY[
    '[{"id":"a","subjects":{},"keys":[]},{"id":"a","subjects":{},"keys":[]}]'::jsonb,
    '[{"id":"a","subjects":{"visit":[1]},"keys":["x"]}]','[{"id":"a","subjects":{},"keys":[null]}]',
    '[{"id":"a","subjects":{},"keys":[],"opposed":[true]}]','[{"subjects":{},"keys":[]}]'
  ] LOOP
    BEGIN
      PERFORM stack_match_cohorts('[{"grain":"visit","routes":[["x"]]}]',r);
      RAISE EXCEPTION 'expected malformed record rejection';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  END LOOP;
END $$;
DO $$
DECLARE v jsonb;
BEGIN
  FOREACH v IN ARRAY ARRAY[NULL::jsonb,'{}','[]','[[]]','[[""]]','[[" key"]]','[[null]]','[["a",{}]]',
    '[[1]]','["key"]','[["a","b","c","d","e","f","g","h","i"]]'] LOOP
    BEGIN
      PERFORM stack_match_conditions(v,'{}');
      RAISE EXCEPTION 'expected malformed question rejection';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  END LOOP;
END $$;

\set me '10000000-0000-0000-0000-00000000000a'
\set theirs '10000000-0000-0000-0000-00000000000b'
\set car '40000000-0000-0000-0000-000000000001'
\set other '40000000-0000-0000-0000-000000000002'
\set first '50000000-0000-0000-0000-000000000001'
\set second '50000000-0000-0000-0000-000000000002'
\set same '{"grain":"vehicle_day","zone":"America/Los_Angeles","routes":[["skill:welding.tig","session:start"]],"subject":"2023-03-01@40000000-0000-0000-0000-000000000001"}'
SELECT t_assert(NOT has_function_privilege('anon','photo_work_proof_read(uuid,date,date,jsonb)','EXECUTE')
    AND NOT has_function_privilege('service_role','photo_work_proof_read(uuid,date,date,jsonb)','EXECUTE')
    AND NOT has_function_privilege('authenticated','stack_match_conditions(jsonb,text[],text[])','EXECUTE'),
    'the expression helper is internal and only signed-in callers can request this projection');
SELECT t_assert(NOT has_function_privilege('authenticated','stack_match_cohorts(jsonb,jsonb)','EXECUTE'),
    'cohort evaluator has no app grant');
SET ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"10000000-0000-0000-0000-00000000000a","role":"authenticated"}',false);
DO $$
DECLARE q jsonb;
BEGIN
  BEGIN
    PERFORM photo_work_proof_read('10000000-0000-0000-0000-00000000000b',current_date,current_date,'{}');
    RAISE EXCEPTION 'expected account rejection';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  FOREACH q IN ARRAY ARRAY['{"grain":"image","zone":"UTC","routes":[]}'::jsonb,
    '{"grain":"day","zone":"UTC","routes":[["arbitrary"]]}',
    '{"grain":"day","zone":"UTC","routes":[["photo:any"]],"within":[{"grain":"person","routes":[["photo:any"]]}]}',
    '{"grain":"day","zone":"UTC","routes":[["photo:any"]],"within":[{"grain":"vehicle","routes":[["unknown"]]}]}',
    '{"grain":"day","zone":"UTC","routes":[["photo:any"]],"include_endpoints":"false"}',
    '{"grain":"day","zone":"UTC","routes":[["photo:work"]],"operation":"buy"}',
    '{"grain":"day","zone":"unknown/zone","routes":[["photo:work"]]}'] LOOP
    BEGIN
      PERFORM photo_work_proof_read(auth.uid(),'2090-01-01','2090-02-01',q);
      RAISE EXCEPTION 'expected refusal even with no readings';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  END LOOP;
END $$;
SELECT photo_work_proof_read(:'me','2023-01-01','2023-12-31',:'same') AS before_match \gset
SELECT t_assert(:'before_match'::jsonb @> '{"coverage":{"photos":3,"unlinked":1,"subjects":1,"supported":0},
  "detail":{"verdict":{"opens_with":["session:start"]}}}', 'unassigned photo stays outside vehicle groups');
RESET ROLE;

-- Different account and project do not count. A day label and a frame reference can disagree.
INSERT INTO work_sessions(id,user_id,vehicle_id,session_date,start_image_id,session_type) VALUES
  (gen_random_uuid(),:'theirs',:'car','2023-03-01',:'second','auto_detected'),
  (gen_random_uuid(),:'me',:'other','2023-03-01',:'second','auto_detected'),
  (gen_random_uuid(),:'me',:'car','2023-03-02',:'first','capture_derived');
SET ROLE authenticated;
SELECT photo_work_proof_read(:'me','2023-01-01','2023-12-31',:'same') AS after_match \gset
SELECT t_assert(:'after_match'::jsonb @> '{"coverage":{"supported":1},"detail":{"readings":2,"sources":[
  {"image_id":"50000000-0000-0000-0000-000000000001","sessions":[{"kind":"session:start","date":"2023-03-02"}]}]}}'
  AND :'after_match'::jsonb #> '{detail,sources,1,sessions}'='[]'
  AND jsonb_array_length(:'after_match'::jsonb #> '{detail,sources,0,sessions}')=1,
  'new evidence opens the same question with only the exact, permitted link');
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',(:'same'::jsonb || '{"grain":"image"}'))
  #>>'{coverage,supported}'='1','only one source photo is an endpoint');
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',(:'same'::jsonb || '{"grain":"day"}'))
  #>>'{coverage,subjects}'='2','when asking about days, retain unlinked photos');
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',
  '{"grain":"image","zone":"America/Los_Angeles","include_endpoints":true,"routes":[["session:start"]],"within":[{"grain":"vehicle_day","routes":[["skill:welding.tig","session:start"]]}]}')
  @> '{"coverage":{"photos":3,"included_photos":2,"endpoint_only":0,"supported":1},"stages":[{"supported":1,"retained":2}]}',
  'switching from day and vehicle to image does not reuse a session as a second photo');
RESET ROLE;

-- The existing writer supersedes the first reading. A second reading on the same
-- vehicle and day still supports the skill, but no single frame supports both.
SELECT set_config('request.jwt.claims','{"role":"service_role"}',false);
SELECT record_photo_work_readings(:'me','[{"image_id":"50000000-0000-0000-0000-000000000001","tier":2,
  "model":"fixture","reading":{"objects":[],"commerce":{},"work":{"activity":"teardown","skill_keys":["removal","removal"]}}}]');
SET ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"10000000-0000-0000-0000-00000000000a","role":"authenticated"}',false);
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',:'same') #>>'{coverage,supported}'='1'
  AND photo_work_proof_read(:'me','2023-01-01','2023-12-31',(:'same'::jsonb || '{"grain":"image"}'))
  #>>'{coverage,supported}'='0','same-day support survives and single-image support is withdrawn');
RESET ROLE;
-- The second frame is re-read as an inspection via the same superseding writer.
SELECT set_config('request.jwt.claims','{"role":"service_role"}',false);
SELECT record_photo_work_readings(:'me','[{"image_id":"50000000-0000-0000-0000-000000000002","tier":2,
  "model":"fixture","reading":{"objects":[],"commerce":{},"work":{"activity":"inspection","skill_keys":[]}}}]');
SET ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"10000000-0000-0000-0000-00000000000a","role":"authenticated"}',false);
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',:'same')
  @> '{"matches":[],"detail":{"readings":1,"verdict":{"opens_with":["skill:welding.tig"]}}}', 'withdrawn frame closes last route');
RESET ROLE;
-- A pointer can survive withdrawal of an interpretation. Its photo can be
-- browsed independently. Do not copy any of the past skill or activity labels.
INSERT INTO work_sessions(id,user_id,vehicle_id,session_date,end_image_id,session_type) VALUES
  (gen_random_uuid(),:'me',:'car','2023-03-01',:'second','auto_detected');
SET ROLE authenticated;
SELECT photo_work_proof_read(:'me','2023-01-01','2023-12-31',
  '{"grain":"image","zone":"UTC","include_endpoints":true,"routes":[["session:end"]],"subject":"50000000-0000-0000-0000-000000000002"}') AS late \gset
SELECT t_assert(:'late'::jsonb @> '{"coverage":{"labeled_photos":2,"photos":3,"endpoint_only":1,"supported":1},
    "years":[{"year":2023,"photos":3,"labeled":2,"matched":1}],
    "detail":{"sources":[{"reading_id":null,"pass":null,"keys":["session:end"],"sessions":[{"kind":"session:end"}]}]}}'
    AND NOT (:'late'::jsonb #> '{detail,sources,0,keys}' ? 'photo:work')
    AND NOT (:'late'::jsonb #> '{detail,sources,0,keys}' ? 'skill:welding.tig'),
    'a session endpoint alone is not a work reading');
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',
  '{"grain":"image","zone":"UTC","routes":[["session:end"]]}')
  @> '{"coverage":{"labeled_photos":2,"photos":2,"endpoint_only":0,"supported":0}}',
  'endpoint-only photos are opt-in');
SELECT t_assert(photo_work_proof_read(:'me','2023-01-01','2023-12-31',
  '{"grain":"day","zone":"UTC","include_endpoints":true,"routes":[["session:end"]],
    "within":[{"grain":"image","routes":[["photo:work"]],"carry":"one_missing"}]}')
  @> '{"coverage":{"photos":3,"included_photos":1,"supported":1},
        "stages":[{"subjects":3,"supported":2,"selected":1,"retained":1}]}',
  'a missing work label can start a question about exact session links');
RESET ROLE;
\ir ../rollbacks/20261216170100_stack_condition_matches_down.sql
SELECT t_assert(to_regprocedure('public.photo_work_proof_read(uuid,date,date)') IS NOT NULL AND
                to_regprocedure('public.photo_work_proof_read(uuid,date,date,jsonb)') IS NULL, 'rollback preserves earlier API');
