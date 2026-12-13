-- Contract for 20261213044100_model_name_fold_label_ascii in a fresh dm_refinement_* database: the batch-1 contract
-- first (fold key, chunked tick), then this migration: no reader key holds two fold keys, and the index is gone.
\set ON_ERROR_STOP on
\ir test_model_text_vocab_batch1.sql

-- Batch 1 just added 2,300 names in one family. Without fresh statistics PG17
-- estimates one row and joins each label to the entire family before matching
-- model_key. Give the relabel pass the populated fixture's distribution.
ANALYZE public.model_name_decodes;

INSERT INTO public.mv_family_market VALUES
  ('Bentley', 'derby', 'Derby', '3½ litre tourer', '3½ Litre Tourer', 3, 600000),
  ('Bentley', 'derby', 'Derby', '3 litre tourer', '3 Litre Tourer', 2, 500000),
  ('Bentley', 'derby', 'Derby', '3 1/2 litre tourer', '3 1/2 litre tourer', 1, 100000),
  ('Acme', 'other', NULL, 'crawler 6×6', 'Crawler 6×6', 2, 1000),
  ('Acme', 'other', NULL, 'crawler 6''6', 'Crawler 6''6', 1, 1000);
SELECT public.model_name_decode_tick_v1(10000);

\ir ../migrations/20261213044100_model_name_fold_label_ascii.sql

DO $ascii$
DECLARE v jsonb; v_bad text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'public' AND indexname = 'model_name_decodes_fold_key') THEN
    RAISE EXCEPTION 'model_name_decodes_fold_key still exists';
  END IF;
  v := public.model_name_decode_tick_v1(10000);
  SELECT string_agg(DISTINCT brand || '/' || sub_model_key, ', ') INTO v_bad FROM (
    SELECT brand, family_key, sub_model_key FROM public.model_name_decodes GROUP BY 1, 2, 3 HAVING count(DISTINCT fold_key) > 1) x;
  IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'reader keys holding more than one fold key: %', v_bad; END IF;
  IF EXISTS (SELECT 1 FROM public.model_name_decodes WHERE fold_key IS NULL OR sub_model ~ '[×½¼¾]'
                OR sub_model_key <> btrim(regexp_replace(lower(sub_model), '[^[:alnum:]]+', ' ', 'g'))) THEN
    RAISE EXCEPTION 'a label still carries a dropped character, or a key is not its label''s';
  END IF;
  IF (SELECT sub_model FROM public.model_name_decodes WHERE model_key = '3½ litre tourer') <> '3 1/2 Litre Tourer'
     OR (SELECT sub_model FROM public.model_name_decodes WHERE model_key = '3 1/2 litre tourer') <> '3 1/2 Litre Tourer'
     OR (SELECT sub_model FROM public.model_name_decodes WHERE model_key = '3 litre tourer') <> '3 Litre Tourer'
     OR (SELECT sub_model FROM public.model_name_decodes WHERE model_key = '4¼ litre') <> '4 1/4 Litre' THEN
    RAISE EXCEPTION 'fraction labels: %', (SELECT string_agg(model_key || ' -> ' || sub_model, '; ') FROM public.model_name_decodes WHERE brand = 'Bentley');
  END IF;
  IF (SELECT count(DISTINCT sub_model_key) FROM public.model_name_decodes WHERE brand = 'Acme' AND model_key LIKE 'crawler%') <> 2 THEN
    RAISE EXCEPTION 'Crawler 6x6 and 6''6 share a reader key';
  END IF;
  IF (public.model_name_decode_tick_v1(10000)->>'relabeled')::int <> 0 THEN RAISE EXCEPTION 'labels not stable'; END IF;
  RAISE NOTICE 'fold label ascii: ok %', v;
END $ascii$;
