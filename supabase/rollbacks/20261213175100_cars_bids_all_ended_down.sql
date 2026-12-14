BEGIN;
SET LOCAL lock_timeout = '1s';
DO $guard$
DECLARE
  target cron.job%ROWTYPE;
  replacement text;
BEGIN
  SELECT * INTO STRICT target FROM cron.job WHERE jobname = 'cars-and-bids-targets-landing';
  IF md5(target.command) = '84d094178f6e293ae3488aebd50cd551' THEN RETURN; END IF;
  IF md5(target.command) <> 'c6531a9668428932e0016465b979a1cf' THEN
    RAISE EXCEPTION 'Cars and Bids job drifted. Review the current limits and handler.';
  END IF;
  replacement := replace(target.command, '{"action": "batch_all_ended", "limit": 7, "delay_ms": 2000, "max_total": 20000, "min_balance": 100, "ended_only": true}', '{"action": "batch_from_targets", "limit": 7, "delay_ms": 2000, "max_total": 20000, "min_balance": 100, "ended_only": true, "sale_since": "2026-10-19T00:00:00Z", "after_id": 1, "year_min": 1964, "year_max": 1991}');
  IF md5(replacement) <> '84d094178f6e293ae3488aebd50cd551' THEN
    RAISE EXCEPTION 'Unexpected Cars and Bids command replacement';
  END IF;
  PERFORM cron.alter_job(target.jobid, command := replacement);
END
$guard$;
DROP FUNCTION IF EXISTS public.cars_bids_unqueued_targets();
COMMIT;
