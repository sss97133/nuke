-- Disclose explicit frame repairs on the visible Craigslist observation only.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure;
  src text;
  replacement text;
BEGIN
  target := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='fc974f850a43031858ab5c57eef0eca8' THEN RETURN; END IF;
  replacement := replace(src,$was$THEN CASE WHEN vo.content_text ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)'
                         THEN 'ad says “does not run”'
                       WHEN vo.content_text ~* '\mframe is shot[[:space:]]*([.,!);[:cntrl:]]|$)'
                         THEN 'ad says “frame is shot”' END$was$,$now$THEN nullif(concat_ws(' · ',
                 CASE WHEN vo.content_text ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)'
                      THEN 'ad says “does not run”' END,
                 -- Keep the frame disclosure independent of running condition.
                 -- Require a complete affirmative clause and skip explicit corrections.
                 CASE WHEN vo.content_text ~* '\mframe\M'
                       AND vo.content_text !~* '\m(frame (work |repairs? )?(was |is |has been )?(already |now )?(fixed|repaired|done|completed)'
                                              '|no frame (work|repairs?) (needed|required)|no longer needs frame (work|repairs?|welding))\M'
                   THEN CASE
                     WHEN vo.content_text ~* '(^|[.,(;![:cntrl:]]|\mand )[[:blank:]]*(the )?frame is shot[[:blank:]]*([.,!);[:cntrl:]]|$)'
                       THEN 'ad says “frame is shot”'
                     WHEN vo.content_text ~* '(^|[.,(;![:cntrl:]])[[:blank:]]*'
                                            '((it )?needs (some )?frame (work|repairs?|welding)|(the )?frame needs (some )?(work|repairs?|welding))'
                                            '( for (a )?(sticker|inspection)| to pass (state )?inspection)?[[:blank:]]*([.,!);[:cntrl:]]|$)'
                       THEN 'ad reports frame work needed'
                   END
                 END), '')$now$);
  IF md5(src)<>'ba1ba23cd42a174c9b95fa43630d7f46' OR md5(replacement)<>'fc974f850a43031858ab5c57eef0eca8' THEN
    RAISE EXCEPTION 'Unexpected definition of %',target;
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
