-- DISPOSABLE LOCAL DATABASE ONLY. Creates prerequisite stubs, never production.
-- Contract for 20261201113500_work_money_confirm_decisions.sql: owner-only pending reader, accept/reject decisions,
-- completion only through attest_work_completion on explicit request, and no payment or status writes.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF to_regclass('auth.users') IS NOT NULL OR to_regclass('public.work_orders') IS NOT NULL THEN
   RAISE EXCEPTION 'refusing nonempty database; use disposable local PostgreSQL';
 END IF;
END $$;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated, anon, service_role;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,year integer,make text,model text);
CREATE TABLE public.work_orders(id uuid PRIMARY KEY,vehicle_id uuid REFERENCES public.vehicles(id),title text,customer_name text,customer_email text,estimated_total numeric,currency text,created_at timestamptz,status text);
CREATE TABLE public.work_order_payments(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), work_order_id uuid, amount numeric);
CREATE FUNCTION public.work_order_viewer_slots(uuid,uuid,uuid) RETURNS TABLE(work_order_id uuid,vehicle_id uuid,slots text[]) LANGUAGE sql AS $$
 SELECT id,vehicle_id,ARRAY['org_owner'] FROM public.work_orders WHERE $1='00000000-0000-0000-0000-000000000001'::uuid AND ($2 IS NULL OR id=$2)
$$;
CREATE FUNCTION public.job_reader_is_party(text[]) RETURNS boolean LANGUAGE sql AS $$ SELECT 'org_owner'=ANY($1) $$;
-- Stand-ins for the canonical completion Sign; the stub records each call so the contract can count them.
CREATE TABLE public.attest_calls(work_order_id uuid, scope_hash text, signer uuid);
GRANT SELECT ON public.attest_calls TO authenticated;
CREATE FUNCTION public.work_order_completion_basis(uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('scope_hash', repeat('b',64)) $$;
CREATE FUNCTION public.attest_work_completion(p_work_order_id uuid, p_scope_hash text, p_note text DEFAULT NULL, p_evidence jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  IF p_scope_hash IS DISTINCT FROM repeat('b',64) THEN RAISE EXCEPTION 'scope hash mismatch'; END IF;
  INSERT INTO public.attest_calls VALUES(p_work_order_id, p_scope_hash, auth.uid());
  RETURN jsonb_build_object('completion_id', gen_random_uuid(), 'completion_hash', repeat('c',64), 'payment_authorized', false);
END $$;
\ir ../migrations/20261110032236_work_money_ingest_staging.sql
\ir ../migrations/20261201113500_work_money_confirm_decisions.sql
\ir ../migrations/20261201113500_work_money_confirm_decisions.sql
INSERT INTO auth.users VALUES('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
INSERT INTO vehicles VALUES('20000000-0000-0000-0000-000000000001',1967,'Synthetic','Coupe');
INSERT INTO work_orders VALUES
 ('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','Synthetic job A','Example Customer','customer@example.com',125,'USD','2026-10-01','in_progress'),
 ('10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','Synthetic job B','Example Customer','customer@example.com',300,'USD','2026-10-02','in_progress'),
 ('10000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000001','Synthetic job C','Other','other@example.com',90,'USD','2026-10-03','in_progress');
CREATE TEMP TABLE ids(name text PRIMARY KEY, id uuid);
GRANT SELECT ON ids TO authenticated, anon;
DO $$
DECLARE r uuid; n integer := 0; signal jsonb;
  props jsonb := '[{"work_order_id":"10000000-0000-0000-0000-000000000001","vehicle_id":"20000000-0000-0000-0000-000000000001","confidence":0.7,"reasons":["counterparty_text"],"status":"pending_confirmation"},
                   {"work_order_id":"10000000-0000-0000-0000-000000000002","vehicle_id":"20000000-0000-0000-0000-000000000001","confidence":0.4,"reasons":["counterparty_text"],"status":"pending_confirmation"}]';
BEGIN
  r:=public.work_money_run_start('00000000-0000-0000-0000-000000000001','gmail','poll','2026-10-31','2026-11-04');
  signal:='{"kind":"payment_received","direction":"inbound_claim","amountCents":12500,"currency":"USD","confidence":0.75,"reasons":["source_claim_unverified"]}';
  FOREACH n IN ARRAY ARRAY[1,2,3] LOOP
    INSERT INTO ids VALUES('s'||n, public.stage_work_money_email(r,
      jsonb_build_object('id','synthetic-'||n,'sender','customer@example.com','receivedAt',('2026-11-0'||n||'T00:00:00Z'),
        'subject','Payment received','text','Payment $125.00','attachments','[{"filename":"receipt.pdf","attachmentId":"x"}]'::jsonb),
      signal, props, repeat('a',64), 'work-money-v1'));
  END LOOP;
  PERFORM public.work_money_run_finish(r,true,3,3,'2026-11-03',NULL);
END $$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$
DECLARE p jsonb; d jsonb;
BEGIN
  p := public.work_money_pending_read(10);
  IF (p->>'total')::int <> 3 OR jsonb_array_length(p->'rows') <> 3 THEN RAISE EXCEPTION 'pending read: %', p; END IF;
  IF p->'rows'->0->>'id' <> (SELECT id::text FROM ids WHERE name='s3') THEN RAISE EXCEPTION 'not newest first'; END IF;
  IF jsonb_array_length(p->'rows'->0->'proposals') <> 2 THEN RAISE EXCEPTION 'proposals missing'; END IF;
  IF p->'rows'->0->'evidence'->'attachments' <> '["receipt.pdf"]'::jsonb THEN RAISE EXCEPTION 'evidence attachments'; END IF;
  IF p->'rows'->0->'proposals'->0->>'vehicle_label' <> '1967 Synthetic Coupe' THEN RAISE EXCEPTION 'vehicle label'; END IF;

  -- Reject: decision only.
  d := public.work_money_decide((SELECT id FROM ids WHERE name='s1'),'rejected');
  IF d->>'decision' <> 'rejected' OR (d->>'payment_recorded')::boolean THEN RAISE EXCEPTION 'reject: %', d; END IF;
  -- Idempotent replay; conflicting second decision refused.
  IF NOT (public.work_money_decide((SELECT id FROM ids WHERE name='s1'),'rejected')->>'duplicate')::boolean THEN RAISE EXCEPTION 'replay'; END IF;
  BEGIN
    PERFORM public.work_money_decide((SELECT id FROM ids WHERE name='s1'),'accepted','10000000-0000-0000-0000-000000000001');
    RAISE EXCEPTION 'expected conflict';
  EXCEPTION WHEN unique_violation THEN NULL; END;

  -- Accept without completion: links the job, no attestation.
  BEGIN
    PERFORM public.work_money_decide((SELECT id FROM ids WHERE name='s2'),'accepted','10000000-0000-0000-0000-000000000003');
    RAISE EXCEPTION 'expected unproposed job refusal';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM public.work_money_decide((SELECT id FROM ids WHERE name='s2'),'accepted');
    RAISE EXCEPTION 'expected missing job refusal';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  d := public.work_money_decide((SELECT id FROM ids WHERE name='s2'),'accepted','10000000-0000-0000-0000-000000000002');
  IF d->>'completion_id' IS NOT NULL OR (SELECT count(*) FROM public.attest_calls) <> 0 THEN RAISE EXCEPTION 'accept signed completion unasked'; END IF;

  -- Accept and mark done: exactly one canonical completion Sign, as the owner.
  d := public.work_money_decide((SELECT id FROM ids WHERE name='s3'),'accepted','10000000-0000-0000-0000-000000000001',true,'Delivered');
  IF d->>'completion_id' IS NULL THEN RAISE EXCEPTION 'completion missing: %', d; END IF;
  IF (SELECT count(*) FROM public.attest_calls WHERE signer='00000000-0000-0000-0000-000000000001') <> 1 THEN RAISE EXCEPTION 'attest count'; END IF;

  p := public.work_money_pending_read();
  IF (p->>'total')::int <> 0 OR (SELECT count(*) FROM public.work_money_pending_confirmations) <> 0 THEN RAISE EXCEPTION 'decided items still pending'; END IF;
  IF (SELECT count(*) FROM public.work_money_decisions) <> 3 THEN RAISE EXCEPTION 'owner cannot read decisions'; END IF;
  BEGIN
    INSERT INTO public.work_money_decisions(staging_id, owner_id, decision) VALUES ((SELECT id FROM ids WHERE name='s1'), auth.uid(), 'rejected');
    RAISE EXCEPTION 'client write allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;

-- Another account sees nothing and cannot decide.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$ BEGIN
  IF (public.work_money_pending_read()->>'total')::int <> 0 OR (SELECT count(*) FROM public.work_money_decisions) <> 0 THEN RAISE EXCEPTION 'cross owner leak'; END IF;
  BEGIN
    PERFORM public.work_money_decide((SELECT id FROM ids WHERE name='s1'),'rejected');
    RAISE EXCEPTION 'cross owner decide';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

SET ROLE anon;
DO $$ BEGIN
  BEGIN PERFORM public.work_money_pending_read(); RAISE EXCEPTION 'anon read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.work_money_decide(gen_random_uuid(),'rejected'); RAISE EXCEPTION 'anon decide'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

DO $$ BEGIN
  IF (SELECT count(*) FROM public.work_order_payments) <> 0 THEN RAISE EXCEPTION 'payment written'; END IF;
  IF EXISTS (SELECT 1 FROM public.work_orders WHERE status <> 'in_progress') THEN RAISE EXCEPTION 'status written'; END IF;
  IF (SELECT count(*) FROM public.work_money_staging) <> 3 THEN RAISE EXCEPTION 'staging changed'; END IF;
  BEGIN
    UPDATE public.work_money_decisions SET payment_recorded = true;
    RAISE EXCEPTION 'payment flag settable';
  EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
SELECT 'PASS: owner pending reader, accept/reject decisions, explicit completion Sign only, no payment or status writes' AS result;
