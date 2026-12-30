-- A fresh, small read if the full review is unavailable. Deliberately independent
-- of the nightly writer, snapshot views and completion checks. No cached priority.
WITH current_stack AS (
  SELECT DISTINCT ON (stack_id) stack_id, version, status, question, who_cares, scoring
    FROM public.stacks ORDER BY stack_id, version DESC
)
SELECT statement_timestamp() AS checked_at, s.*,
       to_json(ARRAY(SELECT json_build_object('layer',n.layer,'kind',n.kind,'object',n.object,
                                               'declared_table',sub.declared_table)
                       FROM public.stack_needs n LEFT JOIN public.stack_substrates sub USING (substrate)
                      WHERE (n.stack_id,n.version)=(s.stack_id,s.version)
                      ORDER BY n.layer,n.kind,n.object)) AS needs
  FROM current_stack s WHERE s.status <> 'retired' ORDER BY stack_id;
