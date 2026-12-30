-- Shared by test_account_auction_names.sql and test_account_paths.sql: on top of agent_usage_base.sql, the names at the auction
-- houses, the claims as production built them and the tables their lots and comments are counted from. Empty; synthetic only.
\ir agent_usage_base.sql
\ir ../../migrations/20261215131500_agent_usage.sql
RESET ROLE;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('role', current_user) $$;
SET ROLE dm_contract_deployer;

-- The names, with production's keys and its public read policy (pg_policy, 2026-12-30), and the claims as production built
-- them, from their own three migrations.
CREATE TABLE public.external_identities (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text NOT NULL, handle text NOT NULL, profile_url text,
  claimed_by_user_id uuid, claimed_at timestamptz, last_seen_at timestamptz, created_at timestamptz DEFAULT now(), UNIQUE (platform, handle));
CREATE INDEX ON public.external_identities (platform, lower(handle));
ALTER TABLE public.external_identities ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public read external identities" ON public.external_identities FOR SELECT USING (true);
CREATE TABLE public.actors (id uuid PRIMARY KEY);
CREATE TABLE public.pipeline_registry (table_name text, column_name text, owned_by text, description text, do_not_write_directly boolean, write_via text);
\ir ../../migrations/20260611210000_account_link_claims.sql
\ir ../../migrations/20261019091500_account_link_claims_actor_bridge.sql
\ir ../../migrations/20261019100000_account_link_claims_pending_inserts_only.sql
-- The signature the website and the phone call, which signed-out callers may not run.
CREATE FUNCTION public.request_external_identity_claim(p_platform text, p_handle text, p_profile_url text DEFAULT NULL, p_proof_type text DEFAULT 'profile_link',
  p_proof_url text DEFAULT NULL, p_notes text DEFAULT NULL) RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
REVOKE ALL ON FUNCTION public.request_external_identity_claim(text, text, text, text, text, text) FROM PUBLIC, anon;

-- What stands under a name.
CREATE TABLE public.auction_source_identity_platforms (source text PRIMARY KEY, platform text NOT NULL);
INSERT INTO public.auction_source_identity_platforms VALUES ('bat', 'bat'), ('bringatrailer', 'bat'), ('cars_and_bids', 'cars_and_bids'), ('pcarmarket', 'pcarmarket');
ALTER TABLE public.auction_source_identity_platforms ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.observation_sources (slug text PRIMARY KEY, display_name text);
INSERT INTO public.observation_sources VALUES ('bat', 'Bring a Trailer');
CREATE TABLE public.auction_events (source_url text, outcome text, seller_external_identity_id uuid, winning_bidder_external_identity_id uuid, duplicate boolean DEFAULT false);
CREATE VIEW public.auction_events_canonical WITH (security_invoker = true) AS SELECT * FROM public.auction_events WHERE NOT duplicate;
CREATE TABLE public.auction_comments (external_identity_id uuid);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3);
