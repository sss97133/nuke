-- A refused BaT capture waits 30 to 60 days; every other completion is unchanged.
\set ON_ERROR_STOP on
\ir helpers/bat_sale_intake_fixture.sql
\ir ../migrations/20261008001520_automate_bat_archived_sale_intake.sql
CREATE TEMP TABLE acl AS SELECT proacl::text a, prosecdef d, proconfig::text c FROM pg_proc
 WHERE oid='finish_bat_sale_snapshot(uuid,text,text,uuid,text)'::regprocedure;
\ir ../migrations/20261222193000_space_out_refused_bat_sale_rechecks.sql
\ir ../migrations/20261222193000_space_out_refused_bat_sale_rechecks.sql
SELECT fixture_assert((SELECT a IS NOT DISTINCT FROM proacl::text AND d=prosecdef AND c=proconfig::text
 FROM pg_proc,acl WHERE oid='finish_bat_sale_snapshot(uuid,text,text,uuid,text)'::regprocedure),'grants, definer and settings kept');
SELECT fixture_capture(i) FROM generate_series(1,30) i;
SELECT fixture_assert((SELECT bool_and(finish_bat_sale_snapshot(id,'w','skipped',NULL,'current_sourced_sale_unknown'))
 FROM claim_bat_sale_snapshots('w',20)),'refusals finish');
SELECT fixture_assert((SELECT count(*)>0 AND bool_and(attempts=0 AND completed_at IS NOT NULL AND locked_by IS NULL
 AND next_attempt_at>=now()+interval '29 days 23 hours' AND next_attempt_at<now()+interval '60 days')
 FROM derivation_queue WHERE status='skipped'),'a refusal waits 30 to 60 days');
SELECT fixture_assert((SELECT count(DISTINCT next_attempt_at::date)>5 FROM derivation_queue WHERE status='skipped'),
 'rechecks are spread out');
SELECT fixture_assert((SELECT bool_and(q.status<>'skipped' OR q.next_attempt_at<=now()) FROM derivation_queue q
 JOIN claim_bat_sale_snapshots('w2',1) c ON c.id=q.id),'a waiting refusal is not claimed again');
SELECT fixture_assert((SELECT finish_bat_sale_snapshot(id,'w2','retry',NULL,'transient_failure') FROM derivation_queue
 WHERE locked_by='w2'),'retry finishes');
SELECT fixture_assert((SELECT next_attempt_at BETWEEN now()+interval '14 minutes' AND now()+interval '16 minutes'
 FROM derivation_queue WHERE error_message='transient_failure'),'a transient retry still waits 15 minutes');
UPDATE derivation_queue SET next_attempt_at=now() WHERE id=(SELECT id FROM derivation_queue WHERE status='skipped' LIMIT 1);
SELECT fixture_assert((SELECT count(*)=1 FROM derivation_queue WHERE status='skipped' AND next_attempt_at<=now()),'one refusal due');
SELECT fixture_assert((SELECT count(*)>0 FROM claim_bat_sale_snapshots('w3',20)),'due work is claimed');
SELECT fixture_assert((SELECT count(*)=0 FROM derivation_queue WHERE status='skipped' AND next_attempt_at<=now()),'a due refusal is read again');
