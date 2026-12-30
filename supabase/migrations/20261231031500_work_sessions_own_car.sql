-- work_sessions.own_car (20261231031500): was the car the person's own on the day they worked on it?
--
-- WHY. For whom a day's work was done (stack S62) starts there: on their own car, or on somebody else's. Who held a car, and since when, lies in
-- seven shapes: sold lots, transfers, periods, deal papers, titles, statements, corrections made in the app. No rule folds them. Read live
-- 2026-12-30 for one library, 1,594 work sessions on 102 cars: titles and statements are on record for 25 of the cars, under 764 of the sessions,
-- and nothing reads them. user_vehicle_possession_at() knows transfers and periods and settles 119.
--
-- WHAT
--   person_car_events(person, cars)  what those rows say, in one shape: on this day the car arrived, was theirs (held), left, or was somebody else's
--                                    (other). Only rows that name the person by key: a statement without its speaker is left out, not guessed at.
--   person_car_spans(person, cars)   the rule, once, for anything that has a car and a day. By the last event before a stretch (p) and the first after (n):
--                                      theirs          p arrived or held, unless n is other
--                                      somebody else's p left, unless n is held; p other and n other or arrived; nothing before and n arrived
--                                      open            the rest, with the one date that would settle it: arrival, departure, or whose it was (owner)
--                                    A title in another name settles nothing after its day: a car is often worked on right after it was bought
--                                    from the person the title names.
--   work_sessions.own_car            the answer for the session's day. The half-hourly place-work-sessions job writes the ones that changed.
--   work_days_open_owner(person)     the open ones, one line per car and missing date, the date that settles most work first.
-- Measured the same day, read-only: 284 of the 1,594 sessions settled, 222 theirs and 62 somebody else's. The events of 102 cars read in 16 ms.
--
-- WHO SEES IT. A session is read by its person, by who holds the car today and by who has a permission on it. They get yes, no or open. The dates
-- come from titles and deal papers, so they stay in the functions, which only the service role may call.
--
-- NOT CHANGED: user_vehicle_possession_at(). Photo filing asks it who had the car, and a customer's car is in the shop without being theirs.
-- Contract: supabase/sql/test_work_sessions_own_car.sql. Undo: supabase/rollbacks/20261231031500_work_sessions_own_car_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

ALTER TABLE public.work_sessions ADD COLUMN IF NOT EXISTS own_car boolean;
COMMENT ON COLUMN public.work_sessions.own_car IS
  'Whose car it was on this session''s day: true the person''s own, false somebody else''s, null open. Written by work_sessions_own_car() from person_car_spans(), every half hour: to correct one, correct the evidence. work_days_open_owner() says which date is missing for the open ones.';

CREATE OR REPLACE FUNCTION public.person_car_events(p_user uuid, p_vehicles uuid[])
RETURNS TABLE (vehicle_id uuid, on_day date, says text, witness text, source_table text, source_id uuid)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  WITH me AS (
    -- the words of their name; one word alone names nobody
    SELECT CASE WHEN count(DISTINCT n.w) > 1 THEN array_agg(DISTINCT n.w) END AS names
      FROM profiles p CROSS JOIN LATERAL regexp_split_to_table(lower(p.full_name), '[^[:alpha:]]+') AS n (w)
     WHERE p.id = p_user AND length(n.w) > 1
  ), sale AS (
    -- cars sold, or bought, under a name this person has claimed
    SELECT o.id, o.vehicle_id, (o.start_at AT TIME ZONE 'UTC')::date AS came, (o.end_at AT TIME ZONE 'UTC')::date AS went
      FROM vehicle_ownerships o
      JOIN external_identities i ON i.id = o.owner_identity_id AND i.claimed_by_user_id = p_user
     WHERE o.vehicle_id = ANY (p_vehicles) AND o.basis = 'auction_sale' AND o.superseded_at IS NULL
  ), held AS (
    SELECT o.id, o.vehicle_id, o.start_date AS came, o.end_date AS went
      FROM vehicle_ownerships o
     WHERE o.vehicle_id = ANY (p_vehicles) AND o.owner_profile_id = p_user AND o.superseded_at IS NULL
  ), paper AS (
    -- titles and statements filed as ownership evidence, when the row names this person by key
    SELECT o.id, o.vehicle_id, o.structured_data AS d, (o.observed_at AT TIME ZONE 'UTC')::date AS seen,
           left(coalesce(o.structured_data ->> 'title_issued', o.structured_data ->> 'title_issue_date'), 10) AS issued,
           o.structured_data ->> 'title_names_uploader' AS names_them,
           regexp_split_to_array(lower(concat_ws(' ', o.structured_data ->> 'owner_name', o.structured_data ->> 'owner_names')), '[^[:alpha:]]+') AS owner_words,
           ARRAY(SELECT b.w FROM regexp_split_to_table(lower(o.structured_data ->> 'buyer'), '[^[:alpha:]]+') AS b (w) WHERE length(b.w) > 1) AS buyer_words
      FROM vehicle_observations o
     WHERE o.kind = 'ownership' AND o.is_superseded IS NOT TRUE AND o.vehicle_id = ANY (p_vehicles)
       AND p_user::text IN (o.submitted_by_user_id::text, o.observer_raw ->> 'derived_for_user', o.extraction_metadata ->> 'submitted_under_user')
  ), told AS (
    -- what this person says in the app about their tie to a car
    SELECT o.id, o.vehicle_id, (o.observed_at AT TIME ZONE 'UTC')::date AS seen, c.r -> 'roles' AS roles,
           CASE WHEN pg_input_is_valid(c.r ->> 'start_date', 'date') THEN (c.r ->> 'start_date')::date END AS came,
           CASE WHEN pg_input_is_valid(c.r ->> 'end_date', 'date') THEN (c.r ->> 'end_date')::date END AS went,
           (c.r ->> 'ownership_denied' = 'true' OR c.r -> 'roles' ?| ARRAY['consignment', 'business_handling', 'sales_representative']) IS TRUE AS never
      FROM vehicle_observations o CROSS JOIN LATERAL (SELECT o.structured_data #> '{correction,relationship}' AS r) c
     WHERE o.kind = 'provenance' AND o.extraction_method = 'garage_owner_correction_v1' AND o.is_superseded IS NOT TRUE
       AND o.vehicle_id = ANY (p_vehicles) AND o.submitted_by_user_id = p_user AND jsonb_typeof(c.r -> 'roles') = 'array'
  )
  SELECT x.vehicle_id, x.on_day, x.says, x.witness, x.source_table, x.source_id
    FROM (
      SELECT t.vehicle_id, (t.sale_date AT TIME ZONE 'UTC')::date AS on_day, CASE WHEN t.to_user_id = p_user THEN 'arrived' ELSE 'left' END AS says,
             'transfer' AS witness, 'ownership_transfers' AS source_table, t.id AS source_id
        FROM ownership_transfers t
       WHERE t.vehicle_id = ANY (p_vehicles) AND p_user IN (t.from_user_id, t.to_user_id) AND t.status <> 'cancelled'
      UNION ALL SELECT h.vehicle_id, h.came, 'arrived', 'period', 'vehicle_ownerships', h.id FROM held h
      UNION ALL SELECT h.vehicle_id, h.went, 'left', 'period', 'vehicle_ownerships', h.id FROM held h
      UNION ALL SELECT s.vehicle_id, s.came, 'arrived', 'sale', 'vehicle_ownerships', s.id FROM sale s
      UNION ALL SELECT s.vehicle_id, s.went, 'left', 'sale', 'vehicle_ownerships', s.id FROM sale s
      -- the deal paper of a sale made under their name says when that car came
      UNION ALL SELECT s.vehicle_id, j.acquisition_date, 'arrived', 'deal_paper', 'deal_jackets', j.id
        FROM sale s JOIN deal_jackets j ON j.vehicle_id = s.vehicle_id AND j.sold_date BETWEEN s.went - 1 AND s.went + 1
      -- a title says whose the car was on the day it was issued, and nothing about the days before
      UNION ALL SELECT p.vehicle_id, CASE WHEN pg_input_is_valid(p.issued, 'date') THEN p.issued::date END,
             CASE WHEN CASE WHEN p.names_them IN ('true', 'false') THEN p.names_them = 'true' ELSE me.names <@ p.owner_words END THEN 'held' ELSE 'other' END,
             'title', 'vehicle_observations', p.id
        FROM paper p CROSS JOIN me WHERE p.names_them IN ('true', 'false') OR (me.names IS NOT NULL AND array_to_string(p.owner_words, '') <> '')
      UNION ALL SELECT p.vehicle_id, CASE WHEN p.d ->> 'event' = 'vehicle_sold' AND pg_input_is_valid(p.d ->> 'sale_date', 'date') THEN (p.d ->> 'sale_date')::date ELSE p.seen END,
             CASE WHEN p.d ->> 'event' = 'vehicle_sold' THEN 'left' WHEN p.buyer_words <@ me.names OR p.buyer_words = '{}' THEN 'arrived' ELSE 'other' END,
             'statement', 'vehicle_observations', p.id
        FROM paper p CROSS JOIN me WHERE p.d ->> 'event' = 'vehicle_sold' OR (p.d ->> 'event' = 'acquisition' AND (me.names IS NOT NULL OR p.buyer_words = '{}'))
      UNION ALL SELECT o.vehicle_id, o.came, CASE WHEN o.never THEN 'other' ELSE 'arrived' END, 'own_word', 'vehicle_observations', o.id FROM told o
      UNION ALL SELECT o.vehicle_id, o.went, 'left', 'own_word', 'vehicle_observations', o.id FROM told o WHERE NOT o.never
      -- never theirs: from the start, not only on the day they said so
      UNION ALL SELECT o.vehicle_id, '-infinity'::date, 'other', 'own_word', 'vehicle_observations', o.id FROM told o WHERE o.never AND o.came IS NULL
      UNION ALL SELECT o.vehicle_id, o.seen, CASE WHEN o.roles ?| ARRAY['owner_current', 'transfer_pending'] AND NOT o.never THEN 'held' ELSE 'other' END,
             'own_word', 'vehicle_observations', o.id
        FROM told o WHERE o.never OR o.roles ?| ARRAY['owner_current', 'transfer_pending', 'owner_past']
    ) x
   WHERE x.on_day IS NOT NULL
$function$;
COMMENT ON FUNCTION public.person_car_events(uuid, uuid[]) IS
  'What the record says about whether these cars were this person''s, one row per dated statement: says is arrived, held (theirs that day), left or other (somebody else''s that day); witness the kind of row; source_table and source_id the row itself. Reads transfers, periods, sales under a claimed name and their deal papers, titles, statements, and corrections made in the app, only where the row names the person by key. A new kind of evidence is one more branch here. Service role only: it names private rows.';

CREATE OR REPLACE FUNCTION public.person_car_spans(p_user uuid, p_vehicles uuid[])
RETURNS TABLE (vehicle_id uuid, from_day date, until_day date, own boolean, witness text, missing text)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  WITH e AS (
    -- r: of two on one day, the one that ends the person's time with the car counts last
    SELECT x.vehicle_id, x.on_day, x.says, x.witness, array_position(ARRAY['arrived', 'held', 'other', 'left'], x.says) AS r FROM person_car_events(p_user, p_vehicles) x
    UNION ALL SELECT v.id, '-infinity', NULL, NULL, 0 FROM unnest(p_vehicles) AS v (id)
  ), d AS (
    SELECT e.vehicle_id, e.on_day, (array_agg(e.says ORDER BY e.r))[1] AS first, (array_agg(e.witness ORDER BY e.r, e.witness))[1] AS first_by,
           (array_agg(e.says ORDER BY e.r DESC))[1] AS last, (array_agg(e.witness ORDER BY e.r DESC, e.witness))[1] AS last_by
      FROM e GROUP BY 1, 2
  ), s AS (
    SELECT d.vehicle_id, d.on_day AS from_day, coalesce(lead(d.on_day) OVER w, 'infinity') AS until_day,
           d.last AS p, d.last_by AS p_by, lead(d.first) OVER w AS n, lead(d.first_by) OVER w AS n_by
      FROM d WINDOW w AS (PARTITION BY d.vehicle_id ORDER BY d.on_day)
  ), a AS (
    SELECT s.*, CASE
             WHEN s.p IN ('arrived', 'held') AND s.n IS DISTINCT FROM 'other' THEN true
             WHEN s.p = 'left' AND s.n IS DISTINCT FROM 'held' THEN false
             WHEN s.p = 'other' AND s.n IN ('arrived', 'other') THEN false
             WHEN s.p IS NULL AND s.n = 'arrived' THEN false
           END AS own
      FROM s
  )
  SELECT a.vehicle_id, a.from_day, a.until_day, a.own, CASE WHEN a.own IS NOT NULL THEN coalesce(a.p_by, a.n_by) END AS witness,
         CASE WHEN a.own IS NOT NULL THEN NULL WHEN a.p IN ('arrived', 'held') THEN 'departure' WHEN a.n IN ('held', 'left') THEN 'arrival' ELSE 'owner' END AS missing
    FROM a
$function$;
COMMENT ON FUNCTION public.person_car_spans(uuid, uuid[]) IS
  'Whether each car was this person''s, for every day there is: from_day (included; -infinity before the first event) to until_day (not included; infinity after the last), own true, false or null. witness is the kind of row that settles it (person_car_events). An open stretch names the date that would: arrival (when it became theirs), departure (when it left them) or owner (whose it was). To ask about a day: from_day <= day AND day < until_day, exactly one row per car. Service role only: the dates come from private papers.';

CREATE OR REPLACE FUNCTION public.work_sessions_own_car(p_user uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_written integer;
BEGIN
  IF p_user IS NULL THEN RAISE EXCEPTION 'work_sessions_own_car: user required'; END IF;
  -- the other steps of the job write the same sessions under the same lock
  PERFORM pg_advisory_xact_lock(hashtextextended('library_career_map:' || p_user::text, 0));
  UPDATE work_sessions w
     SET own_car = x.own
    FROM (SELECT s.id, c.own
            FROM work_sessions s
            JOIN person_car_spans(p_user, ARRAY(SELECT DISTINCT v.vehicle_id FROM work_sessions v WHERE v.user_id = p_user AND v.vehicle_id IS NOT NULL)) c
              ON c.vehicle_id = s.vehicle_id AND c.from_day <= coalesce(s.days[array_upper(s.days, 1)], s.session_date)
             AND coalesce(s.days[array_upper(s.days, 1)], s.session_date) < c.until_day
           WHERE s.user_id = p_user) x
   WHERE w.id = x.id AND w.own_car IS DISTINCT FROM x.own;
  GET DIAGNOSTICS v_written = ROW_COUNT;
  RETURN (SELECT jsonb_build_object('sessions', count(*), 'theirs', count(*) FILTER (WHERE w.own_car), 'somebody_elses', count(*) FILTER (WHERE NOT w.own_car),
                                    'open', count(*) FILTER (WHERE w.own_car IS NULL), 'written', v_written)
            FROM work_sessions w WHERE w.user_id = p_user AND w.vehicle_id IS NOT NULL);
END;
$function$;
COMMENT ON FUNCTION public.work_sessions_own_car(uuid) IS
  'Sets own_car on one person''s work sessions from person_car_spans(), by the last day of each session, and writes only the ones that changed. When evidence is corrected or withdrawn the answer follows, back to open too. Run by the place-work-sessions job. Service role only.';

CREATE OR REPLACE FUNCTION public.work_days_open_owner(p_user uuid)
RETURNS TABLE (vehicle_id uuid, missing text, after_day date, before_day date, sessions integer, first_session date, last_session date)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  SELECT c.vehicle_id, c.missing, nullif(c.from_day, '-infinity'), nullif(c.until_day, 'infinity'), count(*)::integer, min(d.day), max(d.day)
    FROM person_car_spans(p_user, ARRAY(SELECT DISTINCT v.vehicle_id FROM work_sessions v JOIN vehicles k ON k.id = v.vehicle_id AND k.deleted_at IS NULL WHERE v.user_id = p_user)) c
    JOIN work_sessions s ON s.vehicle_id = c.vehicle_id AND s.user_id = p_user
   CROSS JOIN LATERAL (SELECT coalesce(s.days[array_upper(s.days, 1)], s.session_date) AS day) d
   WHERE c.own IS NULL AND c.from_day <= d.day AND d.day < c.until_day
   GROUP BY 1, 2, 3, 4
   ORDER BY 5 DESC, 1, 3
$function$;
COMMENT ON FUNCTION public.work_days_open_owner(uuid) IS
  'What is missing to say whose car a person''s work was on, one line per car and date, the one that settles most work first: arrival (when it became theirs, before before_day), departure (when it left them, between after_day and before_day), owner (whose it was). Look in the records first and file what they say as ownership evidence that names the person (person_car_events lists the shapes it reads); the half-hourly job does the rest. Ask the person only for what is left. Service role only.';

REVOKE ALL ON FUNCTION public.person_car_events(uuid, uuid[]), public.person_car_spans(uuid, uuid[]), public.work_sessions_own_car(uuid), public.work_days_open_owner(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.person_car_events(uuid, uuid[]), public.person_car_spans(uuid, uuid[]), public.work_sessions_own_car(uuid), public.work_days_open_owner(uuid) TO service_role;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via) VALUES
  ('work_sessions', 'own_car', 'work_sessions_own_car', 'Whether the car was the person''s own on the session''s day: true, false, or null while nothing on record settles it.', true,
   'cron place-work-sessions, from person_car_spans(). To change an answer, correct or add the evidence person_car_events() reads.')
ON CONFLICT (table_name, column_name) DO UPDATE SET owned_by = EXCLUDED.owned_by, description = EXCLUDED.description,
  do_not_write_directly = EXCLUDED.do_not_write_directly, write_via = EXCLUDED.write_via, updated_at = now();

-- The job that says where and when a session was now also says whose car it was on. Same name, same schedule, one statement more.
SELECT cron.schedule('place-work-sessions', '22,52 * * * *',
  $cmd$SET lock_timeout = '5s'; SELECT public.work_sessions_place_from_library(b.user_id) FROM (SELECT m.user_id FROM public.library_career_map_builds m ORDER BY m.built_at DESC LIMIT 5) b; SELECT public.work_sessions_set_longitude(u.user_id) FROM (SELECT w.user_id FROM public.work_sessions w WHERE w.user_id IS NOT NULL GROUP BY 1 ORDER BY max(w.updated_at) DESC LIMIT 20) u; SELECT public.work_sessions_own_car(u.user_id) FROM (SELECT w.user_id FROM public.work_sessions w WHERE w.user_id IS NOT NULL GROUP BY 1 ORDER BY max(w.updated_at) DESC LIMIT 20) u;$cmd$);
SELECT public.job_registry_set_budget('place-work-sessions', 9000, 2, 0.2, interval '1 day', 0.02,
  'Two runs an hour. The place step took 3.1 s at most over its first 16 runs, the days step reads one person''s 2,083 sessions in 0.4 s, and the own-car step reads the evidence on one person''s 102 cars in 16 ms, 2026-12-30. Each step is a statement of its own inside the role''s 10 s statement_timeout, which the job does not raise.',
  'migration 20261231031500_work_sessions_own_car');
UPDATE public.job_registry
   SET purpose = 'Sets work_sessions.place_id from the car''s own located photos, else from the person''s library around the session, for the five most recently built maps. Then, for the 20 people whose sessions changed last, sets at_longitude, and with it the days, and own_car: whether the car was theirs that day.',
       defined_in = 'supabase/migrations/20261231031500_work_sessions_own_car.sql'
 WHERE jobname = 'place-work-sessions';
COMMIT;
