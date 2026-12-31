-- Fresh disposable PG17 only. Exercise a real signed start, then replay hypothetical
-- operation receipts. No payment calls, production objects, or claims about a real vehicle.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_' OR to_regclass('public.work_orders') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires a fresh disposable dm_ database';
  END IF;
END $$;
\ir test_start_work.sql

BEGIN;
SET LOCAL TIME ZONE 'UTC';

-- The accepted change order also has a coolant fee. A milestone applies only
-- to the named operation. Use the same assignment resolution as start_work.
CREATE TEMP TABLE current_start AS
SELECT s.work_order_id AS job, s.assignment_id AS assignment, w.vehicle_id AS vehicle,
       s.id AS start_id, s.signer_user_id AS provider, w.customer_id AS customer,
       s.terms_hash AS terms, s.started_at AS t0, li.id AS op, (l->>'amount')::numeric AS amount,
       public.work_order_release_evaluation(w.id) AS actual,
       public.s_jp(w.id)#>>'{stages,execution,attached_evidence,images}' AS attachments
FROM public.work_order_work_starts s
JOIN public.work_orders w ON w.id = s.work_order_id
JOIN LATERAL public.work_order_accepted_providers(w.id) a
  ON a.assignment_id = s.assignment_id AND a.account_id = s.signer_user_id
JOIN public.work_order_quotes q ON q.id = s.quote_id AND q.work_order_id = w.id AND q.quote_hash = s.terms_hash
JOIN public.work_order_quote_acceptances c
  ON c.work_order_id = w.id AND c.quote_id = q.id AND c.quote_hash = q.quote_hash
  AND c.signer_user_id = w.customer_id AND c.signed_at <= s.started_at
CROSS JOIN LATERAL jsonb_array_elements(q.lines) l
JOIN public.work_order_line_items li ON li.work_order_id = w.id AND li.id = (l->>'ref_id')::uuid
WHERE w.vehicle_id = 'e7300000-0000-0000-0000-000000000003'
  AND s.terms_basis = 'accepted_quote' AND s.started_at <= s.recorded_at
  AND public.work_order_quote_state(w.id)#>>'{acceptance,state}' = 'accepted'
  AND public.work_order_quote_state(w.id)#>>'{current_quote,quote_id}' = q.id::text
  AND public.work_order_start_terms(s.signer_user_id,w.id)->>'terms_hash' = s.terms_hash
  AND l->>'ref_kind' = 'operation' AND l->>'currency' = 'USD' AND l->>'pricing_basis' = 'flat';

SELECT t_assert((SELECT count(*) = 1 AND bool_and(amount = 300 AND attachments = '2'
  AND actual @> '{"payment_authorized":false,"disbursement":"not_performed","met":false,"declared_terms":null}')
  FROM current_start), 'One current K10 operation, two generic photos, no agreed release terms or payment');

-- Specimen agreement only. A production writer must independently authenticate
-- agreement, capture clock, byte identity, verifier, consent and completion.
-- This test exercises the semantics after those checks, never their authenticity.
CREATE TEMP VIEW agreement AS
SELECT *, t0 + interval '60 min' AS due, t0 + interval '65 min' AS receipt_cutoff,
       jsonb_build_array(job,vehicle,assignment,start_id,provider,op,terms,t0,
                         60,5,amount,'USD','before:photo,during:video,after:photo') AS scope
FROM current_start;

CREATE TEMP TABLE scenarios AS
SELECT test_case, expected FROM (VALUES
 ('on_time','ready_for_review'), ('retry','ready_for_review'), ('boundary','ready_for_review'),
 ('unsigned','no_window'), ('changed_quote','scope_changed'), ('missing_video','incomplete'),
 ('missing_clock','incomplete'), ('before_start','incomplete'), ('wrong_operation','incomplete'),
 ('wrong_provider','incomplete'), ('wrong_vehicle','incomplete'), ('wrong_job','incomplete'),
 ('late_upload','incomplete'), ('late_capture','incomplete'), ('ends_late','incomplete'),
 ('empty_video','incomplete'), ('same_bytes','incomplete'), ('out_of_order','incomplete'),
 ('future_capture','incomplete'), ('private_media','incomplete'), ('unverified','incomplete'),
 ('untrusted_clock','incomplete'), ('conflict','conflicting_receipt'), ('dispute','disputed'),
 ('no_signoff','awaiting_acceptance'), ('stale_signoff','awaiting_acceptance'),
 ('no_completion','awaiting_completion'), ('no_reserve','funding_unconfirmed')
) cases(test_case,expected);

-- Times are offsets from the provider's recorded start, independent of upload.
-- Content keys below are synthetic stand-ins for verified digests.
CREATE TEMP VIEW receipts AS
SELECT test_case, stage AS receipt_id, stage, kind,
       CASE WHEN stage <> 'during' THEN scope ELSE CASE test_case
         WHEN 'wrong_job' THEN scope - 0 WHEN 'wrong_vehicle' THEN scope - 1
         WHEN 'wrong_provider' THEN scope - 4 WHEN 'wrong_operation' THEN scope - 5 ELSE scope END END AS bound_to,
       CASE WHEN test_case='same_bytes' AND stage='after' THEN 'before' ELSE stage END AS content_key,
       t0 + interval '1 minute' * CASE
         WHEN stage='before' AND test_case='before_start' THEN -1
         WHEN stage='after' THEN CASE test_case
           WHEN 'missing_clock' THEN NULL WHEN 'boundary' THEN 60 WHEN 'late_capture' THEN 61
           WHEN 'future_capture' THEN 57 WHEN 'out_of_order' THEN 10 ELSE 50 END
         WHEN stage='during' AND test_case='ends_late' THEN 59 ELSE capture END AS captured,
       interval '1 second' * CASE WHEN stage <> 'during' THEN 0 WHEN test_case='empty_video' THEN 0
         WHEN test_case='ends_late' THEN 90 ELSE 20 END AS duration,
       t0 + interval '1 minute' * CASE
         WHEN stage='after' THEN CASE test_case WHEN 'boundary' THEN 65 WHEN 'late_upload' THEN 66
           WHEN 'late_capture' THEN 62 ELSE 54 END
         WHEN stage='during' AND test_case='ends_late' THEN 61 ELSE received END AS uploaded,
       stage <> 'after' OR test_case <> 'private_media' AS permitted,
       stage <> 'after' OR test_case <> 'unverified' AS verified,
       stage <> 'after' OR test_case <> 'untrusted_clock' AS clock_checked
FROM agreement CROSS JOIN scenarios
CROSS JOIN (VALUES ('before','photo',2,3), ('during','video',22,24), ('after','photo',50,54))
  r(stage,kind,capture,received)
WHERE NOT (stage='during' AND test_case='missing_video');

-- An exact retry is the same receipt. Reassigning an ID to different
-- content holds the whole operation, even if a valid set also exists.
CREATE TEMP VIEW arrived AS
WITH delivery AS (
 SELECT * FROM receipts
 UNION
 SELECT test_case,receipt_id,stage,kind,bound_to,
        CASE WHEN test_case='conflict' THEN 'substitute' ELSE content_key END,
        captured,duration,uploaded,permitted,verified,clock_checked
 FROM receipts WHERE test_case IN ('retry','conflict') AND stage='after'
)
SELECT d.*,count(*) OVER (PARTITION BY test_case, receipt_id) > 1 AS conflict
FROM delivery d;

-- No fallback to upload time, job-wide photos, a wall-clock timeout or a
-- purported settlement. Media order refers to capture even for offline uploads.
CREATE TEMP TABLE replay AS
WITH ticks AS (
 SELECT a.*, s.test_case, minute, t0 + minute * interval '1 minute' AS as_of,
        CASE WHEN test_case <> 'unsigned' THEN scope END AS agreed,
        CASE WHEN test_case = 'changed_quote' AND minute >= 45 THEN scope - 6 ELSE scope END AS current_scope,
        CASE WHEN test_case <> 'no_completion' AND minute >= 60 THEN scope END AS completion,
        CASE WHEN test_case = 'stale_signoff' THEN scope - 6
             WHEN test_case <> 'no_signoff' AND minute >= 66 THEN scope END AS accepted,
        test_case <> 'no_reserve' AS simulated_reserve,
        test_case = 'dispute' AND minute >= 58 AS contested
 FROM agreement a CROSS JOIN scenarios s CROSS JOIN generate_series(0,75) minute
), checked AS (
 SELECT t.*, r.stage, r.content_key, r.captured, r.captured + r.duration AS ended, r.conflict,
        r.bound_to = t.agreed AND r.clock_checked AND r.permitted AND r.verified
        AND r.captured >= t.t0 AND r.captured + r.duration <= least(r.uploaded,t.due)
        AND r.uploaded <= t.receipt_cutoff AND r.content_key <> ''
        AND ((r.stage IN ('before','after') AND r.kind = 'photo' AND r.duration = interval '0')
          OR (r.stage = 'during' AND r.kind = 'video' AND r.duration > interval '0')) AS valid
 FROM ticks t LEFT JOIN arrived r ON r.test_case = t.test_case AND r.uploaded <= t.as_of
), summary AS (
 SELECT test_case,minute,amount,agreed,current_scope,completion,accepted,simulated_reserve,contested,
        as_of >= receipt_cutoff AS expired, bool_or(conflict) AS conflict,
        count(*) FILTER (WHERE valid) AS proofs, count(DISTINCT content_key) FILTER (WHERE valid) AS unique_files,
        max(captured) FILTER (WHERE valid AND stage = 'before') AS photo_start,
        min(captured) FILTER (WHERE valid AND stage = 'during') AS video_start,
        max(ended) FILTER (WHERE valid AND stage = 'during') AS video_end,
        min(captured) FILTER (WHERE valid AND stage = 'after') AS photo_end
 FROM checked
 GROUP BY test_case,minute,amount,agreed,current_scope,completion,accepted,simulated_reserve,contested,as_of,receipt_cutoff
)
SELECT test_case,minute,amount,photo_start IS NOT NULL AS before_photo,video_start IS NOT NULL AS video,
       photo_end IS NOT NULL AS after_photo,
       CASE WHEN agreed IS NULL THEN 'no_window'
            WHEN current_scope IS DISTINCT FROM agreed THEN 'scope_changed'
            WHEN contested THEN 'disputed'
            WHEN conflict THEN 'conflicting_receipt'
            WHEN (proofs = 3 AND unique_files = 3 AND photo_start < video_start AND video_end < photo_end) IS NOT TRUE
              THEN CASE WHEN expired THEN 'incomplete' ELSE 'collecting' END
            WHEN completion IS DISTINCT FROM agreed THEN 'awaiting_completion'
            WHEN accepted IS DISTINCT FROM completion THEN 'awaiting_acceptance'
            WHEN simulated_reserve IS NOT TRUE THEN 'funding_unconfirmed'
            ELSE 'ready_for_review' END AS state
FROM summary;

SELECT t_assert((SELECT count(*) = 76 * (SELECT count(*) FROM scenarios)
  AND bool_and(minute >= 66 OR state <> 'ready_for_review')
  AND bool_and(minute < 66 OR state = expected)
  AND bool_and(test_case IN ('on_time','retry','boundary') OR state <> 'ready_for_review')
  FROM replay JOIN scenarios USING (test_case)), 'Every minute and fault, including repeated expiry');
SELECT t_assert((SELECT bool_and(r.state = t.state AND r.before_photo = t.before_photo
  AND r.video = t.video AND r.after_photo = t.after_photo) FROM replay r JOIN replay t USING (minute)
  WHERE r.test_case = 'retry' AND t.test_case = 'on_time'), 'An exact retry changes nothing');
SELECT t_assert((SELECT array_agg(state ORDER BY minute) = ARRAY['collecting','awaiting_completion',
  'awaiting_acceptance','awaiting_acceptance','ready_for_review'] FROM replay
  WHERE test_case = 'on_time' AND minute IN (53,54,60,65,66)), 'Proof, completion, acceptance remain separate');
SELECT t_assert((SELECT bool_and(state = 'no_window' AND NOT (before_photo OR video OR after_photo))
  FROM replay WHERE test_case = 'unsigned'), 'The original job alone never satisfies these hypothetical terms');
SELECT t_assert((SELECT public.work_order_release_evaluation(job) = actual FROM current_start),
  'No change to the actual release reader');

-- Exercise the existing authenticated completion path on this same test job.
-- A job signature without any footage is possible. It cannot retroactively
-- agree to the specimen window or satisfy operation-specific media checks.
SELECT job, terms, provider, customer FROM current_start \gset demo_
SET LOCAL ROLE authenticated;
SELECT t_as(:'demo_provider');
SELECT attest_work_completion(:'demo_job',:'demo_terms','Test only','[]') AS done \gset
SELECT t_as(:'demo_customer');
SELECT accept_work_completion(:'demo_job',(:'done'::jsonb->>'completion_id')::uuid,
       :'done'::jsonb->>'completion_hash') AS signoff \gset
RESET ROLE;
SELECT t_assert(:'done'::jsonb @> '{"evidence_count":0,"payment_authorized":false}'
  AND :'signoff'::jsonb @> '{"signer_role":"customer","payment_authorized":false}'
  AND public.work_order_release_evaluation(:'demo_job')
    @> '{"met":false,"payment_authorized":false,"disbursement":"not_performed","declared_terms":null}',
  'Even signed completion here has zero proof, no contractual window and no authorization');

-- Optional local player export. No user IDs, job IDs, hashes, or media.
\if :{?delivery_export}
SELECT 'DELIVERY_PREVIEW ' || jsonb_agg(r ORDER BY test_case,minute)::text FROM replay r;
\endif
ROLLBACK;
