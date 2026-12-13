-- Fresh disposable PG17 only. Exercise the accepted provider, customer and
-- signed quote path. No invoice, checkout, processor receipt or disbursement.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires a fresh disposable dm_ database';
  END IF;
END $$;
\ir test_start_work.sql

SELECT s.work_order_id AS job, s.quote_id AS quote, s.signer_user_id AS provider,
       q.lines AS lines, w.customer_id AS customer
FROM public.work_order_work_starts s JOIN public.work_orders w ON w.id=s.work_order_id
JOIN public.work_order_quotes q ON q.id=s.quote_id
WHERE w.vehicle_id='e7300000-0000-0000-0000-000000000003' AND s.terms_basis='accepted_quote' \gset demo_

SET ROLE authenticated;
SELECT t_as(:'demo_provider');
SELECT issue_work_order_quote(:'demo_job',:'demo_lines'::jsonb,NULL,NULL,:'demo_quote',
       '["photos_in_window"]'::jsonb) AS offer \gset
SELECT t_as(:'demo_customer');
SELECT accept_work_order_quote((:'offer'::jsonb->>'quote_id')::uuid,:'offer'::jsonb->>'quote_hash');
RESET ROLE;

-- Use the two attached images in the existing fixture. Project receipt at
-- attachment time and test missing, outside and in-window capture clocks.
ALTER TABLE public.vehicle_images RENAME TO photo_clock_fixture;
CREATE VIEW public.vehicle_images AS
 SELECT vi.id,vi.vehicle_id,
    CASE current_setting('fixture.capture',true)
      WHEN 'in_window' THEN ea.attached_at
      WHEN 'before' THEN ea.attached_at - interval '100 days'
      WHEN 'after' THEN ea.attached_at + interval '100 days'
      WHEN 'original' THEN vi.taken_at END AS taken_at,
    vi.is_external,vi.user_id,vi.vision_gate_status,vi.image_url,
    ea.attached_at AS created_at,vi.is_sensitive,vi.is_superseded,vi.source
 FROM public.photo_clock_fixture vi
 JOIN public.work_order_evidence_images ei ON ei.image_id=vi.id
 JOIN public.work_order_evidence_attachments ea ON ea.id=ei.attachment_id
 WHERE ea.work_order_id=:'demo_job';
CREATE TEMP VIEW evaluation AS SELECT public.work_order_release_evaluation(:'demo_job') AS result;
CREATE TEMP VIEW release_reader AS SELECT pg_get_functiondef(oid) AS body, proacl AS acl,
 prosecdef AS definer, proconfig AS config FROM pg_proc WHERE oid='public.work_order_release_evaluation(uuid)'::regprocedure;
CREATE TEMP TABLE baseline AS SELECT * FROM release_reader;
SET fixture.capture='missing';
SELECT t_assert((SELECT count(*)=2 AND count(taken_at)=0 AND count(created_at)=2 FROM public.vehicle_images)
 AND (SELECT result @> '{"declared_by":"accepted_quote","conditions":[{"key":"photos_in_window","met":true}],
                        "payment_authorized":false,"disbursement":"not_performed"}' FROM evaluation),
 'Reproduced false positive with attachment time alone. No payment authorized');

\ir ../migrations/20261213180900_release_photo_clock.sql
\ir ../migrations/20261213180900_release_photo_clock.sql
SELECT t_assert((SELECT result @> '{"conditions":[{"key":"photos_in_window","met":false}],
   "met":false,"payment_authorized":false,"disbursement":"not_performed"}' FROM evaluation),
   'No capture time keeps the photo condition unmet');
SET fixture.capture='before';
SELECT t_assert((SELECT result @> '{"conditions":[{"key":"photos_in_window","met":false}]}' FROM evaluation),
  'Earlier capture with an in-window upload is insufficient');
SET fixture.capture='after';
SELECT t_assert((SELECT result @> '{"conditions":[{"key":"photos_in_window","met":false}]}' FROM evaluation),
  'Future capture cannot qualify');
SET fixture.capture='in_window';
SELECT t_assert((SELECT result @> '{"conditions":[{"key":"photos_in_window","met":true}],
   "met":false,"payment_authorized":false,"disbursement":"not_performed"}' FROM evaluation),
   'Recorded in-window capture still qualifies only the photo condition');
SELECT t_assert((SELECT a.acl=b.acl AND a.definer=b.definer AND a.config=b.config
 FROM release_reader a, baseline b), 'Reader grants and security configuration preserved');
\ir ../rollbacks/20261213180900_release_photo_clock_down.sql
\ir ../rollbacks/20261213180900_release_photo_clock_down.sql
SELECT t_assert((SELECT a=b FROM release_reader a, baseline b), 'Exact reader rollback');
