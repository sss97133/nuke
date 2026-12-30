-- Stand-ins for pg_cron and the job register in disposable databases. They refuse what the live ones refuse: on 2026-12-30 a migration passed its contract
-- on a register that accepted anything, and failed on production. Loaded with \ir from a contract or another fixture; never applied anywhere else.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
-- As pg_cron 1.6: a name that is scheduled already takes the new schedule and command and keeps its id.
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
-- As live: a job is registered once and its row stays. Registering it again is an error; what changes is its budget, and only on a registered job.
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text NOT NULL, purpose text NOT NULL, max_runtime_ms integer NOT NULL, max_runs_per_hour integer NOT NULL,
  max_failure_rate numeric NOT NULL, failure_window interval NOT NULL, max_daily_db_share numeric NOT NULL, budget_basis text NOT NULL, budget_set_by text NOT NULL,
  failure_is_signal boolean NOT NULL, min_runs_for_rate integer NOT NULL, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS public.job_registry LANGUAGE sql AS $$
  INSERT INTO public.job_registry VALUES (p_jobname, p_owner, p_purpose, p_max_runtime_ms, p_max_runs_per_hour, p_max_failure_rate, p_failure_window,
    p_max_daily_db_share, p_budget_basis, p_actor, p_failure_is_signal, p_min_runs_for_rate, p_defined_in) RETURNING * $$;
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric,
  p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT NULL,
  p_min_runs_for_rate integer DEFAULT NULL) RETURNS public.job_registry LANGUAGE plpgsql AS $$
DECLARE v_row public.job_registry;
BEGIN
  UPDATE public.job_registry g SET max_runtime_ms = p_max_runtime_ms, max_runs_per_hour = p_max_runs_per_hour, max_failure_rate = p_max_failure_rate,
    failure_window = p_failure_window, max_daily_db_share = p_max_daily_db_share, budget_basis = p_budget_basis, budget_set_by = p_actor,
    failure_is_signal = coalesce(p_failure_is_signal, g.failure_is_signal), min_runs_for_rate = coalesce(p_min_runs_for_rate, g.min_runs_for_rate)
   WHERE g.jobname = p_jobname RETURNING * INTO v_row;
  IF v_row.jobname IS NULL THEN RAISE EXCEPTION 'job % is not registered', p_jobname USING ERRCODE = 'P0002'; END IF;
  RETURN v_row;
END $$;
