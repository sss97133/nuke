-- Recognition for work, as rows. Measured 2026-12-31: component_events holds 3 jobs with an actor, 1 person, 1 car;
-- private.card_print_editions/_runs/_copies hold 0 rows and no column that names who worked on the car.
--   work_credits(vehicle | actor, as-of)   job -> person -> car, read in both directions
--   private.card_print_workers             the people credited on one print run, frozen when the run is recorded
--   card_print_worker_credits(copy)        the people printed on one physical copy
--   trade_standings(skill | actor)         one skill, one ladder: rank in the nation and in the person's state, and the
--                                          card that earns (thresholds are rows of trade_card_rules)
--   worker_fit(actor)                      a person's skills, best first, beside the open work that needs each one
-- A person is named only by platform_actor_label: an evidenced account link and a public profile.
-- Rookie is a fact about a print, never about demand: the first edition that credits a person, marked for good, with their
-- state, the run's region and its size. Who gets famous later changes no row here.
-- Buying or finding a part is not work on the car, and photo days alone credit no one.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

CREATE INDEX IF NOT EXISTS idx_component_events_actor ON public.component_events (actor_id) WHERE actor_id IS NOT NULL;

ALTER TABLE private.card_print_runs ADD COLUMN sold_in text CHECK (btrim(sold_in) <> '');
COMMENT ON COLUMN private.card_print_runs.sold_in IS 'Region this run was distributed in, as the publisher records it; null means not limited to one region or not recorded.';

CREATE TABLE private.card_print_workers (
  run_id uuid NOT NULL REFERENCES private.card_print_runs(id),
  actor_id uuid NOT NULL REFERENCES public.actors(id),
  handle text CHECK (btrim(handle) <> ''),
  role text NOT NULL,
  state text CHECK (btrim(state) <> ''),
  rookie boolean NOT NULL,
  jobs integer NOT NULL CHECK (jobs > 0),
  work jsonb NOT NULL CHECK (jsonb_typeof(work) = 'array'),
  first_on date NOT NULL,
  last_on date NOT NULL,
  event_ids uuid[] NOT NULL,
  frozen_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, actor_id),
  CHECK (cardinality(event_ids) = jobs),
  CHECK (last_on >= first_on)
);
CREATE INDEX card_print_workers_actor_idx ON private.card_print_workers (actor_id);
ALTER TABLE private.card_print_workers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.card_print_workers FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON private.card_print_workers TO service_role;
COMMENT ON TABLE private.card_print_workers IS
  'People credited on a card print run, frozen from work_credits as of the print date (grain: run x actor). Written only by the card_print_runs trigger credit_card_print_workers; no role can insert or update. event_ids are the component_events that earned the credit. handle and state are null when the person had no evidenced public profile at print time. rookie = this run belongs to the first edition that ever credited the person; set once, never recomputed.';

CREATE FUNCTION public.work_credits(p_vehicle_id uuid DEFAULT NULL, p_actor_id uuid DEFAULT NULL, p_as_of date DEFAULT CURRENT_DATE)
RETURNS TABLE(vehicle_id uuid, actor_id uuid, profile_id uuid, handle text, role text, jobs integer, work jsonb,
  first_on date, last_on date, event_ids uuid[], print_runs integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
  WITH done AS (
    SELECT e.id, e.vehicle_id, e.actor_id, e.event_type, e.component_table, e.event_date
    FROM public.component_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
    WHERE num_nonnulls(p_vehicle_id, p_actor_id) >= 1
      AND (p_vehicle_id IS NULL OR e.vehicle_id = p_vehicle_id)
      AND (p_actor_id IS NULL OR e.actor_id = p_actor_id)
      AND e.actor_id IS NOT NULL
      AND e.event_type NOT IN ('purchased', 'sourced')
      AND e.event_date <= LEAST(p_as_of, CURRENT_DATE)
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), kinds AS (
    SELECT d.vehicle_id, d.actor_id, d.event_type, d.component_table, count(*) AS n
    FROM done d GROUP BY 1, 2, 3, 4
  ), person AS (
    SELECT d.vehicle_id, d.actor_id, count(*)::integer AS jobs, min(d.event_date) AS first_on, max(d.event_date) AS last_on,
      array_agg(d.id ORDER BY d.event_date, d.id) AS event_ids
    FROM done d GROUP BY 1, 2
  )
  SELECT p.vehicle_id, p.actor_id, (l.label->>'profile_id')::uuid, l.label->>'handle', a.actor_type, p.jobs,
    (SELECT jsonb_agg(jsonb_build_object('event_type', k.event_type, 'component', k.component_table, 'jobs', k.n)
        ORDER BY k.n DESC, k.event_type, k.component_table)
      FROM kinds k WHERE k.vehicle_id = p.vehicle_id AND k.actor_id = p.actor_id),
    p.first_on, p.last_on, p.event_ids,
    (SELECT count(*)::integer FROM private.card_print_workers w JOIN private.card_print_runs r ON r.id = w.run_id
      JOIN private.card_print_editions e ON e.id = r.edition_id
      WHERE w.actor_id = p.actor_id AND r.vehicle_id = p.vehicle_id AND r.withdrawn_at IS NULL AND e.withdrawn_at IS NULL
        AND greatest(r.printed_on, e.released_on) <= CURRENT_DATE)
  FROM person p
  JOIN public.actors a ON a.id = p.actor_id
  CROSS JOIN LATERAL (SELECT public.platform_actor_label(p.actor_id) AS label) l
  ORDER BY p.jobs DESC, p.first_on, p.actor_id
$function$;
REVOKE ALL ON FUNCTION public.work_credits(uuid, uuid, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.work_credits(uuid, uuid, date) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.work_credits(uuid, uuid, date) IS
  'Who worked on a public vehicle, or every public vehicle a person worked on, as of a date (grain: vehicle x actor). Source: component_events with an actor, purchases and sourcing excluded. Give a vehicle, an actor, or both; neither returns nothing. handle is null unless platform_actor_label names the person. print_runs counts published card runs that carry the credit.';

CREATE FUNCTION private.credit_card_print_workers() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE c record;
BEGIN
  FOR c IN SELECT * FROM public.work_credits(NEW.vehicle_id, NULL, NEW.printed_on) w ORDER BY w.actor_id LOOP
    -- One person's credits are decided one at a time, so two editions cannot both be the first.
    PERFORM pg_advisory_xact_lock(hashtextextended('card_print_worker:' || c.actor_id::text, 0));
    INSERT INTO private.card_print_workers (run_id, actor_id, handle, role, state, rookie, jobs, work, first_on, last_on, event_ids)
    VALUES (NEW.id, c.actor_id, c.handle, c.role,
      (SELECT NULLIF(upper(btrim(p.state)), '') FROM public.profiles p WHERE p.id = c.profile_id),
      NOT EXISTS (SELECT 1 FROM private.card_print_workers w JOIN private.card_print_runs r ON r.id = w.run_id
        JOIN private.card_print_editions e ON e.id = r.edition_id
        WHERE w.actor_id = c.actor_id AND r.edition_id <> NEW.edition_id AND r.withdrawn_at IS NULL AND e.withdrawn_at IS NULL),
      c.jobs, c.work, c.first_on, c.last_on, c.event_ids);
  END LOOP;
  RETURN NULL;
END $function$;
REVOKE ALL ON FUNCTION private.credit_card_print_workers() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER credit_card_print_workers AFTER INSERT ON private.card_print_runs
FOR EACH ROW EXECUTE FUNCTION private.credit_card_print_workers();

CREATE FUNCTION public.card_print_worker_credits(p_copy_id uuid)
RETURNS TABLE(actor_id uuid, handle text, role text, state text, rookie boolean, jobs integer, work jsonb, first_on date, last_on date,
  printed_on date, sold_in text, serial_no integer, run_size integer, copies_recorded integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
  SELECT w.actor_id, CASE WHEN n.named THEN w.handle END, w.role, CASE WHEN n.named THEN w.state END, w.rookie,
    w.jobs, w.work, w.first_on, w.last_on, r.printed_on, r.sold_in, c.serial_no, r.run_size,
    (SELECT count(*)::integer FROM private.card_print_copies k WHERE k.run_id = r.id AND k.withdrawn_at IS NULL AND k.issued_on <= CURRENT_DATE)
  FROM private.card_print_copies c
  JOIN private.card_print_runs r ON r.id = c.run_id
  JOIN private.card_print_editions e ON e.id = r.edition_id
  JOIN private.card_print_workers w ON w.run_id = r.id
  CROSS JOIN LATERAL (SELECT public.platform_actor_label(w.actor_id)->>'handle' IS NOT NULL AS named) n
  JOIN public.vehicles v ON v.id = r.vehicle_id
  WHERE c.id = p_copy_id AND c.withdrawn_at IS NULL AND r.withdrawn_at IS NULL AND e.withdrawn_at IS NULL
    AND greatest(c.issued_on, r.printed_on, e.released_on) <= CURRENT_DATE
    AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ORDER BY w.jobs DESC, w.first_on, w.actor_id
$function$;
REVOKE ALL ON FUNCTION public.card_print_worker_credits(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_print_worker_credits(uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.card_print_worker_credits(uuid) IS
  'The people printed on one published physical card copy, as frozen when its run was recorded. Rarity is run_size; population is copies_recorded, the copies known to exist on record. A handle and state stop showing if that person''s profile is no longer public.';

CREATE TABLE public.trade_card_rules (
  rule_key text PRIMARY KEY CHECK (btrim(rule_key) <> ''),
  value numeric NOT NULL CHECK (value >= 0),
  rule text NOT NULL CHECK (btrim(rule) <> ''),
  basis text NOT NULL CHECK (btrim(basis) <> ''),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.trade_card_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.trade_card_rules FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.trade_card_rules TO anon, authenticated, service_role;
CREATE POLICY published_trade_card_rules ON public.trade_card_rules FOR SELECT USING (true);
COMMENT ON TABLE public.trade_card_rules IS
  'Thresholds that turn a person''s standing in a trade into a card (grain: rule). Read by trade_standings. First values, set 2026-12-31 before any field of workers exists; retune when one does.';
INSERT INTO public.trade_card_rules (rule_key, value, rule, basis)
SELECT k, v, t, 'First value, chosen 2026-12-31 before any field of ranked workers exists. No measurement behind it; retune from trade_standings.'
FROM (VALUES
  ('min_direct', 1, 'A person is ranked in a skill only with this many direct proofs: work accepted or signed by an accountable party. Their own word and photos alone do not rank.'),
  ('intro_state_max_people', 3, 'A ranked person whose state holds at most this many ranked people in the skill is scarce there and earns an introduction in that region. The rookie mark itself is set by the first print, not here.'),
  ('billing_min_people', 20, 'Nobody has top billing in a skill until this many people are ranked in it nationally.'),
  ('billing_top_share', 0.1, 'Top billing is this share of the people ranked nationally in the skill.')) AS first_values(k, v, t);
SELECT public.register_reference_table('trade_card_rules', 'enforced', 'policy', 'basis');

CREATE FUNCTION public.trade_standings(p_capability text DEFAULT NULL, p_actor_id uuid DEFAULT NULL)
RETURNS TABLE(capability_type text, actor_id uuid, handle text, state text, direct_count integer, corroborating_count integer,
  against_count integer, first_on date, last_on date, nation_people integer, nation_rank integer, state_people integer,
  state_rank integer, card text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
  WITH rules AS (
    SELECT max(r.value) FILTER (WHERE r.rule_key = 'min_direct') AS min_direct,
      max(r.value) FILTER (WHERE r.rule_key = 'intro_state_max_people') AS intro_max,
      max(r.value) FILTER (WHERE r.rule_key = 'billing_min_people') AS billing_min,
      max(r.value) FILTER (WHERE r.rule_key = 'billing_top_share') AS billing_share
    FROM public.trade_card_rules r
  ), people AS (
    SELECT c.capability_type, c.actor_id, l.label->>'handle' AS handle,
      CASE WHEN l.label->>'handle' IS NOT NULL THEN NULLIF(upper(btrim(p.state)), '') END AS state,
      c.direct_count, c.corroborating_count, c.against_count, c.first_demonstrated, c.last_demonstrated,
      c.direct_count >= g.min_direct AS ranked
    FROM public.actor_capabilities c
    CROSS JOIN rules g
    CROSS JOIN LATERAL (SELECT public.platform_actor_label(c.actor_id) AS label) l
    LEFT JOIN public.profiles p ON p.id = (l.label->>'profile_id')::uuid
    WHERE c.derivation = 'evidence_fold' AND (p_capability IS NULL OR c.capability_type = p_capability)
      AND num_nonnulls(p_capability, p_actor_id) >= 1
  ), stood AS (
    SELECT x.*,
      count(*) FILTER (WHERE x.ranked) OVER nation AS nation_n,
      count(*) FILTER (WHERE x.ranked) OVER home AS state_n,
      rank() OVER (PARTITION BY x.capability_type, x.ranked ORDER BY x.direct_count - x.against_count DESC, x.corroborating_count DESC) AS nation_r,
      rank() OVER (PARTITION BY x.capability_type, x.ranked, x.state ORDER BY x.direct_count - x.against_count DESC, x.corroborating_count DESC) AS state_r
    FROM people x
    WINDOW nation AS (PARTITION BY x.capability_type), home AS (PARTITION BY x.capability_type, x.state)
  )
  SELECT s.capability_type, s.actor_id, s.handle, s.state, s.direct_count, s.corroborating_count, s.against_count,
    s.first_demonstrated, s.last_demonstrated, s.nation_n::integer, CASE WHEN s.ranked THEN s.nation_r::integer END,
    CASE WHEN s.state IS NOT NULL THEN s.state_n::integer END, CASE WHEN s.ranked AND s.state IS NOT NULL THEN s.state_r::integer END,
    CASE WHEN NOT s.ranked THEN 'unproven'
      WHEN s.nation_n >= g.billing_min AND s.nation_r <= s.nation_n * g.billing_share THEN 'top_billing'
      WHEN s.state IS NOT NULL AND s.state_n <= g.intro_max THEN 'regional_intro'
      ELSE 'ranked' END
  FROM stood s CROSS JOIN rules g
  WHERE p_actor_id IS NULL OR s.actor_id = p_actor_id
  ORDER BY s.capability_type, s.ranked DESC, s.nation_r, s.actor_id
$function$;
REVOKE ALL ON FUNCTION public.trade_standings(text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.trade_standings(text, uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.trade_standings(text, uuid) IS
  'Standing of each person in a skill (grain: skill x actor), from the evidence folds in actor_capabilities: direct proofs less conflicts, then corroborating evidence. Followers, likes and money are not read. State is the public profile''s and shows only for a named person. card: unproven, ranked, regional_intro (scarce in the state) or top_billing, by trade_card_rules. An unproven worker is still credited on every car worked on (work_credits). Give a skill, an actor, or both.';

CREATE FUNCTION public.worker_fit(p_actor_id uuid)
RETURNS TABLE(capability_type text, card text, nation_rank integer, nation_people integer, ahead_of_share numeric,
  open_tasks integer, places jsonb, next_step text)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE page jsonb; after_id uuid; tasks jsonb := '[]'::jsonb;
BEGIN
  IF p_actor_id IS NULL THEN RETURN; END IF;
  -- Open work comes from the public reader, so its visibility rule is not written twice. A task counts once per skill.
  LOOP
    page := public.open_requirements_read(after_id, 100, NULL);
    tasks := tasks || COALESCE((SELECT jsonb_agg(DISTINCT jsonb_build_object('task', t->>'requirement_id', 'skill', k->>'key',
        'state', NULLIF(upper(btrim(t#>>'{area_band,state}')), '')))
      FROM jsonb_array_elements(page->'rows') t CROSS JOIN LATERAL jsonb_array_elements(t->'capability_keys') k), '[]'::jsonb);
    after_id := (page->>'next_after')::uuid;
    EXIT WHEN after_id IS NULL;
  END LOOP;
  RETURN QUERY
  WITH mine AS (
    SELECT s.* FROM public.trade_standings(NULL, p_actor_id) s
  ), place AS (
    SELECT t->>'skill' AS skill, t->>'state' AS state, count(DISTINCT t->>'task')::integer AS n
    FROM jsonb_array_elements(tasks) t WHERE t->>'skill' IN (SELECT m.capability_type FROM mine m) GROUP BY 1, 2
  ), peers AS (
    SELECT m.capability_type AS skill, z.state, count(*)::integer AS n
    FROM mine m CROSS JOIN LATERAL public.trade_standings(m.capability_type, NULL) z
    WHERE z.nation_rank IS NOT NULL GROUP BY 1, 2
  ), demand AS (
    SELECT l.skill, sum(l.n)::integer AS n,
      jsonb_agg(jsonb_build_object('state', l.state, 'open_tasks', l.n, 'ranked_people', CASE WHEN l.state IS NOT NULL THEN COALESCE(r.n, 0) END)
        ORDER BY l.n::numeric / (1 + COALESCE(r.n, 0)) DESC, l.state) AS places
    FROM place l LEFT JOIN peers r ON r.skill = l.skill AND r.state = l.state GROUP BY 1
  ), fit AS (
    SELECT m.capability_type AS skill, m.card AS c, m.nation_rank AS r, m.nation_people AS n,
      CASE WHEN m.nation_rank IS NOT NULL AND m.nation_people > 1
        THEN round((m.nation_people - m.nation_rank)::numeric / (m.nation_people - 1), 3) END AS share,
      COALESCE(d.n, 0) AS open_n, COALESCE(d.places, '[]'::jsonb) AS where_open
    FROM mine m LEFT JOIN demand d ON d.skill = m.capability_type
  )
  SELECT f.skill, f.c, f.r, f.n, f.share, f.open_n, f.where_open,
    CASE WHEN f.r IS NULL AND f.open_n > 0 THEN 'take_a_job_and_get_it_accepted'
      WHEN f.r IS NULL THEN 'get_past_work_accepted'
      WHEN f.open_n > 0 THEN 'take_open_work'
      ELSE 'keep_building_the_record' END
  FROM fit f
  ORDER BY (f.r IS NULL), f.share DESC NULLS LAST, f.open_n DESC, f.skill;
END $function$;
REVOKE ALL ON FUNCTION public.worker_fit(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.worker_fit(uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.worker_fit(uuid) IS
  'Where a person is suited, best first (grain: skill the person has evidence in). ahead_of_share = share of the other nationally ranked people they stand ahead of or level with; null when unranked or alone. places = open public tasks needing the skill by state, most tasks per ranked person first. next_step is the action that improves the standing. Reads trade_standings and open_requirements_read; it never offers, assigns or books work.';

COMMIT;
