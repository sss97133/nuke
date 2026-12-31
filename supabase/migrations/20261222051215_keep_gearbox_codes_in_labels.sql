-- Keep transmission identifiers like 4L60E, M-DCT and TH350 intact when
-- forming the public label. The source member and item fold do not change.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
DO $patch$
DECLARE
  target regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  d text := pg_get_functiondef(target);
  old_word constant text := $was$CASE WHEN w ~ '^[A-Z0-9]{1,4}$' THEN w ELSE upper(left(w, 1)) || lower(substr(w, 2)) END$was$;
  new_word constant text := $now$CASE
              WHEN w ~ '^[A-Z0-9]{1,4}$' THEN w
              -- transmission_code_case_v1. Preserve recorded codes only.
              WHEN fa.dimension = 'transmission' AND (
                (w ~ '^[A-Z0-9]{5,8}$' AND w ~ '[0-9]' AND w ~ '[A-Z]')
                OR w ~ '^[A-Z0-9]{1,4}[-/‑–][A-Z0-9]{1,4}$' OR w = 'w/OD'
              ) THEN w
              ELSE upper(left(w, 1)) || lower(substr(w, 2))
            END$now$;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s') THEN
    RAISE EXCEPTION 'Expected the stable invoker profile reader';
  END IF;
  IF position(new_word IN d)>0 THEN RETURN; END IF;
  IF length(d)-length(replace(d,old_word,'')) <> length(old_word)
     OR position('SELECT fa.ord, fa.dimension,' IN d)=0
     OR position('regexp_split_to_table(fa.value,' IN d)=0
  THEN RAISE EXCEPTION 'Profile label fold changed since review'; END IF;
  EXECUTE replace(d,old_word,new_word);
END
$patch$;
COMMIT;
