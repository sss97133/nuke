-- The rank is a lead. Keep the dated reading separate from the current registry.
-- Read only metadata. Never collect row samples, job commands or error messages.
WITH latest AS (
  SELECT max(measured_at) AS measured_at FROM public.stack_coverage_snapshots
), registry AS (
  SELECT DISTINCT ON (stack_id) stack_id, version, status, question, who_cares, scoring,
         thesis_vein_id, thesis_vein_version
    FROM public.stacks ORDER BY stack_id, version DESC
), questions AS (
  SELECT s.stack_id, s.version, s.status, s.question, s.who_cares, s.scoring, v.pass_rule,
         s.thesis_vein_id AS vein_id, s.thesis_vein_version AS vein_version,
         ARRAY(SELECT json_build_object('layer',n.layer,'kind',n.kind,'object',n.object,
                          'declared_table',sub.declared_table,'denominator',n.denominator,'fresh_within',n.fresh_within,'note',n.note)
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
), ranked AS (
  SELECT rank,kind,object,waiting,completes,measured_at,
         reason AS example_reason,last_met_at AS last_met_any_version,
         to_jsonb(o)->'building' AS building,to_jsonb(o)->>'note' AS note
    FROM public.v_stack_needs_open o ORDER BY rank LIMIT 10
)
SELECT statement_timestamp() AS checked_at, latest.measured_at,
       latest.measured_at BETWEEN statement_timestamp()-interval '24 hours' AND statement_timestamp() AS within_day,
       to_json(ARRAY(SELECT q FROM questions q ORDER BY stack_id)) AS questions,
       to_json(ARRAY(SELECT r FROM reading r ORDER BY stack_id)) AS reading,
       to_json(ARRAY(SELECT c FROM shifts c ORDER BY stack_id,layer,kind,object)) AS changes,
       to_json(ARRAY(SELECT r FROM ranked r ORDER BY rank)) AS ranked
  FROM latest;
