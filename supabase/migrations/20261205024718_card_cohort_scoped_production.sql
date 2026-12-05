BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

-- The stored cohort is an as-of record. A source correction must stop a
-- superseded production count driving today's cabinet/frame/foil while the
-- existing scheduled fold advances; it must not erase old as-of records.
DO $guard$
BEGIN
  IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.card_cohort(uuid[])'::regprocedure))
       IS DISTINCT FROM 'f122954da03312eca19f8d4e76871371'
     OR md5((SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_card_face(uuid[])'::regprocedure))
       IS DISTINCT FROM 'a42c6ab2b94a68112e1c99206d4e6389'
     OR md5((SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_card_foil(uuid[])'::regprocedure))
       IS DISTINCT FROM 'e8b427c46e9d50ee0ef4bb5d3e867150'
     OR md5((SELECT prosrc FROM pg_proc WHERE oid='public.card_cohort_fold_run(integer)'::regprocedure))
       IS DISTINCT FROM '552b017783a465a2a02577476e545ea4' THEN
    RAISE EXCEPTION 'A card cohort consumer changed; rebase the scoped production guard on the current definitions';
  END IF;
END $guard$;

-- Publish the existing scarcity contract, its cache readers and its writer together.
CREATE OR REPLACE FUNCTION public.vehicle_card_scarcity(p_vehicle_ids uuid[])
RETURNS TABLE(vehicle_id uuid,produced integer,tier text,basis text,production_row_id uuid,source_url text)
LANGUAGE sql STABLE SECURITY INVOKER
BEGIN ATOMIC
  SELECT e.vehicle_id,e.reported_count,e.tier,CASE WHEN e.scope_kind='variant' THEN 'trim' WHEN e.scope_kind='body' THEN 'body' ELSE 'model_year' END,
         e.production_row_id,e.source_url FROM public.vehicle_card_production_evidence(p_vehicle_ids) e WHERE e.scope_status='selected';
END;
COMMENT ON FUNCTION public.vehicle_card_scarcity(uuid[]) IS
  'A model-year or supported variant production count from an exact reviewed source revision. Unmatched, disputed and nonproduction measures never determine card scarcity.';

-- At most 200 indexed latest-row lookups and the same bounded production
-- reader used by the fold. Never search backward for an older matching row.
CREATE FUNCTION public.card_cohorts_with_current_production(p_vehicle_ids uuid[])
RETURNS SETOF public.vehicle_card_cohort
LANGUAGE sql STABLE SECURITY INVOKER
BEGIN ATOMIC
  WITH latest AS MATERIALIZED (
    SELECT c.* FROM (SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id) i
    JOIN public.vehicles v ON v.id=i.id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    CROSS JOIN LATERAL (SELECT h.* FROM public.vehicle_card_cohort h WHERE h.vehicle_id=i.id ORDER BY h.as_of DESC LIMIT 1) c
  ), current_claim AS MATERIALIZED (
    SELECT s.* FROM public.vehicle_card_scarcity((SELECT array_agg(vehicle_id) FROM latest)) s
  )
  SELECT c.* FROM latest c LEFT JOIN current_claim s USING(vehicle_id)
  WHERE c.produced IS NOT DISTINCT FROM s.produced
    AND c.rarity_tier IS NOT DISTINCT FROM coalesce(s.tier,'unrated')
    AND c.production_url IS NOT DISTINCT FROM s.source_url;
END;
REVOKE ALL ON FUNCTION public.card_cohorts_with_current_production(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_cohorts_with_current_production(uuid[]) TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.card_cohorts_with_current_production(uuid[]) IS
  'Current card cohorts only when their retained production inputs agree with the source-scoped reader. Old history remains queryable as history.';

-- Only the latest-row input changes in the three renderers. card_cohort's
-- separate historical subquery for set_since must still read stored history.
DO $patch$
DECLARE
  f regprocedure;
  old text;
  patched text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.card_cohort(uuid[])'::regprocedure,'public.vehicle_card_face(uuid[])'::regprocedure] LOOP
    old:=pg_get_functiondef(f);
    patched:=replace(old, 'FROM ids JOIN public.vehicle_card_cohort c ON c.vehicle_id = ids.id',
      'FROM ids JOIN public.card_cohorts_with_current_production(p_vehicle_ids) c ON c.vehicle_id = ids.id');
    IF patched=old THEN RAISE EXCEPTION 'Missing latest card input in %', f; END IF;
    EXECUTE patched;
  END LOOP;
  old:=pg_get_functiondef('public.vehicle_card_foil(uuid[])'::regprocedure);
  patched:=replace(old,'FROM public.vehicle_card_cohort c','FROM public.card_cohorts_with_current_production(p_vehicle_ids) c');
  IF patched=old THEN RAISE EXCEPTION 'Missing latest foil input'; END IF;
  EXECUTE patched;

  -- The previous writer only compared sums and dress. Two counts can have
  -- the same tier and score but cite different facts; append the new basis.
  old:=pg_get_functiondef('public.card_cohort_fold_run(integer)'::regprocedure);
  patched:=replace(old,'c.points_total, c.watchers, c.engagement_case',
                        'c.points_total, c.watchers, c.engagement_case, c.produced, c.rarity_tier, c.production_url');
  IF patched=old THEN RAISE EXCEPTION 'Missing previous cohort facts'; END IF;
  old:=patched;
  patched:=replace(old,'OR last.watchers IS DISTINCT FROM f.watchers OR last.engagement_case IS DISTINCT FROM f.engagement_case',
    'OR last.watchers IS DISTINCT FROM f.watchers OR last.engagement_case IS DISTINCT FROM f.engagement_case
        OR last.produced IS DISTINCT FROM f.produced OR last.rarity_tier IS DISTINCT FROM f.rarity_case
        OR last.production_url IS DISTINCT FROM f.production_url');
  IF patched=old THEN RAISE EXCEPTION 'Missing cohort change test'; END IF;
  EXECUTE patched;
END $patch$;

COMMIT;
