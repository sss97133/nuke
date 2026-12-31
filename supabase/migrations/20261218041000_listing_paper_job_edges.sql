-- Listing paper jobs keyed by the same rules that key receipt lines.
--
-- Skylar, 2026-12-18: "not only rows ... theres gonna be massive groups of folds splits keys sql post gres".
--
-- Measured 2026-12-18 ~04:00Z on the first 27 listing_paper_jobs (one 2006 M3, 9 counted papers), by running the
-- active receipt_line_rules over lower(label) read-only:
--   * classifier 'system' (22 active rules): 20 of 27 matched; 18 agree with the reader's own system_key. The two
--     disagreements are rule faults a gap list should show ("install trim by shifter" -> transmission;
--     "front end refresh: control arms, tie rods" -> steering).
--   * classifier 'labor_operation' (34 active rules, written from one truck's parts lines): 5 of 27 matched
--     (4 battery, 1 headliner). Rod bearings, VANOS, timing chain, valve adjustment, subframe reinforcement have no
--     labor_operations row at all. That is the worklist, not a reason to type codes here: a rule turns active only
--     through receipt_line_rule_promote with its evidence.
--
--   listing_paper_job_edges          new (grain: paper x job x classifier). rule_id is the basis; grade claim =
--                                    pattern-matched. No row = no active rule matched. Same shape as
--                                    receipt_line_edges, keyed to listing_paper_jobs.
--   listing_paper_job_edges_refresh(paper_ids uuid[] default all) -> jsonb   first active unscoped rule by priority
--                                    per classifier, the same order receipt_line_edges_refresh uses.
--   trigger on listing_paper_jobs    after insert, per statement: refresh the papers just written.
--   v_listing_paper_job_keys         view (service role): each live admitted job with the reader's system, the
--                                    rule's system, the operation, and gap in (none, no_operation, no_system_rule,
--                                    system_disagrees). The worklist for new operations and rule repairs.
--
-- New table, new function, new view; takes a brief lock on listing_paper_jobs for the trigger. Writes at most 54
-- edge rows at apply (27 jobs x 2 classifiers).
-- REVERT: DROP VIEW public.v_listing_paper_job_keys; DROP TRIGGER trg_listing_paper_jobs_edges ON public.listing_paper_jobs;
--   DROP FUNCTION public.listing_paper_jobs_edges_trg(), public.listing_paper_job_edges_refresh(uuid[]);
--   DROP TABLE public.listing_paper_job_edges;

BEGIN;
SET LOCAL lock_timeout = '4s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.listing_paper_job_edges (
  paper_id       uuid NOT NULL,
  job_no         smallint NOT NULL,
  classifier     text NOT NULL CHECK (classifier IN ('system','labor_operation')),
  rule_id        text NOT NULL REFERENCES public.receipt_line_rules(rule_id),
  system_key     text REFERENCES public.receipt_line_systems(system_key),
  operation_code text REFERENCES public.labor_operations(code) ON UPDATE CASCADE,
  grade          text NOT NULL DEFAULT 'claim' CHECK (grade = 'claim'),
  input_md5      text NOT NULL,
  classified_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (paper_id, job_no, classifier),
  FOREIGN KEY (paper_id, job_no) REFERENCES public.listing_paper_jobs(paper_id, job_no),
  CHECK ((classifier = 'system') = (system_key IS NOT NULL)),
  CHECK ((classifier = 'labor_operation') = (operation_code IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS listing_paper_job_edges_operation ON public.listing_paper_job_edges (operation_code) WHERE operation_code IS NOT NULL;
COMMENT ON TABLE public.listing_paper_job_edges IS
  'One row per listing paper job and classifier that an active receipt_line_rules row keys (grain: paper x job x classifier). rule_id is the basis; grade claim = pattern-matched. Written only by listing_paper_job_edges_refresh. No row = no rule matched.';
ALTER TABLE public.listing_paper_job_edges ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.listing_paper_job_edges FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.listing_paper_job_edges TO service_role;

CREATE OR REPLACE FUNCTION public.listing_paper_job_edges_refresh(p_paper_ids uuid[] DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE w int; d int;
BEGIN
  WITH j AS (
    SELECT j.paper_id, j.job_no, lower(j.label) AS t, md5(j.label) AS h FROM public.listing_paper_jobs j
     WHERE p_paper_ids IS NULL OR j.paper_id = ANY (p_paper_ids)
  ), m AS (
    SELECT j.paper_id, j.job_no, j.h, c.classifier, k.rule_id, k.system_key, k.operation_code
      FROM j CROSS JOIN (VALUES ('system'), ('labor_operation')) c(classifier)
      LEFT JOIN LATERAL (
        SELECT r.rule_id, r.system_key, r.operation_code FROM public.receipt_line_rules r
         WHERE r.classifier = c.classifier AND r.status = 'active' AND r.field = 'description'
           AND r.scope_vendor_pattern IS NULL AND r.scope_make IS NULL AND r.scope_year_min IS NULL AND r.scope_year_max IS NULL
           AND j.t ~ r.pattern
         ORDER BY r.priority, r.rule_id LIMIT 1) k ON true
  ), up AS (
    INSERT INTO public.listing_paper_job_edges AS e (paper_id, job_no, classifier, rule_id, system_key, operation_code, input_md5)
    SELECT m.paper_id, m.job_no, m.classifier, m.rule_id, m.system_key, m.operation_code, m.h FROM m WHERE m.rule_id IS NOT NULL
    ON CONFLICT (paper_id, job_no, classifier) DO UPDATE
       SET rule_id = EXCLUDED.rule_id, system_key = EXCLUDED.system_key, operation_code = EXCLUDED.operation_code,
           input_md5 = EXCLUDED.input_md5, classified_at = now()
     WHERE (e.rule_id, e.input_md5) IS DISTINCT FROM (EXCLUDED.rule_id, EXCLUDED.input_md5)
    RETURNING 1
  ), del AS (
    DELETE FROM public.listing_paper_job_edges e USING m
     WHERE e.paper_id = m.paper_id AND e.job_no = m.job_no AND e.classifier = m.classifier AND m.rule_id IS NULL
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM up), (SELECT count(*) FROM del) INTO w, d;
  RETURN jsonb_build_object('written', w, 'deleted', d);
END $fn$;
REVOKE ALL ON FUNCTION public.listing_paper_job_edges_refresh(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_paper_job_edges_refresh(uuid[]) TO service_role;

CREATE OR REPLACE FUNCTION public.listing_paper_jobs_edges_trg()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
BEGIN
  PERFORM public.listing_paper_job_edges_refresh((SELECT array_agg(DISTINCT n.paper_id) FROM new_rows n));
  RETURN NULL;
END $fn$;
DROP TRIGGER IF EXISTS trg_listing_paper_jobs_edges ON public.listing_paper_jobs;
CREATE TRIGGER trg_listing_paper_jobs_edges AFTER INSERT ON public.listing_paper_jobs
  REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.listing_paper_jobs_edges_trg();

CREATE OR REPLACE VIEW public.v_listing_paper_job_keys WITH (security_invoker = true) AS
SELECT p.vehicle_id, p.sell_event_id, j.paper_id, j.job_no, j.label, p.paper_date, j.total_usd, j.hours,
       j.system_key AS reader_system_key, s.system_key AS rule_system_key, s.rule_id AS system_rule_id,
       o.operation_code, o.rule_id AS operation_rule_id,
       CASE WHEN s.system_key IS NULL THEN 'no_system_rule'
            WHEN j.system_key IS NOT NULL AND s.system_key <> j.system_key THEN 'system_disagrees'
            WHEN o.operation_code IS NULL THEN 'no_operation'
            ELSE 'none' END AS gap
  FROM public.listing_paper_jobs j
  JOIN public.listing_papers p ON p.id = j.paper_id AND p.superseded_by IS NULL AND p.disposition = 'admitted'
  LEFT JOIN public.listing_paper_job_edges s ON s.paper_id = j.paper_id AND s.job_no = j.job_no AND s.classifier = 'system'
  LEFT JOIN public.listing_paper_job_edges o ON o.paper_id = j.paper_id AND o.job_no = j.job_no AND o.classifier = 'labor_operation';
COMMENT ON VIEW public.v_listing_paper_job_keys IS
  'Each live admitted listing paper job with the reader''s system, the rule''s system, the operation and its gap (none, no_operation, no_system_rule, system_disagrees). The worklist for new labor_operations and receipt_line_rules repairs.';
REVOKE ALL ON public.v_listing_paper_job_keys FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_listing_paper_job_keys TO service_role;

SELECT public.listing_paper_job_edges_refresh(NULL);

COMMIT;
