-- Read-only composition of requirements. The expression is an array of alternatives.
-- Conditions within an alternative must all hold on ONE subject at the caller's grain.
-- Existing readers supply evidence. This evaluator never reads user rows, accepts SQL,
-- awards a grade, or treats an absent witness as negative evidence.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '8s';

CREATE FUNCTION public.stack_match_conditions(
  p_routes jsonb, p_present text[], p_opposed text[] DEFAULT '{}'::text[]
) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $match$
DECLARE
  result jsonb;
BEGIN
  IF jsonb_typeof(p_routes) IS DISTINCT FROM 'array'
     OR p_present IS NULL OR p_opposed IS NULL
     OR cardinality(p_present) + cardinality(p_opposed) > 4096
     OR coalesce(array_ndims(p_present),1) <> 1 OR coalesce(array_ndims(p_opposed),1) <> 1 THEN
    RAISE EXCEPTION 'Expected alternatives and two sets of evidence keys' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(p_routes) NOT BETWEEN 1 AND 8
     OR octet_length(p_routes::text) > 16384
     OR EXISTS (
       SELECT FROM jsonb_array_elements(p_routes) r(keys)
        WHERE CASE WHEN jsonb_typeof(keys) = 'array'
                   THEN jsonb_array_length(keys) NOT BETWEEN 1 AND 8 ELSE true END
     ) THEN
    RAISE EXCEPTION 'Use one to eight alternatives with one to eight required keys each' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (
    SELECT FROM jsonb_array_elements(p_routes) r(keys)
      CROSS JOIN LATERAL jsonb_array_elements(r.keys) k(item)
      WHERE jsonb_typeof(item) <> 'string' OR length(item #>> '{}') NOT BETWEEN 1 AND 160
        OR (item #>> '{}') ~ '^[[:space:]]|[[:space:]]$|[[:cntrl:]]'
  ) OR array_position(p_present,NULL) IS NOT NULL OR array_position(p_opposed,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'Expected nonempty, exact condition keys' USING ERRCODE = '22023';
  END IF;

  WITH inputs AS MATERIALIZED (
    SELECT DISTINCT r.n, k.key,
      k.key = ANY(p_present) AS yes, k.key = ANY(p_opposed) AS no
    FROM jsonb_array_elements(p_routes) WITH ORDINALITY AS r(keys,n)
    CROSS JOIN LATERAL jsonb_array_elements_text(r.keys) AS k(key)
  ), classified AS (
    SELECT n,
      coalesce(array_agg(key ORDER BY key) FILTER (WHERE yes AND NOT no), '{}') AS met,
      coalesce(array_agg(key ORDER BY key) FILTER (WHERE NOT yes AND NOT no), '{}') AS missing,
      coalesce(array_agg(key ORDER BY key) FILTER (WHERE NOT yes AND no), '{}') AS opposed,
      coalesce(array_agg(key ORDER BY key) FILTER (WHERE yes AND no), '{}') AS disputed
    FROM inputs GROUP BY n
  ), routes AS MATERIALIZED (
    SELECT *, CASE WHEN cardinality(opposed) > 0 THEN 'opposed'
                   WHEN cardinality(disputed) > 0 THEN 'disputed'
                   WHEN cardinality(missing) > 0 THEN 'unresolved'
                   ELSE 'supported' END AS state
    FROM classified
  ), summary AS (
    SELECT CASE WHEN bool_or(state='supported') THEN 'supported'
                WHEN bool_or(state='unresolved') THEN 'unresolved'
                WHEN bool_or(state='disputed') THEN 'disputed'
                ELSE 'opposed' END AS state,
           count(*) FILTER (WHERE state='supported') AS supported_routes,
           jsonb_agg(to_jsonb(r) ORDER BY n) AS routes
    FROM routes r
  )
  SELECT jsonb_build_object(
    'state', s.state, 'routes', s.routes,
    'depends_on', ARRAY(SELECT DISTINCT key FROM inputs ORDER BY key),
    -- Only a genuinely new match counts. A route with two holes is never one step away.
    'opens_with', ARRAY(SELECT DISTINCT missing[1] FROM routes
                        WHERE s.supported_routes=0 AND state='unresolved' AND cardinality(missing)=1 ORDER BY 1),
    -- Withdrawal of a single key loses support only if every satisfied alternative used it.
    'relies_on', ARRAY(SELECT key FROM routes r CROSS JOIN LATERAL unnest(r.met) u(key)
                       WHERE r.state='supported' GROUP BY key HAVING count(*)=s.supported_routes ORDER BY key)
  ) INTO result FROM summary s;
  RETURN result;
END
$match$;
REVOKE ALL ON FUNCTION public.stack_match_conditions(jsonb,text[],text[]) FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.stack_match_conditions(jsonb,text[],text[]) IS
  'Pure condition evaluation per subject. Supply observed positive and negative keys for the same scope and time. Alternatives of conjunctions. Returns missing, disputed and opposed inputs per route and the single changes that could gain or lose support. No facts or actions are recorded.';

-- Lift the same evaluator to a collection. Each row id is a witness, not a vote.
-- A step groups ONLY surviving witnesses, tests the alternatives on each group,
-- then passes on the original witnesses in the chosen groups. A later regrouping
-- cannot silently admit a sibling from the wider population. Return every stage
-- so authors can trace a member backward, including unresolved and opposed paths.
CREATE FUNCTION public.stack_match_cohorts(p_steps jsonb, p_records jsonb)
RETURNS TABLE(step_no integer, subject text, members text[], present text[], opposed text[], verdict jsonb, selected boolean)
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $cohorts$
DECLARE
  spec jsonb;
  dimension text;
  requested text[];
  eligible text[];
  retained text[];
  member text;
  g record;
BEGIN
  IF jsonb_typeof(p_steps) IS DISTINCT FROM 'array' OR jsonb_typeof(p_records) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Expected steps and input records' USING ERRCODE='22023';
  END IF;
  IF jsonb_array_length(p_steps) NOT BETWEEN 1 AND 5 OR jsonb_array_length(p_records)>8192 THEN
    RAISE EXCEPTION 'Use one to five steps over at most 8192 records' USING ERRCODE='22023';
  END IF;
  IF EXISTS (
    SELECT FROM jsonb_array_elements(p_records) AS rows_(item)
     WHERE jsonb_typeof(item->'id') IS DISTINCT FROM 'string' OR length(item->>'id') NOT BETWEEN 1 AND 160
        OR jsonb_typeof(item->'subjects') IS DISTINCT FROM 'object'
        OR jsonb_typeof(item->'keys') IS DISTINCT FROM 'array'
        OR (item ? 'opposed' AND jsonb_typeof(item->'opposed') IS DISTINCT FROM 'array')
  ) THEN RAISE EXCEPTION 'A record needs an id, subjects, and evidence keys' USING ERRCODE='22023'; END IF;
  SELECT array_agg(DISTINCT item->>'id') INTO eligible FROM jsonb_array_elements(p_records) AS rows_(item);
  IF coalesce(cardinality(eligible),0) <> jsonb_array_length(p_records)
     OR EXISTS (
       SELECT FROM jsonb_array_elements(p_records) AS rows_(item)
       CROSS JOIN LATERAL jsonb_array_elements(item->'keys' || coalesce(item->'opposed','[]')) AS keys_(k)
       WHERE jsonb_typeof(k) <> 'string' OR length(k #>> '{}') NOT BETWEEN 1 AND 160
          OR (k #>> '{}') ~ '^[[:space:]]|[[:space:]]$|[[:cntrl:]]'
     ) OR EXISTS (
       SELECT FROM jsonb_array_elements(p_records) AS rows_(item)
       CROSS JOIN LATERAL jsonb_each(item->'subjects') AS dims(k,v)
       WHERE jsonb_typeof(v) NOT IN ('string','null') OR length(btrim(v #>> '{}')) NOT BETWEEN 1 AND 160
     ) THEN
    RAISE EXCEPTION 'Require unique record ids, exact keys and scalar subjects' USING ERRCODE='22023';
  END IF;
  step_no := 0;
  FOR spec IN SELECT value FROM jsonb_array_elements(p_steps) LOOP
    step_no := step_no + 1;
    dimension := spec->>'grain';
    IF jsonb_typeof(spec) IS DISTINCT FROM 'object' OR jsonb_typeof(spec->'grain') IS DISTINCT FROM 'string'
       OR length(btrim(dimension)) NOT BETWEEN 1 AND 80 OR spec - ARRAY['grain','routes','carry'] <> '{}'::jsonb
       OR (spec ? 'carry' AND (jsonb_typeof(spec->'carry') <> 'string'
           OR spec->>'carry' NOT IN ('supported','one_missing','unresolved','opposed','disputed'))) THEN
      RAISE EXCEPTION 'Use a grain, alternatives and an optional result to carry forward' USING ERRCODE='22023';
    END IF;
    SELECT array_agg(key ORDER BY key) INTO requested
    FROM jsonb_array_elements_text(public.stack_match_conditions(spec->'routes','{}')->'depends_on') d(key);
    retained := '{}';
    FOR g IN
      WITH items AS MATERIALIZED (
        SELECT e.id, e.subjects->>dimension AS bucket, e.keys, coalesce(e.opposed,'{}') AS negatives
        FROM jsonb_to_recordset(p_records) AS e(id text, subjects jsonb, keys text[], opposed text[])
        JOIN unnest(eligible) AS allowed(id) USING(id)
        WHERE e.subjects->>dimension IS NOT NULL
      ), grouped AS (
        SELECT i.bucket, array_agg(i.id ORDER BY i.id) AS ids,
               jsonb_agg(to_jsonb(i.keys)) AS positives, jsonb_agg(to_jsonb(i.negatives)) AS negatives
        FROM items i GROUP BY i.bucket
      ), facts AS (
        SELECT h.bucket,h.ids,
          ARRAY(SELECT DISTINCT k FROM jsonb_array_elements(h.positives) AS a(tags)
                CROSS JOIN LATERAL jsonb_array_elements_text(a.tags) u(k) ORDER BY k) AS yes,
          ARRAY(SELECT DISTINCT k FROM jsonb_array_elements(h.negatives) AS a(tags)
                CROSS JOIN LATERAL jsonb_array_elements_text(a.tags) u(k) ORDER BY k) AS no
        FROM grouped h
      ), patterns AS MATERIALIZED (
        SELECT f.*,ARRAY(SELECT k FROM unnest(requested) d(k) WHERE k=ANY(f.yes) ORDER BY k) AS pos,
                   ARRAY(SELECT k FROM unnest(requested) d(k) WHERE k=ANY(f.no) ORDER BY k) AS neg
        FROM facts f
      ), decisions AS MATERIALIZED (
        SELECT p.pos,p.neg,public.stack_match_conditions(spec->'routes',p.pos,p.neg) AS result
        FROM (SELECT DISTINCT pos,neg FROM patterns) p
      )
      SELECT p.bucket,p.ids,p.yes,p.no,d.result FROM patterns p JOIN decisions d USING(pos,neg)
    LOOP
      subject := g.bucket;
      members := g.ids;
      present := g.yes;
      opposed := g.no;
      verdict := g.result;
      -- A shortfall can be the subject of another question. Selecting that set
      -- leaves every original verdict intact, including the missing conditions.
      selected := CASE WHEN spec->>'carry'='one_missing'
                       THEN jsonb_array_length(g.result->'opens_with') > 0
                       ELSE g.result->>'state'=coalesce(spec->>'carry','supported') END;
      RETURN NEXT;
      IF step_no < jsonb_array_length(p_steps) AND selected THEN
        FOREACH member IN ARRAY g.ids LOOP retained := array_append(retained, member); END LOOP;
      END IF;
    END LOOP;
    eligible := retained;
  END LOOP;
END
$cohorts$;
REVOKE ALL ON FUNCTION public.stack_match_cohorts(jsonb,jsonb) FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.stack_match_cohorts(jsonb,jsonb) IS
  'Bounded on-demand composition. Each stage regroups surviving evidence by an explicit subject, with witness ids, missing, opposing and disputed inputs. The caller supplies authorized records. No SQL input, storage, inference or action.';

-- Extend the existing private photo_work_proof_read with an explicitly requested
-- evidence view. The 3-argument summary and its callers remain unchanged.
-- No user-supplied SQL. A session is context. Never infer labor or a performer.
CREATE FUNCTION public.photo_work_proof_read(
  p_person uuid, p_from date, p_to date, p_query jsonb
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $read$
DECLARE
  z text := p_query->>'zone';
  grain text := p_query->>'grain';
  routes jsonb := p_query->'routes';
  only_vehicle uuid;
  target text := p_query->>'subject';
  skip integer := 0;
  result jsonb;
  include_endpoints boolean := coalesce((p_query->>'include_endpoints')='true',false);
  prior jsonb := coalesce(p_query->'within','[]'::jsonb);
  steps jsonb;
BEGIN
  IF auth.uid() IS NULL OR p_person IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Only the signed-in person may inspect their work history' USING ERRCODE = '42501';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_to)
     OR p_from < DATE '0001-01-01' OR p_to > DATE '9999-12-30' OR p_from > p_to
     OR jsonb_typeof(p_query) IS DISTINCT FROM 'object' OR octet_length(p_query::text) > 18000
     OR jsonb_typeof(prior) IS DISTINCT FROM 'array'
     OR grain IS NULL OR grain NOT IN ('image','day','vehicle_day','vehicle')
     OR z IS NULL OR length(z)>80 THEN
    RAISE EXCEPTION 'Give a finite date range, a time zone and image, day, vehicle_day or vehicle' USING ERRCODE='22023';
  END IF;
  IF (p_query ? 'vehicle_id' AND (jsonb_typeof(p_query->'vehicle_id')<>'string' OR p_query->>'vehicle_id' = ''))
     OR jsonb_array_length(prior)>4
     OR (p_query ? 'include_endpoints' AND jsonb_typeof(p_query->'include_endpoints')<>'boolean')
     OR p_query - ARRAY['include_endpoints','within','grain','zone','routes','vehicle_id','subject','offset'] <> '{}'::jsonb
     OR NOT EXISTS (SELECT FROM pg_catalog.pg_timezone_names WHERE name=z)
     OR (p_query ? 'subject' AND (jsonb_typeof(p_query->'subject') <> 'string' OR length(target) NOT BETWEEN 1 AND 100))
     OR (p_query ? 'offset' AND (target IS NULL OR jsonb_typeof(p_query->'offset') <> 'number'
         OR p_query->>'offset' !~ '^[0-9]{1,5}$')) THEN
    RAISE EXCEPTION 'Unknown option, zone or invalid evidence page' USING ERRCODE='22023';
  END IF;
  only_vehicle := (p_query->>'vehicle_id')::uuid;
  skip := coalesce((p_query->>'offset')::integer,0);
  steps := prior || jsonb_build_array(jsonb_build_object('grain',grain,'routes',routes));
  -- Check each prefix before reading sources. A caller supplies conditions, never ids to admit.
  PERFORM public.stack_match_cohorts(steps,'[]'::jsonb);
  IF EXISTS (SELECT FROM jsonb_array_elements(steps) s(spec)
             WHERE spec->>'grain' NOT IN ('image','day','vehicle_day','vehicle')
                OR coalesce(spec->>'carry','supported') NOT IN ('supported','one_missing'))
   OR EXISTS (
    SELECT FROM jsonb_array_elements(steps) s(spec)
    CROSS JOIN LATERAL jsonb_array_elements(spec->'routes') r(keys)
    CROSS JOIN LATERAL jsonb_array_elements_text(keys) k(key)
    WHERE key NOT IN ('photo:any','photo:work','link:vehicle','link:withdrawn','link:review','link:legacy','session:coincides','session:start','session:end')
      AND key !~ '^(activity|skill):[^[:space:]].*$'
  ) THEN RAISE EXCEPTION 'Unknown grouping or kind of work evidence' USING ERRCODE='22023'; END IF;

  -- Bound the lookup by this person's permitted ids before visiting work JSON.
  -- The capture index uses coalesce(taken_at,created_at). Require an actual
  -- capture date, even though the same index also orders undated uploads.
  WITH scoped AS MATERIALIZED (
    SELECT v.id FROM public.vehicle_images v
    WHERE v.user_id=p_person AND v.taken_at IS NOT NULL
      AND coalesce(v.taken_at,v.created_at) >= (p_from::timestamp AT TIME ZONE z)
      AND coalesce(v.taken_at,v.created_at) < ((p_to+1)::timestamp AT TIME ZONE z)
      AND (only_vehicle IS NULL OR v.vehicle_id=only_vehicle)
  ), labeled AS MATERIALIZED (
    SELECT a.id AS reading_id, a.image_id, a.created_at AS recorded_at, a.analyzed_at, a.analysis_tier,
           a.inferred_findings->>'photo_work_pass' AS pass, a.inferred_findings->'work' AS w,
           i.vehicle_id AS filed_id,i.gate,i.decision,i.taken_at,(i.taken_at AT TIME ZONE z)::date AS d
    FROM scoped scope
    CROSS JOIN LATERAL (
      SELECT a.id,a.image_id,a.created_at,a.analyzed_at,a.analysis_tier,a.inferred_findings
      FROM public.image_analysis_records a
      WHERE a.image_id=scope.id AND a.inferred_findings ? 'photo_work_pass'
        AND a.superseded_by IS NULL AND a.superseded_at IS NULL
        AND jsonb_typeof(a.inferred_findings#>'{work,activity}')='string'
        AND btrim(a.inferred_findings#>>'{work,activity}') NOT IN ('','none','inspection')
        AND length(btrim(a.inferred_findings#>>'{work,activity}'))<=151
        AND btrim(a.inferred_findings#>>'{work,activity}') !~ '[[:cntrl:]]'
      OFFSET 0
    ) a
    CROSS JOIN LATERAL (
      SELECT i.vehicle_id,i.vision_gate_status::text AS gate,i.image_vehicle_match_status::text AS decision,i.taken_at
      FROM public.vehicle_images i
      WHERE i.id=a.image_id AND i.user_id=p_person AND i.taken_at >= (p_from::timestamp AT TIME ZONE z)
      AND i.taken_at < ((p_to+1)::timestamp AT TIME ZONE z)
      AND i.is_duplicate IS NOT TRUE AND i.duplicate_of IS NULL AND i.is_video IS NOT TRUE
      AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.doc_flag IS NOT TRUE
      AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL AND i.superseded_at IS NULL
      AND i.vision_gate_status::text IS DISTINCT FROM 'rejected_personal'
      AND i.image_vehicle_match_status::text IS DISTINCT FROM 'unrelated'
      AND (only_vehicle IS NULL OR (coalesce(i.vision_gate_status::text,'approved')='approved'
           AND i.image_vehicle_match_status::text IS DISTINCT FROM 'mismatch'))
      AND (only_vehicle IS NULL OR i.vehicle_id=only_vehicle)
      OFFSET 0
    ) i
    LIMIT 8193
  ), sessions AS MATERIALIZED (
    SELECT s.id,s.vehicle_id,s.session_date,s.start_image_id,s.end_image_id,s.session_type
    FROM public.work_sessions s
    WHERE s.user_id=p_person AND s.vehicle_id IS NOT NULL
      AND (only_vehicle IS NULL OR s.vehicle_id=only_vehicle)
  ), endpoints AS MATERIALIZED (
    -- Read an exact endpoint even if no model labelled this photo as work.
    -- A same-day session alone cannot introduce a photo. Both account and
    -- vehicle must agree. Keep the photo's own capture date across midnight.
    SELECT e.image_id,i.vehicle_id,i.gate,i.decision,i.taken_at
    FROM (
      SELECT vehicle_id,start_image_id AS image_id FROM sessions WHERE start_image_id IS NOT NULL
      UNION
      SELECT vehicle_id,end_image_id FROM sessions WHERE end_image_id IS NOT NULL
    ) e
    CROSS JOIN LATERAL (
      SELECT i.vehicle_id,i.vision_gate_status::text AS gate,i.image_vehicle_match_status::text AS decision,i.taken_at
      FROM public.vehicle_images i
      WHERE i.id=e.image_id AND i.user_id=p_person AND i.vehicle_id=e.vehicle_id
        AND i.taken_at >= (p_from::timestamp AT TIME ZONE z) AND i.taken_at < ((p_to+1)::timestamp AT TIME ZONE z)
        AND i.is_duplicate IS NOT TRUE AND i.duplicate_of IS NULL AND i.is_video IS NOT TRUE
        AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.doc_flag IS NOT TRUE
        AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL AND i.superseded_at IS NULL
        AND i.vision_gate_status::text IS DISTINCT FROM 'rejected_personal'
        AND i.image_vehicle_match_status::text IS DISTINCT FROM 'unrelated'
        AND (only_vehicle IS NULL OR (coalesce(i.vision_gate_status::text,'approved')='approved'
             AND i.image_vehicle_match_status::text IS DISTINCT FROM 'mismatch'))
      OFFSET 0
    ) i
    WHERE include_endpoints AND i.gate IS DISTINCT FROM 'rejected_misattributed'
      AND i.decision IS DISTINCT FROM 'mismatch' AND NOT EXISTS (SELECT FROM labeled l WHERE l.image_id=e.image_id)
    LIMIT 8193
  ), raw AS MATERIALIZED (
    SELECT 'read:'||l.reading_id::text AS witness_id,l.* FROM labeled l
    UNION ALL
    SELECT 'link:'||e.image_id::text,NULL,e.image_id,NULL,NULL,NULL,NULL,NULL,
           e.vehicle_id,e.gate,e.decision,e.taken_at,(e.taken_at AT TIME ZONE z)::date FROM endpoints e
    LIMIT 8193
  ), work AS MATERIALIZED (
    -- The owner's photograph can survive a removed or undecided vehicle link.
    -- Only accepted links (and pre-gate filings) support vehicle questions.
    SELECT r.*,
      CASE WHEN coalesce(r.gate,'approved')='approved' AND r.decision IS DISTINCT FROM 'mismatch'
           THEN r.filed_id END AS vehicle_id,
      CASE WHEN r.gate='rejected_misattributed' OR r.decision='mismatch' THEN 'link:withdrawn'
           WHEN r.filed_id IS NOT NULL AND r.gate IN ('review_needed','pending') THEN 'link:review'
           WHEN r.filed_id IS NOT NULL AND r.gate IS NULL THEN 'link:legacy' END AS link_note
    FROM raw r
  ), links AS MATERIALIZED (
    -- Separate exact frame references from mere coincidence of a recorded date
    -- and a vehicle. An endpoint can cross midnight or disagree with session_date.
    SELECT w.witness_id, s.id, s.session_date, s.session_type, 'session:coincides' AS k
    FROM work w JOIN sessions s ON s.vehicle_id=w.vehicle_id AND s.session_date=w.d
    UNION ALL
    SELECT w.witness_id, s.id, s.session_date, s.session_type, 'session:start'
    FROM work w JOIN sessions s ON s.vehicle_id=w.filed_id AND s.start_image_id=w.image_id
      AND w.link_note IS DISTINCT FROM 'link:withdrawn'
    UNION ALL
    SELECT w.witness_id, s.id, s.session_date, s.session_type, 'session:end'
    FROM work w JOIN sessions s ON s.vehicle_id=w.filed_id AND s.end_image_id=w.image_id
      AND w.link_note IS DISTINCT FROM 'link:withdrawn'
  ), context AS (
    SELECT l.witness_id,array_agg(DISTINCT l.k ORDER BY l.k) AS tags,
      jsonb_agg(jsonb_build_object('id',l.id,'kind',l.k,'date',l.session_date,'type',l.session_type)
                ORDER BY l.id,l.k) AS refs
    FROM links l GROUP BY l.witness_id
  ), observations AS MATERIALIZED (
    SELECT w.*,
      jsonb_build_object('vehicle_day',w.d::text || '@' || w.vehicle_id::text,
                         'vehicle',w.vehicle_id,'image',w.image_id,'day',w.d::text) AS dimensions,
      ARRAY['photo:any'] || CASE WHEN w.reading_id IS NOT NULL THEN ARRAY['photo:work','activity:' || btrim(w.w->>'activity')]
                                 ELSE '{}'::text[] END
      || CASE WHEN w.link_note IS NOT NULL THEN ARRAY[w.link_note] ELSE '{}'::text[] END
      || CASE WHEN w.vehicle_id IS NOT NULL THEN ARRAY['link:vehicle'] ELSE '{}'::text[] END
      || ARRAY(SELECT DISTINCT 'skill:' || lower(btrim(x #>> '{}'))
               FROM jsonb_array_elements(CASE WHEN jsonb_typeof(w.w->'skill_keys')='array'
                                          THEN w.w->'skill_keys' ELSE '[]'::jsonb END) raw(x)
               WHERE jsonb_typeof(x)='string' AND length(btrim(x #>> '{}')) BETWEEN 1 AND 154
                 AND btrim(x #>> '{}') !~ '[[:cntrl:]]' ORDER BY 1)
      || coalesce(c.tags,'{}') AS tags, coalesce(c.refs,'[]'::jsonb) AS refs
    FROM work w LEFT JOIN context c ON c.witness_id=w.witness_id
    WHERE (SELECT count(*) FROM work) <= 8192
  ), traversed AS MATERIALIZED (
    SELECT t.* FROM public.stack_match_cohorts(steps, coalesce((
      SELECT jsonb_agg(jsonb_build_object('id',o.witness_id,'subjects',o.dimensions,'keys',o.tags))
      FROM observations o
    ),'[]'::jsonb)) t
  ), stage_summary AS (
    SELECT s.n, count(t.subject) AS subjects,
           count(*) FILTER (WHERE t.verdict->>'state'='supported') AS supported,
           count(*) FILTER (WHERE t.selected) AS selected,
           coalesce(sum(cardinality(t.members)),0) AS included,
           coalesce(sum(cardinality(t.members)) FILTER (WHERE t.selected),0) AS retained
    FROM generate_series(1,jsonb_array_length(prior)) AS s(n)
    LEFT JOIN traversed t ON t.step_no=s.n GROUP BY s.n
  ), members AS MATERIALIZED (
    SELECT t.subject,o.*
    FROM traversed t CROSS JOIN LATERAL unnest(t.members) AS ids(id)
    JOIN observations o ON o.witness_id=ids.id
    WHERE t.step_no=jsonb_array_length(steps)
  ), grouped AS (
    SELECT m.subject, count(DISTINCT m.image_id) AS n,
           min(m.taken_at) AS first_at, max(m.taken_at) AS last_at,
           (array_agg(m.image_id ORDER BY m.taken_at DESC,m.image_id))[1] AS latest,
           CASE WHEN count(DISTINCT m.vehicle_id)=1 AND bool_and(m.vehicle_id IS NOT NULL)
                THEN min(m.vehicle_id::text) END AS vehicle_id,
           md5(string_agg(jsonb_build_array(m.reading_id,m.image_id,m.vehicle_id,m.taken_at,m.tags,m.refs)::text,
                          ',' ORDER BY m.witness_id)) AS revision
    FROM members m GROUP BY m.subject
  ), evaluated AS MATERIALIZED (
    SELECT g.*,t.present,t.verdict FROM grouped g JOIN traversed t USING(subject)
    WHERE t.step_no=jsonb_array_length(steps)
  ), matches AS MATERIALIZED (
    SELECT subject,n,first_at,last_at,latest,vehicle_id,revision FROM evaluated
    WHERE verdict->>'state'='supported'
  ), history AS (
    -- Compare two clocks explicitly. Session dates are recorded dates. Photo
    -- dates use the requested time zone. No join on year can assert a link.
    SELECT year,coalesce(p.photos,0) AS photos,coalesce(p.labeled,0) AS labeled,
           coalesce(p.matched,0) AS matched,coalesce(s.sessions,0) AS sessions
    FROM (
      SELECT extract(year FROM w.d)::int AS year,
             count(DISTINCT w.image_id) AS photos,
             count(DISTINCT w.image_id) FILTER (WHERE w.reading_id IS NOT NULL) AS labeled,
             count(DISTINCT w.image_id) FILTER (WHERE a.subject IS NOT NULL) AS matched
      FROM work w LEFT JOIN members m USING(witness_id) LEFT JOIN matches a ON a.subject=m.subject
      GROUP BY 1
    ) p FULL JOIN (
      SELECT extract(year FROM session_date)::int AS year,count(*) AS sessions
      FROM sessions WHERE session_date BETWEEN p_from AND p_to GROUP BY 1
    ) s USING(year)
  ), counts AS (
    SELECT t.k, count(*) AS subjects,
           count(*) FILTER (WHERE e.verdict->>'state'='supported') AS among_matches,
           count(*) FILTER (WHERE (e.verdict->'relies_on') ? t.k) AS relies_on
      FROM evaluated e CROSS JOIN LATERAL unnest(e.present) t(k)
     GROUP BY t.k
  ), opening AS (
    SELECT k, count(*) AS opens
    FROM evaluated e CROSS JOIN LATERAL jsonb_array_elements_text(e.verdict->'opens_with') a(k)
    GROUP BY k
  ), options AS (
    SELECT k, coalesce(c.subjects,0) AS subjects,coalesce(c.among_matches,0) AS among_matches,
           coalesce(c.relies_on,0) AS relies_on, coalesce(o.opens,0) AS opens
    FROM counts c FULL JOIN opening o USING (k)
  ), ordered AS MATERIALIZED (
    SELECT m.image_id,m.reading_id,m.witness_id,m.taken_at,m.vehicle_id,m.analyzed_at,m.recorded_at,
           m.pass,m.analysis_tier,m.tags AS keys,m.refs AS sessions,m.dimensions,
           row_number() OVER (ORDER BY m.taken_at,m.image_id,m.witness_id)-1 AS ordinal
    FROM members m WHERE m.subject=target
  ), proof AS (
    SELECT k, count(DISTINCT o.image_id) AS photos, min(o.ordinal) AS position,
           (array_agg(o.witness_id ORDER BY o.ordinal))[1] AS witness_id
    FROM ordered o CROSS JOIN LATERAL unnest(o.keys) u(k)
    WHERE EXISTS (SELECT FROM evaluated e WHERE e.subject=target AND (e.verdict->'depends_on') ? k)
    GROUP BY k
  ), detail AS (
    SELECT * FROM ordered ORDER BY ordinal LIMIT 40 OFFSET skip
  )
  SELECT jsonb_build_object(
    'method','work-conditions/1','person',p_person,'as_of',statement_timestamp(),
    'from',p_from,'to',p_to,'grain',grain,'zone',z,'vehicle_id',only_vehicle,'routes',routes,'within',prior,'include_endpoints',include_endpoints,
    'stages',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.n) FROM stage_summary s),'[]'::jsonb),
    'years',coalesce((SELECT jsonb_agg(to_jsonb(y) ORDER BY y.year) FROM history y),'[]'::jsonb),
    'coverage',jsonb_build_object(
      'readings',(SELECT count(*) FROM work),
      'labeled_photos',(SELECT count(DISTINCT image_id) FROM labeled),
      'endpoint_only',(SELECT count(*) FROM endpoints),
      'photos',(SELECT count(DISTINCT image_id) FROM work),
      'unlinked',(SELECT count(DISTINCT image_id) FROM work WHERE vehicle_id IS NULL),
      'review',(SELECT count(DISTINCT image_id) FROM work WHERE link_note='link:review'),
      'withdrawn',(SELECT count(DISTINCT image_id) FROM work WHERE link_note='link:withdrawn'),
      'included_photos',(SELECT count(DISTINCT image_id) FROM members),
      'last_analysis',(SELECT max(analyzed_at) FROM work),
      'subjects',(SELECT count(*) FROM evaluated),
      'supported',(SELECT count(*) FROM matches),
      'unresolved',(SELECT count(*) FROM evaluated WHERE verdict->>'state'='unresolved')),
    'conditions',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.among_matches DESC,o.subjects DESC,o.k) FROM options o),'[]'::jsonb),
    'matches',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY last_at DESC,subject) FROM matches a),'[]'::jsonb),
    'near',coalesce((SELECT jsonb_agg(jsonb_build_object(
                     'subject',subject, 'n',n, 'vehicle_id',vehicle_id, 'first_at',first_at,
                     'last_at',last_at, 'latest',latest, 'revision',revision, 'opens_with',verdict->'opens_with')
                     ORDER BY last_at DESC,subject)
                  FROM evaluated WHERE jsonb_array_length(verdict->'opens_with')>0),'[]'::jsonb),
    'detail',(SELECT jsonb_build_object('subject',e.subject,'verdict',e.verdict,
                     'readings',(SELECT count(*) FROM ordered),'offset',skip,
                     'proof',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY k) FROM proof p),'[]'::jsonb),
                     'sources',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY ordinal) FROM detail t),'[]'::jsonb))
              FROM evaluated e WHERE e.subject=target)
  ) INTO result;
  IF (result#>>'{coverage,readings}')::int > 8192 THEN
    RAISE EXCEPTION 'Choose a shorter date range or a vehicle. More than 8192 work readings.' USING ERRCODE='54000';
  END IF;
  RETURN result;
END
$read$;
REVOKE ALL ON FUNCTION public.photo_work_proof_read(uuid,date,date,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.photo_work_proof_read(uuid,date,date,jsonb) TO authenticated;
COMMENT ON FUNCTION public.photo_work_proof_read(uuid,date,date,jsonb) IS
  'Owner only. Compose exact conditions on current work labels and optional explicit session photos per image, local day, vehicle or vehicle and day. Session dates and image pointers are context. No proof of performance, elapsed labor, authorship, ownership or payment. On-demand, snapshot at statement start.';

NOTIFY pgrst, 'reload schema';
COMMIT;
