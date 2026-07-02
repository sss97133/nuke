-- concierge_partner_connections — the partner inventory port.
--
-- The ask: merchants (Shopify-class back offices) grant the house read access
-- to their live inventory; the house becomes their salesperson. The grant is
-- the entity here: WHO consented, over WHICH channel, to WHAT mandate
-- (display / quote / sell), at WHAT exposure (public / member / gated —
-- the Chrome Hearts lane connects gated and never reaches public surfaces).
--
-- SCHEMA_LAW search log (why this organ exists):
--   platform_credentials            — user-scoped scraper-login machinery
--                                     (2FA, cookies); wrong scope, wrong job.
--   service_integrations            — vendor-catalog registry, no org binding,
--                                     no consent, no credentials.
--   listing_feeds                   — anonymous polling registry; no consent.
--   organization_inventory_sync_queue — right family but actively drained by
--                                     the dealer-inventory worker (3,914 rows);
--                                     disjoint-writers law says don't share the
--                                     queue. Partner counts are dozens, not
--                                     thousands — scheduling lives on the row.
--
-- Trust semantics downstream (concierge_products):
--   consented feed (this organ)  → trust T1, source 'partner_feed'
--   publication OCR              → T2 (the Guest Book vintage)
--   un-consented scrape          → T2/T3, display-only
-- A product may be SHOWN while stale but never SOLD while stale — the item-
-- level twin of price_claim_bindable, enforced by concierge_product_bindable().

CREATE TABLE concierge_partner_connections (
    id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id                uuid NOT NULL REFERENCES organizations(id),
    channel               text NOT NULL CHECK (channel IN
                            ('shopify','square','lightspeed','woocommerce','csv','manual','api')),
    -- shop domain (acme.myshopify.com) or feed endpoint; never carries a secret
    endpoint              text,
    -- Vault secret id (vault.create_secret) — plaintext tokens never land in a row
    credential_secret_id  uuid,
    -- what the house may do on the partner's behalf
    mandate               text NOT NULL DEFAULT 'display'
                            CHECK (mandate IN ('display','quote','sell')),
    -- default exposure for products synced through this connection
    access_tier_default   text NOT NULL DEFAULT 'public'
                            CHECK (access_tier_default IN ('public','member','gated')),
    -- the DNA of the agreement: {granted_by, granted_via, terms, commission, notes}
    consent               jsonb NOT NULL DEFAULT '{}'::jsonb,
    status                text NOT NULL DEFAULT 'invited'
                            CHECK (status IN ('invited','connected','syncing','error','revoked')),
    sync_interval_minutes integer NOT NULL DEFAULT 1440,
    last_sync_at          timestamptz,
    next_sync_at          timestamptz,
    last_sync_count       integer,
    last_error            text,
    created_at            timestamptz NOT NULL DEFAULT now(),
    updated_at            timestamptz NOT NULL DEFAULT now(),
    UNIQUE (org_id, channel)
);

CREATE INDEX concierge_partner_connections_due_idx
    ON concierge_partner_connections (next_sync_at)
    WHERE status IN ('connected','syncing','error');

ALTER TABLE concierge_partner_connections ENABLE ROW LEVEL SECURITY;
-- no policies: service-role organ only; the app and partners reach it through
-- the concierge-partner edge function, never PostgREST.

-- Sync runs — "success = rows landed, not exit 0." Every pull writes a run row;
-- a connection whose runs stop landing rows is a failing connection even when
-- nothing throws.
CREATE TABLE concierge_partner_sync_runs (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    connection_id  uuid NOT NULL REFERENCES concierge_partner_connections(id),
    started_at     timestamptz NOT NULL DEFAULT now(),
    finished_at    timestamptz,
    ok             boolean,
    items_seen     integer NOT NULL DEFAULT 0,
    items_landed   integer NOT NULL DEFAULT 0,
    items_superseded integer NOT NULL DEFAULT 0,
    error          text
);

CREATE INDEX concierge_partner_sync_runs_conn_idx
    ON concierge_partner_sync_runs (connection_id, started_at DESC);

ALTER TABLE concierge_partner_sync_runs ENABLE ROW LEVEL SECURITY;

-- ── Vault wrappers ───────────────────────────────────────────────────────────
-- vault schema isn't exposed over PostgREST; the edge function reaches secrets
-- through these two service-role-locked definers. Reads stamp the connection
-- row so token use is always visible.

CREATE FUNCTION concierge_store_partner_secret(p_name text, p_secret text)
RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path = ''
AS $$
    SELECT vault.create_secret(p_secret, p_name);
$$;

CREATE FUNCTION concierge_read_partner_secret(p_connection_id uuid)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
    v_secret_id uuid;
    v_plain text;
BEGIN
    SELECT credential_secret_id INTO v_secret_id
    FROM public.concierge_partner_connections
    WHERE id = p_connection_id AND status <> 'revoked';
    IF v_secret_id IS NULL THEN
        RETURN NULL;
    END IF;
    SELECT decrypted_secret INTO v_plain
    FROM vault.decrypted_secrets WHERE id = v_secret_id;
    UPDATE public.concierge_partner_connections
    SET updated_at = now()
    WHERE id = p_connection_id;
    RETURN v_plain;
END;
$$;

REVOKE ALL ON FUNCTION concierge_store_partner_secret(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION concierge_read_partner_secret(uuid) FROM PUBLIC, anon, authenticated;

-- ── Item-level bindability ───────────────────────────────────────────────────
-- The twin of price_claim_bindable, one rung down the ladder: an ORDER for a
-- product may only go payable when the product's price is first-party (T1,
-- partner_feed), live, un-superseded, priced, and fresh within the window.
-- Guest Book 2024 rows (T2, vintage) display forever, bind never — exactly the
-- merchant's incentive to connect: connected inventory is SELLABLE inventory.
-- The quotes bind gate consumes this predicate once product orders become
-- structured quote lines (today they ride notes; gate extension queued).

-- Bindability = fresh first-party price AND an explicit sell mandate.
-- A public-feed connection (mandate 'display') lands accurate T1 rows but
-- grants no right to transact; only a signed 'sell' grant makes items payable.
CREATE FUNCTION concierge_product_bindable(
    p_product_id uuid,
    p_freshness interval DEFAULT interval '7 days'
) RETURNS boolean
LANGUAGE sql STABLE
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM concierge_products p
        JOIN concierge_partner_connections c
          ON c.id = (p.provenance->>'connection_id')::uuid
        WHERE p.id = p_product_id
          AND p.status = 'live'
          AND NOT p.is_superseded
          AND p.trust = 'T1'
          AND p.source = 'partner_feed'
          AND p.price IS NOT NULL
          AND p.observed_at >= now() - p_freshness
          AND c.status = 'connected'
          AND c.mandate = 'sell'
    );
$$;

-- disjoint-writers registry
INSERT INTO agent_registry (id, name, focus, capabilities, platform, status, trust_level)
VALUES (
    gen_random_uuid(),
    'concierge-partner-sync',
    'Pulls consented partner inventories (Shopify et al.) into concierge_products as T1 partner_feed rows; supersede-never-overwrite.',
    ARRAY['shopify_admin_api','shopify_public_feed','product_supersede'],
    'edge_function:concierge-partner',
    'active',
    'high'
)
ON CONFLICT DO NOTHING;
