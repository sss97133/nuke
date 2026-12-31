-- Undo 20261231061500_build_class_title_words.sql: the board loses band_notes, then the column and both functions go.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.market_pulse_live()'::regprocedure);
  c_old constant text := '||jsonb_build_object(''bid_units'',coalesce((SELECT jsonb_object_agg(lot_url,unit) FROM active_units),''{}''::jsonb))';
  c_new constant text := c_old || E'\n'
    '  -- Lots whose title says they are not the ordinary car, by address: what ordinary ones bring and what differs. The value may be filed under the board''s id or under the car''s.\n'
    '  -- A value stored before titles were read is read here, from the title in the row.\n'
    '  ||jsonb_build_object(''band_notes'',coalesce((SELECT jsonb_object_agg(rtrim(r.a->>10,''/''),jsonb_build_object(\n'
    '       ''basis'',''ordinary cars'',''reason'',array_to_string(told.says,'', ''),''middle'',r.a->13))\n'
    '     FROM rows r CROSS JOIN LATERAL (\n'
    '       SELECT coalesce(h.title_says,ARRAY(SELECT jsonb_array_elements_text(\n'
    '         public.nuke_build_class_rule(0,0,NULL,NULL::integer,coalesce(r.a->>11,''''))->''title_says''))) says FROM public.hammer_predictions h\n'
    '       WHERE h.vehicle_id IN ((r.a->>0)::uuid,(SELECT link.locator_id FROM stable_links link WHERE link.lot_url=rtrim(r.a->>10,''/'') LIMIT 1))\n'
    '         AND h.model_version=31 AND h.predicted_at>(r.a->>5)::timestamptz-interval ''16 days''\n'
    '       ORDER BY h.predicted_at DESC LIMIT 1) told\n'
    '     WHERE r.a->>10 IS NOT NULL AND r.a->>13 IS NOT NULL AND cardinality(told.says)>0),''{}''::jsonb))';
BEGIN
  IF strpos(v_def, c_new) > 0 THEN EXECUTE replace(v_def, c_new, c_old); END IF;
END $mig$;
ALTER TABLE public.hammer_predictions DROP COLUMN IF EXISTS title_says;
DROP FUNCTION IF EXISTS public.nuke_build_class_titles(text[]);
DROP FUNCTION IF EXISTS public.nuke_build_class_rule(numeric, integer, text, integer, text);
RESET statement_timeout;
RESET lock_timeout;
NOTIFY pgrst, 'reload schema';
