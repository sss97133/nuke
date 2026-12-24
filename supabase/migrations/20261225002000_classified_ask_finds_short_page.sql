-- classified_ask_finds: a parts-only ad stays on a short 'position' page, last.
--
-- FAULT. The 'position' fast path drops parts-only Marketplace ads from the rows it checked, because their place is
-- after every ad with a price position. It ran the full query, which puts them there, only when it met 64 of them or an ad
-- with no position. A filtered set shorter than the page met neither: the ad was counted in "matching" and never
-- returned. Seen on production 2026-12-24 at a 1-mile radius, 24 hours: matching 1, no rows; 'newest' returned the row.
--
-- FIX. The full query also runs when a parts-only ad was dropped and the rows kept do not reach the end of the page.
-- A page that fills, and a set with no parts-only ad, still take the fast path.
--
-- MEASURED, production, read-only, 2026-12-24 20:38Z (EXPLAIN ANALYZE of the statements with the values in place):
--   the app's page (72 hours, 60 rows, no filter; 25,654 ads): 78 to 98 ms before, 78 to 82 ms after, 2,065 blocks both
--   the short page above: 5 ms before; now 5 ms plus 32 to 36 ms for the full query
--   11 'position' pages in one snapshot each: all 11 equal the full query's; before, the two 1-mile pages did not.
--
-- ALSO RECORDED. After 20261224010000 production was changed by hand once more, with no file: the listing text is
-- read once for each row, through a LATERAL, where it was read again for each test. A database built from main gets
-- that step first (d01f4539 to cdc0f102), then the fix. Production is at cdc0f102 and gets the fix only.
-- Undo: supabase/sql/revert_20261225002000_classified_ask_finds_short_page.sql
-- Contract: supabase/sql/test_classified_ask_finds_short_page.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $short_page$
DECLARE
  v_fn constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'd01f4539c8443ab6271eef436672a81d',  -- after 20261224010000
       'cdc0f102dfb1b457e85097bcdb41d3fd',  -- production, 2026-12-24
       'b23b9ccc0dc4862a34a5f86cfd777549'   -- after this file
     ) THEN
    RAISE EXCEPTION 'classified_ask_finds is not a body this file knows (md5 %)', v_md5;
  END IF;
  -- One read of the listing text for each row, as production has it.
  IF v_md5 = 'd01f4539c8443ab6271eef436672a81d' THEN
    FOR r IN SELECT * FROM (VALUES
    ($was$             lower(regexp_replace(translate(viewer_text.observation_text(o.id),'’–—','''--'),'[[:space:]]+',' ','g')) AS txt
$was$,
     $now$             lower(regexp_replace(translate(vt.raw_txt,'’–—','''--'),'[[:space:]]+',' ','g')) AS txt
$now$),
    ($was$      WHERE o.captures=1 AND octet_length(viewer_text.observation_text(o.id)) BETWEEN 8 AND 32000
        AND CASE f.platform
$was$,
     $now$      CROSS JOIN LATERAL (
        SELECT CASE WHEN o.captures=1 AND CASE f.platform
$now$),
    ($was$            AND o.id=f.observation_id
        END
$was$,
     $now$            AND o.id=f.observation_id
        END THEN viewer_text.observation_text(o.id) END AS raw_txt
        OFFSET 0
      ) vt
      WHERE vt.raw_txt IS NOT NULL AND octet_length(vt.raw_txt) BETWEEN 8 AND 32000
$now$),
    ($was$             CASE WHEN page.source_platform='craigslist' AND vo.kind='listing'
                  AND vo.is_superseded IS FALSE AND vo.source_url=page.card->>'url'
                  AND vo.id::text=page.card->>'observation_id'
                  AND vo.structured_data->>'listing_asking_price'=page.current_price::text
                  AND octet_length(viewer_text.observation_text(vo.id))<=32768
$was$,
     $now$             CASE WHEN vt.raw_txt IS NOT NULL AND octet_length(vt.raw_txt)<=32768
$now$),
    ($was$                 CASE WHEN viewer_text.observation_text(vo.id) ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)'
$was$,
     $now$                 CASE WHEN vt.raw_txt ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)'
$now$),
    ($was$                 CASE WHEN viewer_text.observation_text(vo.id) ~* '\mframe\M'
                       AND viewer_text.observation_text(vo.id) !~* '\m(frame (work |repairs? )?(was |is |has been )?(already |now )?(fixed|repaired|done|completed)'
$was$,
     $now$                 CASE WHEN vt.raw_txt ~* '\mframe\M'
                       AND vt.raw_txt !~* '\m(frame (work |repairs? )?(was |is |has been )?(already |now )?(fixed|repaired|done|completed)'
$now$),
    ($was$                     WHEN viewer_text.observation_text(vo.id) ~* '(^|[.,(;![:cntrl:]]|\mand )[[:blank:]]*(the )?frame is shot[[:blank:]]*([.,!);[:cntrl:]]|$)'
$was$,
     $now$                     WHEN vt.raw_txt ~* '(^|[.,(;![:cntrl:]]|\mand )[[:blank:]]*(the )?frame is shot[[:blank:]]*([.,!);[:cntrl:]]|$)'
$now$),
    ($was$                     WHEN viewer_text.observation_text(vo.id) ~* '(^|[.,(;![:cntrl:]])[[:blank:]]*'
$was$,
     $now$                     WHEN vt.raw_txt ~* '(^|[.,(;![:cntrl:]])[[:blank:]]*'
$now$),
    ($was$      FROM public.vehicle_observations vo
$was$,
     $now$      FROM public.vehicle_observations vo
      CROSS JOIN LATERAL (
        SELECT CASE WHEN page.source_platform='craigslist' AND vo.kind='listing'
                     AND vo.is_superseded IS FALSE AND vo.source_url=page.card->>'url'
                     AND vo.id::text=page.card->>'observation_id'
                     AND vo.structured_data->>'listing_asking_price'=page.current_price::text
                    THEN viewer_text.observation_text(vo.id) END AS raw_txt
        OFFSET 0
      ) vt
$now$)
    ) x(was, becomes) LOOP
      IF array_length(string_to_array(v_def, r.was), 1) <> 2 THEN
        RAISE EXCEPTION 'classified_ask_finds: a passage to change is not there once';
      END IF;
      v_def := replace(v_def, r.was, r.becomes);
    END LOOP;
    EXECUTE v_def;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
    IF v_md5 <> 'cdc0f102dfb1b457e85097bcdb41d3fd' THEN
      RAISE EXCEPTION 'classified_ask_finds did not become the reviewed body (md5 %)', v_md5;
    END IF;
  END IF;
  -- The full query when a parts-only ad was dropped from a page that did not fill.
  IF v_md5 = 'cdc0f102dfb1b457e85097bcdb41d3fd' THEN
    FOR r IN SELECT * FROM (VALUES
    ($was$                AND EXISTS (SELECT 1 FROM checked WHERE position_share IS NULL)))
$was$,
     $now$                AND (EXISTS (SELECT 1 FROM checked WHERE position_share IS NULL)
                     OR (SELECT count(*) FROM kept) < v_offset + v_limit)))
$now$)
    ) x(was, becomes) LOOP
      IF array_length(string_to_array(v_def, r.was), 1) <> 2 THEN
        RAISE EXCEPTION 'classified_ask_finds: a passage to change is not there once';
      END IF;
      v_def := replace(v_def, r.was, r.becomes);
    END LOOP;
    EXECUTE v_def;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
    IF v_md5 <> 'b23b9ccc0dc4862a34a5f86cfd777549' THEN
      RAISE EXCEPTION 'classified_ask_finds did not become the reviewed body (md5 %)', v_md5;
    END IF;
  END IF;
END
$short_page$;

COMMIT;
