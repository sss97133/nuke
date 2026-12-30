-- Repeatable independent reconciliation. Never materialize rows, task payloads or customer identifiers.
-- Run through q.sh in a read-only transaction. Traditional includes partitioned parents only once.
WITH catalog AS (
 SELECT c.oid,n.nspname AS ns,c.relname ~ '(^|_)(bak|backup)(_|$)' AS backup_name,
    obj_description(c.oid,'pg_class') IS NOT NULL AS described
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN ('r','p') AND NOT c.relispartition AND n.nspname !~ '^pg_' AND n.nspname<>'information_schema'
), metrics AS (
 SELECT ns,backup_name,count(DISTINCT c.oid) AS tables,count(DISTINCT c.oid) FILTER (WHERE described) AS described_tables,
   count(a.attnum) AS fields,count(col_description(c.oid,a.attnum)) AS described_fields
 FROM catalog c LEFT JOIN pg_attribute a ON c.oid=a.attrelid AND a.attnum>0 AND NOT a.attisdropped GROUP BY ns,backup_name
), current_questions AS (
 SELECT DISTINCT ON (stack_id) stack_id,status,question,who_cares,thesis_vein_id,thesis_vein_version
 FROM public.stacks ORDER BY stack_id,version DESC
), paths AS (
 SELECT count(*) AS current_questions,count(NULLIF(trim(who_cares),'')) AS named_beneficiaries,
    count(v.pass_rule) AS linked_rules FROM current_questions q
 LEFT JOIN public.vein_ledger v ON v.vein_id=q.thesis_vein_id AND v.version=q.thesis_vein_version
 WHERE q.status<>'retired'
)
SELECT statement_timestamp() AS checked_at,(SELECT json_agg(m ORDER BY ns,backup_name) FROM metrics m) AS namespaces,
  (SELECT row_to_json(p) FROM paths p) AS paths,
  to_regclass('public.agent_context') IS NOT NULL AS has_context_table,
  to_regprocedure('public.claim_next_task(text,text)') IS NOT NULL AS has_sql_claimant,
  (SELECT max(created_at) FROM public.agent_tasks) AS newest_task,
  (SELECT max(updated_at) FROM public.agent_tasks) AS newest_task_update;
