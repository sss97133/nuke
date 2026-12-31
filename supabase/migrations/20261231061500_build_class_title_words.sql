-- nuke_build_class_rule reads a listing title; a live lot's value keeps what it said, and the board says it.
--
-- Why (8,081 titled Bring a Trailer closes with a value, 2026-10-05 to 2026-12-30): an "LS1-Powered" pickup is valued
-- against ordinary pickups. 710 titles name a race car, a replica, a style build or an engine swap: 15.5% of them ended
-- above the top of their value, against 6.3% of the rest. The rule read as a description finds 59 of 708 of them, and
-- the value's own title reading drops every word before the year, where the seller writes "LS1-Powered".
--
-- What
--   nuke_build_class_rule(receipts, sessions, text, year, title)  the same answer as without a title, plus title_says
--   nuke_build_class_titles(titles)   title_says for many titles in one call, in order; read by live-bands.mjs
--   hammer_predictions.title_says     what the lot's title said when it was valued
--   market_pulse_live() band_notes    by lot address: {"basis": "ordinary cars", "reason": "engine swap", "middle": 24500}.
--                                     What ordinary ones bring and what differs; no range and no verdict, because the
--                                     value is not this car's. The row keeps its three numbers: both apps drop the whole
--                                     value when one of them is missing.
--                                     A value stored before this column is read from the row's title, about 0.05 ms each.
-- The four-argument rule is not touched, so no stored build class or class price changes. The board's live body is edited
-- in place: the term must be there exactly once, or the migration stops. Safe to re-run.
-- Contract: supabase/sql/test_build_class_title_words.sql
-- Undo: supabase/rollbacks/20261231061500_build_class_title_words_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.nuke_build_class_rule(p_receipts numeric, p_sessions integer, p_text text, p_year integer, p_title text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO pg_catalog, pg_temp
AS $function$
  SELECT public.nuke_build_class_rule(p_receipts, p_sessions, p_text, p_year) || jsonb_build_object('title_says',
    CASE WHEN p_title IS NOT NULL THEN to_jsonb(array_remove(ARRAY[
           -- a transporter, a trailer or a pace car is not a race car
           CASE WHEN t.x ~* '\y(race|track|rally|drag) (car|truck)\y(?!s? (transporter|hauler|trailer|carrier|engine|parts))|\yspec racer\y|\ygt3 cup\y|\ycup car\y|\ygasser\y|\y(race|track|rally)[- ]prep(ared|ped)\y'
             THEN 'race car' END,
           CASE WHEN t.x ~* '\y(replica|re-?creation|tribute|clone|evocation|kit[- ]car)\y(?! (body|engine|wheels?|seats?|badges?|parts))'
             THEN 'kit or replica' END,
           CASE WHEN t.x ~* '[a-z0-9/]-style\y(?!,? (body|wheels?|hubcaps?|bumpers?|seats?|spoiler|mirrors?|stripes?|exhaust|interior|hardtop|hood|lights?|headlights?|plates?))'
             THEN 'style build' END,
           CASE WHEN t.x ~* '(?<!gas)(?<!gasoline)(?<!battery)(?<!pedal)(?<!\y\d{2}cc)-powered\y|\y(engine|motor|v8|v6|hemi|coyote|ls\d*)( and [^,]{1,25})? swap(ped)?\y|(?<!speed)(?<!manual)(?<!transmission)(?<!gearbox)-swapped\y|\y(ev|electric)[- ]conver(sion|ted)\y'
             THEN 'engine swap' END], NULL)) END)
  -- the sources write the hyphen of "LS1-Powered" five ways
  FROM (SELECT regexp_replace(replace(replace(p_title, '&#8211;', '-'), '&#8217;', ''''), '[‐‑–—]', '-', 'g') AS x) t
$function$;
GRANT EXECUTE ON FUNCTION public.nuke_build_class_rule(numeric, integer, text, integer, text) TO PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.nuke_build_class_rule(numeric, integer, text, integer, text) IS
  'The build-class rule with the listing title: the four-argument answer, unchanged, plus title_says, the ways the whole title (words before the year too) says the car is not the ordinary model: race car, kit or replica, style build, engine swap. An empty list: the title says none of them. The one list of these words.';

CREATE OR REPLACE FUNCTION public.nuke_build_class_titles(p_titles text[])
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO pg_catalog, pg_temp
AS $function$
  SELECT coalesce(jsonb_agg(public.nuke_build_class_rule(0, 0, NULL, NULL::integer, t.title)->'title_says' ORDER BY t.n), '[]'::jsonb)
  FROM unnest(p_titles) WITH ORDINALITY t(title, n)
$function$;
REVOKE ALL ON FUNCTION public.nuke_build_class_titles(text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.nuke_build_class_titles(text[]) TO service_role;
COMMENT ON FUNCTION public.nuke_build_class_titles(text[]) IS
  'nuke_build_class_rule''s title_says for each title, in the order given. For scripts/market/live-bands.mjs, which values a whole board at once.';

ALTER TABLE public.hammer_predictions ADD COLUMN IF NOT EXISTS title_says text[];
COMMENT ON COLUMN public.hammer_predictions.title_says IS
  'What the lot''s title said when it was valued (nuke_build_class_rule title_says). Empty: read, none of these. NULL: valued before titles were read; the board then reads the title itself. When it names something, the value is what ordinary cars bring, not this one: no top, no range, no verdict; the middle still judges the size of a bid.';
GRANT SELECT (title_says) ON public.hammer_predictions TO anon, authenticated;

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
  IF strpos(v_def, c_new) > 0 THEN RETURN; END IF;
  IF length(v_def) - length(replace(v_def, c_old, '')) <> length(c_old) THEN
    RAISE EXCEPTION 'market_pulse_live(): this term is not there exactly once: %', c_old;
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $mig$;
RESET statement_timeout;
RESET lock_timeout;
NOTIFY pgrst, 'reload schema';
