-- Disposable PG17 only. Start from the money permission contract, including
-- its empty-database guard. Restore the two later quote-kind edits on this
-- reader. The migration checks the resulting body against the deployed one.
\set ON_ERROR_STOP on
\ir test_investment_readers_money_mask.sql
RESET ROLE;
SET TIME ZONE 'UTC';
ALTER TABLE public.receipts ADD COLUMN document_kind text;
CREATE FUNCTION public.receipt_doc_kind_quoted(text) RETURNS boolean LANGUAGE sql STABLE
  AS $$ SELECT coalesce($1 = 'quote', false) $$;
DO $$
DECLARE def text := pg_get_functiondef('public.compute_vehicle_investment_proof(uuid)'::regprocedure);
BEGIN
  def := replace(def, 'FROM receipts WHERE vehicle_id = p_vehicle_id AND superseded_at IS NULL;',
    'FROM receipts WHERE vehicle_id = p_vehicle_id AND superseded_at IS NULL AND NOT public.receipt_doc_kind_quoted(document_kind);');
  EXECUTE replace(def, 'FROM receipts WHERE vehicle_id=p_vehicle_id AND superseded_at IS NULL),',
    'FROM receipts WHERE vehicle_id=p_vehicle_id AND superseded_at IS NULL AND NOT public.receipt_doc_kind_quoted(document_kind)),');
END $$;

-- Existing money contract's viewer. Separate vehicles for overlapping and
-- independent activity. Only the standing link and merge state matter here.
SET test.auth_uid = '20000000-0000-0000-0000-000000000001';
INSERT INTO public.vehicles (id, owner_id)
  SELECT md5(car)::uuid, auth.uid() FROM unnest(ARRAY['car','other','old']) car;
ALTER TABLE public.work_sessions ADD COLUMN refusal_id uuid, ADD COLUMN user_id uuid;
CREATE TABLE public.work_day_refusals (
  id uuid PRIMARY KEY, session_id uuid REFERENCES public.work_sessions(id),
  vehicle_id uuid REFERENCES public.vehicles(id), session_date date, superseded_at timestamptz);
CREATE FUNCTION public.vehicle_merge_terminal(uuid) RETURNS uuid LANGUAGE sql STABLE
  AS $$ SELECT CASE WHEN $1 = md5('old')::uuid THEN md5('car')::uuid ELSE $1 END $$;
CREATE VIEW public.vehicle_images AS
  SELECT md5(car)::uuid AS vehicle_id, '2026-01-03T00:01Z'::timestamptz + n * interval '25 minutes' AS taken_at,
         NULL::uuid AS work_session_id
    FROM unnest(ARRAY['car','other']) car CROSS JOIN generate_series(0,2) n;
DROP FUNCTION public.compute_active_minutes_burst_total(uuid,integer);
\ir helpers/compute_active_minutes_burst_live_20261014.sql
\ir ../migrations/20261014051500_burst_total_one_pass.sql

INSERT INTO public.work_sessions(id, user_id, vehicle_id, session_date, total_job_cost, owner_confirmed_at)
VALUES (md5('mine')::uuid, auth.uid(), md5('car')::uuid, '2026-01-03', 87, now());
CREATE FUNCTION pg_temp.proof(car text DEFAULT 'car') RETURNS jsonb LANGUAGE sql STABLE
  AS $$ SELECT public.compute_vehicle_investment_proof(md5(car)::uuid) $$;
SELECT public.t_assert(pg_temp.proof() #>> '{proven,confirmed_labor,value}' = '87', 'starts confirmed');
-- Model the detached state from refuse_work_sessions. At $95/hr, the old
-- reader recreates the removed $87 as projected labor (60 min x 95 x .92).
INSERT INTO public.work_day_refusals VALUES (md5('answer')::uuid, md5('mine')::uuid, md5('car')::uuid, '2026-01-03', NULL);
UPDATE public.work_sessions SET refusal_id = md5('answer')::uuid, vehicle_id = NULL, user_id = NULL WHERE id = md5('mine')::uuid;
SELECT public.t_assert(pg_temp.proof() #>> '{projected,labor,value}' = '87', 'reproduce the rebound');
CREATE TEMP TABLE baseline AS SELECT pg_temp.proof('other') AS other;
SET test.auth_uid = '';
CREATE TEMP TABLE masked AS SELECT pg_temp.proof() AS doc;
\ir ../migrations/20261230094500_work_proof_refusals.sql
\ir ../migrations/20261230094500_work_proof_refusals.sql
SELECT public.t_assert((SELECT doc = pg_temp.proof() AND doc->>'money_masked' = 'true' FROM masked),
                       'anonymous masked answer does not disclose the dispute');
SET test.auth_uid = '20000000-0000-0000-0000-000000000001';
SELECT public.t_assert((SELECT other = pg_temp.proof('other') FROM baseline), 'other vehicle untouched');
SET ROLE authenticated;
SELECT public.t_assert(pg_temp.proof() #> '{projected,labor,value}' = 'null'::jsonb
  AND pg_temp.proof() #> '{totals,invested_with_projected}' = 'null'::jsonb
  AND pg_temp.proof() #>> '{projected,labor,confidence}' = 'none'
  AND pg_temp.proof() #>> '{projected,labor,method}' NOT LIKE 'burst %'
  AND pg_temp.proof() #>> '{totals,invested_proven}' = '0', 'unknown differs from a genuine zero');
RESET ROLE;
INSERT INTO public.work_sessions(id,user_id,vehicle_id,session_date,total_job_cost,owner_confirmed_at)
VALUES (md5('theirs')::uuid,md5('worker')::uuid,md5('car')::uuid,'2026-01-03',30,now());
UPDATE public.work_day_refusals SET vehicle_id = md5('old')::uuid;
SET TIME ZONE 'America/Los_Angeles';
SELECT public.t_assert(pg_temp.proof() #>> '{proven,confirmed_labor,value}' = '30'
  AND pg_temp.proof() #>> '{totals,invested_with_attributed}' = '30'
  AND pg_temp.proof() #> '{projected,labor,value}' = 'null'::jsonb, 'merge, UTC date and other worker');
SET TIME ZONE 'UTC';
UPDATE public.work_day_refusals SET session_date = '2026-01-04';
SELECT public.t_assert(pg_temp.proof() #>> '{projected,labor,value}' = '57', 'different day without a link');
CREATE OR REPLACE VIEW public.vehicle_images AS
  SELECT md5('car')::uuid AS vehicle_id, '2026-01-03T00:01Z'::timestamptz AS taken_at, md5('mine')::uuid AS work_session_id;
SELECT public.t_assert(pg_temp.proof() #> '{projected,labor,value}' = 'null'::jsonb, 'link despite date mismatch');
UPDATE public.work_day_refusals SET superseded_at = now();
UPDATE public.work_sessions SET refusal_id = NULL, user_id = auth.uid(), vehicle_id = md5('car')::uuid WHERE id = md5('mine')::uuid;
SELECT public.t_assert(pg_temp.proof() #>> '{projected,labor,value}' = '0'
  AND pg_temp.proof() #>> '{totals,invested_with_projected}' = '117', 'undo restores both sessions');
\ir ../rollbacks/20261230094500_work_proof_refusals_down.sql
\ir ../rollbacks/20261230094500_work_proof_refusals_down.sql
\ir ../migrations/20261230094500_work_proof_refusals.sql
SELECT 'work_proof_refusals PASS' AS result;
