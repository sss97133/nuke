-- What a person gives is read by that person (Skylar, 2026-12-30: "the data coming from a user is user source data so it can be rls protected immediately
-- right there"). Four tables name the account a row is about and had a read policy that let anyone read it.
--
--   build_activity_patterns, profile_completion, user_labor_rates
--                        user_id is the account. That account reads its own rows. No other account and no visitor reads one.
--   data_provider_trust  scores whoever a claim comes from: a source by its name, or a person by user_id. A source's score stays open to everyone, a person's is
--                        read by that person.
--   private_row_probes   the four-hourly watch opens ten rows of each that name a person, as a visitor and as another account.
--
-- No row changes. The profile page asks for a person's own completion, and shows it to them only. user_labor_rates holds no row yet: the rule stands before the
-- first one lands. business_related_persons and business_share_classes stay as they are: an issuer's officers and share classes are disclosed on purpose
-- (scripts/guardrails/pii-exposure-allowlist.json).
-- Undo: supabase/rollbacks/20261231021500_own_rows_by_key_down.sql. Contract: supabase/sql/test_own_rows_by_key.sql.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DROP POLICY IF EXISTS "provider_trust_read" ON public.data_provider_trust;
DROP POLICY IF EXISTS "build_activity_patterns_public_read" ON public.build_activity_patterns;
DROP POLICY IF EXISTS "pc_select" ON public.profile_completion;
DROP POLICY IF EXISTS "Public read user_labor_rates" ON public.user_labor_rates;

DROP POLICY IF EXISTS "sources and own rows" ON public.data_provider_trust;
CREATE POLICY "sources and own rows" ON public.data_provider_trust FOR SELECT USING (user_id IS NULL OR user_id = (SELECT auth.uid()));
DROP POLICY IF EXISTS "own rows" ON public.build_activity_patterns;
CREATE POLICY "own rows" ON public.build_activity_patterns FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
DROP POLICY IF EXISTS "own rows" ON public.user_labor_rates;
CREATE POLICY "own rows" ON public.user_labor_rates FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));

-- A page asks for profile_completion while signed out, and a function for user_labor_rates: there row security answers with no rows.
REVOKE ALL ON public.build_activity_patterns FROM PUBLIC, anon;
COMMIT;

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_size)
SELECT x.rank, x.relation, 'id', 'user', 'user_id', 'own-rows', x.note, 10
  FROM (VALUES (61, 'data_provider_trust', 'how far a person''s claims have held up is read by that person'),
               (62, 'build_activity_patterns', 'what a person''s builds look like is read by that person'),
               (63, 'profile_completion', 'how complete a person''s profile is is read by that person'),
               (64, 'user_labor_rates', 'a person''s own labor rate is read by that person')) x (rank, relation, note)
 WHERE NOT EXISTS (SELECT 1 FROM public.private_row_probes p WHERE p.relation = x.relation);

NOTIFY pgrst, 'reload schema';
RESET statement_timeout;
RESET lock_timeout;
