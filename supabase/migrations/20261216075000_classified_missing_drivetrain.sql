-- Read a missing drivetrain even when a missing interior follows.
-- Preserve the seller's words, prices, ranking rules and stored observations.
-- Revert via supabase/rollbacks/20261216075000_classified_missing_drivetrain_down.sql
-- Test via python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target constant regprocedure :=
    'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres'
    AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'];
  IF md5(src)='1dd93684aef552ad859cf34427cfb186' THEN RETURN; END IF;
  IF md5(src)<>'e97f0dee6d0e0414f82cf44e5deb19f1' THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before drivetrain clause change';
  END IF;
  replacement := replace(src,$previous$          AND txt ~ '(^|[.!;,]) *no (title (or |and |no ))?drive[ -]?train *([.!;,]|$)'$previous$,$next$          AND (txt ~ '(^|[.!;,]) *no (title (or |and |no ))?drive[ -]?train *([.!;,]|$)'
            -- Two explicit absences can share a sentence. A missing
            -- interior alone says nothing about the drivetrain.
            OR (txt ~ '(^|[.!;,]) *no drive[ -]?train (and|&) no interior *([.!;,]|$)'
              AND txt !~ '\mno interior *[,;-] *(no |any )?(issues?|leaks?|problems?|faults?|noise|trouble)\M'
              AND txt !~ '\mboth (are |were |have been )?(now |already )?(in|included|installed|replaced|present|there)\M'))$next$);
  IF md5(replacement)<>'1dd93684aef552ad859cf34427cfb186' THEN
    RAISE EXCEPTION 'Unexpected drivetrain clause replacement';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
