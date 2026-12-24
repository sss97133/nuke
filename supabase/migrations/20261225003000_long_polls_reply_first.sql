-- Seven scheduled calls stop holding up every other one.
--
-- The logs show pg_net sending nothing new until the slowest request in its batch has answered. poll-listing-feeds takes about 100 s and
-- extract-bonhams-typesense up to 118 s (2026-12-24, function logs, 24 h), so every other scheduled call waited behind
-- them. Both functions now take "background": true: answer 202 at once, then do the work. This adds that flag to the
-- body of the seven active jobs that call them for listings. Timeout and the rest of each command stay.
--
-- One schedule moves: bonhams-upcoming-roster from minute 20 to minute 14. At :20 it ran over bonhams-typesense-land,
-- which starts at :19 and takes up to 118 s. No other Bonhams caller starts between :11 and :17.
--
-- Migrations run before functions deploy. The functions live before this one read named body keys only, so they ignore
-- the flag and answer in full as before.
--
-- Each job is found by name. A command that is not the one read on 2026-12-24 stops the whole migration. A second run
-- changes nothing. Undo: supabase/rollbacks/20261225003000_long_polls_reply_first_down.sql
SET lock_timeout = '2s';
SET statement_timeout = '10s';

DO $mig$
DECLARE
  t record;
  j cron.job%ROWTYPE;
  plain text;    -- the command as read from cron.job on 2026-12-24
  flagged text;  -- the same command with the flag
  wanted text;
  at text;       -- the schedule it ends with
BEGIN
  FOR t IN SELECT * FROM (VALUES
      ('poll-craigslist', '{"source": "craigslist", "batch_size": 100}', '9f2165848ec8313157934e6c7fecffe8'),
      ('bonhams-typesense-land', '{"mode": "land", "batch_size": 100}', '2560af62e10b835cbe8e1e5247e4a771'),
      ('asset-lots-bonhams-walk', '{"mode": "art_land", "pages": 2}', 'ce451702d8ec8c1bf38cd62a2f712d44'),
      ('bonhams-upcoming-roster', '{"mode": "upcoming"}', '0ed5121b29a172f5a680aed0d6f1da33'),
      ('bonhams-settle-ended', '{"mode": "settle", "sales": 4}', '58deaff0d5b7815c64fef399d6faba5b'),
      ('bonhams-sale-roster', '{"mode": "sale_roster", "since_days": 60, "until_days": 120}', 'a288511834337b9837e841367a4af378'),
      ('bonhams-car-census', '{"mode": "car_census"}', '011040856996d1dc859c241a0283d618')
    ) v(jobname, body, plain_md5)
  LOOP
    SELECT * INTO STRICT j FROM cron.job WHERE jobname = t.jobname;
    plain := replace(j.command, ', "background": true}''::jsonb', '}''::jsonb');
    flagged := replace(plain, t.body, left(t.body, -1) || ', "background": true}');
    IF md5(plain) <> t.plain_md5 OR flagged = plain OR j.command NOT IN (plain, flagged) THEN
      RAISE EXCEPTION 'cron job % does not hold the command this migration was written for; read it again first', t.jobname;
    END IF;
    at := j.schedule;
    IF t.jobname = 'bonhams-upcoming-roster' THEN
      IF j.schedule NOT IN ('20 * * * *', '14 * * * *') THEN
        RAISE EXCEPTION 'cron job % does not hold the schedule this migration was written for; read it again first', t.jobname;
      END IF;
      at := '14 * * * *';
    END IF;
    wanted := flagged;
    CONTINUE WHEN j.command = wanted AND j.schedule = at;
    PERFORM cron.alter_job(job_id := j.jobid, schedule := at, command := wanted);
    IF NOT EXISTS (SELECT FROM cron.job c WHERE c.jobid = j.jobid AND c.jobname = j.jobname AND c.schedule = at
                   AND c.active = j.active AND c.command = wanted) THEN
      RAISE EXCEPTION 'cron job % did not end as this migration wrote it', t.jobname;
    END IF;
    INSERT INTO public.ops_cron_change_log(jobid, jobname, change, reason, revert_sql)
    VALUES (j.jobid, j.jobname, 'body gains "background": true' || CASE WHEN at <> j.schedule THEN format('; schedule %s -> %s', j.schedule, at) ELSE '' END,
      'The call held every other pg_net request until it answered (up to 118 s). Now it answers 202 and works on.',
      format('SELECT cron.alter_job(job_id := %s, schedule := %L, command := %L);', j.jobid, j.schedule, j.command));
  END LOOP;
END
$mig$;
