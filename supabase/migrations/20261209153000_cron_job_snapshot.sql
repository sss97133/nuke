-- Revert ledger for scheduled-job changes. Every cron change made in the 2026-12-09 jobs untangle
-- is preceded by a full copy of cron.job here, so any job can be put back exactly:
--   SELECT cron.alter_job(s.jobid, schedule := s.schedule, command := s.command, active := s.active)
--     FROM ops_cron_job_snapshot s WHERE s.label = 'before-untangle-2026-12-09' AND s.jobid = <id>;
CREATE TABLE IF NOT EXISTS public.ops_cron_job_snapshot (
  id bigserial PRIMARY KEY,
  taken_at timestamptz NOT NULL DEFAULT now(),
  label text NOT NULL,
  jobid bigint NOT NULL,
  jobname text,
  schedule text NOT NULL,
  active boolean NOT NULL,
  command text NOT NULL,
  note text
);
CREATE INDEX IF NOT EXISTS ops_cron_job_snapshot_label_job ON public.ops_cron_job_snapshot (label, jobid);
ALTER TABLE public.ops_cron_job_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ops_cron_job_snapshot FROM anon, authenticated;

INSERT INTO public.ops_cron_job_snapshot (label, jobid, jobname, schedule, active, command)
SELECT 'before-untangle-2026-12-09', jobid, jobname, schedule, active, command FROM cron.job
WHERE NOT EXISTS (SELECT 1 FROM public.ops_cron_job_snapshot WHERE label = 'before-untangle-2026-12-09');

-- Per-change ledger: what was changed, why, and the exact revert.
CREATE TABLE IF NOT EXISTS public.ops_cron_change_log (
  id bigserial PRIMARY KEY,
  changed_at timestamptz NOT NULL DEFAULT now(),
  jobid bigint,
  jobname text,
  change text NOT NULL,
  reason text,
  revert_sql text
);
ALTER TABLE public.ops_cron_change_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ops_cron_change_log FROM anon, authenticated;
