-- Outside contributions stage, with trust set by the server (public API launch).
--
-- api-v1-observations, api-v1-batch and review-agent-submissions all write or read agent_submissions_staging, the
-- stage_write path added in e24a4098e (2026-03-19). The table was created by hand, never by a migration, and is gone
-- (to_regclass NULL, 2026-12-17), so that path is dead code. Meanwhile api-v1-observations wrote every signed-in caller
-- (sign-up is open) straight into vehicle_observations with a caller-chosen source_id and confidence.
--
-- This migration recreates the table the existing code expects, and makes the server the only author of trust:
--   * grain: one row per outside submission of one observation, keyed by id; FK vehicle_id -> vehicles (nullable until
--     a reviewer resolves vehicle_hints), source_id -> observation_sources, api_key_id -> api_keys.
--   * BEFORE INSERT agent_submission_server_trust(): whatever the writer sent as source_id/confidence_score is kept as
--     claimed_source_id/claimed_confidence (testimony about the caller's claim), and source_id/confidence_score are set
--     from the observation_sources row 'user-input' (its base_trust_score, 0.50 on 2026-12-17). review_status starts
--     'pending' and the review columns start empty, whatever was sent.
--   * BEFORE UPDATE agent_submission_immutable(): the submission and its server trust never change; only the review
--     columns and the resolved vehicle_id may.
--   * RLS on, no grants to anon; authenticated may read its own submissions only. Writes are the service role's (the
--     edge functions), after they authenticate the caller.
-- Not changed here: review-agent-submissions (cron 414 is inactive), record_agent_submission and evaluate_agent_tier
-- (they need agent_quality_metrics, which does not exist). Promotion stays a reviewer's act.
SET statement_timeout = '30s';
SET lock_timeout = '10s';

DO $guard$
BEGIN
  IF to_regclass('public.agent_submissions_staging') IS NOT NULL THEN
    RAISE EXCEPTION 'agent_submissions_staging already exists: rebuild this migration on its live definition';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.observation_sources WHERE slug = 'user-input' AND base_trust_score IS NOT NULL) THEN
    RAISE EXCEPTION 'observation_sources row user-input with a base_trust_score is required';
  END IF;
END
$guard$;

CREATE TABLE public.agent_submissions_staging (
  id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at               timestamptz NOT NULL DEFAULT now(),
  vehicle_id               uuid REFERENCES public.vehicles(id) ON DELETE SET NULL,
  vehicle_hints            jsonb NOT NULL DEFAULT '{}'::jsonb,
  source_id                uuid NOT NULL REFERENCES public.observation_sources(id),
  claimed_source_id        uuid,
  kind                     text NOT NULL,
  observed_at              timestamptz,
  content_text             text,
  content_hash             text,
  structured_data          jsonb NOT NULL,
  confidence_score         numeric NOT NULL CHECK (confidence_score >= 0 AND confidence_score <= 1),
  claimed_confidence       numeric,
  trust_basis              text NOT NULL,
  extraction_metadata      jsonb NOT NULL DEFAULT '{}'::jsonb,
  source_url               text,
  source_identifier        text,
  agent_id                 text,
  submitted_by_user_id     uuid,
  api_key_id               uuid REFERENCES public.api_keys(id) ON DELETE SET NULL,
  review_status            text NOT NULL DEFAULT 'pending'
                             CHECK (review_status IN ('pending', 'accepted', 'rejected', 'expired')),
  reviewed_at              timestamptz,
  reviewed_by              text,
  review_reason            text,
  promoted_observation_id  uuid REFERENCES public.vehicle_observations (id) ON DELETE SET NULL,
  CONSTRAINT agent_submissions_staging_object CHECK (jsonb_typeof(structured_data) = 'object' AND structured_data <> '{}'::jsonb)
);

COMMENT ON TABLE public.agent_submissions_staging IS
  'Outside contributions waiting for review: one row per submitted observation (grain: one submission). Writers: '
  'api-v1-observations and api-v1-batch (service role, after authenticating the caller). Trust is the server''s: '
  'source_id and confidence_score come from observation_sources ''user-input'' (agent_submission_server_trust); '
  'the caller''s own values are kept as claimed_source_id and claimed_confidence. Reader: the submitter (RLS) and '
  'review-agent-submissions. Promotion into vehicle_observations is a reviewer''s act.';

CREATE INDEX agent_submissions_staging_pending_idx ON public.agent_submissions_staging (created_at) WHERE review_status = 'pending';
CREATE INDEX agent_submissions_staging_submitter_idx ON public.agent_submissions_staging (submitted_by_user_id, created_at);
CREATE INDEX agent_submissions_staging_key_idx ON public.agent_submissions_staging (api_key_id, created_at);
CREATE INDEX agent_submissions_staging_hash_idx ON public.agent_submissions_staging (content_hash);

CREATE OR REPLACE FUNCTION public.agent_submission_server_trust()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
  v_source public.observation_sources%ROWTYPE;
  v_cap    integer;
  v_today  integer;
BEGIN
  -- Every submission names who sent it. Checked here, at insert, so that deleting a key later only clears its link.
  IF NEW.submitted_by_user_id IS NULL AND NEW.api_key_id IS NULL AND NEW.agent_id IS NULL THEN
    RAISE EXCEPTION 'agent_submissions_staging: a submission names its person, key or agent' USING ERRCODE = '23514';
  END IF;
  SELECT * INTO v_source FROM public.observation_sources WHERE slug = 'user-input';
  IF NOT FOUND OR v_source.base_trust_score IS NULL THEN
    RAISE EXCEPTION 'agent_submissions_staging: observation_sources user-input has no base_trust_score';
  END IF;
  -- Per-submitter daily cap, from the rule row (the person, else the key). Fails closed without the row.
  SELECT calls_per_user_per_day INTO v_cap FROM public.edge_function_caller_caps WHERE function_name = 'api-v1-observations';
  IF v_cap IS NULL OR v_cap <= 0 THEN
    RAISE EXCEPTION 'agent_submissions_staging: no daily cap rule row for api-v1-observations';
  END IF;
  SELECT count(*) INTO v_today FROM public.agent_submissions_staging s
   WHERE s.created_at >= date_trunc('day', now())
     AND CASE WHEN NEW.submitted_by_user_id IS NOT NULL THEN s.submitted_by_user_id = NEW.submitted_by_user_id
              WHEN NEW.api_key_id IS NOT NULL THEN s.api_key_id = NEW.api_key_id
              ELSE s.agent_id = NEW.agent_id END;
  IF v_today >= v_cap THEN
    RAISE EXCEPTION 'daily submission cap of % reached', v_cap USING ERRCODE = 'P0001';
  END IF;
  NEW.claimed_source_id  := NEW.source_id;
  NEW.claimed_confidence := NEW.confidence_score;
  NEW.source_id          := v_source.id;
  NEW.confidence_score   := v_source.base_trust_score;
  NEW.trust_basis        := 'observation_sources.base_trust_score:user-input';
  NEW.created_at         := now();
  NEW.review_status      := 'pending';
  NEW.reviewed_at        := NULL;
  NEW.reviewed_by        := NULL;
  NEW.review_reason      := NULL;
  NEW.promoted_observation_id := NULL;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.agent_submission_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_catalog
AS $$
BEGIN
  IF (NEW.source_id, NEW.claimed_source_id, NEW.confidence_score, NEW.claimed_confidence, NEW.trust_basis,
      NEW.kind, NEW.structured_data, NEW.content_text, NEW.content_hash, NEW.observed_at, NEW.submitted_by_user_id,
      coalesce(NEW.api_key_id, OLD.api_key_id), NEW.agent_id, NEW.created_at, NEW.vehicle_hints, NEW.source_url)
     IS DISTINCT FROM
     (OLD.source_id, OLD.claimed_source_id, OLD.confidence_score, OLD.claimed_confidence, OLD.trust_basis,
      OLD.kind, OLD.structured_data, OLD.content_text, OLD.content_hash, OLD.observed_at, OLD.submitted_by_user_id,
      OLD.api_key_id, OLD.agent_id, OLD.created_at, OLD.vehicle_hints, OLD.source_url) THEN
    -- (api_key_id may only clear, when its key is deleted.)
    RAISE EXCEPTION 'agent_submissions_staging: a submission and its server trust are immutable; only review columns and vehicle_id change';
  END IF;
  RETURN NEW;
END;
$$;

-- The daily cap's rule row. Basis: api_usage_logs has no observations or batch call in the 30 days to 2026-12-17 and
-- the staging table did not exist, so no observed caller is cut; 200 a day bounds one account's review load.
INSERT INTO public.edge_function_caller_caps (function_name, calls_per_user_per_day, basis, measured_from, measured_to, set_at)
VALUES ('api-v1-observations', 200,
        'api_usage_logs: 0 observations or batch calls in the 30 days to 2026-12-17; agent_submissions_staging did not exist. 200 staged submissions a submitter a day bounds one account''s review load.',
        '2026-11-17 00:00:00+00', '2026-12-17 00:00:00+00', now())
ON CONFLICT (function_name) DO NOTHING;

CREATE TRIGGER agent_submission_server_trust
  BEFORE INSERT ON public.agent_submissions_staging
  FOR EACH ROW EXECUTE FUNCTION public.agent_submission_server_trust();

CREATE TRIGGER agent_submission_immutable
  BEFORE UPDATE ON public.agent_submissions_staging
  FOR EACH ROW EXECUTE FUNCTION public.agent_submission_immutable();

ALTER TABLE public.agent_submissions_staging ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_submissions_staging FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.agent_submissions_staging TO authenticated;
GRANT ALL ON public.agent_submissions_staging TO service_role;

CREATE POLICY agent_submissions_staging_own_read ON public.agent_submissions_staging
  FOR SELECT TO authenticated
  USING (submitted_by_user_id = (SELECT auth.uid()));

REVOKE ALL ON FUNCTION public.agent_submission_server_trust() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agent_submission_immutable() FROM PUBLIC, anon, authenticated;
