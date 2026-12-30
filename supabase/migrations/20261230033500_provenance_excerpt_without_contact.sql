-- The listing text get_field_provenance() quotes goes through text_redact_contact() for every caller not tied to the car, whichever
-- field was asked. 40 characters more are read than shown, so a number cut by the limit is still seen whole. A caller tied to the
-- car reads the text as it landed. No row is changed.
-- Undo: put left(o.content_text,400) back by the same patch. Contract: supabase/sql/test_provenance_excerpt_without_contact.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure);
  c_old CONSTANT text := $q$'id',o.id,'content',left(o.content_text,400),$q$;
  c_new CONSTANT text := $q$'id',o.id,'content',case when (select privileged from viewer) then left(o.content_text,400)
              else left(public.text_redact_contact(left(o.content_text,440)),400) end,$q$;
BEGIN
  IF position('text_redact_contact(left(o.content_text,440))' IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) / length(c_old) <> 1 THEN
    RAISE EXCEPTION 'get_field_provenance: the quoted text is not where this patch expects it; re-read the reader';
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;

RESET lock_timeout;
RESET statement_timeout;
