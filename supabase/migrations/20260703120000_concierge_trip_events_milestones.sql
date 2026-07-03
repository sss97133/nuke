-- The concierge fork of the mainframe's spine grammar (SCHEMA_LAW §10:
-- copy the grammar, never the table — no vehicle organ is touched).
--
-- concierge_trip_events  ← timeline_events' grammar (story + witnessed labor
--                          + money, evidence-carrying, actor-attributed)
-- concierge_fulfillment_milestones ← transfer_milestones' grammar (an
--                          evidenced state machine per quote: sequence,
--                          required, deadline, evidence_ref)
--
-- Together they are the return stroke's substrate: every house action on a
-- request writes a trip event (the story accretes; labor is witnessed —
-- the commission's evidence) and advances a milestone (the ladder the
-- client's thread renders). The bind gate still owns payable transitions.

CREATE TABLE concierge_trip_events (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    quote_id       uuid REFERENCES concierge_quotes(id),
    org_id         uuid REFERENCES organizations(id),
    event_type     text NOT NULL,             -- requested|house_confirmed|proposed|whispered|noted|delivered|settled
    title          text NOT NULL,
    description    text,
    event_date     timestamptz NOT NULL DEFAULT now(),
    -- DNA (the quintuple)
    source         text NOT NULL DEFAULT 'house_console',
    method         text NOT NULL DEFAULT 'operator_action',
    observed_at    timestamptz NOT NULL DEFAULT now(),
    trust          text NOT NULL DEFAULT 'T1' CHECK (trust IN ('T1','T2','T3')),
    confidence_score numeric,
    -- witnessed labor (timeline grammar: the house's work is testimony)
    actor          text NOT NULL DEFAULT 'house',
    labor_minutes  integer,
    -- money observed at this event (never binds anything by itself)
    cost_amount    numeric,
    cost_currency  text,
    -- evidence
    image_urls     jsonb NOT NULL DEFAULT '[]'::jsonb,
    evidence_ref   text,
    metadata       jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX concierge_trip_events_quote_idx ON concierge_trip_events (quote_id, event_date);
CREATE INDEX concierge_trip_events_org_idx   ON concierge_trip_events (org_id, event_date DESC);
ALTER TABLE concierge_trip_events ENABLE ROW LEVEL SECURITY;

CREATE TABLE concierge_fulfillment_milestones (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    quote_id             uuid NOT NULL REFERENCES concierge_quotes(id),
    sequence             integer NOT NULL,
    milestone_type       text NOT NULL,       -- confirm_availability|hold_price|deposit|confirm_booking|deliver|settle
    status               text NOT NULL DEFAULT 'pending'
                           CHECK (status IN ('pending','in_progress','completed','skipped','failed')),
    required             boolean NOT NULL DEFAULT true,
    deadline_at          timestamptz,
    completed_at         timestamptz,
    completed_by         text,
    evidence_ref         text,                -- trip_event id / observation id — nothing completes unevidenced
    notes                text,
    created_at           timestamptz NOT NULL DEFAULT now(),
    updated_at           timestamptz NOT NULL DEFAULT now(),
    UNIQUE (quote_id, sequence)
);

CREATE INDEX concierge_fulfillment_milestones_quote_idx
    ON concierge_fulfillment_milestones (quote_id, sequence);
ALTER TABLE concierge_fulfillment_milestones ENABLE ROW LEVEL SECURITY;
