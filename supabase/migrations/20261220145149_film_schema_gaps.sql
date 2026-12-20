-- ============================================================================
-- film schema gaps migration (drafted 2026-12-20, run_id film-gaps-20261220;
-- approved by the owner 2026-12-20 and deployed via supabase-deploy.yml).
--
-- What it closes (verified against the live schema 2026-12-20):
--   1. film_piece_citations — TRUE CITATION: a log of every vehicle a piece
--      touches. Today NO film_* table carries a vehicle_id; the only trace
--      from a piece to a car is film_pieces.statement_id ->
--      reported_spend_statements.vehicle_id, and only for claim pieces.
--   1B. data_usage_notes — the generalized provenance ledger: ANY entity's
--      data used in ANY calculation gets noted on that entity's profile.
--      film_piece_citations is its first instance (section 1B, below).
--   2. film_ideas   — pre-cut concepts (no home existed).
--   3. film_reviews — creative-team judgments (no home existed).
--   4. film_findings — audience/format research (no home existed).
--   5. film_cuts.hook_line + 'killed' status with kill_reason;
--      film_cut_slots 'cancelled' status with cancel_reason.
--   6. film_pieces.approved_at / approved_by (film_cuts already has
--      approved_at; pieces did not).
--   7. Data: 14 new film_figure_columns registrations (money split,
--      engagement, index band) measured in the 2026-12-20 inventory.
--   8. film_footage_leads — when a piece needs footage no banked asset
--      serves, a specific request goes out to content creators (the
--      user's rule, 2026-12-20); plus 'footage' added to the
--      film_piece_citations role list so delivered creator footage is
--      citable like everything else a piece uses.
--   9. Unit economics + originator accrual — data_unit_costs (the cost
--      of a unit of data and who originated it), film_piece_cost_events
--      + film_piece_cost_allocations (what a piece cost to produce,
--      spread over the units it cited), and originator_token_accruals
--      (the ledger: one row per citation/usage that earns tokens for
--      the data's originator). The citation IS the accrual rail —
--      sections 1 and 1B are the events; this section prices them.
--
-- Conventions mirrored from the existing film_* tables: text primary keys
-- with CHECK (key ~ '^[a-z0-9_]+$'), status CHECKs as
-- (status = ANY (ARRAY[...])), shape CHECKs in the film_cut_slots /
-- film_pieces_claim_shape_check style, run_id text NOT NULL on every row,
-- created_at / updated_at timestamptz NOT NULL DEFAULT now().
-- ============================================================================

SET lock_timeout = '5s';
SET statement_timeout = '30s';

-- ----------------------------------------------------------------------------
-- 1. film_piece_citations — one row per vehicle a piece touches.
--
-- DESIGN: a citation is either DIRECT (the piece's figure or quote comes
-- from one citable row: relation_name + column_name + row_id, the same
-- triple a plan's figure citation carries) or a POPULATION citation (the
-- vehicle was one of many inside an aggregate — e.g. one of 300 lots a
-- count was taken over). A population citation logs the population itself
-- (relation + filter + n), NOT one row per counted vehicle: a piece that
-- counts 300 lots produces ONE citation row per role with the population
-- descriptor, so the log stays the size of the piece's actual references,
-- while still answering "what was counted, over what, how many" — the
-- source zone's own rule. Roles: subject (the car on stage), figure_source
-- (its row carries the figure), counted_in (member of a counted
-- population), quoted (its seller's words are the piece's text),
-- background (shown/referenced, carries no figure).
-- vehicle_id is nullable for population citations where no single vehicle
-- is the reference; it is required for subject / figure_source / quoted.
-- ----------------------------------------------------------------------------
CREATE TABLE public.film_piece_citations (
    citation_key       text NOT NULL,
    piece_key          text NOT NULL REFERENCES public.film_pieces(piece_key),
    vehicle_id         uuid REFERENCES public.vehicles(id),
    role               text NOT NULL,
    relation_name      text,
    column_name        text,
    row_id             uuid,
    population_relation text,
    population_filter  text,
    population_n       integer,
    run_id             text NOT NULL,
    created_at         timestamp with time zone NOT NULL DEFAULT now(),
    updated_at         timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_piece_citations_pkey PRIMARY KEY (citation_key),
    CONSTRAINT film_piece_citations_citation_key_check
        CHECK ((citation_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT film_piece_citations_role_check
        CHECK ((role = ANY (ARRAY['subject'::text, 'figure_source'::text,
                                  'counted_in'::text, 'quoted'::text,
                                  'background'::text]))),
    CONSTRAINT film_piece_citations_shape_check
        CHECK (
            -- direct figure citation: the triple is all-or-none
            (((relation_name IS NULL) AND (column_name IS NULL) AND (row_id IS NULL))
             OR ((relation_name IS NOT NULL) AND (column_name IS NOT NULL) AND (row_id IS NOT NULL)))
            -- population descriptor: all-or-none
            AND (((population_relation IS NULL) AND (population_filter IS NULL) AND (population_n IS NULL))
             OR ((population_relation IS NOT NULL) AND (population_filter IS NOT NULL) AND (population_n IS NOT NULL)))
            -- a counted_in reference must name its population
            AND ((role <> 'counted_in'::text) OR (population_relation IS NOT NULL))
            -- subject / figure_source / quoted are about one car: it must be named
            AND ((role <> ALL (ARRAY['subject'::text, 'figure_source'::text, 'quoted'::text]))
                 OR (vehicle_id IS NOT NULL))
        )
);

-- ----------------------------------------------------------------------------
-- 1B. data_usage_notes — the provenance principle, generalized.
--
-- THE PRINCIPLE (the user's words, 2026-12-20): "Same for any bit of data
-- any org and user any entity when it's data is used in a calculation it
-- gets noted on their profile that way we see what's happening."
--
-- film_piece_citations (section 1) is the FIRST INSTANCE of this principle:
-- a film piece is a calculation over vehicles, so every vehicle it uses
-- gets a citation. This table is the principle at platform scope: one row
-- per use of an entity's data in a calculation, written by the calculation
-- itself, readable on the entity's profile. Entity kinds map to real
-- tables verified live 2026-12-20: vehicle -> vehicles, org ->
-- organizations, user -> profiles, statement ->
-- reported_spend_statements, listing -> marketplace_listings (all uuid
-- PKs). entity_id carries no FK for the same reason film_reviews is
-- polymorphic: no single FK can span five tables.
--
-- Checked first: no general usage ledger exists today. observation_
-- witnesses attests observation testimony, vehicle_field_provenance
-- tracks where a field's VALUE came from, financial_use_witnesses attests
-- receipt allocations — none of them records "this entity's data was used
-- in that calculation." This table is new, not an extension.
--
-- A use is cited one of two ways, mirroring film_piece_citations: DIRECT
-- (used_by_column + used_by_row name the calculation's output — a figure
-- on a piece, a score row) or POPULATION (the entity was one member of
-- what the calculation consumed or produced, described by relation +
-- filter + n). Calculations whose output rows carry no uuid — the family
-- price index is keyed by family_key + period_start — cite by population;
-- the shape CHECK forces used_by_kind = 'index' to do exactly that.
--
-- WORKED EXAMPLE (a) — the family price index. 111,027 sales feed 1,889
-- index period rows in family_price_index (verified live 2026-12-20:
-- COUNT(*) = 1,889, SUM(n) = 111,027). When the index fits a period, each
-- contributing vehicle's sale earns one note on that vehicle's profile:
-- entity_kind = 'vehicle', used_by_relation = 'family_price_index',
-- used_by_column = 'index_usd', used_by_kind = 'index', role =
-- 'index_member', population = family_price_index / the family_key +
-- period / that period's n. The profile then reads, in plain words:
-- "your sale is in the Jan 2025 Chevrolet family index, n=479" — the
-- owner of the record can see their data working, and so can we.
--
-- WORKED EXAMPLE (b) — an org. When a piece or a board counts a venue's
-- lots — the volume leaderboard (SUM of hammer by source over a year), a
-- monthly hammer count — the org earns a note on its own profile:
-- entity_kind = 'org', entity_id = the organizations row, used_by_kind =
-- 'count' (or 'aggregate'), role = 'counted_in', population naming the
-- counted set and its window. A dealer's profile shows which calculations
-- its lots fed, the same as a vehicle's does.
--
-- FORWARD-LOOKING ONLY: this migration writes no history. Backfilling the
-- 111,027 existing index sales (and every other standing calculation) is
-- a separate, costed decision — it is NOT done here and must not be
-- smuggled in as part of this file.
-- ----------------------------------------------------------------------------
CREATE TABLE public.data_usage_notes (
    note_key            text NOT NULL,
    entity_kind         text NOT NULL,
    entity_id           uuid NOT NULL,
    used_by_relation    text NOT NULL,
    used_by_column      text,
    used_by_row         uuid,
    used_by_kind        text NOT NULL,
    role                text NOT NULL,
    population_relation text,
    population_filter   text,
    population_n        integer,
    run_id              text NOT NULL,
    created_at          timestamp with time zone NOT NULL DEFAULT now(),
    updated_at          timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT data_usage_notes_pkey PRIMARY KEY (note_key),
    CONSTRAINT data_usage_notes_note_key_check
        CHECK ((note_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT data_usage_notes_entity_kind_check
        CHECK ((entity_kind = ANY (ARRAY['vehicle'::text, 'org'::text,
                                         'user'::text, 'statement'::text,
                                         'listing'::text]))),
    CONSTRAINT data_usage_notes_used_by_kind_check
        CHECK ((used_by_kind = ANY (ARRAY['figure'::text, 'index'::text,
                                          'aggregate'::text, 'count'::text,
                                          'score'::text]))),
    CONSTRAINT data_usage_notes_role_check
        CHECK ((role = ANY (ARRAY['subject'::text, 'figure_source'::text,
                                  'counted_in'::text, 'index_member'::text,
                                  'score_input'::text, 'quoted'::text,
                                  'background'::text]))),
    CONSTRAINT data_usage_notes_shape_check
        CHECK (
            -- direct output citation: column and row together, or neither
            (((used_by_column IS NULL) AND (used_by_row IS NULL))
             OR ((used_by_column IS NOT NULL) AND (used_by_row IS NOT NULL)))
            -- population descriptor: all-or-none
            AND (((population_relation IS NULL) AND (population_filter IS NULL) AND (population_n IS NULL))
             OR ((population_relation IS NOT NULL) AND (population_filter IS NOT NULL) AND (population_n IS NOT NULL)))
            -- a member of a counted or indexed population must name it
            AND ((role <> ALL (ARRAY['counted_in'::text, 'index_member'::text]))
                 OR (population_relation IS NOT NULL))
            -- index outputs carry no uuid row: an index use cites by population
            AND ((used_by_kind <> 'index'::text) OR (population_relation IS NOT NULL))
        )
);

-- ADOPTION ORDER — which standing calculations write to this ledger next:
--   1. family_price_index — first. Its rows already exist (1,889 periods,
--      n on every row); the fitting job adds one note per contributing
--      sale as each new period is fitted. Nothing new to compute.
--   2. Film aggregates — when the reader functions for monthly counts,
--      leaderboards and sell-through land, each count writes org/vehicle
--      notes next to its film_piece_citations rows.
--   3. Scores — taste scores, quality scores, valuations: when a score
--      consumes an entity's data, the scorer writes a 'score_input' note,
--      so a profile can show what fed its number.

-- ----------------------------------------------------------------------------
-- 2. film_ideas — pre-cut concepts. The earliest artifact in the factory:
--    an idea exists before it earns a cut, and a killed idea keeps its
--    reason instead of vanishing.
-- ----------------------------------------------------------------------------
CREATE TABLE public.film_ideas (
    idea_key         text NOT NULL,
    title            text NOT NULL,
    pitch            text NOT NULL,
    source           text NOT NULL,
    status           text NOT NULL DEFAULT 'proposed'::text,
    promoted_cut_key text REFERENCES public.film_cuts(cut_key),
    kill_reason      text,
    run_id           text NOT NULL,
    created_at       timestamp with time zone NOT NULL DEFAULT now(),
    updated_at       timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_ideas_pkey PRIMARY KEY (idea_key),
    CONSTRAINT film_ideas_idea_key_check
        CHECK ((idea_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT film_ideas_status_check
        CHECK ((status = ANY (ARRAY['proposed'::text, 'promoted'::text, 'killed'::text]))),
    CONSTRAINT film_ideas_shape_check
        CHECK (
            ((status <> 'promoted'::text) OR (promoted_cut_key IS NOT NULL))
            AND ((status <> 'killed'::text) OR (kill_reason IS NOT NULL))
        )
);

-- ----------------------------------------------------------------------------
-- 3. film_reviews — the creative team's judgments. One row per seat per
--    judgment. subject_kind + subject_key point at an idea, a cut, or a
--    piece (polymorphic by design — the three key spaces are disjoint
--    text-key tables; no single FK can span them, same reason film_pieces
--    carries its claim triple as data).
-- ----------------------------------------------------------------------------
CREATE TABLE public.film_reviews (
    review_key   text NOT NULL,
    subject_kind text NOT NULL,
    subject_key  text NOT NULL,
    seat         text NOT NULL,
    judgment     text NOT NULL,
    reason       text NOT NULL,
    run_id       text NOT NULL,
    created_at   timestamp with time zone NOT NULL DEFAULT now(),
    updated_at   timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_reviews_pkey PRIMARY KEY (review_key),
    CONSTRAINT film_reviews_review_key_check
        CHECK ((review_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT film_reviews_subject_kind_check
        CHECK ((subject_kind = ANY (ARRAY['idea'::text, 'cut'::text, 'piece'::text]))),
    CONSTRAINT film_reviews_seat_check
        CHECK ((seat = ANY (ARRAY['content'::text, 'target'::text, 'audience'::text,
                                  'director'::text, 'sound'::text, 'first_frame'::text,
                                  'series'::text, 'skeptic'::text, 'editor'::text]))),
    CONSTRAINT film_reviews_judgment_check
        CHECK ((judgment = ANY (ARRAY['supports'::text, 'opposes'::text,
                                      'kills'::text, 'note'::text])))
);

-- ----------------------------------------------------------------------------
-- 4. film_findings — audience/format research that shapes future plans.
--    applies_to names the form, slot, or platform the finding binds to,
--    or 'all'.
-- ----------------------------------------------------------------------------
CREATE TABLE public.film_findings (
    finding_key text NOT NULL,
    claim       text NOT NULL,
    evidence    text NOT NULL,
    applies_to  text NOT NULL DEFAULT 'all'::text,
    run_id      text NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT now(),
    updated_at  timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_findings_pkey PRIMARY KEY (finding_key),
    CONSTRAINT film_findings_finding_key_check
        CHECK ((finding_key ~ '^[a-z0-9_]+$'::text))
);

-- ----------------------------------------------------------------------------
-- 5a. film_cuts: hook_line (a cut's first spoken line, first-class instead
--     of buried in a plan), kill_reason, and a real 'killed' status — a
--     killed cut must be distinguishable from an undeveloped one.
-- ----------------------------------------------------------------------------
ALTER TABLE public.film_cuts ADD COLUMN hook_line text;
ALTER TABLE public.film_cuts ADD COLUMN kill_reason text;

ALTER TABLE public.film_cuts DROP CONSTRAINT film_cuts_status_check;
ALTER TABLE public.film_cuts ADD CONSTRAINT film_cuts_status_check
    CHECK ((status = ANY (ARRAY['developed'::text, 'approved'::text, 'scheduled'::text,
                                'posted'::text, 'held'::text, 'killed'::text])));
ALTER TABLE public.film_cuts ADD CONSTRAINT film_cuts_kill_shape_check
    CHECK ((status <> 'killed'::text) OR (kill_reason IS NOT NULL));

-- ----------------------------------------------------------------------------
-- 5b. film_cut_slots: 'cancelled' status + cancel_reason. 'missed' means a
--     piece existed and failed to post; a booking withdrawn before posting
--     is a different fact and gets its own word.
-- ----------------------------------------------------------------------------
ALTER TABLE public.film_cut_slots ADD COLUMN cancel_reason text;

ALTER TABLE public.film_cut_slots DROP CONSTRAINT film_cut_slots_status_check;
ALTER TABLE public.film_cut_slots ADD CONSTRAINT film_cut_slots_status_check
    CHECK ((status = ANY (ARRAY['queued'::text, 'posted'::text, 'missed'::text,
                                'cancelled'::text])));

ALTER TABLE public.film_cut_slots DROP CONSTRAINT film_cut_slots_check;
ALTER TABLE public.film_cut_slots ADD CONSTRAINT film_cut_slots_check
    CHECK (
        ((status = 'queued'::text) AND (posted_at IS NULL) AND (missed_at IS NULL) AND (cancel_reason IS NULL))
        OR ((status = 'posted'::text) AND (posted_at IS NOT NULL))
        OR ((status = 'missed'::text) AND (missed_at IS NOT NULL))
        OR ((status = 'cancelled'::text) AND (cancel_reason IS NOT NULL)
            AND (posted_at IS NULL) AND (missed_at IS NULL))
    );

-- ----------------------------------------------------------------------------
-- 6. film_pieces: approval metadata, matching film_cuts.approved_at.
--    approved_by is text (a name/handle), as no approver table exists.
-- ----------------------------------------------------------------------------
ALTER TABLE public.film_pieces ADD COLUMN approved_at timestamp with time zone;
ALTER TABLE public.film_pieces ADD COLUMN approved_by text;

-- ----------------------------------------------------------------------------
-- 7. DATA (not schema): 14 new film_figure_columns registrations measured
--    in the 2026-12-20 inventory — the money split ("Who keeps the rest"),
--    per-lot engagement ("How hard to sell"), and the index band.
--    run_id film-gaps-20261220.
-- ----------------------------------------------------------------------------
INSERT INTO public.film_figure_columns
    (column_key, relation_name, column_name, grain, unit, fees, purpose, run_id)
VALUES
    ('auction_events.gross_price', 'auction_events', 'gross_price', 'one_lot', 'usd', 'row',
     'The gross result on one lot, premium included. Populated on all 380,081 hammer rows.', 'film-gaps-20261220'),
    ('auction_events.buyer_premium_amount', 'auction_events', 'buyer_premium_amount', 'one_lot', 'usd', 'row',
     'The buyer premium on one lot. Populated on all 380,081 hammer rows.', 'film-gaps-20261220'),
    ('auction_events.seller_fee_amount', 'auction_events', 'seller_fee_amount', 'one_lot', 'usd', 'row',
     'The seller fee on one lot. Populated on 210,963 sold rows.', 'film-gaps-20261220'),
    ('auction_events.net_to_owner', 'auction_events', 'net_to_owner', 'one_lot', 'usd', 'row',
     'What the owner netted on one lot. Populated on 210,963 sold rows.', 'film-gaps-20261220'),
    ('vehicle_events.gross_price', 'vehicle_events', 'gross_price', 'one_lot', 'usd', 'row',
     'The gross result on one vehicle event. Populated on 502,984 hammer rows.', 'film-gaps-20261220'),
    ('vehicle_events.buyer_premium_amount', 'vehicle_events', 'buyer_premium_amount', 'one_lot', 'usd', 'row',
     'The buyer premium on one vehicle event. Populated on 416,128 hammer rows.', 'film-gaps-20261220'),
    ('vehicle_events.seller_fee_amount', 'vehicle_events', 'seller_fee_amount', 'one_lot', 'usd', 'row',
     'The seller fee on one vehicle event. Populated on 203,526 hammer rows.', 'film-gaps-20261220'),
    ('vehicle_events.net_to_owner', 'vehicle_events', 'net_to_owner', 'one_lot', 'usd', 'row',
     'What the owner netted on one vehicle event. Populated on 203,526 hammer rows.', 'film-gaps-20261220'),
    ('auction_events.total_bids', 'auction_events', 'total_bids', 'one_lot', 'count', 'not_money',
     'Bids placed on one lot. Populated on 320,980 rows.', 'film-gaps-20261220'),
    ('auction_events.watchers', 'auction_events', 'watchers', 'one_lot', 'count', 'not_money',
     'Watchers on one lot. Populated on 300,152 rows.', 'film-gaps-20261220'),
    ('auction_events.comments_count', 'auction_events', 'comments_count', 'one_lot', 'count', 'not_money',
     'Comments on one lot. Populated on 302,729 rows.', 'film-gaps-20261220'),
    ('family_price_index.lo_usd', 'family_price_index', 'lo_usd', 'series', 'usd', 'excluded',
     'The low end of the fitted family index band for a period.', 'film-gaps-20261220'),
    ('family_price_index.hi_usd', 'family_price_index', 'hi_usd', 'series', 'usd', 'excluded',
     'The high end of the fitted family index band for a period.', 'film-gaps-20261220'),
    ('family_price_index.raw_median_usd', 'family_price_index', 'raw_median_usd', 'series', 'usd', 'excluded',
     'The unfitted median sale price of the family in the period, before index fitting.', 'film-gaps-20261220');

-- ----------------------------------------------------------------------------
-- 8. film_footage_leads — footage is requested, never stocked.
--
-- THE RULE (the user's words, 2026-12-20): "the minute we actually need
-- footage we just put a lead to content creators with specific requests."
--
-- THE LOOP: a piece's plan declares what the stage needs. The first
-- sources are the car's own banked assets (its listing photos, a
-- drawing). When no banked asset serves — the piece needs the car
-- moving, or a cold start, or the engine bay in light no listing photo
-- has — a lead goes out: one vehicle, named; the shots, listed; the
-- specs the doctrine imposes, stated. A creator claims it, shoots it,
-- delivers it; the piece accepts it or the lead reopens. Stock footage
-- is never used: footage of a different car is a false claim about this
-- one, and the factory does not publish false claims. Accepted footage
-- becomes a citable asset (section 8b) — and when the piece publishes,
-- the creator earns a data_usage_notes row (section 1B): their work was
-- used in a piece, and the ledger notes it on their profile like it
-- does for everyone else whose data a calculation consumed.
--
-- CHECKED FIRST (live schema, 2026-12-20): no footage-lead structure
-- exists to build on. contributors is a registry of data contributors
-- (contributor_type source / agent / identity — 249 rows) with no
-- creator type and no request workflow; demand_briefs is a generic
-- outbound ask (category + sent_to + respond_by; its one row is
-- dining_nightlife) with no vehicle, no piece, no delivered asset;
-- discovery_leads tracks sources to investigate, not footage to shoot.
-- This table is new. Its creator reference is polymorphic
-- (creator_entity_kind + creator_entity_id, no FK — the film_reviews /
-- data_usage_notes pattern) pointing at the organizations or profiles
-- row, which is the same id the contributors registry links by
-- (contributors.organization_id / .user_id), so a claimant resolves to
-- their contributor record without this table duplicating the registry.
-- ----------------------------------------------------------------------------
CREATE TABLE public.film_footage_leads (
    lead_key            text NOT NULL,
    piece_key           text REFERENCES public.film_pieces(piece_key),
    cut_key             text REFERENCES public.film_cuts(cut_key),
    vehicle_id          uuid NOT NULL REFERENCES public.vehicles(id),
    shots               text[] NOT NULL,
    orientation         text NOT NULL DEFAULT 'vertical'::text,
    min_seconds         integer NOT NULL,
    zone_key            text NOT NULL DEFAULT 'stage'::text,
    framing             text NOT NULL DEFAULT 'The subject prints whole inside the stage: fitted, never cropped through the car.'::text,
    request_note        text,
    status              text NOT NULL DEFAULT 'open'::text,
    creator_entity_kind text,
    creator_entity_id   uuid,
    claimed_at          timestamp with time zone,
    delivered_at        timestamp with time zone,
    accepted_at         timestamp with time zone,
    delivered_asset     text,
    run_id              text NOT NULL,
    created_at          timestamp with time zone NOT NULL DEFAULT now(),
    updated_at          timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_footage_leads_pkey PRIMARY KEY (lead_key),
    CONSTRAINT film_footage_leads_lead_key_check
        CHECK ((lead_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT film_footage_leads_shots_check
        CHECK (((cardinality(shots) > 0)
                AND (shots <@ ARRAY['walkaround'::text, 'cold_start'::text, 'driving'::text,
                                    'engine'::text, 'interior'::text, 'underbody'::text,
                                    'detail'::text]))),
    CONSTRAINT film_footage_leads_orientation_check
        CHECK ((orientation = 'vertical'::text)),
    CONSTRAINT film_footage_leads_min_seconds_check
        CHECK ((min_seconds > 0)),
    CONSTRAINT film_footage_leads_zone_key_check
        CHECK ((zone_key = 'stage'::text)),
    CONSTRAINT film_footage_leads_status_check
        CHECK ((status = ANY (ARRAY['open'::text, 'claimed'::text, 'delivered'::text,
                                    'accepted'::text, 'declined'::text, 'expired'::text]))),
    CONSTRAINT film_footage_leads_creator_kind_check
        CHECK ((creator_entity_kind = ANY (ARRAY['org'::text, 'user'::text]))),
    CONSTRAINT film_footage_leads_shape_check
        CHECK (
            -- a lead always serves a piece or a planned piece (a cut)
            ((piece_key IS NOT NULL) OR (cut_key IS NOT NULL))
            -- the creator reference is a pair: both halves or neither
            AND (((creator_entity_kind IS NULL) AND (creator_entity_id IS NULL))
                 OR ((creator_entity_kind IS NOT NULL) AND (creator_entity_id IS NOT NULL)))
            -- the lifecycle, in the film_cut_slots stamp style:
            -- claimed requires a creator; delivered requires the asset
            -- and its stamp; accepted requires delivered first
            AND (
                ((status = 'open'::text) AND (creator_entity_id IS NULL)
                    AND (claimed_at IS NULL) AND (delivered_at IS NULL)
                    AND (accepted_at IS NULL) AND (delivered_asset IS NULL))
                OR ((status = 'claimed'::text) AND (creator_entity_id IS NOT NULL)
                    AND (claimed_at IS NOT NULL) AND (delivered_at IS NULL)
                    AND (accepted_at IS NULL) AND (delivered_asset IS NULL))
                OR ((status = 'delivered'::text) AND (creator_entity_id IS NOT NULL)
                    AND (claimed_at IS NOT NULL) AND (delivered_asset IS NOT NULL)
                    AND (delivered_at IS NOT NULL) AND (accepted_at IS NULL)
                    AND (delivered_at >= claimed_at))
                OR ((status = 'accepted'::text) AND (creator_entity_id IS NOT NULL)
                    AND (claimed_at IS NOT NULL) AND (delivered_asset IS NOT NULL)
                    AND (delivered_at IS NOT NULL) AND (accepted_at IS NOT NULL)
                    AND (delivered_at >= claimed_at) AND (accepted_at >= delivered_at))
                OR ((status = 'declined'::text) AND (creator_entity_id IS NOT NULL)
                    AND (claimed_at IS NOT NULL) AND (delivered_at IS NULL)
                    AND (accepted_at IS NULL) AND (delivered_asset IS NULL))
                OR ((status = 'expired'::text) AND (delivered_at IS NULL)
                    AND (accepted_at IS NULL) AND (delivered_asset IS NULL))
            )
        )
);

-- ----------------------------------------------------------------------------
-- 8b. film_piece_citations: 'footage' joins the role list (it is not a
--     role today). Delivered creator footage is something a piece USES,
--     so it is cited like everything else a piece uses — and like
--     subject / figure_source / quoted, footage is of one named car, so
--     the shape check's vehicle-required list gains it too. A footage
--     citation carries no figure triple: the lead row (section 8) is
--     its source record, reached via the piece.
-- ----------------------------------------------------------------------------
ALTER TABLE public.film_piece_citations DROP CONSTRAINT film_piece_citations_role_check;
ALTER TABLE public.film_piece_citations ADD CONSTRAINT film_piece_citations_role_check
    CHECK ((role = ANY (ARRAY['subject'::text, 'figure_source'::text,
                              'counted_in'::text, 'quoted'::text,
                              'background'::text, 'footage'::text])));

ALTER TABLE public.film_piece_citations DROP CONSTRAINT film_piece_citations_shape_check;
ALTER TABLE public.film_piece_citations ADD CONSTRAINT film_piece_citations_shape_check
    CHECK (
        -- direct figure citation: the triple is all-or-none
        (((relation_name IS NULL) AND (column_name IS NULL) AND (row_id IS NULL))
         OR ((relation_name IS NOT NULL) AND (column_name IS NOT NULL) AND (row_id IS NOT NULL)))
        -- population descriptor: all-or-none
        AND (((population_relation IS NULL) AND (population_filter IS NULL) AND (population_n IS NULL))
         OR ((population_relation IS NOT NULL) AND (population_filter IS NOT NULL) AND (population_n IS NOT NULL)))
        -- a counted_in reference must name its population
        AND ((role <> 'counted_in'::text) OR (population_relation IS NOT NULL))
        -- subject / figure_source / quoted / footage are about one car: it must be named
        AND ((role <> ALL (ARRAY['subject'::text, 'figure_source'::text, 'quoted'::text,
                                 'footage'::text]))
             OR (vehicle_id IS NOT NULL))
    );

-- ----------------------------------------------------------------------------
-- 9. Unit economics + originator accrual — price the citation rail.
--
-- THE DIRECTION (the user's words, 2026-12-20): measure "the cost output
-- of unit data for cost"; with generative video "the people who should
-- be paid are the ones who originate the data"; for now "build the
-- structure that those tokens would accumulate"; and "if the cites work
-- it's kind of the same."
--
-- It IS the same, and this section is built that way on purpose: there
-- is no separate value silo. Sections 1 and 1B already record every use
-- of data (a citation on a piece, a usage note on a profile). This
-- section attaches two things to those same events: what the data COST
-- to exist (9a), what a piece cost to produce and which cited units
-- that cost belongs to (9b), and what the use EARNS the data's
-- originator (9c). No event, no accrual: value only ever moves along a
-- citation.
--
-- CHECKED FIRST (live schema, 2026-12-20) — nothing here is extended,
-- because nothing does this job:
--   - revenue_splits: contract-bound splits (contract_id, recipient,
--     percentage, amount earned/paid; 0 rows). It pays parties to a
--     contract, not originators of cited data units; forcing a
--     contract_id onto every citation would falsify the rail.
--   - ai_credit_ledger / ds_credit_transactions: spend-side user
--     credits (purchases, holds, stored balance_after). The opposite
--     direction — users consuming credits — and ds_credit_transactions
--     stores a mutable running balance, which 9c forbids by design.
--   - nuke_production_credits: attribution for images/publications
--     (who contributed), no amounts, no ledger. Credit, not accrual.
--   - make_token_split_rules: NLP tokenization rules for make names.
--     The word "token" only; unrelated.
--   - financial_use_witnesses: receipt allocations (already noted in
--     section 1B). Attestation, not originator value.
--
-- ----------------------------------------------------------------------------
-- 9a. data_unit_costs — one row per unit of data: what it cost to exist,
--     and who originated it.
--
-- A unit is named the way sections 1/1B name everything: DIRECTLY
-- (unit_relation + unit_column + unit_row — a statement row, a photo
-- row, a lot row) or as a POPULATION (relation + filter + n — an index
-- period's membership, where the "unit" is the membership itself).
-- unit_kind says what sort of thing it is. The originator is the entity
-- whose data it is (polymorphic, no FK — the data_usage_notes pattern):
-- the seller behind a quote, the venue behind a lot, the creator behind
-- footage, the owner behind a sale in an index.
--
-- Cost is in cents, by component — capture (getting it), compute
-- (processing it), verification (checking it — a quote re-read is
-- verification cost), storage (keeping it), other — with total_cents
-- generated as their sum so the components can never disagree with the
-- total. cost_method says how the number was got (metered / invoiced /
-- estimated); cost_basis says what it rests on, in words. A unit with
-- no honest cost is not given a fake one: no row, until it can be
-- costed honestly.
-- ----------------------------------------------------------------------------
CREATE TABLE public.data_unit_costs (
    unit_key              text NOT NULL,
    unit_kind             text NOT NULL,
    unit_relation         text NOT NULL,
    unit_column           text,
    unit_row              uuid,
    population_relation   text,
    population_filter     text,
    population_n          integer,
    originator_entity_kind text NOT NULL,
    originator_entity_id  uuid NOT NULL,
    capture_cents         bigint NOT NULL DEFAULT 0,
    compute_cents         bigint NOT NULL DEFAULT 0,
    verification_cents    bigint NOT NULL DEFAULT 0,
    storage_cents         bigint NOT NULL DEFAULT 0,
    other_cents           bigint NOT NULL DEFAULT 0,
    total_cents           bigint GENERATED ALWAYS AS
        (capture_cents + compute_cents + verification_cents
         + storage_cents + other_cents) STORED,
    cost_method           text NOT NULL,
    cost_basis            text NOT NULL,
    currency              text NOT NULL DEFAULT 'USD'::text,
    run_id                text NOT NULL,
    created_at            timestamp with time zone NOT NULL DEFAULT now(),
    updated_at            timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT data_unit_costs_pkey PRIMARY KEY (unit_key),
    CONSTRAINT data_unit_costs_unit_key_check
        CHECK ((unit_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT data_unit_costs_unit_kind_check
        CHECK ((unit_kind = ANY (ARRAY['row'::text, 'statement'::text, 'photo'::text,
                                       'quote'::text, 'lot'::text, 'index_period'::text,
                                       'footage'::text]))),
    CONSTRAINT data_unit_costs_originator_kind_check
        CHECK ((originator_entity_kind = ANY (ARRAY['vehicle'::text, 'org'::text,
                                                    'user'::text, 'statement'::text,
                                                    'listing'::text]))),
    CONSTRAINT data_unit_costs_cost_method_check
        CHECK ((cost_method = ANY (ARRAY['metered'::text, 'invoiced'::text,
                                         'estimated'::text]))),
    CONSTRAINT data_unit_costs_currency_check
        CHECK ((currency ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT data_unit_costs_components_check
        CHECK ((capture_cents >= 0) AND (compute_cents >= 0)
               AND (verification_cents >= 0) AND (storage_cents >= 0)
               AND (other_cents >= 0)),
    CONSTRAINT data_unit_costs_shape_check
        CHECK (
            -- direct unit citation: column and row together, or neither
            (((unit_column IS NULL) AND (unit_row IS NULL))
             OR ((unit_column IS NOT NULL) AND (unit_row IS NOT NULL)))
            -- population descriptor: all-or-none
            AND (((population_relation IS NULL) AND (population_filter IS NULL) AND (population_n IS NULL))
             OR ((population_relation IS NOT NULL) AND (population_filter IS NOT NULL) AND (population_n IS NOT NULL)))
            -- an index period's unit IS its membership: population required
            AND ((unit_kind <> 'index_period'::text) OR (population_relation IS NOT NULL))
        )
);

-- ----------------------------------------------------------------------------
-- 9b. What a piece cost to produce, and which cited units that cost
--     belongs to.
--
-- Output cost exists only per piece, so it is keyed to film_pieces —
-- events, not a column on the piece (a piece's cost is many facts, not
-- one number). film_piece_cost_events is one row per cost fact: render
-- compute, a footage lead's payout/accrual, voice, music, upload,
-- review. Where the cost is owed TO someone (a creator's accepted lead,
-- a voice artist), the payee is named polymorphically and the lead, if
-- any, is linked — an accepted footage lead's cost event is also the
-- moment the creator's contribution gets priced.
--
-- film_piece_cost_allocations spreads one cost event over the units the
-- piece cited. The target is the CITATION (film_piece_citations: this
-- piece's use of that unit, in that role) or the costed UNIT itself
-- (data_unit_costs) — exactly one of the two. weight is the share rule
-- as applied (equal shares = 1 each; an index population = 1/n each);
-- share_cents is the cents that weight produced, recorded at allocation
-- time so the split is a fact, not a recomputation. Together with 9a
-- this answers both directions of the unit economics: what a unit cost
-- to make, and what output cost its uses carry.
-- ----------------------------------------------------------------------------
CREATE TABLE public.film_piece_cost_events (
    cost_event_key    text NOT NULL,
    piece_key         text NOT NULL REFERENCES public.film_pieces(piece_key),
    cost_kind         text NOT NULL,
    amount_cents      bigint NOT NULL,
    currency          text NOT NULL DEFAULT 'USD'::text,
    payee_entity_kind text,
    payee_entity_id   uuid,
    lead_key          text REFERENCES public.film_footage_leads(lead_key),
    note              text,
    run_id            text NOT NULL,
    created_at        timestamp with time zone NOT NULL DEFAULT now(),
    updated_at        timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_piece_cost_events_pkey PRIMARY KEY (cost_event_key),
    CONSTRAINT film_piece_cost_events_cost_event_key_check
        CHECK ((cost_event_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT film_piece_cost_events_cost_kind_check
        CHECK ((cost_kind = ANY (ARRAY['render_compute'::text, 'footage_lead'::text,
                                       'voice'::text, 'music'::text, 'upload'::text,
                                       'review'::text, 'other'::text]))),
    CONSTRAINT film_piece_cost_events_amount_check
        CHECK ((amount_cents >= 0)),
    CONSTRAINT film_piece_cost_events_currency_check
        CHECK ((currency ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT film_piece_cost_events_payee_kind_check
        CHECK ((payee_entity_kind = ANY (ARRAY['vehicle'::text, 'org'::text,
                                               'user'::text, 'statement'::text,
                                               'listing'::text]))),
    CONSTRAINT film_piece_cost_events_shape_check
        CHECK (
            -- the payee reference is a pair: both halves or neither
            (((payee_entity_kind IS NULL) AND (payee_entity_id IS NULL))
             OR ((payee_entity_kind IS NOT NULL) AND (payee_entity_id IS NOT NULL)))
            -- a footage lead cost names its lead
            AND ((cost_kind <> 'footage_lead'::text) OR (lead_key IS NOT NULL))
        )
);

CREATE TABLE public.film_piece_cost_allocations (
    allocation_key   text NOT NULL,
    cost_event_key   text NOT NULL REFERENCES public.film_piece_cost_events(cost_event_key),
    citation_key     text REFERENCES public.film_piece_citations(citation_key),
    unit_key         text REFERENCES public.data_unit_costs(unit_key),
    weight           numeric NOT NULL,
    share_cents      bigint NOT NULL,
    allocation_method text NOT NULL,
    run_id           text NOT NULL,
    created_at       timestamp with time zone NOT NULL DEFAULT now(),
    updated_at       timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT film_piece_cost_allocations_pkey PRIMARY KEY (allocation_key),
    CONSTRAINT film_piece_cost_allocations_allocation_key_check
        CHECK ((allocation_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT film_piece_cost_allocations_weight_check
        CHECK ((weight > 0)),
    CONSTRAINT film_piece_cost_allocations_share_check
        CHECK ((share_cents >= 0)),
    CONSTRAINT film_piece_cost_allocations_method_check
        CHECK ((allocation_method = ANY (ARRAY['equal'::text, 'by_role_weight'::text,
                                               'by_population_n'::text, 'manual'::text]))),
    CONSTRAINT film_piece_cost_allocations_shape_check
        CHECK (
            -- exactly one target: the citation, or the unit
            (((citation_key IS NOT NULL) AND (unit_key IS NULL))
             OR ((citation_key IS NULL) AND (unit_key IS NOT NULL)))
        )
);

-- ----------------------------------------------------------------------------
-- 9c. originator_token_accruals — the ledger where tokens accumulate.
--
-- One row per usage/citation that earns value for an originator. Every
-- row hangs off the rail: a data_usage_notes note (note_key) and/or a
-- film_piece_citations citation (citation_key) — at least one, always.
-- The unit (unit_key, when it has been costed under 9a) and the
-- originator are named on the row, so an accrual can be read without
-- joins; rate_basis + weight snapshot the rule AS APPLIED (rates will
-- change; a past accrual keeps the rule it was earned under).
-- token_amount is numeric, not money: fractional amounts are the norm
-- (one index member of 479 earns a sliver), and tokens are not dollars
-- — no currency column, deliberately. piece_key / output_ref name the
-- output the use fed, when known (a post id lands in output_ref once
-- published).
--
-- BALANCES ARE DERIVED, NEVER STORED: an originator's balance is
-- SUM(token_amount) over their rows with status = 'accrued'. There is
-- no balance column anywhere and nothing here is a payout — 'settled'
-- exists in the status list so the word is reserved, and is UNUSED
-- until a payout system is designed on top of this ledger. A mistaken
-- accrual is voided (status = 'void', void_reason required), never
-- edited or deleted: the ledger is append-only in effect, like
-- everything else in this file.
--
-- WORKED EXAMPLE (a) — the quote that becomes a film. A seller's words
-- on a listing ("Subsequent service in April 2022 totaling $41k…")
-- become a reported_spend_statements row. 9a costs that unit:
-- capture = the listing scrape, verification = the quote re-read,
-- compute = the counterfactual fit; originator = the seller (user).
-- The statement feeds vehicle_hold; a piece is planned, validated, and
-- cites the statement (film_piece_citations, role 'quoted', the
-- statement's usage note written alongside). When the piece publishes,
-- one accrual row lands: citation_key + note_key set, unit = the
-- statement unit, originator = the seller, rate_basis = the publish
-- rule in force ("quoted statement at publish"), token_amount per that
-- rule. The seller's profile — which already shows the usage note —
-- now also shows the accrual it earned. Same event, two readings:
-- citation says the data was used; accrual says the use counted.
--
-- WORKED EXAMPLE (b) — 479 sales, one index, one piece. A family index
-- period (Jan 2025, Chevrolet family) is fitted from 479 sales; each
-- sale's vehicle carries an 'index_member' usage note (section 1B) and
-- the period's membership is one 9a unit (unit_kind 'index_period',
-- population n = 479, cost = the fitting compute, spread by rule, not
-- by pretending each sale cost the whole fit). When a piece cites that
-- index — "The Index Is Not a Car" — the population citation is the
-- source, and each index_member note earns one accrual row:
-- token_amount = the piece's index pool x weight, weight snapshotted
-- as 1/479 under allocation rule 'by_population_n'. No member is
-- singled out, none is skipped; the population citation is the whole
-- evidence, and the sum of the 479 rows is the pool, exactly.
-- ----------------------------------------------------------------------------
CREATE TABLE public.originator_token_accruals (
    accrual_key          text NOT NULL,
    note_key             text REFERENCES public.data_usage_notes(note_key),
    citation_key         text REFERENCES public.film_piece_citations(citation_key),
    unit_key             text REFERENCES public.data_unit_costs(unit_key),
    originator_entity_kind text NOT NULL,
    originator_entity_id uuid NOT NULL,
    token_amount         numeric NOT NULL,
    rate_basis           text NOT NULL,
    weight               numeric NOT NULL DEFAULT 1,
    piece_key            text REFERENCES public.film_pieces(piece_key),
    output_ref           text,
    status               text NOT NULL DEFAULT 'accrued'::text,
    void_reason          text,
    run_id               text NOT NULL,
    created_at           timestamp with time zone NOT NULL DEFAULT now(),
    updated_at           timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT originator_token_accruals_pkey PRIMARY KEY (accrual_key),
    CONSTRAINT originator_token_accruals_accrual_key_check
        CHECK ((accrual_key ~ '^[a-z0-9_]+$'::text)),
    CONSTRAINT originator_token_accruals_originator_kind_check
        CHECK ((originator_entity_kind = ANY (ARRAY['vehicle'::text, 'org'::text,
                                                    'user'::text, 'statement'::text,
                                                    'listing'::text]))),
    CONSTRAINT originator_token_accruals_amount_check
        CHECK ((token_amount > 0)),
    CONSTRAINT originator_token_accruals_weight_check
        CHECK ((weight > 0)),
    CONSTRAINT originator_token_accruals_status_check
        CHECK ((status = ANY (ARRAY['accrued'::text, 'void'::text, 'settled'::text]))),
    CONSTRAINT originator_token_accruals_shape_check
        CHECK (
            -- the rail: an accrual hangs off a usage note and/or a citation
            ((note_key IS NOT NULL) OR (citation_key IS NOT NULL))
            -- a void is a fact with a reason, not an edit
            AND ((status <> 'void'::text) OR (void_reason IS NOT NULL))
            AND ((status = 'void'::text) OR (void_reason IS NULL))
        )
);

-- ============================================================================
-- END.
-- ============================================================================
