-- Private snapshot in one read-only statement. Same catalog facts as inclusion-pass.py
-- and stacks/lib/atlas.mjs, keyed by namespace. No source records, function bodies,
-- ACLs, credentials, policy expressions, cron commands or default expressions.
-- Runtime and user acceptance require their own evidence. See purpose-book.py.
WITH rel AS MATERIALIZED (
 SELECT c.oid, n.nspname AS ns,c.relname AS name,c.relkind AS kind,c.relispartition AS child,
   c.relrowsecurity AS rls,c.relforcerowsecurity AS forced,obj_description(c.oid,'pg_class') AS doc
 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN ('r','p','v','m','f','S') AND n.nspname !~ '^pg_' AND n.nspname<>'information_schema'
), fields AS MATERIALIZED (
 SELECT r.oid,a.attnum AS pos,a.attname AS name,format_type(a.atttypid,a.atttypmod) AS type,
    a.attnotnull AS required,a.atthasdef AS has_default,a.attgenerated AS generated,a.attidentity AS identity,
    col_description(r.oid,a.attnum) AS doc
 FROM rel r JOIN pg_catalog.pg_attribute a ON r.oid=a.attrelid
 WHERE a.attnum>0 AND NOT a.attisdropped AND r.kind<>'S'
), keys AS (
 SELECT k.conrelid AS oid,k.conname AS name,k.contype AS kind,k.convalidated AS valid,
    ARRAY(SELECT a.attname FROM unnest(k.conkey) WITH ORDINALITY p(num,ord)
          JOIN pg_attribute a ON a.attrelid=k.conrelid AND a.attnum=p.num ORDER BY p.ord) AS cols,
    k.confrelid AS target,
    ARRAY(SELECT a.attname FROM unnest(k.confkey) WITH ORDINALITY p(num,ord)
          JOIN pg_attribute a ON a.attrelid=k.confrelid AND a.attnum=p.num ORDER BY p.ord) AS refs
 FROM pg_constraint k JOIN rel r ON r.oid=k.conrelid
), live AS (
 SELECT DISTINCT ON (stack_id) stack_id,version,name,status,question,who_cares,source,
   thesis_vein_id,thesis_vein_version FROM public.stacks ORDER BY stack_id,version DESC
), paths AS (
 SELECT s.stack_id,s.version,s.name,s.status,s.question,s.who_cares,s.source,
   v.vein_id,v.version AS vein_version,v.pass_rule,
   n.layer,n.kind,n.object,CASE WHEN n.kind='abstract' THEN sub.declared_table
     WHEN n.kind IN ('table','column','intake') THEN split_part(n.object,'.',1) END AS relation
 FROM live s LEFT JOIN public.stack_needs n USING(stack_id,version)
 LEFT JOIN public.stack_substrates sub ON sub.substrate=n.substrate
 LEFT JOIN public.vein_ledger v ON v.vein_id=s.thesis_vein_id AND v.version=s.thesis_vein_version
 WHERE s.status<>'retired'
), atlas AS (
 SELECT table_name,activity,registry_owners,writers_30d,last_write,n_cols,n_cols_described
 FROM public.v_schema_atlas
), owners AS (
 SELECT table_name,column_name,owned_by,description,do_not_write_directly,write_via
 FROM public.pipeline_registry
), deps AS (
 SELECT w.ev_class AS reader,d.refobjid AS source,
   array_agg(DISTINCT a.attname ORDER BY a.attname) FILTER (WHERE a.attname IS NOT NULL) AS cols
 FROM pg_depend d JOIN pg_rewrite w ON w.oid=d.objid AND d.classid='pg_rewrite'::regclass
 JOIN rel v ON v.oid=w.ev_class JOIN rel r ON r.oid=d.refobjid AND d.refclassid='pg_class'::regclass
 LEFT JOIN pg_attribute a ON a.attrelid=r.oid AND a.attnum=d.refobjsubid
 WHERE v.oid<>r.oid AND v.kind IN ('m','v') GROUP BY 1,2
), funcs AS (
 SELECT p.oid,n.nspname AS ns,p.proname AS name,oidvectortypes(p.proargtypes) AS args,
   p.prokind AS kind,p.prosecdef AS definer,obj_description(p.oid,'pg_proc') AS doc
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname !~ '^pg_' AND n.nspname<>'information_schema'
), triggers AS (
 SELECT r.oid,t.tgname AS name,t.tgfoid AS fn,t.tgenabled AS enabled FROM pg_trigger t
 JOIN rel r ON r.oid=t.tgrelid WHERE NOT t.tgisinternal
), policies AS (
 SELECT r.oid,p.polname AS name,p.polcmd AS command,p.polpermissive AS permissive
 FROM pg_policy p JOIN rel r ON r.oid=p.polrelid
), indexes AS (
 SELECT r.oid,c.relname AS name,i.indisunique AS uniq,i.indisvalid AS valid,
    ARRAY(SELECT a.attname FROM unnest(i.indkey) WITH ORDINALITY p(num,ord)
       LEFT JOIN pg_attribute a ON a.attrelid=r.oid AND a.attnum=p.num ORDER BY p.ord) AS cols
 FROM pg_index i JOIN rel r ON r.oid=i.indrelid JOIN pg_class c ON c.oid=i.indexrelid
), types AS (
 SELECT n.nspname AS ns,t.typname AS name,t.typtype AS kind,obj_description(t.oid,'pg_type') AS doc,
   ARRAY(SELECT e.enumlabel FROM pg_enum e WHERE e.enumtypid=t.oid ORDER BY e.enumsortorder) AS labels
 FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace
 WHERE n.nspname !~ '^pg_' AND n.nspname<>'information_schema' AND t.typtype IN ('e','d','r','m')
)
SELECT statement_timestamp() AS captured_at,current_setting('server_version') AS version,
 (SELECT json_agg(r ORDER BY ns,name) FROM rel r) AS relations,
 (SELECT json_agg(f ORDER BY oid,pos) FROM fields f) AS fields,
 (SELECT json_agg(k ORDER BY oid,name) FROM keys k) AS constraints,
 (SELECT json_agg(d ORDER BY reader,source) FROM deps d) AS dependencies,
 (SELECT json_agg(x ORDER BY ns,name,args) FROM funcs x) AS routines,
 (SELECT json_agg(t ORDER BY oid,name) FROM triggers t) AS triggers,
 (SELECT json_agg(p ORDER BY oid,name) FROM policies p) AS policies,
 (SELECT json_agg(i ORDER BY oid,name) FROM indexes i) AS indexes,
 (SELECT json_agg(t ORDER BY ns,name) FROM types t) AS types,
 (SELECT json_agg(a ORDER BY table_name) FROM atlas a) AS atlas,
 (SELECT json_agg(o ORDER BY table_name,column_name,owned_by) FROM owners o) AS owners,
 (SELECT json_agg(p ORDER BY stack_id,layer,object) FROM paths p) AS paths,
 (SELECT count(*) FROM rel) AS expected_relations,(SELECT count(*) FROM fields) AS expected_fields;
