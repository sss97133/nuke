-- Which car each of a person's phone albums stands for, as rows.
--
-- Defect: a person sorts photos on the phone into albums, one album a car. Postgres keeps every album whole (image_sets.metadata, the list
-- of photo ids the phone sent) and joins it to nothing. The list names phone photo ids, and most photo rows do not. The one link from an
-- album to a car, album_sync_map.vehicle_id, is written once, has no foreign key, and still names cars that were deleted since.
-- The missing join was already here: library_inventory is the phone's own list of its photos, each with its capture time to the
-- millisecond. A photo row meets its library item by the phone's id, or by that time.
-- Fix: a fold over what is stored. It files no photo, moves none and looks at no picture.
--   photo_library_items(person)  photo row -> the library items it can be
--   photo_album_members(person)  photo row -> album, when every item it can be is in that album
--   photo_album_cars(person)     album -> car: how many filings, the share on each car, the check against the album's name, and a verdict
--   fold_photo_evidence(person)  writes that to evidence_links (source_kind photos_album): one current row per album and car
--   v_photo_album_cars           reads those rows
-- Cars are read through vehicle_merge_terminal(), so no row names a car that was merged away, deleted or is held.
--
-- Verdicts, one per album:
--   settled           named for a car, enough filings, one car has the share, and its year and make fit the name
--   several_cars      enough filings, and no car has the share
--   name_contradicts  one car has the share, and its year or make is not the name's
--   too_few           named for a car, with fewer filings than the rule asks for
--   no_car_named      the name does not begin with a model year
--   album_gone        the album left the map; written once, to end the rows it had
-- The numbers are rows in photo_adjacency_rules (album_*). Each evidence row names the numbers it was judged by, so a changed number
-- rewrites it.
--
-- Changes to what exists: evidence_writer_names() gains fold_photo_evidence, the way 20261021220000 says a writer is added. The guards
-- themselves are untouched, so the fold runs only as a top-level API call with the service key, never from pg_cron or q.sh.
-- Contract: supabase/sql/test_photo_album_cars.sql. Rollback: supabase/rollbacks/20261230193000_photo_album_cars_down.sql.
-- guardrail-allow(testimony-write): fold_photo_album_cars: a step of fold_photo_evidence, the listed writer; no role may call it alone
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- Both bodies as read live on 2026-12-30. If one has moved on, stop instead of undoing somebody's change.
DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.evidence_writer_names()', 'dbc8779323dd88c31f1e28fca2a377a2'),
    ('public.evidence_caller_check(text)', 'cf927d887762de62452828a7de4e7ecb')) AS x (fn, was)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(r.fn) AND (md5(p.prosrc) = r.was OR p.prosrc ~ 'fold_photo_evidence')) THEN
      RAISE EXCEPTION '% changed since this was written. Read it again before replacing it.', r.fn;
    END IF;
  END LOOP;
END $guard$;

INSERT INTO public.photo_adjacency_rules (rule_key, num_value, text_values, note) VALUES
  ('album_least_filings', 5, NULL, 'A phone album stands for a car only with at least this many filings in it. One picture on one car is one filing, however many rows it has.'),
  ('album_share', 0.8, NULL, 'And with at least this share of those filings on that car.'),
  ('album_year_within', 1, NULL, 'And with the car''s model year within this many years of the year the album''s name begins with.'),
  ('album_same_make', NULL, ARRAY['chevrolet', 'gmc'], 'Makes the album''s name and the car''s record may differ between: the same truck sold under two names.'),
  ('album_own_signals', NULL, ARRAY['device_album_map'], 'Filings made because of the album (reattribution_audit reason ''signal=...''). An album is no witness for itself, so they are not counted.')
ON CONFLICT (rule_key) DO NOTHING;
COMMENT ON TABLE public.photo_adjacency_rules IS
  'Rules of the album-adjacent photo filer (photo_adjacency_score): thresholds (num_value), trusted anchor signals and sources, and system:<key> keyword patterns (text_values, case-insensitive regex; num_value = priority, lower first). The album_* rows are photo_album_cars()''s: when a phone album stands for one car. Changed by migration.';

COMMENT ON TABLE public.album_sync_map IS
  'One row per photo album of a person. image_set_id is the newest list of its photos the phone sent. Rows the Mac importer made (scripts/photo-sync-album-manager.py) have no list, so nothing here says which photos they held.';
COMMENT ON COLUMN public.album_sync_map.vehicle_id IS
  'The car named when the album first arrived. Written once, without a foreign key, so it can name a car that was deleted since. For the car an album stands for read v_photo_album_cars.';

CREATE OR REPLACE FUNCTION public.photo_library_items(p_user uuid)
RETURNS TABLE (image_id uuid, item text, met_by text)
LANGUAGE sql STABLE ROWS 30000
SET search_path = public, pg_temp
AS $function$
  WITH library AS MATERIALIZED (
    SELECT l.asset_local_id AS item, floor(extract(epoch FROM l.creation_date) * 1000 + 0.5)::bigint AS ms
      FROM library_inventory l
     WHERE l.user_id = p_user AND l.creation_date IS NOT NULL
  ), photos AS MATERIALIZED (
    SELECT i.id, floor(extract(epoch FROM i.taken_at) * 1000 + 0.5)::bigint AS ms,
           CASE WHEN i.source = 'capture_relay_ios' THEN nullif(i.exif_data->>'uuid', '') END AS phone_id  -- other sources keep other ids there
      FROM vehicle_images i
     WHERE i.user_id = p_user AND i.is_superseded IS NOT TRUE
  ), by_time AS MATERIALIZED (
    -- Two programs cut the same time to a millisecond, one down and one to the nearest.
    SELECT p.id, l.item
      FROM photos p
     CROSS JOIN (VALUES (-1), (0), (1)) AS beside (ms)
      JOIN library l ON l.ms = p.ms + beside.ms
     WHERE p.phone_id IS NULL
  )
  SELECT p.id, p.phone_id, 'id' FROM photos p WHERE p.phone_id IS NOT NULL
  UNION ALL
  SELECT t.id, t.item, 'time' FROM by_time t
  UNION ALL
  -- A time kept to the whole second can be any item of that second.
  SELECT p.id, l.item, 'second'
    FROM photos p
    JOIN library l ON l.ms / 1000 = p.ms / 1000
   WHERE p.phone_id IS NULL AND p.ms % 1000 = 0 AND NOT EXISTS (SELECT 1 FROM by_time t WHERE t.id = p.id)
$function$;
COMMENT ON FUNCTION public.photo_library_items(uuid) IS
  'The items of a person''s phone library each of their photo rows can be: by the phone''s own id, else by capture time to the millisecond, else, for a time kept to the second, every item of that second. Several items for one row mean it is not known which. A row the library list does not know is left out.';

CREATE OR REPLACE FUNCTION public.photo_album_members(p_user uuid)
RETURNS TABLE (album_id uuid, image_id uuid, picture text, met_by text)
LANGUAGE sql STABLE ROWS 20000
SET search_path = public, pg_temp
AS $function$
  WITH met AS MATERIALIZED (
    SELECT m.image_id, m.item, m.met_by, count(*) OVER (PARTITION BY m.image_id) AS items FROM photo_library_items(p_user) m
  ), listed AS MATERIALIZED (
    SELECT DISTINCT a.id AS album_id, e.photo->>'local_id' AS item
      FROM album_sync_map a
      JOIN image_sets s ON s.id = a.image_set_id AND s.source_contract = 'photokit_album_v1'
     CROSS JOIN LATERAL (SELECT s.metadata #> '{capture,album,photos}' AS photos) p
     CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(p.photos) = 'array' THEN p.photos ELSE '[]'::jsonb END) AS e (photo)
     WHERE a.user_id = p_user
  )
  SELECT l.album_id, m.image_id, min(m.item), min(m.met_by)
    FROM met m
    JOIN listed l ON l.item = m.item
   GROUP BY l.album_id, m.image_id, m.items
  HAVING count(*) = m.items
$function$;
COMMENT ON FUNCTION public.photo_album_members(uuid) IS
  'Which photo rows of a person are in which of their phone''s albums (album_id = album_sync_map.id), by the newest list the phone sent. A row is in an album only when every library item it can be is in it. picture is the same for two rows of one picture.';

CREATE OR REPLACE FUNCTION public.photo_album_cars(p_user uuid)
RETURNS TABLE (album_id uuid, vehicle_id uuid, verdict text, is_lead boolean, listed integer, met integer, filed integer, on_car integer,
               cars integer, on_gone_car integer, year_fits boolean, make_fits boolean, image_set_id uuid, read_at timestamptz)
LANGUAGE sql STABLE ROWS 500
SET search_path = public, pg_temp
AS $function$
  WITH rule AS MATERIALIZED (
    SELECT max(r.num_value) FILTER (WHERE r.rule_key = 'album_least_filings') AS least,
           max(r.num_value) FILTER (WHERE r.rule_key = 'album_share') AS share,
           max(r.num_value) FILTER (WHERE r.rule_key = 'album_year_within') AS years,
           max(r.text_values) FILTER (WHERE r.rule_key = 'album_same_make') AS same_make,
           max(r.text_values) FILTER (WHERE r.rule_key = 'album_own_signals') AS own_signals
      FROM photo_adjacency_rules r
     WHERE r.rule_key LIKE 'album\_%' AND r.enabled
  ), albums AS MATERIALIZED (
    SELECT a.id, s.id AS image_set_id, s.source_observed_at AS read_at, a.apple_album_name AS name,
           CASE WHEN jsonb_typeof(p.photos) = 'array' THEN jsonb_array_length(p.photos) ELSE 0 END AS listed
      FROM album_sync_map a
      JOIN image_sets s ON s.id = a.image_set_id AND s.source_contract = 'photokit_album_v1'
     CROSS JOIN LATERAL (SELECT s.metadata #> '{capture,album,photos}' AS photos) p
     WHERE a.user_id = p_user
  ), members AS MATERIALIZED (
    SELECT m.album_id, m.image_id, m.picture FROM photo_album_members(p_user) m
  ), placed AS MATERIALIZED (
    SELECT m.album_id, m.picture, i.id, i.vehicle_id
      FROM members m
      JOIN vehicle_images i ON i.id = m.image_id AND i.vehicle_id IS NOT NULL
       AND coalesce(i.vision_gate_status::text, '') NOT IN ('rejected_misattributed', 'rejected_personal')
     WHERE NOT EXISTS (
       SELECT 1 FROM reattribution_audit r, rule
        WHERE r.old_observation_id = i.id AND r.new_vehicle_id = i.vehicle_id
          AND split_part(split_part(r.reason, 'signal=', 2), ';', 1) = ANY (rule.own_signals))
  ), survivors AS MATERIALIZED (
    SELECT x.vehicle_id, vehicle_merge_terminal(x.vehicle_id) AS car FROM (SELECT DISTINCT p.vehicle_id FROM placed p) x
  ), filings AS MATERIALIZED (
    -- One picture on one car. A picture filed on two cars is a filing on each, so it cannot settle an album for either.
    SELECT DISTINCT p.album_id, p.picture, s.car FROM placed p JOIN survivors s ON s.vehicle_id = p.vehicle_id
  ), per_car AS (
    SELECT f.album_id, f.car, count(*) AS n FROM filings f WHERE f.car IS NOT NULL GROUP BY 1, 2
  ), per_album AS (
    SELECT f.album_id, count(f.car) AS filed, count(DISTINCT f.car) AS cars, count(*) FILTER (WHERE f.car IS NULL) AS on_gone_car
      FROM filings f GROUP BY 1
  ), names AS MATERIALIZED (
    SELECT a.id, substring(a.name FROM '^\s*((?:19|20)[0-9]{2})\s+\S')::integer AS year, regexp_split_to_array(lower(btrim(a.name)), '\s+') AS words
      FROM albums a
  ), known AS MATERIALIZED (
    SELECT lower(c.canonical_name) AS word FROM canonical_makes c
    UNION SELECT lower(c.display_name) FROM canonical_makes c
    UNION SELECT r.alias_text FROM make_alias_ref r
           WHERE r.relation_type = 'same_make' AND r.retired_at IS NULL AND r.kind IS DISTINCT FROM 'truncated_make'
  ), makes AS MATERIALIZED (
    -- The first make in the name, read as two words before one.
    SELECT DISTINCT ON (n.id) n.id, make_canonical_key(k.word, n.year) AS make
      FROM names n
     CROSS JOIN LATERAL generate_series(2, cardinality(n.words)) AS at (i)
     CROSS JOIN (VALUES (2), (1)) AS long (n)
      JOIN known k ON k.word = array_to_string(n.words[at.i:at.i + long.n - 1], ' ')
     WHERE n.year IS NOT NULL
     ORDER BY n.id, at.i, long.n DESC
  ), cars AS MATERIALIZED (
    SELECT v.id, v.year, make_canonical_key(v.make, v.year) AS make FROM vehicles v WHERE v.id IN (SELECT c.car FROM per_car c)
  ), ranked AS MATERIALIZED (
    SELECT a.id, a.image_set_id, a.read_at, a.listed, n.year AS named, c.car, coalesce(c.n, 0) AS on_car,
           coalesce(t.filed, 0) AS filed, coalesce(t.cars, 0) AS cars, coalesce(t.on_gone_car, 0) AS on_gone_car,
           abs(v.year - n.year) <= rule.years AS year_fits,
           m.make = v.make OR coalesce(m.make = ANY (rule.same_make) AND v.make = ANY (rule.same_make), false) AS make_fits,
           row_number() OVER (PARTITION BY a.id ORDER BY c.n DESC NULLS LAST, c.car) AS place
      FROM albums a
     CROSS JOIN rule
      JOIN names n ON n.id = a.id
      LEFT JOIN makes m ON m.id = a.id
      LEFT JOIN per_album t ON t.album_id = a.id
      LEFT JOIN per_car c ON c.album_id = a.id
      LEFT JOIN cars v ON v.id = c.car
  ), judged AS (
    -- Every test asks for a yes, so a rule row that is missing or switched off settles nothing.
    SELECT r.id, CASE WHEN r.named IS NULL THEN 'no_car_named'
                      WHEN (r.filed >= rule.least) IS NOT TRUE THEN 'too_few'
                      WHEN (r.on_car >= rule.share * r.filed) IS NOT TRUE THEN 'several_cars'
                      WHEN r.year_fits IS NOT TRUE OR r.make_fits IS FALSE THEN 'name_contradicts'
                      ELSE 'settled' END AS verdict
      FROM ranked r CROSS JOIN rule
     WHERE r.place = 1
  )
  SELECT r.id, r.car, j.verdict, r.place = 1, r.listed, coalesce(w.met, 0)::integer, r.filed::integer, r.on_car::integer, r.cars::integer,
         r.on_gone_car::integer, r.year_fits, r.make_fits, r.image_set_id, r.read_at
    FROM ranked r
    JOIN judged j ON j.id = r.id
    LEFT JOIN (SELECT m.album_id, count(DISTINCT m.picture) AS met FROM members m GROUP BY 1) w ON w.album_id = r.id
$function$;
COMMENT ON FUNCTION public.photo_album_cars(uuid) IS
  'Which car each phone album of a person stands for, worked out now. One row per album and car with a filing in it, or one row with no car. The verdict is the album''s and repeats on its rows; is_lead marks the car with the most filings. listed: photos in the phone''s list. met: pictures of those with a photo row here. filed: filings on a living car (a picture on two cars counts for each). on_gone_car: filings on a car that was deleted or is held. v_photo_album_cars reads the stored copy.';

CREATE OR REPLACE FUNCTION public.fold_photo_album_cars(p_user uuid)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_started timestamptz := clock_timestamp();
  v_run uuid := gen_random_uuid();
  v_rules jsonb;
  v_rule text;
  v_next evidence_links[];
  v_changed text[];
  v_counts jsonb;
BEGIN
  SELECT jsonb_object_agg(r.rule_key, coalesce(to_jsonb(r.num_value), to_jsonb(r.text_values))) INTO v_rules
    FROM photo_adjacency_rules r WHERE r.rule_key LIKE 'album\_%' AND r.enabled;
  v_rule := concat_ws('/', 'album_car.v1', v_rules->>'album_least_filings', v_rules->>'album_share', v_rules->>'album_year_within');

  WITH now_current AS MATERIALIZED (
    SELECT l.id, l.source_row_id AS album_id, l.vehicle_id
      FROM evidence_links l
     WHERE l.user_id = p_user AND l.superseded_by IS NULL AND l.source_kind = 'photos_album' AND l.source_table = 'album_sync_map'
  ), found AS MATERIALIZED (
    SELECT * FROM photo_album_cars(p_user)
  ), told AS (
    SELECT f.album_id, f.vehicle_id, f.verdict, f.is_lead, f.on_car, f.filed,
           jsonb_strip_nulls(jsonb_build_object('kind', 'photos_album', 'ref', f.image_set_id, 'rule', v_rule, 'verdict', f.verdict, 'lead', f.is_lead,
             'listed', f.listed, 'met', f.met, 'filed', f.filed, 'on_car', f.on_car, 'share', round(f.on_car::numeric / nullif(f.filed, 0), 3),
             'cars', f.cars, 'on_gone_car', f.on_gone_car, 'year_fits', f.year_fits, 'make_fits', f.make_fits, 'read_at', f.read_at)) AS said
      FROM found f
    UNION ALL
    SELECT g.album_id, NULL, 'album_gone', true, 0, 0,
           jsonb_build_object('kind', 'photos_album', 'ref', g.album_id, 'rule', v_rule, 'verdict', 'album_gone', 'lead', true)
      FROM (SELECT DISTINCT c.album_id FROM now_current c WHERE NOT EXISTS (SELECT 1 FROM found f WHERE f.album_id = c.album_id)) g
  )
  SELECT array_agg(jsonb_populate_record(NULL::evidence_links, jsonb_build_object(
           'id', gen_random_uuid(), 'user_id', p_user, 'run_id', v_run, 'source_kind', 'photos_album',
           'source_table', 'album_sync_map', 'source_row_id', r.album_id, 'source_key', 'album_sync_map:' || r.album_id,
           'vehicle_id', r.vehicle_id, 'subject_key', CASE WHEN r.vehicle_id IS NULL THEN 'album:' || r.album_id END,
           'role', CASE WHEN r.is_lead AND r.verdict = 'settled' THEN 'supports' WHEN r.is_lead AND r.verdict = 'name_contradicts' THEN 'contradicts' ELSE 'context' END,
           'pass', 'photos_album', 'join_key', 'filed_photos',
           -- The share, held back while the filings are few: 2 of 2 is 0.75, 98 of 100 is 0.971.
           'confidence', CASE WHEN r.vehicle_id IS NULL THEN 0 ELSE round((r.on_car + 1)::numeric / (r.filed + 2), 3) END,
           'evidence', jsonb_build_array(r.said), 'supersedes', c.id, 'created_by', 'fold_photo_evidence', 'created_at', now())))
    INTO v_next
    FROM told r
    LEFT JOIN now_current c ON c.album_id = r.album_id AND c.vehicle_id IS NOT DISTINCT FROM r.vehicle_id;

  -- An album is rewritten whole when any of its rows changed, came or went.
  SELECT array_agg(DISTINCT coalesce(n.source_key, o.source_key)) INTO v_changed
    FROM unnest(v_next) n
    FULL JOIN (SELECT l.* FROM evidence_links l
                WHERE l.user_id = p_user AND l.superseded_by IS NULL AND l.source_kind = 'photos_album' AND l.source_table = 'album_sync_map') o
      ON o.source_key = n.source_key AND coalesce(o.vehicle_id::text, o.subject_key) = coalesce(n.vehicle_id::text, n.subject_key)
   WHERE n.id IS NULL OR o.id IS NULL OR (n.role, n.confidence, n.evidence) IS DISTINCT FROM (o.role, o.confidence, o.evidence);

  SELECT coalesce(jsonb_object_agg(x.verdict, x.albums), '{}'::jsonb) || jsonb_build_object(
           'albums', coalesce(sum(x.albums), 0),
           'rows_written', (SELECT count(*) FROM unnest(v_next) n WHERE n.source_key = ANY (v_changed)),
           'rows_ended', (SELECT count(*) FROM evidence_links l WHERE l.user_id = p_user AND l.superseded_by IS NULL
                            AND l.source_kind = 'photos_album' AND l.source_table = 'album_sync_map' AND l.source_key = ANY (v_changed)))
    INTO v_counts
    FROM (SELECT n.evidence #>> '{0,verdict}' AS verdict, count(*) AS albums FROM unnest(v_next) n WHERE (n.evidence #>> '{0,lead}')::boolean GROUP BY 1) x;

  -- Nothing changed: one run a day still says the fold ran.
  IF v_changed IS NULL AND EXISTS (SELECT 1 FROM evidence_runs r WHERE r.user_id = p_user AND r.producer = 'sql:fold_photo_album_cars'
                                      AND r.finished_at > now() - interval '20 hours') THEN
    RETURN v_counts;
  END IF;

  INSERT INTO evidence_runs (id, user_id, run_kind, pass, producer, code_version, config, started_at, finished_at, status, counts)
  VALUES (v_run, p_user, 'daily', 'photos_album', 'sql:fold_photo_album_cars', 'album_car.v1', v_rules, v_started, clock_timestamp(), 'done', v_counts);

  UPDATE evidence_links l
     SET superseded_at = now(), superseded_by = e.next_id
    FROM (SELECT o.id, coalesce(same.id, lead.id) AS next_id
            FROM evidence_links o
            JOIN unnest(v_next) lead ON lead.source_key = o.source_key AND (lead.evidence #>> '{0,lead}')::boolean
            LEFT JOIN unnest(v_next) same ON same.supersedes = o.id
           WHERE o.user_id = p_user AND o.superseded_by IS NULL AND o.source_kind = 'photos_album' AND o.source_table = 'album_sync_map'
             AND o.source_key = ANY (v_changed)) e
   WHERE l.id = e.id;

  INSERT INTO evidence_links SELECT n.* FROM unnest(v_next) n WHERE n.source_key = ANY (v_changed);
  RETURN v_counts || jsonb_build_object('run_id', v_run);
END
$function$;
COMMENT ON FUNCTION public.fold_photo_album_cars(uuid) IS
  'Step of fold_photo_evidence(): writes photo_album_cars() to evidence_links and the run to evidence_runs. Rows of an album that did not change are left alone; a car that left the album has its row ended by the album''s new leading row.';

CREATE OR REPLACE FUNCTION public.fold_photo_evidence(p_user uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF p_user IS NULL THEN
    RAISE EXCEPTION 'fold_photo_evidence: name the person' USING ERRCODE = '22004';
  END IF;
  IF NOT pg_try_advisory_xact_lock(hashtextextended('fold_photo_evidence:' || p_user, 0)) THEN
    RETURN jsonb_build_object('busy', true);  -- the other call sees the same rows
  END IF;
  PERFORM set_config('evidence.writer', 'on', true);
  RETURN jsonb_build_object('album_cars', fold_photo_album_cars(p_user));
END
$function$;
COMMENT ON FUNCTION public.fold_photo_evidence(uuid) IS
  'Writes what a person''s stored photo records already say about which car a photo is of. Works its rows out itself and takes none from its caller. A listed evidence writer: call it at the top level of the API with the service key (evidence_caller_check refuses pg_cron and q.sh). Steps so far: album_cars. Safe to call again: only what changed is written.';

CREATE OR REPLACE FUNCTION public.evidence_writer_names() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT ARRAY[
    -- live
    'fold_photo_evidence',
    -- M1w: runs, proposals, answers
    'evidence_open_run','evidence_close_run','evidence_record_answers','propose_image_candidates',
    'propose_capture_time_claims','confirm_capture_times_by_rule','propose_evidence_links','propose_account_entities',
    'propose_change_claim','propose_claim_support','record_day_context',
    -- M1p: promotion path
    'evidence_record_reverts','evidence_probe_write','promote_image','record_promotion_failure',
    'evidence_repin_after_merge','publish_image']::text[]
$$;

CREATE OR REPLACE VIEW public.v_photo_album_cars WITH (security_invoker = true) AS
SELECT l.id AS link_id, l.user_id, l.source_row_id AS album_id, m.apple_album_name AS album_name, l.vehicle_id,
       l.evidence #>> '{0,verdict}' AS verdict, (l.evidence #>> '{0,lead}')::boolean AS is_lead,
       (l.evidence #>> '{0,listed}')::integer AS listed, (l.evidence #>> '{0,met}')::integer AS met,
       (l.evidence #>> '{0,filed}')::integer AS filed, (l.evidence #>> '{0,on_car}')::integer AS on_car,
       (l.evidence #>> '{0,share}')::numeric AS share, (l.evidence #>> '{0,cars}')::integer AS cars,
       (l.evidence #>> '{0,on_gone_car}')::integer AS on_gone_car,
       (l.evidence #>> '{0,year_fits}')::boolean AS year_fits, (l.evidence #>> '{0,make_fits}')::boolean AS make_fits,
       (l.evidence #>> '{0,read_at}')::timestamptz AS read_at, l.evidence #>> '{0,rule}' AS rule, l.run_id, l.created_at AS written_at
  FROM public.evidence_links l
  LEFT JOIN public.album_sync_map m ON m.id = l.source_row_id
 WHERE l.source_kind = 'photos_album' AND l.source_table = 'album_sync_map' AND l.superseded_by IS NULL;
COMMENT ON VIEW public.v_photo_album_cars IS
  'Current: which car each phone album stands for, as fold_photo_evidence() last wrote it. An album stands for a car only where verdict is settled and is_lead. read_at is when the phone last sent the album, which can be long before written_at. Columns as in photo_album_cars().';

REVOKE ALL ON FUNCTION public.photo_library_items(uuid), public.photo_album_members(uuid), public.photo_album_cars(uuid),
  public.fold_photo_album_cars(uuid), public.fold_photo_evidence(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.photo_library_items(uuid), public.photo_album_members(uuid), public.photo_album_cars(uuid),
  public.fold_photo_evidence(uuid) TO service_role;
REVOKE ALL ON public.v_photo_album_cars FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_photo_album_cars TO authenticated, service_role;
COMMIT;
