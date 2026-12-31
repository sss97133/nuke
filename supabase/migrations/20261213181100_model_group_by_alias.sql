-- model_group_by_alias(text): the group a typed phrase names exactly ("gm trucks", "squarebody", "c10"), from the stored
-- search rows (search_suggest category 'group', written by model_group_suggest_refresh()). The header search asks this on
-- Enter so a group phrase opens the group instead of a text search. One primary-key probe; NULL rows when no group has
-- that name.
CREATE OR REPLACE FUNCTION public.model_group_by_alias(p_text text)
 RETURNS TABLE (group_key text, label text, records bigint)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH q AS (
    SELECT (lower(btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g')))) COLLATE "C" AS p
  ), k AS (
    SELECT q.p AS key FROM q WHERE q.p <> ''
    UNION
    SELECT (nullif(regexp_replace(q.p, '[^a-z0-9]+', '', 'g'), '')) COLLATE "C" FROM q
  )
  SELECT s.value, s.label, s.count
    FROM public.search_suggest s
    JOIN k ON k.key IS NOT NULL AND s.key = k.key
   WHERE s.category = 'group'
   ORDER BY s.count DESC, s.value
   LIMIT 1
$function$;
REVOKE ALL ON FUNCTION public.model_group_by_alias(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.model_group_by_alias(text) TO anon, authenticated, service_role;
