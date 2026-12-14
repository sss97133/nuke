-- Contract for 20261213185300_model_groups_rv_decode on top of the all-records contract (same fresh database): a
-- 1990 truck titled only "Pickup" whose VIN decode says V3500 is on the 1973 platform generation with its series, a
-- decoded C3500 of the same year stays GMT400, and the new rule rows start a pass by themselves.
\ir test_model_groups_all_records.sql
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
INSERT INTO public.vehicles (id, make, model, year, is_public)
VALUES ('00000000-0000-0000-0000-000000000021', 'GMC', 'Pickup', 1990, true),
       ('00000000-0000-0000-0000-000000000022', 'GMC', 'Pickup', 1990, true);
INSERT INTO public.vehicle_nomenclature (vehicle_id, series, body_designation, decode_scope, conflicts, make)
VALUES ('00000000-0000-0000-0000-000000000021', 'V3500', 'pickup', 'in', NULL, 'GMC'),
       ('00000000-0000-0000-0000-000000000022', 'C3500', 'pickup', 'in', NULL, 'GMC');
\ir ../migrations/20261213185300_model_groups_rv_decode.sql
\ir ../migrations/20261213185300_model_groups_rv_decode.sql
DO $t$
DECLARE r jsonb; calls int := 0; p0 int := (SELECT max(pass_no) FROM public.model_group_coverage);
BEGIN
  IF (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'model_group_member' AND citation_locator = 'lead'
        AND code = 'gm_ck_gen3' AND qualifiers ? 'series') <> 2 THEN RAISE EXCEPTION 'rows inserted once'; END IF;
  IF (SELECT count(*) FROM public.vehicle_decode_rules WHERE code = 'gm_ck_gmt400' AND year_min = 1988 AND year_max = 1991 AND superseded_at IS NULL
        AND qualifiers ? 'series' AND qualifiers ? 'name_pattern') <> 2
     OR (SELECT count(*) FROM public.vehicle_decode_rules WHERE code = 'gm_ck_gmt400' AND year_min = 1988 AND year_max = 1991 AND superseded_at IS NOT NULL) <> 2 THEN
    RAISE EXCEPTION 'gmt400 1988-91 rule superseded once per make'; END IF;
  LOOP
    r := public.model_group_resolve(300, 3000, 24); calls := calls + 1;
    EXIT WHEN (SELECT max(pass_no) FROM public.model_group_coverage) > p0 OR calls > 60;
  END LOOP;
  IF calls > 60 THEN RAISE EXCEPTION 'the new rule rows did not start and finish a pass: %', r; END IF;
  IF pg_temp.edge(21, 'platform') IS DISTINCT FROM 'gm_ck' OR pg_temp.edge(21, 'generation') IS DISTINCT FROM 'gm_ck_gen3' OR pg_temp.edge(21, 'series') IS DISTINCT FROM 'gm_ck_series_k30' THEN
    RAISE EXCEPTION 'V3500 1990: % % %', pg_temp.edge(21, 'platform'), pg_temp.edge(21, 'generation'), pg_temp.edge(21, 'series'); END IF;
  IF pg_temp.edge(22, 'generation') IS DISTINCT FROM 'gm_ck_gmt400' OR pg_temp.edge(22, 'series') IS DISTINCT FROM 'gm_ck_series_c3500' THEN
    RAISE EXCEPTION 'C3500 1990: % %', pg_temp.edge(22, 'generation'), pg_temp.edge(22, 'series'); END IF;
  -- earlier fixtures keep their generation
  IF pg_temp.edge(2, 'generation') IS DISTINCT FROM 'gm_ck_gen3' OR pg_temp.edge(16, 'generation') IS DISTINCT FROM 'gm_ck_gmt400' OR pg_temp.edge(17, 'generation') IS DISTINCT FROM 'gm_ck_k2xx' THEN
    RAISE EXCEPTION 'earlier generations moved'; END IF;
  IF EXISTS (SELECT 1 FROM public.model_group_conflicts c WHERE c.vehicle_id IN ('00000000-0000-0000-0000-000000000021', '00000000-0000-0000-0000-000000000022')) THEN
    RAISE EXCEPTION 'decode fixtures must not conflict'; END IF;
END
$t$;
SELECT 'model_groups_rv_decode contract ok' AS result;
