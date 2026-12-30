-- The rank is a lead. Keep the dated reading separate from the current registry.
-- Read only metadata. Never collect row samples, job commands or error messages.
WITH latest AS (
  SELECT max(measured_at) AS measured_at FROM public.stack_coverage_snapshots
), writers AS (
  -- The nightly call can move out of the slower cohort job. Check the call
  -- itself, even while paused. Never return the command, error or free text.
  SELECT j.jobname,j.schedule,j.active,j.health_status,j.last_status,j.last_run_at,
         j.last_run_at BETWEEN statement_timestamp()-interval '24 hours' AND statement_timestamp() AS within_day,
         g.action AS governor_action,g.at AS governor_at,g.budget_limit
    FROM public.v_job_health j LEFT JOIN LATERAL (
      SELECT action,at,substring(reason from '^budget breach: ([a-z_]+)$') AS budget_limit
        FROM public.job_governor_ledger
       WHERE jobid=j.jobid AND jobname=j.jobname ORDER BY at DESC,id DESC LIMIT 1
    ) g ON true
   WHERE j.jobname IN ('snapshot-stack-dominoes','snapshot-stack-coverage')
     AND j.command ~* '\msnapshot_stack_coverage[[:space:]]*\('
), registry AS (
  SELECT DISTINCT ON (stack_id) stack_id, version, status, question, who_cares, scoring,
         thesis_vein_id, thesis_vein_version
    FROM public.stacks ORDER BY stack_id, version DESC
), questions AS (
  SELECT s.stack_id, s.version, s.status, s.question, s.who_cares, s.scoring, v.pass_rule,
         s.thesis_vein_id AS vein_id, s.thesis_vein_version AS vein_version,
         ARRAY(SELECT json_build_object('layer',n.layer,'kind',n.kind,'object',n.object,
                          'declared_table',sub.declared_table,
                          'nearest_table',CASE WHEN to_regclass('public.' || sub.nearest_table) IS NOT NULL
                                               THEN sub.nearest_table END,'nearest_lacks',sub.nearest_lacks,
                          'nearest_checked_on',sub.nearest_checked_on,'worked_out_in',sub.worked_out_in,
                          'denominator',n.denominator,'fresh_within',n.fresh_within,'note',n.note)
                 FROM public.stack_needs n LEFT JOIN public.stack_substrates sub USING (substrate)
                WHERE (n.stack_id,n.version)=(s.stack_id,s.version)
                ORDER BY n.layer,n.kind,n.object) AS needs
    FROM registry s LEFT JOIN public.vein_ledger v
      ON (v.vein_id,v.version)=(s.thesis_vein_id,s.thesis_vein_version)
   WHERE s.status <> 'retired'
), reading AS (
  SELECT s.stack_id,s.version,s.n_needs,
         ARRAY(SELECT json_build_object('layer',n->>'layer','kind',n->>'kind','object',n->>'object',
                          'declared_table',n->'evidence'->>'declared_table',
                          'verdict',n->>'verdict','reason',n->'evidence'->>'reason')
                 FROM jsonb_array_elements(s.needs) n) AS needs
    FROM public.stack_coverage_snapshots s JOIN latest USING (measured_at)
), shifts AS (
  -- A version boundary is not evidence that the underlying population changed.
  SELECT c.stack_id,c.version,c.layer,c.kind,c.object,c.change,c.prior_measured_at
    FROM public.v_stack_need_changes c JOIN latest USING (measured_at)
    JOIN public.stack_coverage_snapshots prior
      ON (prior.stack_id,prior.version,prior.measured_at)=(c.stack_id,c.version,c.prior_measured_at)
   WHERE (c.evidence->>'declared_table') IS NOT DISTINCT FROM (c.evidence_was->>'declared_table')
), checks AS (
  -- A separate follow-up queue. A zero from a failed recount is historical,
  -- even between deployment of the reader and the view correction.
  SELECT key, CASE WHEN state='done' AND error IS NOT NULL THEN 'unverified' ELSE state END AS state,
         substring(said_done_in from '^(#[0-9]+)([[:space:];,]|$)') AS source_pr,
         error IS NOT NULL AS latest_failed,
         CASE WHEN error IS NULL THEN counted_at END AS counted_at,
         CASE WHEN error IS NULL THEN left_n END AS left_n,
         CASE WHEN error IS NULL THEN of_n END AS of_n
    FROM public.v_done_checks WHERE state <> 'closed'
), follow_up AS (
  SELECT * FROM checks WHERE state <> 'done'
), ranked AS (
  SELECT rank,kind,object,waiting,completes,measured_at,
         reason AS example_reason,last_met_at AS last_met_any_version,
         building,note,nearest_table,nearest_lacks,worked_out_in
    FROM public.v_stack_needs_open o ORDER BY rank LIMIT 10
), comparable AS (
  -- These two historical views are the expensive part of startup. Skip them
  -- when a different version was measured. Python still verifies every need,
  -- writer and rank before showing any result.
  SELECT latest.measured_at BETWEEN statement_timestamp()-interval '24 hours' AND statement_timestamp()
         AND NOT EXISTS (
           SELECT FROM questions q FULL JOIN reading r USING (stack_id,version)
            WHERE q.stack_id IS NULL OR r.stack_id IS NULL
         ) AS possible
    FROM latest
)
SELECT statement_timestamp() AS checked_at, latest.measured_at,
       latest.measured_at BETWEEN statement_timestamp()-interval '24 hours' AND statement_timestamp() AS within_day,
       (SELECT count(*) FROM checks) AS monitored,
       (SELECT count(*) FROM follow_up) AS unfinished,
       to_json(ARRAY(SELECT f FROM follow_up f
                     ORDER BY CASE state WHEN 'not_counted' THEN 0 WHEN 'stuck' THEN 1 WHEN 'unverified' THEN 2 ELSE 3 END, key LIMIT 10)) AS follow_up,
       to_json(ARRAY(SELECT w FROM writers w ORDER BY jobname)) AS writers,
       to_json(ARRAY(SELECT q FROM questions q ORDER BY stack_id)) AS questions,
       to_json(ARRAY(SELECT r FROM reading r ORDER BY stack_id)) AS reading,
       CASE WHEN comparable.possible THEN to_json(ARRAY(SELECT c FROM shifts c ORDER BY stack_id,layer,kind,object))
            ELSE '[]'::json END AS changes,
       CASE WHEN comparable.possible THEN to_json(ARRAY(SELECT r FROM ranked r ORDER BY rank))
            ELSE '[]'::json END AS ranked
  FROM latest CROSS JOIN comparable;
