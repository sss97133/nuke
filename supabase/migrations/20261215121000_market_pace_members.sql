-- A committed Market line or bar opens the public vehicle records behind it.
-- Keep the existing grain, measured houses, calendar and venue attribution.
-- This is a reconstruction from the current fold. A revision detects a changed
-- page set, not a way to restore past memberships or establish an auction result.
-- Rollback: supabase/rollbacks/20261215121000_market_pace_members_down.sql
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '8s';

-- The family/date index starts with (brand, family_key). A whole-market date
-- probe would walk it end-to-end. Use a day-leading path covering only the four
-- columns required for membership and venue attribution. The model and other
-- profile fields are read for a page only.
CREATE INDEX IF NOT EXISTS mv_family_sales_pace_date
  ON public.mv_family_sales (sale_date) INCLUDE (vehicle_id,source,usd);

CREATE OR REPLACE FUNCTION public.market_pace_members(
  p_brand text, p_family_key text, p_through date, p_days integer,
  p_as_of timestamptz, p_last_settled date,
  p_house text DEFAULT NULL, p_exclude boolean DEFAULT false,
  p_cursor jsonb DEFAULT NULL, p_limit integer DEFAULT 12
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET timezone = 'UTC'
SET datestyle = 'ISO, YMD'
AS $fn$
DECLARE
  -- Public HTTPS media only. Admit the observed catalogue paths and
  -- timestamp hints without forwarding userinfo, arbitrary tokens or fragments.
  image_pattern constant text := '^https://[a-z0-9][a-z0-9.-]*(:[0-9]{1,5})?/[^?#[:space:]]+([?](src=Images/live/[a-z0-9_./%-]+|t=[0-9]+))?$';
  invalid constant jsonb := '{"state":"unavailable","reason":"invalid_selection"}';
  absent constant jsonb := '{"state":"unavailable","reason":"no_series"}';
  missing constant jsonb := '{"state":"unavailable","reason":"no_point"}';
  changed constant jsonb := '{"state":"stale","reason":"changed"}';
  sel jsonb;
  series jsonb; venue jsonb; line jsonb; point jsonb;
  houses text[]; first_day date; endpoint text;
  page_revision text; after_usd bigint; after_id uuid;
  target_n bigint := 0; target_usd numeric := 0;
  n bigint; amount numeric; days_found int; sign_n int;
  rounded boolean := false;
  answer jsonb;
BEGIN
  IF p_days IS NULL OR p_days NOT IN (1,7,30) OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 24
     OR p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_last_settled IS NULL OR NOT isfinite(p_last_settled)
     OR p_through IS NULL OR p_through NOT BETWEEN date '0001-01-01' AND current_date
     OR p_through > p_last_settled OR p_exclude IS NULL OR (p_exclude AND p_house IS NULL)
     OR (p_family_key IS NOT NULL AND p_brand IS NULL)
     OR EXISTS (SELECT FROM unnest(ARRAY[p_brand,p_family_key,p_house]) arg
                WHERE arg IS NOT NULL AND (octet_length(arg) NOT BETWEEN 1 AND 192
                  OR arg <> btrim(arg) OR arg ~ '[[:cntrl:]]')) THEN
    RETURN invalid;
  END IF;
  IF p_cursor IS NOT NULL THEN
    IF jsonb_typeof(p_cursor) <> 'object' OR pg_column_size(p_cursor)>512 THEN RETURN invalid; END IF;
    IF p_cursor - ARRAY['revision','usd','vehicle_id'] <> '{}'::jsonb
       OR jsonb_typeof(p_cursor->'revision') IS DISTINCT FROM 'string'
       OR (p_cursor->>'revision' ~ '^[0-9a-f]{64}$') IS NOT TRUE
       OR jsonb_typeof(p_cursor->'usd') IS DISTINCT FROM 'number'
       OR (p_cursor->>'usd' ~ '^[1-9][0-9]{0,15}$') IS NOT TRUE
       OR (p_cursor->>'vehicle_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') IS NOT TRUE THEN
      RETURN invalid;
    END IF;
    page_revision := p_cursor->>'revision';
    after_usd := (p_cursor->>'usd')::bigint;
    after_id := (p_cursor->>'vehicle_id')::uuid;
  END IF;

  -- Never assemble the all-makes or a large missing series synchronously.
  -- Uncached small scopes use the same owner after a bounded index probe.
  SELECT s.payload INTO series FROM public.market_pace_series_snapshot s
   WHERE s.scope_key = coalesce(p_brand,'') || chr(31) || coalesce(p_family_key,'');
  IF series IS NULL THEN
    IF p_brand IS NULL THEN RETURN absent; END IF;
    SELECT count(*) INTO n FROM (
      SELECT 1 FROM public.mv_family_sales f WHERE f.brand=p_brand
        AND (p_family_key IS NULL OR f.family_key=p_family_key) LIMIT 1001
    ) probe;
    IF n NOT BETWEEN 1 AND 1000 THEN RETURN absent; END IF;
    series := public.market_pace_series(p_brand,p_family_key);
  END IF;
  sel := jsonb_build_object('brand',p_brand,'family_key',p_family_key);
  IF series->'scope' IS DISTINCT FROM sel OR series->>'window_days' IS DISTINCT FROM '30' THEN
    RETURN absent;
  END IF;
  IF (series->>'as_of')::timestamptz IS DISTINCT FROM p_as_of
     OR (series->>'last_settled')::date IS DISTINCT FROM p_last_settled THEN RETURN changed; END IF;

  houses := ARRAY(SELECT h FROM jsonb_array_elements_text(series->'houses') t(h) ORDER BY h COLLATE "C");
  IF cardinality(houses)=0 THEN RETURN absent; END IF;
  IF p_house IS NOT NULL THEN
    IF (p_house=ANY(houses)) IS NOT TRUE THEN RETURN invalid; END IF;
    SELECT j INTO venue FROM jsonb_array_elements(series->'by_venue') j WHERE j->>'house'=p_house;
    IF venue IS NULL THEN RETURN absent; END IF;
    houses := CASE WHEN p_exclude THEN array_remove(houses,p_house) ELSE ARRAY[p_house] END;
    IF cardinality(houses)=0 THEN RETURN invalid; END IF;
  END IF;

  -- A volume bar is an exact day or week. A line point represents a trailing
  -- 30-day window, even on a weekly chart. Prefer exact endpoint totals, then
  -- exact daily sums. For older points only the original rounded rate survives.
  first_day := p_through-(p_days-1);
  IF p_days=30 THEN
    SELECT k INTO endpoint FROM jsonb_each(series->'ranges') r(k,v)
     WHERE v->>'start'=p_through::text ORDER BY k LIMIT 1;
  END IF;
  FOR line, sign_n IN
    SELECT series,1 WHERE p_house IS NULL OR p_exclude
    UNION ALL SELECT venue,CASE WHEN p_exclude THEN -1 ELSE 1 END WHERE p_house IS NOT NULL
  LOOP
    IF p_days IN (1,7) THEN
      SELECT (j->>1)::bigint, (j->>2)::numeric INTO n,amount
      FROM jsonb_array_elements(line->(CASE WHEN p_days=7 THEN 'weeks' ELSE 'days' END)) j
      WHERE j->>0=p_through::text;
    ELSIF p_through=p_last_settled THEN
      n := (line#>>'{ranges,1y,n30_end}')::bigint;
      amount := (line#>>'{ranges,1y,usd30_end}')::numeric;
    ELSIF endpoint IS NOT NULL THEN
      n := (line->'ranges'->endpoint->>'n30_start')::bigint;
      amount := (line->'ranges'->endpoint->>'usd30_start')::numeric;
    ELSE
      SELECT count(*),sum((j->>1)::bigint),sum((j->>2)::numeric) INTO days_found,n,amount
      FROM jsonb_array_elements(line->'days') j WHERE j->>0 BETWEEN first_day::text AND p_through::text;
      IF days_found<>30 THEN
        IF p_exclude THEN RETURN missing; END IF;
        SELECT j INTO point FROM (
          SELECT jsonb_array_elements(line->'days') j UNION ALL
          SELECT jsonb_array_elements(line->'weeks') j
        ) positions WHERE j->>0=p_through::text LIMIT 1;
        -- A count / 30 rounded to hundredths uniquely determines the count.
        -- A dollar pace rounded to whole dollars does not determine the total.
        n := round((point->>3)::numeric*30)::bigint;
        amount := (point->>4)::numeric;
        rounded := true;
      END IF;
    END IF;
    IF n IS NULL OR amount IS NULL THEN RETURN missing; END IF;
    target_n := target_n+sign_n*n;
    target_usd := target_usd+sign_n*amount;
  END LOOP;
  IF target_n<0 OR target_usd<0 THEN RETURN changed; END IF;
  IF target_n>12000 THEN RETURN '{"state":"unavailable","reason":"size_limit"}'::jsonb; END IF;

  -- One statement, one MVCC snapshot. Hash the projected membership and
  -- measured fields, independent of page size and unrelated refreshes.
  -- Each call must match the supplied chart clocks above. A link can reopen
  -- tomorrow if the selected set and measured values have remained identical.
  -- Check public identity on the cursor and every emitted row, images on this page.
  WITH members AS MATERIALIZED (
    SELECT s.vehicle_id,s.source,s.sale_date,s.usd
    FROM public.v_family_sales_by_venue s
    WHERE p_brand IS NULL AND s.sale_date BETWEEN first_day AND p_through AND s.source=ANY(houses)
    UNION ALL
    SELECT s.vehicle_id,s.source,s.sale_date,s.usd
    FROM public.v_family_sales_by_venue s
    WHERE s.brand=p_brand AND (p_family_key IS NULL OR s.family_key=p_family_key)
      AND s.sale_date BETWEEN first_day AND p_through AND s.source=ANY(houses)
    LIMIT 12001
  ), measured AS MATERIALIZED (
    SELECT count(*) AS records,coalesce(sum(m.usd),0) AS usd,
           count(*) FILTER (WHERE after_id IS NULL OR m.usd<after_usd
                         OR (m.usd=after_usd AND m.vehicle_id>after_id)) AS remaining,
           encode(sha256(convert_to(jsonb_build_array(
             'market_pace_members_v1',sel,p_through,p_days,houses,p_house,p_exclude,
             string_agg(m::text,E'\n' ORDER BY m.vehicle_id))::text,'UTF8')),'hex') AS revision
    FROM members m
  ), page AS MATERIALIZED (
    SELECT m.* FROM members m
    WHERE after_id IS NULL OR m.usd<after_usd OR (m.usd=after_usd AND m.vehicle_id>=after_id)
    ORDER BY m.usd DESC,m.vehicle_id LIMIT p_limit+(after_id IS NOT NULL)::int
  ), readable AS MATERIALIZED (
    SELECT p.*,s.brand,s.family_key,s.year,s.model
    FROM page p JOIN public.vehicles v ON p.vehicle_id=v.id
    JOIN public.mv_family_sales s ON s.vehicle_id=p.vehicle_id
    WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind='vehicle'
      AND coalesce(v.status,'') NOT IN ('merged','deleted','rejected','duplicate')
      -- Recheck the upstream price gate on at most the page and its cursor.
      -- Use its point reader, never the bulk untrusted-ID scan.
      AND public.vehicle_sale_price_untrusted_read(v.id) IS FALSE
  ), display AS MATERIALIZED (
    SELECT r.* FROM readable r WHERE r.vehicle_id IS DISTINCT FROM after_id
  )
  SELECT CASE
    WHEN a.records<>target_n OR (CASE WHEN rounded THEN round(a.usd/30) ELSE a.usd END)<>target_usd
      OR (after_id IS NOT NULL AND (page_revision<>a.revision OR
          NOT EXISTS (SELECT FROM readable r WHERE r.vehicle_id=after_id AND r.usd=after_usd)))
      OR (SELECT count(*) FROM display)<>least(a.remaining,p_limit) THEN changed
    ELSE jsonb_build_object(
      'state','ok','grain','vehicle_record','scope',sel,'from',first_day,'through',p_through,
      'days',p_days,'house',p_house,'exclude',p_exclude,'as_of',series->'as_of',
      'last_settled',p_last_settled,'n',a.records,'usd',a.usd,'revision',a.revision,
      'check',CASE WHEN rounded THEN 'rounded' ELSE 'exact' END,
      'rows',coalesce((
        SELECT jsonb_agg(to_jsonb(d)||jsonb_build_object('image_url',photo.url) ORDER BY d.usd DESC,d.vehicle_id)
        FROM display d
        -- A current, gallery-eligible external profile photo. Never imply it
        -- witnessed the listed sale, or substitute a user/custody image.
        LEFT JOIN LATERAL (
          SELECT coalesce(CASE WHEN i.thumbnail_url ~* image_pattern THEN i.thumbnail_url END,
                          CASE WHEN i.medium_url ~* image_pattern THEN i.medium_url END,i.image_url) AS url
          FROM public.vehicle_images i
          WHERE i.vehicle_id=d.vehicle_id AND i.is_primary AND i.is_sensitive IS FALSE
            AND i.is_external IS TRUE AND i.user_id IS NULL AND i.is_video IS NOT TRUE
            AND i.image_url ~* image_pattern AND public.vehicle_image_gallery_eligible(i) IS TRUE
          ORDER BY i.created_at,i.id LIMIT 1
        ) photo ON true
      ),'[]'::jsonb),
      'next',CASE WHEN a.remaining>p_limit THEN (
        SELECT jsonb_build_object('revision',a.revision,'usd',d.usd,'vehicle_id',d.vehicle_id)
        FROM display d ORDER BY d.usd,d.vehicle_id DESC LIMIT 1
      ) END
    ) END INTO answer FROM measured a;
  RETURN answer;
END
$fn$;
REVOKE ALL ON FUNCTION public.market_pace_members(text,text,date,integer,timestamptz,date,text,boolean,jsonb,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_pace_members(text,text,date,integer,timestamptz,date,text,boolean,jsonb,integer)
  TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.market_pace_members(text,text,date,integer,timestamptz,date,text,boolean,jsonb,integer)
  IS 'Reconstruct a settled market_pace_series bar or rolling window from the current priced vehicle fold. Ordered by USD DESC, vehicle_id ASC. Revision guards pagination, not historical replay.';
COMMIT;
