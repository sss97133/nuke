-- Replay the listing-paper classifier against synthetic receipts on disposable PG17.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database required'; END IF;
END $$;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role BYPASSRLS;
CREATE TABLE receipt_line_systems(system_key text PRIMARY KEY);
CREATE TABLE labor_operations(code text PRIMARY KEY);
CREATE TABLE receipt_line_rules(rule_id text PRIMARY KEY, classifier text, status text, field text,
 scope_vendor_pattern text, scope_make text, scope_year_min integer, scope_year_max integer, pattern text,
 priority integer, system_key text, operation_code text);
CREATE TABLE vehicles(id uuid PRIMARY KEY);
CREATE TABLE listing_papers(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES vehicles(id), sell_event_id uuid, paper_date date,
 superseded_by uuid, disposition text);
CREATE TABLE listing_paper_jobs(paper_id uuid, job_no smallint, label text, total_usd numeric, hours numeric,
 system_key text, PRIMARY KEY(paper_id,job_no));
INSERT INTO receipt_line_systems VALUES ('brakes');
INSERT INTO labor_operations VALUES ('pads');
INSERT INTO receipt_line_rules(rule_id,classifier,status,field,pattern,priority,system_key,operation_code) VALUES
 ('s','system','active','description','brake',1,'brakes',NULL),
 ('o','labor_operation','active','description','pads',1,NULL,'pads');
INSERT INTO vehicles VALUES ('00000000-0000-4000-8000-000000000001');
INSERT INTO listing_papers(id,vehicle_id,disposition) SELECT paper, v.id, state FROM vehicles v CROSS JOIN
 (VALUES ('00000000-0000-4000-8000-000000000002'::uuid,'admitted'),
         ('00000000-0000-4000-8000-000000000003'::uuid,'pending')) p(paper,state);
INSERT INTO listing_paper_jobs(paper_id,job_no,label,system_key) SELECT id,1,'Brake pads','brakes' FROM listing_papers;
GRANT SELECT ON listing_papers,listing_paper_jobs TO service_role;
\ir ../migrations/20261218041000_listing_paper_job_edges.sql
-- Check installation before another insert can refresh the entire paper.
SET ROLE service_role;
DO $$ BEGIN
 IF (SELECT count(*) FROM v_listing_paper_job_keys) <> 1 OR NOT EXISTS (
   SELECT FROM v_listing_paper_job_keys WHERE paper_id='00000000-0000-4000-8000-000000000002'
    AND job_no=1 AND operation_code='pads' AND rule_system_key='brakes' AND gap='none')
 THEN RAISE EXCEPTION 'expected install-time classification of the admitted paper only'; END IF;
END $$;
RESET ROLE;
-- Later lines exercise the statement trigger.
INSERT INTO listing_paper_jobs(paper_id,job_no,label,system_key)
 SELECT id,n,label,reader FROM listing_papers CROSS JOIN
 (VALUES (2,'Brake check','brakes'),(3,'Brake pads','steering'),(4,'Other',NULL)) t(n,label,reader);
SET ROLE service_role;
DO $$ BEGIN
 IF (SELECT array_agg(gap ORDER BY job_no) FROM v_listing_paper_job_keys) IS DISTINCT FROM
    ARRAY['none','no_operation','system_disagrees','no_system_rule']
    OR EXISTS (SELECT FROM v_listing_paper_job_keys WHERE paper_id IS DISTINCT FROM '00000000-0000-4000-8000-000000000002'::uuid)
 THEN RAISE EXCEPTION 'expected one admitted paper with four classified lines'; END IF;
 IF has_table_privilege('anon','v_listing_paper_job_keys','SELECT')
   OR has_table_privilege('authenticated','v_listing_paper_job_keys','SELECT')
 THEN RAISE EXCEPTION 'classification view should stay service-only'; END IF;
END $$;
RESET ROLE;
