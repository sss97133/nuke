-- island: bookable units beyond villas, their availability reads, stays that turned booked or released, and dated
-- island facts. Same grammar as 20261209013000_island_stbarth_landing: service_role schema, RLS on, every row cites
-- an island.document, written only by public.island_land_* (SECURITY DEFINER, service_role).
--
-- Grain and keys
--   island.witness_rank      rule rows: how an availability reading was witnessed and its rank. The current state of a
--                            unit x span is the newest reading of the highest rank: inquiry_answer (3) > self_declared (2)
--                            > public_calendar (1). self_declared is supplier-listed openings (the declare rung: linked
--                            feeds come through public.concierge_partner_connections; a person's weekly hours in
--                            public.provider_availability fold in here as self_declared, no parallel table).
--   island.unit              one row per bookable unit that is not a villa (villas are island.villa): a restaurant's
--                            primary service (table_shift), a renter's car group (car), later boat / seat / ticket /
--                            service / person_service / room. Owned by an organisation or a person
--                            (public.discovered_persons), one of the two. unit_key is the stable natural key.
--   island.unit_observation  one row per (unit, read, span, witness): state taken|free|request_only|blocked|unknown,
--                            remaining / cap / fill when published, price when published. A read is a snapshot; the
--                            latest read of the highest witness rank is current (island.v_unit_current).
--   island.booking_event     one row per contiguous run of nights that flipped booked or released between two calendar
--                            snapshots of one capacity unit (villa_key or an Airbnb-only group), with its value estimate.
--   island.fact              one row per dated island figure (people on island, booked value per night, per-unit value),
--                            with low / mid / high, method and sources: the editorial is the data.
-- Public read views (anon SELECT, derived figures only, no source text, no owner or host names):
--   public.v_island_booking_feed, public.v_venue_night, public.v_car_week, public.v_island_header,
--   public.v_island_changes.
-- No fee or commission column anywhere: the platform takes none.
-- Existing objects touched: none altered. The file runs as one transaction.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.witness_rank (
  witness_class text PRIMARY KEY,
  rank          smallint NOT NULL UNIQUE CHECK (rank > 0),
  meaning       text NOT NULL
);
INSERT INTO island.witness_rank VALUES
  ('public_calendar', 1, 'Read from a public calendar or booking engine (agency calendar, SevenRooms, Wheelsys).'),
  ('self_declared',   2, 'The supplier listed it: openings declared by the venue, renter or person, or a linked feed.'),
  ('inquiry_answer',  3, 'An answer to an inquiry a human sent (island.inquiry_outcome).');
COMMENT ON TABLE island.witness_rank IS 'Rule rows: how an availability reading was witnessed and its precedence. For a unit and span the current state is the newest reading of the highest rank (island.v_unit_current).';
COMMENT ON COLUMN island.witness_rank.witness_class IS 'public_calendar | self_declared | inquiry_answer.';
COMMENT ON COLUMN island.witness_rank.rank IS 'Higher outranks lower.';
COMMENT ON COLUMN island.witness_rank.meaning IS 'What the class means.';

CREATE TABLE island.unit (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  unit_key       text NOT NULL UNIQUE CHECK (unit_key ~ '^[a-z0-9_.:-]+$'),
  kind           text NOT NULL CHECK (kind IN ('table_shift', 'car', 'boat', 'seat', 'ticket', 'service', 'person_service', 'room')),
  org_id         uuid REFERENCES public.organizations(id) ON DELETE RESTRICT,
  person_id      uuid REFERENCES public.discovered_persons(id) ON DELETE RESTRICT,
  name           text NOT NULL CHECK (name <> ''),
  area           text,
  lat            numeric(9,6),
  lon            numeric(9,6),
  parcel         text,
  capacity       integer CHECK (capacity IS NULL OR capacity > 0),
  capacity_unit  text,
  attrs          jsonb NOT NULL DEFAULT '{}'::jsonb,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unit_owner CHECK (org_id IS NOT NULL OR person_id IS NOT NULL),
  CONSTRAINT unit_point CHECK ((lat IS NULL) = (lon IS NULL))
);
CREATE INDEX unit_org_idx ON island.unit (org_id);
COMMENT ON TABLE island.unit IS 'A bookable unit that is not a villa: a restaurant''s primary service (table_shift), a renter''s car group (car), and later boats, seats, tickets, services and a person''s service. Owned by an organisation or a person.';
COMMENT ON COLUMN island.unit.id IS 'Surrogate key (unit_id in the app).';
COMMENT ON COLUMN island.unit.unit_key IS 'Stable natural key: <platform or renter>:<venue slug or group code>[:<shift>].';
COMMENT ON COLUMN island.unit.kind IS 'table_shift | car | boat | seat | ticket | service | person_service | room.';
COMMENT ON COLUMN island.unit.org_id IS 'Organisation that sells the unit (venue, renter).';
COMMENT ON COLUMN island.unit.person_id IS 'Person who sells the unit (public.discovered_persons), for person_service.';
COMMENT ON COLUMN island.unit.name IS 'Venue name, or renter + car group as published.';
COMMENT ON COLUMN island.unit.area IS 'Quartier as published.';
COMMENT ON COLUMN island.unit.lat IS 'Latitude of the venue or station (WGS84).';
COMMENT ON COLUMN island.unit.lon IS 'Longitude of the venue or station (WGS84).';
COMMENT ON COLUMN island.unit.parcel IS 'Cadastral parcel when known.';
COMMENT ON COLUMN island.unit.capacity IS 'Units of capacity when published (covers, cars, seats).';
COMMENT ON COLUMN island.unit.capacity_unit IS 'What capacity counts.';
COMMENT ON COLUMN island.unit.attrs IS 'Other published fields (platform, slug, shift, group category, sample model).';
COMMENT ON COLUMN island.unit.document_id IS 'Witness: the input file.';
COMMENT ON COLUMN island.unit.landed_at IS 'When the row was written.';

CREATE TABLE island.unit_observation (
  id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  unit_id        uuid NOT NULL REFERENCES island.unit(id) ON DELETE RESTRICT,
  observed_at    timestamptz NOT NULL,
  span           daterange NOT NULL CHECK (NOT isempty(span) AND lower_inf(span) = false AND upper_inf(span) = false),
  state          text NOT NULL CHECK (state IN ('taken', 'free', 'request_only', 'blocked', 'unknown')),
  remaining      integer CHECK (remaining IS NULL OR remaining >= 0),
  cap            integer CHECK (cap IS NULL OR cap >= 0),
  fill           numeric(5,3) CHECK (fill IS NULL OR (fill >= 0 AND fill <= 1)),
  price          numeric(14,2) CHECK (price IS NULL OR price >= 0),
  currency       text CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
  witness_class  text NOT NULL REFERENCES island.witness_rank(witness_class),
  channel        text NOT NULL CHECK (channel <> ''),
  detail         jsonb,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unit_observation_key UNIQUE (unit_id, observed_at, span, witness_class),
  CONSTRAINT unit_observation_price CHECK (price IS NULL OR currency IS NOT NULL)
);
CREATE INDEX unit_observation_unit_span_idx ON island.unit_observation (unit_id, span);
CREATE INDEX unit_observation_observed_idx ON island.unit_observation (observed_at DESC);
COMMENT ON TABLE island.unit_observation IS 'One availability reading of a unit for one span (a night, a pickup week): its state, remaining / cap / fill and price when published. A read is a snapshot, never updated; island.v_unit_current picks the newest reading of the highest witness rank.';
COMMENT ON COLUMN island.unit_observation.id IS 'Surrogate key.';
COMMENT ON COLUMN island.unit_observation.unit_id IS 'The unit.';
COMMENT ON COLUMN island.unit_observation.observed_at IS 'When the reading was taken (UTC).';
COMMENT ON COLUMN island.unit_observation.span IS 'Dates the reading is about, [start, end): one night for a table shift, the rental week for a car.';
COMMENT ON COLUMN island.unit_observation.state IS 'taken (full / not offered) | free (bookable) | request_only (on request) | blocked (closed by the supplier, not demand) | unknown.';
COMMENT ON COLUMN island.unit_observation.remaining IS 'Units left when published.';
COMMENT ON COLUMN island.unit_observation.cap IS 'Units in total when published.';
COMMENT ON COLUMN island.unit_observation.fill IS 'Share taken, 0..1, when the platform exposes slots (restaurants: bookable slots taken over slots published for the primary service).';
COMMENT ON COLUMN island.unit_observation.price IS 'Price for the span when published.';
COMMENT ON COLUMN island.unit_observation.currency IS 'Currency of price.';
COMMENT ON COLUMN island.unit_observation.witness_class IS 'How it was witnessed (island.witness_rank).';
COMMENT ON COLUMN island.unit_observation.channel IS 'Where it was read: sevenrooms, zenchef, wheelsys, toploc_book2, the supplier''s own declaration ...';
COMMENT ON COLUMN island.unit_observation.detail IS 'Other published fields (window near|baseline, stop sale, structural closure, sample model).';
COMMENT ON COLUMN island.unit_observation.document_id IS 'Witness: the input file.';
COMMENT ON COLUMN island.unit_observation.landed_at IS 'When the row was written.';

CREATE TABLE island.booking_event (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  unit_key           text NOT NULL CHECK (unit_key <> ''),
  villa_id           uuid REFERENCES island.villa(id) ON DELETE RESTRICT,
  unit_kind          text NOT NULL,
  area               text,
  bedrooms           smallint CHECK (bedrooms IS NULL OR bedrooms >= 0),
  night_start        date NOT NULL,
  night_end          date NOT NULL,
  nights             integer NOT NULL CHECK (nights > 0),
  change             text NOT NULL CHECK (change IN ('booked', 'released')),
  seen_by            text[] NOT NULL CHECK (cardinality(seen_by) > 0),
  observed_on        date NOT NULL,
  value_usd          numeric(14,2) CHECK (value_usd IS NULL OR value_usd >= 0),
  value_method       text,
  value_rate_source  text,
  unpriced_nights    integer CHECK (unpriced_nights IS NULL OR unpriced_nights >= 0),
  value_is_estimate  boolean NOT NULL DEFAULT true,
  document_id        uuid NOT NULL REFERENCES island.document(id),
  value_document_id  uuid REFERENCES island.document(id),
  landed_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT booking_event_range CHECK (night_end > night_start AND nights = night_end - night_start),
  CONSTRAINT booking_event_value CHECK ((value_usd IS NULL) = (value_method IS NULL)),
  CONSTRAINT booking_event_key UNIQUE (unit_key, observed_on, night_start, night_end, change)
);
CREATE INDEX booking_event_observed_idx ON island.booking_event (observed_on DESC);
CREATE INDEX booking_event_villa_idx ON island.booking_event (villa_id);
COMMENT ON TABLE island.booking_event IS 'A contiguous run of nights of one capacity unit that flipped booked or released between two daily calendar snapshots (bookings/booking_events.csv, written by booking_diff.py). Value is an estimate: booked nights x median published agency rate for those dates; Airbnb quote x season curve fallback; EUR->USD at ECB 1.0880 (booking_value.py).';
COMMENT ON COLUMN island.booking_event.id IS 'Surrogate key (event_id in the app).';
COMMENT ON COLUMN island.booking_event.unit_key IS 'Capacity unit (capacity/units.csv): an island.villa villa_key, or an Airbnb-only group key.';
COMMENT ON COLUMN island.booking_event.villa_id IS 'The villa when unit_key is an island.villa villa_key.';
COMMENT ON COLUMN island.booking_event.unit_kind IS 'Unit class as published (agency villa, Airbnb only ...).';
COMMENT ON COLUMN island.booking_event.area IS 'Quartier.';
COMMENT ON COLUMN island.booking_event.bedrooms IS 'Bedrooms of the unit.';
COMMENT ON COLUMN island.booking_event.night_start IS 'First night that flipped.';
COMMENT ON COLUMN island.booking_event.night_end IS 'First night after the run (exclusive).';
COMMENT ON COLUMN island.booking_event.nights IS 'Nights in the run.';
COMMENT ON COLUMN island.booking_event.change IS 'booked (open -> taken) | released (taken -> open).';
COMMENT ON COLUMN island.booking_event.seen_by IS 'Hosts whose calendars showed the flip (island.host codes).';
COMMENT ON COLUMN island.booking_event.observed_on IS 'Snapshot day the flip was first seen.';
COMMENT ON COLUMN island.booking_event.value_usd IS 'Estimated value of the nights, USD.';
COMMENT ON COLUMN island.booking_event.value_method IS 'How value_usd was estimated.';
COMMENT ON COLUMN island.booking_event.value_rate_source IS 'Rate source used (agency table, airbnb quote x season).';
COMMENT ON COLUMN island.booking_event.unpriced_nights IS 'Nights in the run with no rate to price them.';
COMMENT ON COLUMN island.booking_event.value_is_estimate IS 'Always true for calendar-derived value.';
COMMENT ON COLUMN island.booking_event.document_id IS 'Witness: the booking diff file.';
COMMENT ON COLUMN island.booking_event.value_document_id IS 'Witness: the value file.';
COMMENT ON COLUMN island.booking_event.landed_at IS 'When the row was written.';

CREATE TABLE island.fact (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  key           text NOT NULL CHECK (key ~ '^[a-z0-9_.]+$'),
  subject_key   text NOT NULL DEFAULT '',
  subject_date  date,
  value         numeric NOT NULL,
  low           numeric,
  high          numeric,
  unit          text NOT NULL,
  is_estimate   boolean NOT NULL,
  method        text NOT NULL CHECK (method <> ''),
  sources       text,
  computed_at   timestamptz NOT NULL,
  document_id   uuid NOT NULL REFERENCES island.document(id),
  landed_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT fact_bounds CHECK ((low IS NULL OR low <= value) AND (high IS NULL OR high >= value)),
  CONSTRAINT fact_key UNIQUE NULLS NOT DISTINCT (key, subject_key, subject_date, computed_at)
);
CREATE INDEX fact_key_idx ON island.fact (key, subject_date, computed_at DESC);
COMMENT ON TABLE island.fact IS 'A dated island figure with its bounds, method and sources: people on island for a night, villa booked value per night, value per unit. A recomputation is a new row (computed_at); the newest per key, subject and date is current.';
COMMENT ON COLUMN island.fact.id IS 'Surrogate key.';
COMMENT ON COLUMN island.fact.key IS 'What is measured: people_on_island, villa_booked_value_usd, unit_value_usd ...';
COMMENT ON COLUMN island.fact.subject_key IS 'What it is about inside the key: a component, a unit_key; empty for the island.';
COMMENT ON COLUMN island.fact.subject_date IS 'Night or day it is about.';
COMMENT ON COLUMN island.fact.value IS 'Mid / point value.';
COMMENT ON COLUMN island.fact.low IS 'Low bound.';
COMMENT ON COLUMN island.fact.high IS 'High bound.';
COMMENT ON COLUMN island.fact.unit IS 'persons, usd, nights, units ...';
COMMENT ON COLUMN island.fact.is_estimate IS 'True when modelled rather than counted.';
COMMENT ON COLUMN island.fact.method IS 'How it was computed.';
COMMENT ON COLUMN island.fact.sources IS 'Inputs and sources as written.';
COMMENT ON COLUMN island.fact.computed_at IS 'When the figure was computed (input file mtime).';
COMMENT ON COLUMN island.fact.document_id IS 'Witness: the input file.';
COMMENT ON COLUMN island.fact.landed_at IS 'When the row was written.';

ALTER TABLE island.witness_rank     ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.unit             ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.unit_observation ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.booking_event    ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.fact             ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------------------------------------
-- Precedence: newest reading of the highest witness rank per unit and span.
CREATE VIEW island.v_unit_current WITH (security_invoker = true) AS
SELECT DISTINCT ON (o.unit_id, o.span) o.*, w.rank AS witness_rank
FROM island.unit_observation o
JOIN island.witness_rank w USING (witness_class)
ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC;
COMMENT ON VIEW island.v_unit_current IS 'Current state of each unit and span: the newest reading of the highest witness rank (island.witness_rank).';

-- ---------------------------------------------------------------------------------------------------------
-- Writers.
CREATE FUNCTION public.island_land_units(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_units: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_units', true);
  INSERT INTO island.unit AS u (unit_key, kind, org_id, person_id, name, area, lat, lon, parcel, capacity, capacity_unit, attrs, document_id)
  SELECT x.unit_key, x.kind, x.org_id, x.person_id, x.name, x.area, x.lat, x.lon, x.parcel, x.capacity, x.capacity_unit,
         coalesce(x.attrs, '{}'::jsonb), x.document_id
  FROM jsonb_to_recordset(p) AS x(unit_key text, kind text, org_id uuid, person_id uuid, name text, area text, lat numeric,
                                  lon numeric, parcel text, capacity int, capacity_unit text, attrs jsonb, document_id uuid)
  ON CONFLICT (unit_key) DO UPDATE SET
    kind = EXCLUDED.kind, org_id = EXCLUDED.org_id, person_id = EXCLUDED.person_id, name = EXCLUDED.name,
    area = EXCLUDED.area, lat = EXCLUDED.lat, lon = EXCLUDED.lon, parcel = EXCLUDED.parcel, capacity = EXCLUDED.capacity,
    capacity_unit = EXCLUDED.capacity_unit, attrs = EXCLUDED.attrs, document_id = EXCLUDED.document_id
  WHERE (u.kind, u.org_id, u.person_id, u.name, u.area, u.lat, u.lon, u.parcel, u.capacity, u.capacity_unit, u.attrs)
    IS DISTINCT FROM (EXCLUDED.kind, EXCLUDED.org_id, EXCLUDED.person_id, EXCLUDED.name, EXCLUDED.area,
                      EXCLUDED.lat::numeric(9,6), EXCLUDED.lon::numeric(9,6), EXCLUDED.parcel, EXCLUDED.capacity,
                      EXCLUDED.capacity_unit, EXCLUDED.attrs);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('units_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_units(jsonb) IS 'Sanctioned writer for island.unit. p = [{unit_key, kind, org_id|person_id, name, area, lat, lon, parcel, capacity, capacity_unit, attrs, document_id}]. Upserts on unit_key; an unchanged unit is left alone. service_role only.';

CREATE FUNCTION public.island_land_unit_observations(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; v_bad text;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_unit_observations: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_unit_observations', true);
  SELECT x.unit_key INTO v_bad FROM jsonb_to_recordset(p) AS x(unit_key text)
  WHERE NOT EXISTS (SELECT 1 FROM island.unit u WHERE u.unit_key = x.unit_key) LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_unit_observations: unknown unit %', v_bad USING ERRCODE = '23503';
  END IF;
  INSERT INTO island.unit_observation (unit_id, observed_at, span, state, remaining, cap, fill, price, currency,
                                       witness_class, channel, detail, document_id)
  SELECT u.id, x.observed_at, daterange(x.span_start, x.span_end, '[)'), x.state, x.remaining, x.cap, x.fill, x.price,
         x.currency, x.witness_class, x.channel, x.detail, x.document_id
  FROM jsonb_to_recordset(p) AS x(unit_key text, observed_at timestamptz, span_start date, span_end date, state text,
                                  remaining int, cap int, fill numeric, price numeric, currency text, witness_class text,
                                  channel text, detail jsonb, document_id uuid)
  JOIN island.unit u ON u.unit_key = x.unit_key
  ON CONFLICT ON CONSTRAINT unit_observation_key DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('observations_inserted', n, 'seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_unit_observations(jsonb) IS 'Sanctioned writer for island.unit_observation. p = [{unit_key, observed_at, span_start, span_end, state, remaining, cap, fill, price, currency, witness_class, channel, detail, document_id}]. Insert-only, idempotent on (unit, observed_at, span, witness_class): a reading is never rewritten. service_role only.';

CREATE FUNCTION public.island_land_booking_events(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n_ins int; n_val int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_booking_events: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_booking_events', true);
  CREATE TEMP TABLE _be ON COMMIT DROP AS
  SELECT x.*, v.id AS villa_id
  FROM jsonb_to_recordset(p) AS x(unit_key text, unit_kind text, area text, bedrooms int, night_start date, night_end date,
                                  nights int, change text, seen_by text[], observed_on date, value_usd numeric,
                                  value_method text, value_rate_source text, unpriced_nights int, document_id uuid,
                                  value_document_id uuid)
  LEFT JOIN island.villa v ON v.villa_key = x.unit_key;

  INSERT INTO island.booking_event (unit_key, villa_id, unit_kind, area, bedrooms, night_start, night_end, nights, change,
                                    seen_by, observed_on, value_usd, value_method, value_rate_source, unpriced_nights,
                                    document_id, value_document_id)
  SELECT unit_key, villa_id, unit_kind, area, bedrooms, night_start, night_end, nights, change, seen_by, observed_on,
         value_usd, value_method, value_rate_source, unpriced_nights, document_id, value_document_id
  FROM _be
  ON CONFLICT ON CONSTRAINT booking_event_key DO NOTHING;
  GET DIAGNOSTICS n_ins = ROW_COUNT;

  -- A value computed later for an event already landed: fill it once, never rewrite a stated value.
  UPDATE island.booking_event e
  SET value_usd = b.value_usd, value_method = b.value_method, value_rate_source = b.value_rate_source,
      unpriced_nights = b.unpriced_nights, value_document_id = b.value_document_id
  FROM _be b
  WHERE e.unit_key = b.unit_key AND e.observed_on = b.observed_on AND e.night_start = b.night_start
    AND e.night_end = b.night_end AND e.change = b.change
    AND e.value_usd IS NULL AND b.value_usd IS NOT NULL;
  GET DIAGNOSTICS n_val = ROW_COUNT;
  RETURN jsonb_build_object('events_inserted', n_ins, 'values_filled', n_val, 'seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_booking_events(jsonb) IS 'Sanctioned writer for island.booking_event. p = [{unit_key, unit_kind, area, bedrooms, night_start, night_end, nights, change, seen_by[], observed_on, value_usd, value_method, value_rate_source, unpriced_nights, document_id, value_document_id}]. Idempotent on (unit_key, observed_on, night_start, night_end, change); a value arriving after the event fills an empty value once and never rewrites one. villa_id resolves from island.villa.villa_key. service_role only.';

CREATE FUNCTION public.island_land_facts(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_facts: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_facts', true);
  INSERT INTO island.fact (key, subject_key, subject_date, value, low, high, unit, is_estimate, method, sources, computed_at, document_id)
  SELECT x.key, coalesce(x.subject_key, ''), x.subject_date, x.value, x.low, x.high, x.unit, x.is_estimate, x.method,
         x.sources, x.computed_at, x.document_id
  FROM jsonb_to_recordset(p) AS x(key text, subject_key text, subject_date date, value numeric, low numeric, high numeric,
                                  unit text, is_estimate boolean, method text, sources text, computed_at timestamptz,
                                  document_id uuid)
  ON CONFLICT ON CONSTRAINT fact_key DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('facts_inserted', n, 'seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_facts(jsonb) IS 'Sanctioned writer for island.fact. p = [{key, subject_key, subject_date, value, low, high, unit, is_estimate, method, sources, computed_at, document_id}]. Insert-only, idempotent on (key, subject_key, subject_date, computed_at): a recomputation is a new row. service_role only.';

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['island_land_units', 'island_land_unit_observations', 'island_land_booking_events', 'island_land_facts']
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM PUBLIC', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(jsonb) TO service_role', f);
  END LOOP;
END
$$;

GRANT SELECT ON island.witness_rank, island.unit, island.unit_observation, island.booking_event, island.fact,
  island.v_unit_current TO service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Public read views for the concierge app (anon SELECT). Derived figures only: no source text, no host or owner
-- names, no Airbnb titles. Created WITH (security_invoker = true), writes revoked, then RESET so they run as their
-- owner (the island schema is not granted to anon); each is SELECT-only.

CREATE VIEW public.v_island_booking_feed WITH (security_invoker = true) AS
SELECT e.id AS event_id, e.unit_key AS unit_id, e.villa_id, e.unit_kind, e.area, e.bedrooms,
       e.night_start, e.night_end, e.nights, e.change,
       e.value_usd, e.value_is_estimate, e.value_rate_source AS rate_source, e.value_method,
       e.seen_by AS first_seen_by, e.observed_on,
       (e.observed_on::timestamp AT TIME ZONE 'America/St_Barthelemy') AS observed_at
FROM island.booking_event e;
COMMENT ON VIEW public.v_island_booking_feed IS 'Stays that turned booked or released between two daily calendar snapshots, newest first by observed_on, with their value estimate. first_seen_by = the agency calendars that showed the flip. No names.';

CREATE VIEW public.v_venue_night WITH (security_invoker = true) AS
WITH cur AS (
  SELECT c.*, lower(c.span) AS night FROM (SELECT DISTINCT ON (o.unit_id, o.span) o.*
        FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
        ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c
), base AS (
  SELECT unit_id, round(avg(fill), 3) AS baseline_fill
  FROM cur WHERE detail->>'window' = 'baseline' AND fill IS NOT NULL GROUP BY unit_id
)
SELECT u.id AS unit_id, u.name AS venue, u.org_id, u.area,
       u.attrs->>'shift' AS shift, c.night AS date, c.state AS status, c.fill AS covers_fill,
       b.baseline_fill, (c.state = 'request_only') AS request_only, c.channel AS platform,
       c.witness_class, c.observed_at
FROM island.unit u
JOIN cur c ON c.unit_id = u.id
LEFT JOIN base b ON b.unit_id = u.id
WHERE u.kind = 'table_shift';
COMMENT ON VIEW public.v_venue_night IS 'Restaurant primary service per night: current state and share of published slots taken (covers_fill), with the venue''s baseline fill (a quiet March 2027 window read the same day). Current = newest reading of the highest witness rank.';

CREATE VIEW public.v_car_week WITH (security_invoker = true) AS
SELECT u.id AS unit_id, u.org_id, u.attrs->>'renter' AS renter, u.attrs->>'group_code' AS group_code,
       u.attrs->>'category' AS category, u.name, lower(c.span) AS pickup, upper(c.span) AS dropoff,
       c.state, c.price, c.currency,
       coalesce((c.detail->>'station_stop_sale')::boolean, false) AS station_stop_sale,
       coalesce((c.detail->>'structural_closure')::boolean, false) AS structural_closure,
       c.witness_class, c.observed_at
FROM island.unit u
JOIN (SELECT DISTINCT ON (o.unit_id, o.span) o.*
        FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
        ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c ON c.unit_id = u.id
WHERE u.kind = 'car';
COMMENT ON VIEW public.v_car_week IS 'Rental car group x 7-night pickup week: offered (free), on request, not offered (taken) or closed (blocked: whole-station stop sale, or a structural closure such as Top Loc online booking off 15 Dec - 5 Jan, which is not demand). Price in EUR as published.';

-- island.v_island_beds_week runs as its caller (security_invoker), so a view anon reads cannot select it; this
-- reader returns the one week the header needs, as its owner.
CREATE FUNCTION public.island_nye_villa_bedrooms()
RETURNS TABLE (bedrooms_booked bigint, bedrooms_conflict bigint, bedrooms_open bigint, as_of timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT b.bedrooms_booked::bigint, b.bedrooms_conflict::bigint, b.bedrooms_open::bigint,
         (SELECT max(cr.fetched_at) FROM island.calendar_read cr)
  FROM island.v_island_beds_week b
  WHERE b.week_start = DATE '2026-12-26'
$$;
COMMENT ON FUNCTION public.island_nye_villa_bedrooms() IS 'Public reader: villa bedrooms booked, conflicting and open for the week starting 2026-12-26 (island.v_island_beds_week), with the newest calendar read. Counts only; read by public.v_island_header.';
REVOKE ALL ON FUNCTION public.island_nye_villa_bedrooms() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.island_nye_villa_bedrooms() TO anon, authenticated, service_role;

CREATE VIEW public.v_island_header WITH (security_invoker = true) AS
WITH latest_booking_day AS (SELECT max(observed_on) AS d FROM island.booking_event),
stays AS (
  SELECT count(*) FILTER (WHERE change = 'booked') AS booked, count(*) FILTER (WHERE change = 'released') AS released,
         sum(value_usd) FILTER (WHERE change = 'booked') AS booked_value,
         count(*) FILTER (WHERE change = 'booked' AND value_usd IS NULL) AS booked_unvalued,
         max(landed_at) AS landed
  FROM island.booking_event, latest_booking_day WHERE observed_on = latest_booking_day.d
),
people AS (
  SELECT DISTINCT ON (subject_date) * FROM island.fact
  WHERE key = 'people_on_island' AND subject_key = 'total_extended_headline'
  ORDER BY subject_date, computed_at DESC
),
nye AS (
  SELECT * FROM public.island_nye_villa_bedrooms()
),
tonight AS (
  SELECT avg(c.fill) AS fill, count(*) AS venues, max(c.observed_at) AS as_of
  FROM (SELECT DISTINCT ON (o.unit_id, o.span) o.*
        FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
        ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c JOIN island.unit u ON u.id = c.unit_id
  WHERE u.kind = 'table_shift' AND c.fill IS NOT NULL
    AND lower(c.span) = (now() AT TIME ZONE 'America/St_Barthelemy')::date
),
cars AS (
  SELECT count(*) FILTER (WHERE c.state = 'free') AS offered, count(*) AS groups, max(c.observed_at) AS as_of
  FROM (SELECT DISTINCT ON (o.unit_id, o.span) o.*
        FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
        ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c JOIN island.unit u ON u.id = c.unit_id
  WHERE u.kind = 'car' AND (now() AT TIME ZONE 'America/St_Barthelemy')::date <= lower(c.span)
    AND lower(c.span) < (now() AT TIME ZONE 'America/St_Barthelemy')::date + 7
)
SELECT 'stays_booked_since_snapshot'::text AS key, s.booked::numeric AS value, NULL::numeric AS low, NULL::numeric AS high,
       'stays'::text AS unit, s.landed AS as_of, false AS is_estimate,
       'island.booking_event rows with change booked on the newest snapshot day (' || d.d || '); ' || s.released || ' released the same day'::text AS method,
       'agency and Airbnb calendars, daily snapshots'::text AS source
FROM stays s, latest_booking_day d WHERE d.d IS NOT NULL
UNION ALL
SELECT 'stays_booked_value', s.booked_value, NULL, NULL, 'usd', s.landed, true,
       'sum of value_usd over those stays (' || s.booked_unvalued || ' without a value); booked nights x median published agency rate; Airbnb quote x season fallback; EUR->USD 1.0880',
       'booking_value.py over agency rate tables'
FROM stays s, latest_booking_day d WHERE d.d IS NOT NULL
UNION ALL
SELECT 'people_on_island', p.value, p.low, p.high, p.unit, p.computed_at, p.is_estimate,
       p.method || ' (night of ' || p.subject_date || ')', p.sources
FROM people p
UNION ALL
SELECT 'nye_villa_fill',
       round(n.bedrooms_booked::numeric / nullif(n.bedrooms_booked + n.bedrooms_conflict + n.bedrooms_open, 0), 3),
       round(n.bedrooms_booked::numeric / nullif(n.bedrooms_booked + n.bedrooms_conflict + n.bedrooms_open, 0), 3),
       round((n.bedrooms_booked + n.bedrooms_conflict)::numeric / nullif(n.bedrooms_booked + n.bedrooms_conflict + n.bedrooms_open, 0), 3),
       'share of read villa bedrooms', n.as_of, true,
       'island.v_island_beds_week, week starting 2026-12-26: booked bedrooms over booked + conflicting + open; high counts conflicting calendars as booked',
       'agency and Airbnb calendars'
FROM nye n
UNION ALL
SELECT 'tonight_restaurant_fill', round(t.fill, 3), NULL, NULL, 'share of published slots', t.as_of, false,
       'mean covers_fill over ' || t.venues || ' venues with bookable inventory tonight (primary service)', 'SevenRooms availability'
FROM tonight t WHERE t.venues > 0
UNION ALL
SELECT 'rental_car_groups_offered_this_week', c.offered, NULL, NULL, 'car groups', c.as_of, false,
       c.offered || ' of ' || c.groups || ' renter car groups offered for a pickup in the next 7 days', 'renter booking engines'
FROM cars c WHERE c.groups > 0;
COMMENT ON VIEW public.v_island_header IS 'Island header facts, one row per key, each with as_of, method and source: stays booked on the newest snapshot day and their estimated value, people on island (night of 2026-12-31), NYE villa fill, tonight''s restaurant fill, rental car groups still offered this week.';

CREATE VIEW public.v_island_changes WITH (security_invoker = true) AS
SELECT (SELECT max(landed_at) FROM island.booking_event) AS booking_event_landed_at,
       (SELECT max(fetched_at) FROM island.calendar_read) AS calendar_read_fetched_at,
       (SELECT max(observed_at) FROM island.unit_observation) AS unit_observation_observed_at,
       (SELECT max(created_at) FROM public.concierge_pulse) AS pulse_created_at,
       (SELECT max(computed_at) FROM island.fact) AS fact_computed_at;
COMMENT ON VIEW public.v_island_changes IS 'One row: the newest timestamp of each island ledger the app reads. Poll it and refetch a view when its column moves.';

DO $$
DECLARE v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['v_island_booking_feed', 'v_venue_night', 'v_car_week', 'v_island_header', 'v_island_changes']
  LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', v);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated, service_role', v);
    -- created invoker so view_write_guard never sees an owner-run writable view; with writes revoked it now runs as
    -- its owner to read island.* (20261014214500 pattern)
    EXECUTE format('ALTER VIEW public.%I RESET (security_invoker)', v);
  END LOOP;
END
$$;

-- Every view column carries a comment: derived ones here, the rest inherited from the column of the same name.
DO $$
DECLARE
  r record;
  v_text text;
  derived jsonb := jsonb_build_object(
    'v_unit_current.witness_rank', 'Rank of witness_class (island.witness_rank).',
    'v_island_booking_feed.event_id', 'island.booking_event id.',
    'v_island_booking_feed.unit_id', 'Capacity unit key: an island villa_key or an Airbnb-only group key.',
    'v_island_booking_feed.rate_source', 'Rate source used for value_usd (agency table, airbnb quote x season).',
    'v_island_booking_feed.first_seen_by', 'Hosts whose calendars showed the flip.',
    'v_island_booking_feed.observed_at', 'Snapshot day the flip was first seen, as midnight St Barth time.',
    'v_venue_night.unit_id', 'island.unit id of the venue''s primary service.',
    'v_venue_night.venue', 'Venue name as published.',
    'v_venue_night.shift', 'Primary service read (DINNER, LUNCH ...).',
    'v_venue_night.date', 'Night.',
    'v_venue_night.status', 'taken | free | request_only | blocked | unknown.',
    'v_venue_night.covers_fill', 'Share of published slots taken that night, 0..1.',
    'v_venue_night.baseline_fill', 'Mean fill over the venue''s baseline window (March 2027, read the same day).',
    'v_venue_night.request_only', 'True when every slot is request-only: full here is policy, not demand.',
    'v_venue_night.platform', 'Booking platform read.',
    'v_car_week.unit_id', 'island.unit id of the renter car group.',
    'v_car_week.renter', 'Renter code (turbe, toploc).',
    'v_car_week.group_code', 'Car group or model code as published.',
    'v_car_week.category', 'Car category as published.',
    'v_car_week.pickup', 'Pickup date.',
    'v_car_week.dropoff', 'Drop-off date.',
    'v_car_week.station_stop_sale', 'True when the whole renter was closed for the window.',
    'v_car_week.structural_closure', 'True when the renter closes online booking for the dates by policy (not demand).',
    'v_island_header.key', 'Header key: stays_booked_since_snapshot, stays_booked_value, people_on_island, nye_villa_fill, tonight_restaurant_fill, rental_car_groups_offered_this_week.',
    'v_island_header.value', 'Value (mid when bounded).',
    'v_island_header.low', 'Low bound, when bounded.',
    'v_island_header.high', 'High bound, when bounded.',
    'v_island_header.unit', 'Unit of value.',
    'v_island_header.as_of', 'Newest input timestamp behind the value.',
    'v_island_header.is_estimate', 'True when modelled rather than counted.',
    'v_island_header.method', 'How the value was computed.',
    'v_island_header.source', 'Inputs behind it.',
    'v_island_changes.booking_event_landed_at', 'Newest island.booking_event landing.',
    'v_island_changes.calendar_read_fetched_at', 'Newest island.calendar_read fetch.',
    'v_island_changes.unit_observation_observed_at', 'Newest island.unit_observation reading.',
    'v_island_changes.pulse_created_at', 'Newest public.concierge_pulse row.',
    'v_island_changes.fact_computed_at', 'Newest island.fact computation.');
BEGIN
  FOR r IN
    SELECT n.nspname AS sch, c.relname AS view_name, a.attname AS col
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    WHERE c.relkind = 'v' AND ((n.nspname = 'island' AND c.relname = 'v_unit_current')
       OR (n.nspname = 'public' AND c.relname IN ('v_island_booking_feed', 'v_venue_night', 'v_car_week', 'v_island_header', 'v_island_changes')))
  LOOP
    v_text := derived ->> (r.view_name || '.' || r.col);
    IF v_text IS NULL THEN
      SELECT col_description(t.oid, a.attnum) INTO v_text
      FROM pg_class t JOIN pg_namespace tn ON tn.oid = t.relnamespace
      JOIN pg_attribute a ON a.attrelid = t.oid AND a.attname = r.col
      WHERE tn.nspname = 'island' AND t.relname IN ('unit_observation', 'unit', 'booking_event', 'fact')
        AND col_description(t.oid, a.attnum) IS NOT NULL
      ORDER BY array_position(ARRAY['unit_observation', 'unit', 'booking_event', 'fact'], t.relname::text)
      LIMIT 1;
    END IF;
    IF v_text IS NULL THEN
      RAISE EXCEPTION 'view column %.%.% has no comment', r.sch, r.view_name, r.col;
    END IF;
    EXECUTE format('COMMENT ON COLUMN %I.%I.%I IS %L', r.sch, r.view_name, r.col, v_text);
  END LOOP;
END
$$;

COMMIT;

NOTIFY pgrst, 'reload schema';
