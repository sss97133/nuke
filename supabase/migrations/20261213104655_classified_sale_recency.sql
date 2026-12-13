-- Revert with supabase/rollbacks/20261213104655_classified_sale_recency_down.sql before reverting the scoped reader.
-- Test with python3 scripts/ci/test-classified-fold-receipts.py
-- mv_family_year_prices already computes both counts. Keep them with
-- the snapshot on future cards, reuse the existing page joins for matching
-- legacy cards. No new read per result, rewrite of old rows or new job.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $recency$
DECLARE
  target regprocedure;
  src text;
  next_src text;
BEGIN
  target := 'public.classified_asks_live_compute(uuid[])'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src) <> 'd5b9d0bf9ed733c21f216aae8b58716f' THEN
    next_src := src;
    next_src := replace(next_src, $old$fs.n AS sold_n,$old$,
      $new$fs.dated AS sold_dated, fs.n_24m AS sold_recent, fs.n AS sold_n,$new$);
    next_src := replace(next_src, $old$'by_source', s.sold_sources,$old$,
      $new$'recency', jsonb_build_object('dated', s.sold_dated, 'days_730', s.sold_recent),
          'by_source', s.sold_sources,$new$);
    IF md5(src) <> '07c01986f8aa81782297793b563bbdec'
       OR md5(next_src) <> 'd5b9d0bf9ed733c21f216aae8b58716f' THEN
      RAISE EXCEPTION 'Classified sale sample definition drifted for %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target), src, next_src);
  END IF;
  target := 'public.classified_ask_board_scoped(text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src) <> 'b7c882292ddf4777c4158e53571814ab' THEN
    next_src := src;
    next_src := replace(next_src, $old$SELECT told.*, mi.miles AS read_miles,$old$,
      $new$SELECT told.*, mi.miles AS read_miles,
      -- Legacy card. Reuse the mileage join only if it still sees the
      -- exact same sale sample. Never move a newer count onto an old price.
      CASE WHEN told.card #> '{position,sold,recency}' IS NULL
             AND told.card #> '{position,sold,as_of}' = to_jsonb(fs.as_of)
             AND told.card #> '{position,sold,n}' = to_jsonb(fs.n)
             AND told.card #> '{position,sold,offered}' = to_jsonb(fs.offered)
           THEN jsonb_set(told.card, '{position,sold,recency}',
                  jsonb_build_object('dated', fs.dated, 'days_730', fs.n_24m))
           ELSE told.card END AS positioned_card,$new$);
    next_src := replace(next_src, $old$m.card$old$,
      $new$m.positioned_card$new$);
    IF md5(src) <> '4bcc5fadc7dab3eb51b5cfc66ef342a9'
       OR md5(next_src) <> 'b7c882292ddf4777c4158e53571814ab' THEN
      RAISE EXCEPTION 'Classified sale sample definition drifted for %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target), src, next_src);
  END IF;
END
$recency$;
COMMIT;
