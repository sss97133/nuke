-- Reverts 20261225003000: takes "background": true out of the same seven cron commands. The functions still
-- accept calls without the flag and answer them in full. A command that is neither form stops the whole script.
SET lock_timeout = '2s';
SET statement_timeout = '10s';

DO $mig$
DECLARE
  t record;
  j cron.job%ROWTYPE;
  plain text;    -- the command as read from cron.job on 2026-12-24
  flagged text;  -- the same command with the flag
  wanted text;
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
    wanted := plain;
    CONTINUE WHEN j.command = wanted;
    PERFORM cron.alter_job(job_id := j.jobid, command := wanted);
    IF NOT EXISTS (SELECT FROM cron.job c WHERE c.jobid = j.jobid AND c.jobname = j.jobname AND c.schedule = j.schedule
                   AND c.active = j.active AND c.command = wanted) THEN
      RAISE EXCEPTION 'cron job % changed in more than its command', t.jobname;
    END IF;
    INSERT INTO public.ops_cron_change_log(jobid, jobname, change, reason, revert_sql)
    VALUES (j.jobid, j.jobname, 'body loses "background": true',
      'Rollback of 20261225003000: the caller waits for the full answer again.',
      format('SELECT cron.alter_job(job_id := %s, command := %L);', j.jobid, j.command));
  END LOOP;
END
$mig$;
