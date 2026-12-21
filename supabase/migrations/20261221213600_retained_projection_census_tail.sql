-- Restore only the skipped final census page. The 100 immediately preceding
-- keys all carry the last successful page's 11:57:02 UTC census stamp. The
-- next 45, ending at the persisted cursor, predate that page but have older
-- census stamps. The first later arrival in the interval was on Nov 30.
-- Count historical projections on their original cars, including nonpublic
-- cars, as the census does. No evidence, eligibility or verdict changes.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1500ms';
SELECT pg_advisory_xact_lock(hashtextextended('retained_projection_grade_tick', 0));

ALTER TABLE public.retained_projection_grading_state
  ADD COLUMN IF NOT EXISTS census_tail_repair jsonb;
COMMENT ON COLUMN public.retained_projection_grading_state.census_tail_repair IS
  'Receipt for the 2026-11-29 skipped final census page. Includes prior skipped count, exact projection IDs and prior per-car counts. No verdicts.';
COMMENT ON COLUMN public.retained_projection_grading_state.census_skipped IS
  'Projection rows still omitted from the census after exhausted picks. Above zero is a failure. See census_tail_repair for recovered rows.';

DO $repair$
DECLARE
  st public.retained_projection_grading_state;
  first_key constant text := 'retained_listing_year_v1:ffd79ded-4466-4432-9fb4-860102a0473f';
  last_key constant text := 'retained_listing_year_v1:ffffa8f3-49b9-4d21-a95b-6e38b98d346b';
  first_id constant uuid := 'ae56d5b4-643a-44de-a5e5-15d527922024';
  last_id constant uuid := '53b33c95-7496-45e2-a082-a535beabbec6';
  last_page constant timestamptz := '2026-11-29 11:57:02+00';
  prior_sig constant text := '3ba4cc2be7958e630e71eee79d93fb63';
  tail_sig constant text := '47b88b566183783d1a3f73c25c8eb4d0';
  evidence jsonb;
  valid boolean;
  n integer;
BEGIN
  SELECT * INTO STRICT st FROM public.retained_projection_grading_state WHERE id FOR UPDATE;
  IF st.census_tail_repair IS NOT NULL THEN
    IF st.census_tail_repair->>'tail_signature' IS DISTINCT FROM tail_sig THEN
      RAISE EXCEPTION 'Unexpected census repair receipt';
    END IF;
    RETURN;
  END IF;
  IF NOT st.census_done OR st.census_skipped <> 45 OR st.census_attempts <> 0
     OR st.census_si IS DISTINCT FROM last_key OR st.census_id IS DISTINCT FROM last_id THEN
    RAISE EXCEPTION 'Unexpected historical census boundary';
  END IF;

  -- Both bounds are on the indexed source_identifier. Do not range past
  -- the saved end into unrelated retained evidence. Later arrivals do not
  -- belong to this page. Refuse an ambiguous time, oversized window, missing
  -- car or changed key, timestamp, count, attribution or visibility stamp.
  WITH window_rows AS MATERIALIZED (
    SELECT o.id, o.source_identifier AS si, o.vehicle_id AS v, o.ingested_at AS t,
           o.source_observation_id AS src, o.merged_from_vehicle_id AS moved
      FROM public.vehicle_observations o
     WHERE o.source_identifier >= first_key AND o.source_identifier <= last_key
       AND (o.source_identifier,o.id) >= (first_key,first_id)
       AND (o.source_identifier,o.id) <= (last_key,last_id)
       AND o.extraction_method='retained_listing_property_projection_v1'
       AND o.source_identifier LIKE 'retained\_listing\_%'
     ORDER BY o.source_identifier,o.id LIMIT 257
  ), historical AS (
    SELECT row_number() OVER (ORDER BY z.si,z.id) AS seq, z.*, b.censused_at, b.projections, b.public_readable
      FROM window_rows z LEFT JOIN public.retained_projection_backfill_cars b ON b.vehicle_id=z.v
     WHERE z.t < last_page
  ), proof AS (
    SELECT h.*, concat_ws('/',id,si,v,src,extract(epoch FROM t),coalesce(moved::text,'-'),
                          projections,public_readable,extract(epoch FROM censused_at)) AS witness
      FROM historical h
  )
  SELECT (SELECT count(*)<=256 AND count(t)=count(*) AND
            count(*) FILTER (WHERE t>=last_page AND t<'2026-11-30 00:00+00'::timestamptz)=0 FROM window_rows)
         AND count(*)=145 AND count(DISTINCT v)=145 AND count(moved)=0 AND count(projections)=145
         AND count(*) FILTER (WHERE si='retained_listing_year_v1:'||src::text)=145
         AND bool_and(CASE WHEN seq<=100 THEN censused_at>=last_page AND censused_at<last_page+interval '1 second'
                           ELSE censused_at<last_page END)
         AND md5(string_agg(witness,'|' ORDER BY seq) FILTER (WHERE seq<=100))=prior_sig
         AND md5(string_agg(witness,'|' ORDER BY seq) FILTER (WHERE seq>100))=tail_sig,
         jsonb_agg(jsonb_build_object('projection_id',id,'vehicle_id',v,'source_observation_id',src,
           'prior_count',projections,'censused_at',censused_at) ORDER BY seq) FILTER (WHERE seq>100)
    INTO valid,evidence FROM proof;

  IF valid IS NOT TRUE OR jsonb_array_length(evidence) IS DISTINCT FROM st.census_skipped THEN
    RAISE EXCEPTION 'Skipped census page or preceding commit changed since review';
  END IF;

  -- The census is a historical count, not the live count at repair time.
  -- Preserve the visibility stamp, car page cursor, attempts and grade.
  UPDATE public.retained_projection_backfill_cars b
     SET projections=b.projections+1
    FROM jsonb_to_recordset(evidence) AS x(vehicle_id uuid, prior_count integer, censused_at timestamptz)
   WHERE b.vehicle_id=x.vehicle_id AND b.projections=x.prior_count AND b.censused_at=x.censused_at;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>st.census_skipped THEN RAISE EXCEPTION 'Incomplete census recovery'; END IF;

  UPDATE public.retained_projection_grading_state
     SET census_skipped=census_skipped-n,
         census_tail_repair=jsonb_build_object('repaired_at',clock_timestamp(),'prior_skipped',st.census_skipped,
           'previous_page_signature',prior_sig,'tail_signature',tail_sig,'work',evidence)
   WHERE id;
END
$repair$;
COMMIT;
