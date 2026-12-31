-- Contract: 20261231112000, on the fixtures of test_photo_readings_rule_rows.sql. The line on the photo pipeline's newest readings finds what it found of the pipeline's rows, by any route, also one of next
-- year, rings while one of them is open and is quiet under the rule; rows of other sources are not opened for it; older ones are not its business; the part numbers keep their own line; the file runs
-- twice, refuses where the line is not there, and the undo brings the line back to the letter. Empty disposable PG17 only, every row invented. -- ALLOW_RAW_TESTIMONY_WRITE
\ir test_photo_readings_rule_rows.sql
-- That contract leaves both lines standing and the read rule dropped, so every reading of the pipeline is open here.
CREATE FUNCTION public.t_line(p_column text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN  -- how many rows the line looks at, and whether it rings
  UPDATE public.private_row_probes SET active = (subject_column = p_column);
  SELECT string_agg((r ->> 'private_sampled') || CASE WHEN (r ->> 'exposed')::boolean THEN ' rings' ELSE ' quiet' END, ', ') INTO v FROM jsonb_array_elements(public.assay_private_row_exposure() -> 'relations') r WHERE r ->> 'kind' = 'user';
  UPDATE public.private_row_probes SET active = true; RETURN v; END $$;
CREATE TABLE public.t_line_was AS SELECT * FROM public.private_row_probes WHERE owner_lane = 'photo-readings';
SELECT public.t_assert((SELECT count(*) FROM public.t_line_was) = 2 AND public.t_line('source_url') = '7 rings' AND public.t_line('source_identifier') = '1 rings', 'before: seven readings of the last five hours, one of them a part number: ' || public.t_line('source_url') || ' ' || public.t_line('source_identifier'));

\ir ../migrations/20261231112000_photo_reading_line_reads_less.sql
\ir ../migrations/20261231112000_photo_reading_line_reads_less.sql
SELECT public.t_assert(public.t_line('source_url') = '6 rings' AND public.t_line('source_identifier') = '1 rings', 'after: the pipeline''s six, by five known routes and one of next year; the part number in its own line: ' || public.t_line('source_url') || ' ' || public.t_line('source_identifier'));
SELECT public.t_assert(count(*) = 2 AND count(*) FILTER (WHERE to_jsonb(p) = to_jsonb(w)) = 1 AND bool_and(to_jsonb(p) - 'sample_filter' = to_jsonb(w) - 'sample_filter'), 'one filter changed and nothing else') FROM public.private_row_probes p JOIN public.t_line_was w USING (rank);
BEGIN;
UPDATE public.vehicle_observations SET ingested_at = now() - interval '6 hours' WHERE id::text LIKE '7000000%' AND id::text NOT LIKE '70000004%';
SELECT public.t_assert(public.t_line('source_url') = '1 rings', 'older readings are not looked at: ' || public.t_line('source_url'));
UPDATE public.vehicle_observations SET source_id = '50000000-0000-0000-0000-000000000003' WHERE id::text LIKE '70000004%';
SELECT public.t_assert(public.t_line('source_url') = '0 quiet', 'nor another source''s rows: ' || public.t_line('source_url'));
ROLLBACK;
-- Under the rule, with a row for each route it knows, the line is quiet; a route without one rings.
\ir ../migrations/20261126105000_vehicle_observation_private_shapes.sql
SELECT public.t_assert(public.t_line('source_url') = '6 quiet', 'under the rule: ' || public.t_line('source_url'));
UPDATE public.vehicle_observation_private_shapes SET active = false WHERE shape_key = 'photo_reading_next_year';
SELECT public.t_assert(public.t_line('source_url') = '6 rings', 'a route without its rule row: ' || public.t_line('source_url'));

\ir ../rollbacks/20261231112000_photo_reading_line_reads_less_down.sql
SELECT public.t_assert(count(*) = 2 AND bool_and(to_jsonb(p) = to_jsonb(w)), 'undone, to the letter') FROM public.private_row_probes p JOIN public.t_line_was w USING (rank);
DELETE FROM public.private_row_probes WHERE subject_column = 'source_url';
\set ON_ERROR_STOP off
\ir ../migrations/20261231112000_photo_reading_line_reads_less.sql
\set ON_ERROR_STOP on
SELECT public.t_assert(:'LAST_ERROR_MESSAGE' LIKE '%the line of 20261231104500 is not there%', 'without the line it says so: ' || :'LAST_ERROR_MESSAGE');
SELECT 'PASS photo_reading_line_reads_less' AS result;
