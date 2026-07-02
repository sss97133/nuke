-- concierge_partner_invitations — the private connection.
--
-- The house does not do "claim your business" (mass-platform vocabulary,
-- an ownership fight on a public surface). It extends a PRIVATE CONNECTION:
-- a personal invitation, sent formally (PR contact, Philippe's hand), that
-- opens the org's own mirror and lets the merchant govern it — mandate,
-- feeds, Instagram — in one page.
--
-- Token discipline: the URL carries a single-use bearer token; only its
-- sha256 lands here. Expiring, revocable, redemption-logged. A forwarded
-- link is still bounded by expiry + single use + the house seeing exactly
-- when and from where it was redeemed.

CREATE TABLE concierge_partner_invitations (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id         uuid NOT NULL REFERENCES organizations(id),
    token_hash     text NOT NULL UNIQUE,
    -- what this invitation may connect: any of shopify/instagram/api/csv
    channel_scope  text[] NOT NULL DEFAULT ARRAY['shopify','instagram'],
    -- who it was extended to: {name, role, email, via} — the PR contact
    contact        jsonb NOT NULL DEFAULT '{}'::jsonb,
    note           text,
    created_by     text NOT NULL DEFAULT 'house',
    expires_at     timestamptz NOT NULL DEFAULT now() + interval '14 days',
    used_at        timestamptz,
    revoked_at     timestamptz,
    redeemed_ip    inet,
    connection_id  uuid REFERENCES concierge_partner_connections(id),
    created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX concierge_partner_invitations_org_idx
    ON concierge_partner_invitations (org_id, created_at DESC);

ALTER TABLE concierge_partner_invitations ENABLE ROW LEVEL SECURITY;
-- no policies: service-role organ; redemption flows through the invite
-- edge function, which validates the bearer token against token_hash.
