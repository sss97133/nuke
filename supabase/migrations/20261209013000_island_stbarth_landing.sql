-- island: St Barthélemy villa-rental, housing-stock and sales records, landed per source row as published.
--
-- Grain and keys
--   island.document          one row per input file (path + sha1); the witness every landed row points at
--   island.host              one row per agency / publisher host (seeded here): calendar_quality rule, mirror_of edge,
--                            end_semantics rule, link to public.organizations / civic.legal_entity by SIREN
--   public.properties        EXTENDED: + listing_host (FK island.host) + listing_key; UNIQUE (listing_host, listing_key).
--                            A listing is one properties row (grain "one source listing" already). The 1,211 villa rows
--                            already there are claimed (listing_host/listing_key set once), never duplicated or rewritten.
--   island.villa             one row per villa entity (villas.csv), keyed by villa_key
--   island.identity_method   rule rows: how a listing->villa match was made, its confidence, whether views count it
--   island.listing_villa     edge listing -> villa, supersedable; a bad match never touches listing or calendar rows
--   island.calendar_kind     rule rows: normalised calendar kind -> week effect; island.calendar_kind_alias: raw -> kind
--   island.calendar_read     one row per (listing, fetched_at): the calendar was read (open, spans, stale, unmaintained)
--   island.calendar_span     one row per published unavailable range of one read: [start_on, end_exclusive), kind
--   island.rate_period       one row per published rate period of a listing read
--   island.parcel            one row per cadastral parcel (Collectivité cadastre layer, Dec 2023), MultiPolygon 4326
--   island.building          one row per BD TOPO building
--   island.house             one row per parcel with a non-light building >= 40 m2 (houses_by_parcel.csv); not every
--                            one is a house: island.v_house carries use_hint from hotel points, BD TOPO usage, permits
--   island.dvf_row           one row per DVF line (geo-DVF CSV 2021+, DGFiP txt 2014-2020)
--   island.sale_owner_link   DVF sale x current DGFiP legal-person owner of the sold parcels
--   island.hotel             one row per hotel (hotels.csv) with capacity
--   island.org_edge          organisation edges with evidence: operator -> hotel, sponsor -> club
--   island.private_note      the owner's private business notes (existing relationships, prospects); owner RLS
-- Judgments are views: island.v_listing, island.v_calendar_latest, island.v_listing_week, island.v_villa_week,
--   island.v_island_beds_week, island.v_agency_share, island.v_house, island.v_host_day_agreement.
-- Reinforced booking loop (empty until a human sends inquiries): island.inquiry, island.inquiry_outcome,
--   island.booking, folded by island.v_source_reliability and island.v_contact_yield.
-- Writers (service_role only, SECURITY DEFINER, idempotent): public.island_land_* (see each COMMENT).
-- Also: civic.v_open_notices is rebuilt to fold notices by buyer_ref (one row per consultation) with a deadline flag.
-- Existing tables touched: public.properties gains two nullable columns, a CHECK, a partial unique index (1,278 rows)
-- and a foreign key to island.host; no rows change here. Nothing in schema island is exposed through PostgREST, and
-- nothing is granted to anon or authenticated: several sources reserve their rights or refuse AI crawlers.
-- The file runs as one transaction.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

CREATE SCHEMA island;
COMMENT ON SCHEMA island IS
  'St Barthélemy villa-rental, housing-stock and property-sales records (agency listings and calendars, cadastre, BD TOPO, DVF, hotels, organisation edges) landed per source row as published. Not exposed through PostgREST; written only by public.island_land_* (service_role). Several sources reserve their rights or refuse AI crawlers: nothing here is public.';
REVOKE ALL ON SCHEMA island FROM PUBLIC;
REVOKE ALL ON SCHEMA island FROM anon, authenticated;
GRANT USAGE ON SCHEMA island TO service_role;

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.document (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  path        text NOT NULL CHECK (path ~ '^[A-Za-z0-9_./-]+$' AND path !~ '\.\.'),
  sha1        text NOT NULL CHECK (sha1 ~ '^[0-9a-f]{40}$'),
  byte_size   bigint NOT NULL CHECK (byte_size >= 0),
  file_mtime  timestamptz,
  origin_url  text CHECK (origin_url IS NULL OR origin_url ~ '^https?://'),
  title       text,
  landed_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT document_path_sha1_key UNIQUE (path, sha1)
);
COMMENT ON TABLE island.document IS 'An input file island rows cite as witness: its path inside the private download folder, the sha1 of its bytes when landed and its mtime. A changed file is a new row. The files themselves stay private (never committed).';
COMMENT ON COLUMN island.document.id IS 'Surrogate key cited by every island row (document_id).';
COMMENT ON COLUMN island.document.path IS 'Path relative to the download folder, e.g. availability/barnes_listings.csv.';
COMMENT ON COLUMN island.document.sha1 IS 'SHA-1 (hex) of the file bytes as landed.';
COMMENT ON COLUMN island.document.byte_size IS 'File size in bytes.';
COMMENT ON COLUMN island.document.file_mtime IS 'File modification time (when the file was written by its parser).';
COMMENT ON COLUMN island.document.origin_url IS 'Public URL the file was downloaded from, when it is one download (DVF, cadastre layer).';
COMMENT ON COLUMN island.document.title IS 'Short description of the file.';
COMMENT ON COLUMN island.document.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.host (
  code              text PRIMARY KEY CHECK (code ~ '^[a-z][a-z0-9-]*$'),
  name              text NOT NULL,
  calendar_quality  text NOT NULL CHECK (calendar_quality IN ('live', 'stale', 'rates_only', 'none', 'mirror_of')),
  mirror_of         text REFERENCES island.host(code),
  end_semantics     text NOT NULL DEFAULT 'exclusive' CHECK (end_semantics IN ('exclusive', 'inclusive')),
  calendar_note     text,
  domain            text CHECK (domain IS NULL OR domain ~ '^[a-z0-9.-]+\.[a-z]{2,}$'),
  siren             text CHECK (siren IS NULL OR siren ~ '^[0-9]{9}$'),
  registry_name     text,
  organization_id   uuid REFERENCES public.organizations(id) ON DELETE SET NULL,
  legal_entity_id   uuid REFERENCES civic.legal_entity(id) ON DELETE SET NULL,
  linked_at         timestamptz,
  CONSTRAINT host_mirror_edge CHECK ((calendar_quality = 'mirror_of') = (mirror_of IS NOT NULL)),
  CONSTRAINT host_not_own_mirror CHECK (mirror_of IS DISTINCT FROM code)
);
COMMENT ON TABLE island.host IS 'One row per agency or publisher host whose St Barth listings, calendars or sales are landed. code is the stem of its input files. calendar_quality is the rule the availability views apply: only live hosts count; a mirror_of host resells its upstream''s calendar and is counted as that upstream (one source, not two). Rows are reference data seeded by migration; the loader only fills the link columns.';
COMMENT ON COLUMN island.host.code IS 'Stable host code = input file stem (barnes, myvilla, villasofdistinction ...).';
COMMENT ON COLUMN island.host.name IS 'Human name of the host.';
COMMENT ON COLUMN island.host.calendar_quality IS 'Rule: live = calendar read and maintained; stale = calendar read but not maintained (empty or last edited long ago); rates_only = rate sheet published, no bookings; none = no calendar published; mirror_of = resells mirror_of''s calendar.';
COMMENT ON COLUMN island.host.mirror_of IS 'Upstream host whose calendar this host republishes (edge); set exactly when calendar_quality = mirror_of.';
COMMENT ON COLUMN island.host.end_semantics IS 'Rule: how a published range end converts to island.calendar_span.end_exclusive. exclusive = end is the checkout / first free day; inclusive = end is the last unavailable night (end_exclusive = end + 1).';
COMMENT ON COLUMN island.host.calendar_note IS 'Why the calendar_quality and end_semantics rules hold for this host (from the agent''s listing-file notes and parser).';
COMMENT ON COLUMN island.host.domain IS 'Web domain of the host''s listing pages (filled by the loader from the listing URLs).';
COMMENT ON COLUMN island.host.siren IS 'SIREN of the agency''s legal entity from the agency registry (Sirene), when matched by website domain.';
COMMENT ON COLUMN island.host.registry_name IS 'Agency name as written in the agency registry row the SIREN came from.';
COMMENT ON COLUMN island.host.organization_id IS 'Link to public.organizations when exactly one organization''s website is on this domain.';
COMMENT ON COLUMN island.host.legal_entity_id IS 'Link to civic.legal_entity when that table already holds the SIREN.';
COMMENT ON COLUMN island.host.linked_at IS 'When the link columns were last set by island_link_hosts.';

INSERT INTO island.host (code, name, calendar_quality, mirror_of, end_semantics, calendar_note) VALUES
  ('sibarth', 'Sibarth', 'live', NULL, 'exclusive', 'Booked ranges and rate periods per villa (sibarth_availability.csv).'),
  ('wimco', 'WIMCO', 'live', NULL, 'inclusive', 'One row per booked day (wimco_booked_days.csv); the loader folds consecutive days into ranges whose end is the last booked day.'),
  ('edenrock', 'Eden Rock Villa Rental', 'live', NULL, 'exclusive', 'Unavailable ranges per villa (edenrock_unavailable.csv), no kind published.'),
  ('lebarth', 'Le Barth Villas', 'live', NULL, 'exclusive', 'Blackout ranges per villa.'),
  ('elan', 'Elan Villa Rental', 'live', NULL, 'exclusive', 'Booked, locked and option ranges.'),
  ('barnes', 'Barnes St Barth', 'live', NULL, 'exclusive', 'Booked ranges passed through from the site''s calendar JSON. end is mostly the checkout day (710 of 1,217 ranges match another agency exactly) but back-to-back bookings start the day after the previous end in 443 cases, so some ends are the last night: treated as exclusive, off by one night on some ranges.'),
  ('bookingfwi', 'Booking FWI', 'live', NULL, 'exclusive', 'Disabled dates folded into ranges (end = last booked night + 1). Its fetched_at was written in local time (AST, UTC-4); the loader lands it with that zone.'),
  ('bucketlistvilla', 'Bucket List Villa', 'live', NULL, 'exclusive', 'One villa is listed once per bedroom configuration; any configuration booked means this host says booked. end = last occupied night + 1; start is one day late on 338 of 467 ranges matched with another agency (the check-in day is not marked).'),
  ('corcoran', 'Corcoran St Barth', 'live', NULL, 'exclusive', 'Unavailable ranges.'),
  ('hamaka', 'Hamaka', 'live', NULL, 'exclusive', 'SBH Calendar bookings (approved / blocked).'),
  ('icietla', 'Ici et Là Villas', 'live', NULL, 'exclusive', 'Booked and option ranges.'),
  ('lecollectionist', 'Le Collectionist', 'live', NULL, 'exclusive', 'Contract periods (display availabilities).'),
  ('luxestbarts', 'Luxe St Barts', 'live', NULL, 'exclusive', 'Reservit ICS feeds; ranges past the rate sheet are closed_beyond_rate_sheet (not a booking).'),
  ('marlavillas', 'Marla Villas', 'live', NULL, 'exclusive', 'Occupied and unconfirmed days folded into ranges; calendar_from / calendar_to bound the read.'),
  ('myvilla', 'My Villa in St Barth', 'live', NULL, 'exclusive', 'Unavailable and seasonal-closure ranges.'),
  ('premier', 'Premier Properties St Barth', 'live', NULL, 'exclusive', 'SBH Calendar bookings and options.'),
  ('stbarthdreamvilla', 'St Barth Dream Villa', 'live', NULL, 'exclusive', 'Runs of reserved nights, end = last reserved cell + 1; only 32 of 99 ranges match another agency exactly (the checkout cell is sometimes marked reserved). open_all_15_months marks a read with no reservation.'),
  ('stbarthvillarentals', 'St Barth Villa Rentals', 'live', NULL, 'exclusive', 'checkIn / checkOut bookings.'),
  ('uniquevillastbarth', 'Unique Villas St Barth', 'live', NULL, 'exclusive', 'Confirmed, on-hold and blocked ranges from sbhCalendar, internal and wordpress feeds.'),
  ('villasofdistinction', 'Villas of Distinction', 'mirror_of', 'myvilla', 'exclusive', 'Reseller: supplier is My Villa in St Barth; its calendar is that supplier''s (one source, not two).'),
  ('elliman', 'Elliman St Barth', 'mirror_of', 'lebarth', 'exclusive', 'Rentals partner Le Barth Villas; its availability is a placeholder (all available 2026-2032), not a calendar.'),
  ('stbarth', 'StBarth.com', 'mirror_of', 'wimco', 'exclusive', 'Rentals are WIMCO''s inventory and calendar.'),
  ('missimmo', 'Miss Immo', 'stale', NULL, 'exclusive', 'Calendars stop before today (missimmo_calendar_stale.csv: last entry per villa).'),
  ('idealstbarth', 'Ideal St Barth', 'stale', NULL, 'exclusive', '75 empty calendars, 47 of them last edited before 2026: treated as unmaintained.'),
  ('terredestbarth', 'Terre de St Barth', 'stale', NULL, 'exclusive', '159 of 160 calendars are empty (calendar_empty_unmaintained).'),
  ('sbhrealty', 'SBH Realty', 'rates_only', NULL, 'exclusive', 'Rate sheet only; no bookings published.'),
  ('luxuryhomes-stbarth', 'Luxury Homes St Barth', 'rates_only', NULL, 'exclusive', 'Rate sheet only; no calendar rows.'),
  ('realstbarth', 'Real St Barth', 'rates_only', NULL, 'exclusive', 'Rate sheet only; no calendar rows.'),
  ('remax', 'RE/MAX St Barth', 'rates_only', NULL, 'exclusive', 'Rate sheet only; no calendar rows.'),
  ('bluewindow', 'Blue Window St Barth', 'none', NULL, 'exclusive', 'No calendar published.'),
  ('luxurylivingstbarts', 'Luxury Living St Barts', 'none', NULL, 'exclusive', 'No calendar published.'),
  ('sunbeachhouse', 'Sun Beach House', 'none', NULL, 'exclusive', 'No calendar rows.'),
  ('bordjel', 'Bordjel', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('coldwellbanker', 'Coldwell Banker St Barth', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('elanimmo', 'Elan Immobilier', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('sbre', 'St Barth Real Estate', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('sibarthrealestate', 'Sibarth Real Estate', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('sothebys', 'St Barth Sotheby''s International Realty', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('stbarthimmo', 'St Barth Immo', 'none', NULL, 'exclusive', 'Sales listings only.'),
  ('stbarthinvest', 'St Barth Invest', 'none', NULL, 'exclusive', 'Sales listings only.');

-- ---------------------------------------------------------------------------------------------------------
-- public.properties: a listing is a properties row. Reason (stated in the PR): its grain is already one source
-- listing, the 1,211 villa rows there are the listings of five of these hosts, and the calendar tables that already
-- key to it (villa_calendar_crawls, villa_availability_observations) need the same id. Two nullable columns and a
-- partial unique index give it the (host, slug-or-url) key it lacked.
ALTER TABLE public.properties
  ADD COLUMN listing_host text REFERENCES island.host(code),
  ADD COLUMN listing_key text,
  ADD CONSTRAINT properties_listing_key_pair CHECK ((listing_host IS NULL) = (listing_key IS NULL) AND (listing_key IS NULL OR listing_key <> ''));
CREATE UNIQUE INDEX properties_listing_host_key ON public.properties (listing_host, listing_key) WHERE listing_host IS NOT NULL;
COMMENT ON COLUMN public.properties.listing_host IS 'island.host code of the agency that publishes this listing; with listing_key the listing''s key. Null for rows not landed or claimed by island_land_listings (yachts). Set once, never rewritten.';
COMMENT ON COLUMN public.properties.listing_key IS 'The listing''s key inside its host: the listing URL as published, or the host''s slug when the listing has no URL. Unique per listing_host.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.villa (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  villa_key          text NOT NULL UNIQUE CHECK (villa_key ~ '^sbh-[a-z0-9-]+$'),
  canonical_name     text NOT NULL,
  area               text,
  bedrooms           smallint CHECK (bedrooms IS NULL OR bedrooms BETWEEN 0 AND 60),
  bedrooms_source    text,
  lat                numeric(10,7) CHECK (lat IS NULL OR lat BETWEEN 17.8 AND 18.0),
  lon                numeric(10,7) CHECK (lon IS NULL OR lon BETWEEN -63.0 AND -62.7),
  point_precision    text,
  point_source       text,
  parcel             text,
  parcel_raw         text,
  parcel_confidence  text,
  parcel_flags       text,
  owner_siren        text,
  owner_company      text,
  identity_flag      text,
  legacy_property_id uuid REFERENCES public.properties(id) ON DELETE SET NULL,
  build_detail       jsonb NOT NULL DEFAULT '{}'::jsonb,
  document_id        uuid NOT NULL REFERENCES island.document(id),
  landed_at          timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE island.villa IS 'A villa entity as built by the agents from the agency listings (villas/villas.csv, 602 rows on 2026-12-08). Listings point at it through island.listing_villa. Bedrooms here are the only bedroom count the availability views use.';
COMMENT ON COLUMN island.villa.id IS 'Surrogate key.';
COMMENT ON COLUMN island.villa.villa_key IS 'Stable villa key: sbh-<area>-<name>.';
COMMENT ON COLUMN island.villa.canonical_name IS 'Villa name chosen across agencies.';
COMMENT ON COLUMN island.villa.area IS 'Lieu-dit (area) slug.';
COMMENT ON COLUMN island.villa.bedrooms IS 'Bedroom count of the villa entity (null when unknown).';
COMMENT ON COLUMN island.villa.bedrooms_source IS 'Where the bedroom count came from (listed, derived_capacity/2 ...).';
COMMENT ON COLUMN island.villa.lat IS 'Latitude (WGS84) of the villa point.';
COMMENT ON COLUMN island.villa.lon IS 'Longitude (WGS84) of the villa point.';
COMMENT ON COLUMN island.villa.point_precision IS 'Precision of the point as judged by the builder (approx, precise ...).';
COMMENT ON COLUMN island.villa.point_source IS 'Agency whose map point was used.';
COMMENT ON COLUMN island.villa.parcel IS 'Parcel key (island.parcel_norm) the point falls in, when one was chosen.';
COMMENT ON COLUMN island.villa.parcel_raw IS 'Parcel as written in the input (e.g. "AH 1026").';
COMMENT ON COLUMN island.villa.parcel_confidence IS 'How the parcel was chosen (single_point, disagree ...).';
COMMENT ON COLUMN island.villa.parcel_flags IS 'Parcel caveats as written (e.g. agency points disagree).';
COMMENT ON COLUMN island.villa.owner_siren IS 'SIREN of the legal-person owner of the parcel (DGFiP parcelles des personnes morales), when there is one.';
COMMENT ON COLUMN island.villa.owner_company IS 'Name of that legal-person owner.';
COMMENT ON COLUMN island.villa.identity_flag IS 'Builder''s identity caveat (e.g. unresolvable_elan).';
COMMENT ON COLUMN island.villa.legacy_property_id IS 'public.properties row the earlier concierge build used as the villa''s canonical id (metadata.canonical_villa_id), when there is one.';
COMMENT ON COLUMN island.villa.build_detail IS 'The rest of the builder''s row (agencies, n_agencies, rate range, permits, sibarth org id). Agency counts here are circular (the entity is built from those listings); island.v_agency_share recomputes from edges.';
COMMENT ON COLUMN island.villa.document_id IS 'Witness: the villas.csv file.';
COMMENT ON COLUMN island.villa.landed_at IS 'When the row was first written.';
COMMENT ON COLUMN island.villa.updated_at IS 'When the row was last changed by the writer.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.identity_method (
  method      text PRIMARY KEY CHECK (method ~ '^[a-z][a-z0-9_]*$'),
  confidence  text NOT NULL CHECK (confidence IN ('high', 'medium', 'low', 'none')),
  counts      boolean NOT NULL,
  meaning     text NOT NULL
);
COMMENT ON TABLE island.identity_method IS 'Rule rows: how a listing -> villa match was made, its confidence, and whether the availability and share views count an edge made this way. The agents'' raw match_method / match_how strings are mapped to these by the loader and kept on the edge as method_raw.';
COMMENT ON COLUMN island.identity_method.method IS 'Normalised match method.';
COMMENT ON COLUMN island.identity_method.confidence IS 'high | medium | low | none.';
COMMENT ON COLUMN island.identity_method.counts IS 'Whether island views use edges made this way.';
COMMENT ON COLUMN island.identity_method.meaning IS 'What the method checked.';
INSERT INTO island.identity_method (method, confidence, counts, meaning) VALUES
  ('villa_entity_build', 'high', true, 'The villa entity was built from this listing (villa_listings.csv carries the property id).'),
  ('url_join', 'high', true, 'The listing URL equals a listing the villa entity was built from.'),
  ('name_area', 'high', true, 'Villa name and area agree (aliases, name variants and compound areas included).'),
  ('name_area_bedrooms', 'high', true, 'Villa name, area and bedroom count agree.'),
  ('name_near', 'medium', true, 'Villa name agrees and the points are close (adjacent area or within 1.5 km).'),
  ('name_adjacent_area_bedrooms', 'medium', true, 'Villa name and bedrooms agree, area adjacent.'),
  ('name_bedrooms', 'medium', true, 'Villa name and bedrooms agree; area missing or different.'),
  ('name_only_unique', 'low', true, 'Villa name is unique on the island; area blank or not checked.'),
  ('name_in_title', 'low', true, 'Villa name found in the listing title, area agrees.'),
  ('name_area_mismatch', 'low', false, 'Name agrees but area disagrees: landed, not counted.'),
  ('ambiguous', 'none', false, 'Several villas fit (ambiguous name/area, unresolved title substring): landed, not counted.'),
  ('unstated', 'low', false, 'The agent set a villa key without stating a method: landed, not counted.'),
  ('unmatched', 'none', false, 'Tombstone: the listing no longer matches a villa (supersedes an earlier edge).');

CREATE TABLE island.listing_villa (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  property_id    uuid NOT NULL REFERENCES public.properties(id) ON DELETE RESTRICT,
  villa_id       uuid REFERENCES island.villa(id) ON DELETE RESTRICT,
  method         text NOT NULL REFERENCES island.identity_method(method),
  method_raw     text,
  confidence     text NOT NULL CHECK (confidence IN ('high', 'medium', 'low', 'none')),
  asserted_by    text NOT NULL,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  superseded_by  uuid REFERENCES island.listing_villa(id) DEFERRABLE INITIALLY DEFERRED,
  superseded_at  timestamptz,
  CONSTRAINT listing_villa_supersede_pair CHECK ((superseded_by IS NULL) = (superseded_at IS NULL)),
  CONSTRAINT listing_villa_tombstone CHECK ((villa_id IS NULL) = (method = 'unmatched'))
);
CREATE UNIQUE INDEX listing_villa_current_key ON island.listing_villa (property_id) WHERE superseded_by IS NULL;
CREATE INDEX listing_villa_villa_idx ON island.listing_villa (villa_id) WHERE superseded_by IS NULL;
COMMENT ON TABLE island.listing_villa IS 'Edge: this listing (public.properties row) is this villa, by method. At most one current edge per listing; a changed match inserts a new edge and stamps superseded_by on the old one, a lost match inserts an unmatched tombstone. Nothing references this table, so a bad match never changes a listing, calendar or rate row. Many listings may point at one villa (Bucket List lists a villa once per bedroom configuration).';
COMMENT ON COLUMN island.listing_villa.id IS 'Surrogate key.';
COMMENT ON COLUMN island.listing_villa.property_id IS 'The listing.';
COMMENT ON COLUMN island.listing_villa.villa_id IS 'The villa; null only on an unmatched tombstone.';
COMMENT ON COLUMN island.listing_villa.method IS 'Normalised match method (island.identity_method).';
COMMENT ON COLUMN island.listing_villa.method_raw IS 'The agent''s match_method / match_how string as written.';
COMMENT ON COLUMN island.listing_villa.confidence IS 'Confidence of the method when the edge was written (copied from island.identity_method).';
COMMENT ON COLUMN island.listing_villa.asserted_by IS 'Who made the match: the input file whose villa_key column asserted it.';
COMMENT ON COLUMN island.listing_villa.document_id IS 'Witness: that input file.';
COMMENT ON COLUMN island.listing_villa.landed_at IS 'When the edge was written.';
COMMENT ON COLUMN island.listing_villa.superseded_by IS 'The edge that replaced this one; null while current.';
COMMENT ON COLUMN island.listing_villa.superseded_at IS 'When it was replaced.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.calendar_kind (
  kind      text PRIMARY KEY CHECK (kind ~ '^[a-z][a-z_]*$'),
  class     text NOT NULL CHECK (class IN ('booked', 'held', 'closed', 'unclear')),
  meaning   text NOT NULL
);
COMMENT ON TABLE island.calendar_kind IS 'Rule rows: normalised calendar kinds and their class. booked, held and closed make a week not open in island.v_listing_week; unclear makes it unknown (neither open nor booked).';
COMMENT ON COLUMN island.calendar_kind.kind IS 'Normalised kind.';
COMMENT ON COLUMN island.calendar_kind.class IS 'booked = a stay is booked or the host says unavailable; held = option / hold; closed = owner or seasonal block, not sold; unclear = the dates are closed for a reason that says nothing about bookings.';
COMMENT ON COLUMN island.calendar_kind.meaning IS 'What the kind says.';
INSERT INTO island.calendar_kind (kind, class, meaning) VALUES
  ('booked', 'booked', 'Booking confirmed.'),
  ('contract', 'booked', 'Under contract (Le Collectionist).'),
  ('locked', 'booked', 'Booked and locked (Elan).'),
  ('reserved', 'booked', 'Reserved nights (calendar-reserved).'),
  ('unavailable', 'booked', 'Unavailable, reason not published (booking, owner stay or block).'),
  ('blackout', 'booked', 'Blackout dates, reason not published (Le Barth).'),
  ('busy', 'booked', 'Busy in an ICS feed.'),
  ('option', 'held', 'Option or hold.'),
  ('blocked', 'closed', 'Blocked by owner or agency, not a booking.'),
  ('seasonal_closure', 'closed', 'Villa closed for the season.'),
  ('closed_not_on_sale', 'closed', 'Dates not on sale.'),
  ('closed_beyond_rate_sheet', 'unclear', 'Closed because the rate sheet ends; says nothing about bookings.');

CREATE TABLE island.calendar_kind_alias (
  kind_raw  text PRIMARY KEY,
  kind      text NOT NULL REFERENCES island.calendar_kind(kind)
);
COMMENT ON TABLE island.calendar_kind_alias IS 'Rule rows: each raw kind string a host publishes -> its normalised kind. island_land_calendar refuses a raw kind with no row here.';
COMMENT ON COLUMN island.calendar_kind_alias.kind_raw IS 'Kind as published in the calendar file (wimco_booked_day and edenrock_unavailable name files that publish no kind).';
COMMENT ON COLUMN island.calendar_kind_alias.kind IS 'Normalised kind.';
INSERT INTO island.calendar_kind_alias (kind_raw, kind) VALUES
  ('booked', 'booked'), ('booked (datesDisabled)', 'booked'), ('Booking confirmed (approved)', 'booked'),
  ('confirmed/sbhCalendar', 'booked'), ('confirmed/internal', 'booked'), ('confirmed/wordpress', 'booked'),
  ('wimco_booked_day', 'booked'), ('contract', 'contract'), ('booked/locked', 'locked'), ('calendar-reserved', 'reserved'),
  ('unavailable', 'unavailable'), ('edenrock_unavailable', 'unavailable'), ('blackout', 'blackout'), ('Busy', 'busy'),
  ('option', 'option'), ('Option held on SBH Calendar', 'option'), ('on_hold/sbhCalendar', 'option'), ('on_hold/internal', 'option'),
  ('Booking confirmed (blocked)', 'blocked'), ('blocked/internal', 'blocked'), ('blocked/sbhCalendar', 'blocked'),
  ('blocked/wordpress', 'blocked'), ('completely_blocked', 'blocked'), ('seasonal_closure', 'seasonal_closure'),
  ('Busy/closed_not_on_sale', 'closed_not_on_sale'), ('Busy/closed_beyond_rate_sheet', 'closed_beyond_rate_sheet');

CREATE TABLE island.calendar_read (
  property_id    uuid NOT NULL REFERENCES public.properties(id) ON DELETE RESTRICT,
  fetched_at     timestamptz NOT NULL,
  status         text NOT NULL CHECK (status IN ('spans', 'open', 'empty_unmaintained', 'stale', 'blocked_all')),
  status_raw     text,
  n_spans        integer NOT NULL CHECK (n_spans >= 0),
  horizon_start  date,
  horizon_end    date,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (property_id, fetched_at),
  CONSTRAINT calendar_read_spans CHECK ((status <> 'spans' OR n_spans > 0) AND (status <> 'open' OR n_spans = 0)),
  CONSTRAINT calendar_read_horizon CHECK (horizon_start IS NULL OR horizon_end IS NULL OR horizon_end > horizon_start)
);
COMMENT ON TABLE island.calendar_read IS 'The listing''s calendar was read at fetched_at. A read with no unavailable range is an open calendar (status open), not a missing one; a listing with no read is unknown, never open. stale / empty_unmaintained mark reads of calendars the host no longer maintains.';
COMMENT ON COLUMN island.calendar_read.property_id IS 'The listing.';
COMMENT ON COLUMN island.calendar_read.fetched_at IS 'When the calendar was fetched (UTC).';
COMMENT ON COLUMN island.calendar_read.status IS 'spans = unavailable ranges were published (island.calendar_span), nothing else flagged; open = read, nothing unavailable; empty_unmaintained = read, empty, and the host does not maintain it; stale = read, calendar ends before the fetch; blocked_all = the host flags the whole calendar blocked (My Villa isCompletelyBlocked), no dates published.';
COMMENT ON COLUMN island.calendar_read.status_raw IS 'The open-calendar marker as published in the file (open, open_all_15_months, calendar_empty_unmaintained, open_stale, completely_blocked, or empty).';
COMMENT ON COLUMN island.calendar_read.n_spans IS 'Number of island.calendar_span rows of this read.';
COMMENT ON COLUMN island.calendar_read.horizon_start IS 'First date the read covers, when the host states it (Marla calendar_from).';
COMMENT ON COLUMN island.calendar_read.horizon_end IS 'First date after the read''s coverage (exclusive), when the host states it (Marla calendar_to + 1).';
COMMENT ON COLUMN island.calendar_read.document_id IS 'Witness: the calendar file.';
COMMENT ON COLUMN island.calendar_read.landed_at IS 'When the row was written.';

CREATE TABLE island.calendar_span (
  id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  property_id    uuid NOT NULL,
  fetched_at     timestamptz NOT NULL,
  start_on       date NOT NULL,
  end_exclusive  date NOT NULL,
  end_raw        date NOT NULL,
  kind           text NOT NULL REFERENCES island.calendar_kind(kind),
  kind_raw       text NOT NULL,
  label          text,
  detail         jsonb,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (property_id, fetched_at) REFERENCES island.calendar_read(property_id, fetched_at),
  CONSTRAINT calendar_span_range CHECK (end_exclusive > start_on),
  CONSTRAINT calendar_span_key UNIQUE (property_id, fetched_at, start_on, end_exclusive, kind_raw)
);
COMMENT ON TABLE island.calendar_span IS 'One unavailable range published by a listing''s calendar in one read: [start_on, end_exclusive). Kinds are kept (booked, option, contract, locked, closed_beyond_rate_sheet ...); only the latest read of a listing is current (island.v_calendar_latest).';
COMMENT ON COLUMN island.calendar_span.id IS 'Surrogate key.';
COMMENT ON COLUMN island.calendar_span.property_id IS 'The listing.';
COMMENT ON COLUMN island.calendar_span.fetched_at IS 'The read this range belongs to.';
COMMENT ON COLUMN island.calendar_span.start_on IS 'First unavailable night.';
COMMENT ON COLUMN island.calendar_span.end_exclusive IS 'First night after the range (checkout day), from end_raw by the host''s end_semantics rule.';
COMMENT ON COLUMN island.calendar_span.end_raw IS 'Range end as published (for WIMCO: the last booked day of a run of booked days).';
COMMENT ON COLUMN island.calendar_span.kind IS 'Normalised kind (island.calendar_kind).';
COMMENT ON COLUMN island.calendar_span.kind_raw IS 'Kind as published.';
COMMENT ON COLUMN island.calendar_span.label IS 'Label published with the range, when any.';
COMMENT ON COLUMN island.calendar_span.detail IS 'Other published fields of the range (WIMCO departure_okay days).';
COMMENT ON COLUMN island.calendar_span.document_id IS 'Witness: the calendar file.';
COMMENT ON COLUMN island.calendar_span.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.rate_period (
  property_id  uuid NOT NULL REFERENCES public.properties(id) ON DELETE RESTRICT,
  source       text NOT NULL CHECK (source IN ('listing_rate_json', 'sibarth_rate_row')),
  fetched_at   timestamptz NOT NULL,
  ordinal      integer NOT NULL CHECK (ordinal >= 1),
  label        text,
  start_on     date,
  end_on       date,
  amount       numeric(14,2) NOT NULL CHECK (amount >= 0),
  currency     text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  per          text CHECK (per IN ('night', 'week', 'month', 'stay')),
  bedrooms     smallint CHECK (bedrooms IS NULL OR bedrooms BETWEEN 0 AND 60),
  min_nights   smallint CHECK (min_nights IS NULL OR min_nights >= 0),
  detail       jsonb,
  document_id  uuid NOT NULL REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (property_id, source, fetched_at, ordinal)
);
COMMENT ON TABLE island.rate_period IS 'A rate a listing published in one read: amount per unit for a labelled period (season, holiday week) and, on Bucket List or Barnes, per bedroom configuration. Amounts in different currencies or units are never added.';
COMMENT ON COLUMN island.rate_period.property_id IS 'The listing.';
COMMENT ON COLUMN island.rate_period.source IS 'listing_rate_json = the rate_periods JSON of the listings file; sibarth_rate_row = a kind=rate row of sibarth_availability.csv.';
COMMENT ON COLUMN island.rate_period.fetched_at IS 'When the listing (or calendar) was fetched (UTC).';
COMMENT ON COLUMN island.rate_period.ordinal IS '1-based position of the rate in the published list.';
COMMENT ON COLUMN island.rate_period.label IS 'Period label as published.';
COMMENT ON COLUMN island.rate_period.start_on IS 'Period start as published.';
COMMENT ON COLUMN island.rate_period.end_on IS 'Period end as published (inclusive or exclusive as the host prints it; not normalised).';
COMMENT ON COLUMN island.rate_period.amount IS 'Amount as published.';
COMMENT ON COLUMN island.rate_period.currency IS 'ISO currency.';
COMMENT ON COLUMN island.rate_period.per IS 'Unit of the amount: night, week, month or stay; null when the host does not say.';
COMMENT ON COLUMN island.rate_period.bedrooms IS 'Bedroom configuration the rate is for, when the host prices per configuration.';
COMMENT ON COLUMN island.rate_period.min_nights IS 'Minimum stay published with the rate.';
COMMENT ON COLUMN island.rate_period.detail IS 'Other published fields (dates_text, raw, year_inferred ...).';
COMMENT ON COLUMN island.rate_period.document_id IS 'Witness: the listings or calendar file.';
COMMENT ON COLUMN island.rate_period.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
-- Parcel keys: one normaliser for every spelling (AB2, AH 1026, AE0810, 97123000AL0462, 97701000AH1026).
CREATE FUNCTION island.parcel_norm(p text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN s ~ '^97(123|701)[0-9]{3}[0-9A-Z]{2}[0-9]{4}$'
      THEN ltrim(substr(s, 9, 2), '0') || (substr(s, 11, 4)::int)::text
    WHEN s ~ '^[A-Z]{1,2}[0-9]{1,4}$'
      THEN substring(s FROM '^[A-Z]+') || (substring(s FROM '[0-9]+$')::int)::text
  END
  FROM (SELECT upper(regexp_replace(coalesce(p, ''), '\s', '', 'g')) AS s) x
$$;
COMMENT ON FUNCTION island.parcel_norm(text) IS 'Parcel key = section + number without leading zeros (AH1026) from any published spelling: "AH 1026", "AE0810", "AB2", or a 14-character idu under the pre-2007 INSEE code 97123 (DVF, DGFiP) or the current 97701 (cadastre); both codes name the same section and number. Null when the input is not a parcel id.';

CREATE TABLE island.parcel (
  parcel       text PRIMARY KEY CHECK (parcel ~ '^[A-Z]{1,2}[1-9][0-9]*$'),
  idu          text NOT NULL UNIQUE CHECK (idu ~ '^97701000[0-9A-Z]{2}[0-9]{4}$'),
  section      text NOT NULL CHECK (section ~ '^[A-Z]{1,2}$'),
  numero       integer NOT NULL CHECK (numero > 0),
  parcel_raw   text NOT NULL,
  geom         public.geometry(MultiPolygon, 4326) NOT NULL,
  layer        text NOT NULL,
  document_id  uuid NOT NULL REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT parcel_key_parts CHECK (parcel = section || numero::text)
);
CREATE INDEX parcel_geom_gist ON island.parcel USING gist (geom);
COMMENT ON TABLE island.parcel IS 'A cadastral parcel of the Collectivité''s cadastre layer (cadastreDec2023 in its carte d''urbanisme, 8,153 parcels), with its polygon.';
COMMENT ON COLUMN island.parcel.parcel IS 'Parcel key (island.parcel_norm): section + number.';
COMMENT ON COLUMN island.parcel.idu IS 'National parcel id under INSEE 97701: 97701 + 000 + section (2) + number (4).';
COMMENT ON COLUMN island.parcel.section IS 'Cadastral section.';
COMMENT ON COLUMN island.parcel.numero IS 'Parcel number in the section.';
COMMENT ON COLUMN island.parcel.parcel_raw IS 'Parcel id as published in the layer (parcelle property).';
COMMENT ON COLUMN island.parcel.geom IS 'Parcel polygon, WGS84 (CRS84 in the layer).';
COMMENT ON COLUMN island.parcel.layer IS 'Layer name the polygon came from.';
COMMENT ON COLUMN island.parcel.document_id IS 'Witness: the cadastre layer file.';
COMMENT ON COLUMN island.parcel.landed_at IS 'When the row was written.';

CREATE TABLE island.building (
  building_id   text PRIMARY KEY CHECK (building_id ~ '^BATIMENT[0-9]+$'),
  lon           numeric(10,7) NOT NULL,
  lat           numeric(10,7) NOT NULL,
  footprint_m2  integer CHECK (footprint_m2 IS NULL OR footprint_m2 >= 0),
  height_m      numeric(6,1),
  usage         text,
  nature        text,
  light         boolean,
  parcel        text,
  parcel_raw    text,
  document_id   uuid NOT NULL REFERENCES island.document(id),
  landed_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX building_parcel_idx ON island.building (parcel);
COMMENT ON TABLE island.building IS 'A building of IGN BD TOPO (houses/buildings.csv, 8,573 buildings) with its footprint and the parcel its centroid falls in. usage is BD TOPO''s; most St Barth buildings are Indifférencié.';
COMMENT ON COLUMN island.building.building_id IS 'BD TOPO building id.';
COMMENT ON COLUMN island.building.lon IS 'Centroid longitude (WGS84).';
COMMENT ON COLUMN island.building.lat IS 'Centroid latitude (WGS84).';
COMMENT ON COLUMN island.building.footprint_m2 IS 'Footprint area in m2.';
COMMENT ON COLUMN island.building.height_m IS 'Height in metres.';
COMMENT ON COLUMN island.building.usage IS 'BD TOPO usage (Résidentiel, Commercial et services, Indifférencié ...).';
COMMENT ON COLUMN island.building.nature IS 'BD TOPO nature.';
COMMENT ON COLUMN island.building.light IS 'BD TOPO light construction flag.';
COMMENT ON COLUMN island.building.parcel IS 'Parcel key (island.parcel_norm) of the parcel holding the centroid; null for the few outside any parcel.';
COMMENT ON COLUMN island.building.parcel_raw IS 'Parcel as written in the input.';
COMMENT ON COLUMN island.building.document_id IS 'Witness: the buildings file.';
COMMENT ON COLUMN island.building.landed_at IS 'When the row was written.';

CREATE TABLE island.house (
  parcel               text PRIMARY KEY,
  parcel_raw           text NOT NULL,
  parcel_m2            integer,
  n_buildings          integer NOT NULL CHECK (n_buildings >= 0),
  main_building_m2     integer,
  total_built_m2       integer,
  max_height_m         numeric(6,1),
  lon                  numeric(10,7),
  lat                  numeric(10,7),
  ban_addresses        text,
  n_permits            integer,
  latest_permit_on     date,
  agency_villas        text,
  company_owner        text,
  permit_destinations  text[] NOT NULL DEFAULT '{}',
  permit_erp           boolean NOT NULL DEFAULT false,
  document_id          uuid NOT NULL REFERENCES island.document(id),
  landed_at            timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE island.house IS 'A parcel holding at least one non-light building of 40 m2 or more (houses/houses_by_parcel.csv, 3,892 parcels): a house candidate. Hotels, shops and offices are in here; island.v_house gives use_hint.';
COMMENT ON COLUMN island.house.parcel IS 'Parcel key (island.parcel_norm).';
COMMENT ON COLUMN island.house.parcel_raw IS 'Parcel as written in the input.';
COMMENT ON COLUMN island.house.parcel_m2 IS 'Parcel area in m2 as computed by the builder.';
COMMENT ON COLUMN island.house.n_buildings IS 'Buildings on the parcel.';
COMMENT ON COLUMN island.house.main_building_m2 IS 'Footprint of the largest building (m2).';
COMMENT ON COLUMN island.house.total_built_m2 IS 'Sum of footprints (m2).';
COMMENT ON COLUMN island.house.max_height_m IS 'Tallest building height (m).';
COMMENT ON COLUMN island.house.lon IS 'Main building centroid longitude.';
COMMENT ON COLUMN island.house.lat IS 'Main building centroid latitude.';
COMMENT ON COLUMN island.house.ban_addresses IS 'BAN addresses on the parcel as joined by the builder.';
COMMENT ON COLUMN island.house.n_permits IS 'Building permits on the parcel (e-permis archive).';
COMMENT ON COLUMN island.house.latest_permit_on IS 'Date of the latest permit decision on the parcel.';
COMMENT ON COLUMN island.house.agency_villas IS 'Agency villas whose point falls on the parcel, as joined by the builder.';
COMMENT ON COLUMN island.house.company_owner IS 'Legal-person owner (DGFiP parcelles des personnes morales) as joined by the builder.';
COMMENT ON COLUMN island.house.permit_destinations IS 'Normalised destinations named by permits on the parcel (habitation, commerce, restauration, bureaux, hebergement_hotelier, autre), from the permits'' destination field.';
COMMENT ON COLUMN island.house.permit_erp IS 'A permit on the parcel is flagged ERP (establishment open to the public).';
COMMENT ON COLUMN island.house.document_id IS 'Witness: the houses_by_parcel file.';
COMMENT ON COLUMN island.house.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.dvf_row (
  row_key              text PRIMARY KEY,
  source               text NOT NULL CHECK (source IN ('geo_dvf_csv', 'dgfip_txt')),
  file_year            smallint NOT NULL CHECK (file_year BETWEEN 2010 AND 2100),
  id_mutation          text,
  date_mutation        date NOT NULL,
  numero_disposition   text,
  nature_mutation      text NOT NULL,
  valeur_fonciere      numeric(16,2),
  id_parcelle_raw      text,
  parcel               text,
  type_local           text,
  surface_reelle_bati  integer,
  nombre_pieces        integer,
  nature_culture       text,
  surface_terrain      integer,
  nombre_lots          integer,
  lon                  numeric(10,7),
  lat                  numeric(10,7),
  raw                  jsonb NOT NULL,
  document_id          uuid NOT NULL REFERENCES island.document(id),
  landed_at            timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX dvf_row_parcel_idx ON island.dvf_row (parcel);
CREATE INDEX dvf_row_mutation_idx ON island.dvf_row (source, id_mutation);
COMMENT ON TABLE island.dvf_row IS 'One line of DVF (Demandes de valeurs foncières) for St Barthélemy, filed under Guadeloupe commune 97123: geo-DVF CSV (2021+) or DGFiP pipe-delimited text (2014-2020, department 971 commune 123 or department 977). A mutation spans several lines (one per parcel x local); valeur_fonciere repeats on each line of a mutation and must not be summed across them.';
COMMENT ON COLUMN island.dvf_row.row_key IS 'source:sha1(line):occurrence (occurrence counts identical lines in one file).';
COMMENT ON COLUMN island.dvf_row.source IS 'geo_dvf_csv or dgfip_txt.';
COMMENT ON COLUMN island.dvf_row.file_year IS 'Year of the file the line came from.';
COMMENT ON COLUMN island.dvf_row.id_mutation IS 'Mutation id (geo-DVF); for DGFiP text, date + disposition number + value, which groups the lines of one mutation.';
COMMENT ON COLUMN island.dvf_row.date_mutation IS 'Date of the mutation.';
COMMENT ON COLUMN island.dvf_row.numero_disposition IS 'Disposition number.';
COMMENT ON COLUMN island.dvf_row.nature_mutation IS 'Vente, Échange, Adjudication ...';
COMMENT ON COLUMN island.dvf_row.valeur_fonciere IS 'Price of the whole mutation in euros (repeated on each of its lines).';
COMMENT ON COLUMN island.dvf_row.id_parcelle_raw IS 'Parcel id as published (97123000AL0462, or section + plan for DGFiP text).';
COMMENT ON COLUMN island.dvf_row.parcel IS 'Parcel key (island.parcel_norm).';
COMMENT ON COLUMN island.dvf_row.type_local IS 'Maison, Appartement, Dépendance, Local industriel ...';
COMMENT ON COLUMN island.dvf_row.surface_reelle_bati IS 'Built surface in m2.';
COMMENT ON COLUMN island.dvf_row.nombre_pieces IS 'Main rooms.';
COMMENT ON COLUMN island.dvf_row.nature_culture IS 'Land use (sols, terrains à bâtir ...).';
COMMENT ON COLUMN island.dvf_row.surface_terrain IS 'Land area in m2.';
COMMENT ON COLUMN island.dvf_row.nombre_lots IS 'Number of co-ownership lots.';
COMMENT ON COLUMN island.dvf_row.lon IS 'Parcel centroid longitude (geo-DVF).';
COMMENT ON COLUMN island.dvf_row.lat IS 'Parcel centroid latitude (geo-DVF).';
COMMENT ON COLUMN island.dvf_row.raw IS 'The whole line as published (header -> value).';
COMMENT ON COLUMN island.dvf_row.document_id IS 'Witness: the DVF file.';
COMMENT ON COLUMN island.dvf_row.landed_at IS 'When the row was written.';

CREATE TABLE island.sale_owner_link (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_on             date NOT NULL,
  nature              text,
  value_eur           numeric(16,2),
  parcels             text[] NOT NULL,
  parcels_raw         text NOT NULL,
  owner_id_raw        text NOT NULL,
  owner_siren         text CHECK (owner_siren IS NULL OR owner_siren ~ '^[0-9]{9}$'),
  owner_name          text,
  legal_form          text,
  owner_created_on    date,
  owner_naf           text,
  owner_created_within_6m_before_sale boolean,
  note                text,
  document_id         uuid NOT NULL REFERENCES island.document(id),
  landed_at           timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sale_owner_link_key UNIQUE (sale_on, parcels_raw, owner_id_raw, value_eur)
);
COMMENT ON TABLE island.sale_owner_link IS 'A DVF sale joined to the current (2026) legal-person owner of its parcels in DGFiP''s parcelles des personnes morales (census/buyers_dvf_x_owner.csv). The owner is the buyer only if no later sale of the parcel exists; this is a join, not a deed.';
COMMENT ON COLUMN island.sale_owner_link.id IS 'Surrogate key.';
COMMENT ON COLUMN island.sale_owner_link.sale_on IS 'DVF mutation date.';
COMMENT ON COLUMN island.sale_owner_link.nature IS 'DVF nature of the mutation.';
COMMENT ON COLUMN island.sale_owner_link.value_eur IS 'DVF value of the mutation in euros.';
COMMENT ON COLUMN island.sale_owner_link.parcels IS 'Parcel keys (island.parcel_norm) of the mutation.';
COMMENT ON COLUMN island.sale_owner_link.parcels_raw IS 'Parcels as written in the input.';
COMMENT ON COLUMN island.sale_owner_link.owner_id_raw IS 'Owner identifier as published by DGFiP (a SIREN, or a U-prefixed DGFiP id when the owner has none).';
COMMENT ON COLUMN island.sale_owner_link.owner_siren IS 'The owner''s SIREN when owner_id_raw is one.';
COMMENT ON COLUMN island.sale_owner_link.owner_name IS 'Owner name (legal person) as published.';
COMMENT ON COLUMN island.sale_owner_link.legal_form IS 'Legal form (SC, SAS, SARL ...).';
COMMENT ON COLUMN island.sale_owner_link.owner_created_on IS 'Creation date of the owner company (Sirene).';
COMMENT ON COLUMN island.sale_owner_link.owner_naf IS 'NAF code of the owner company.';
COMMENT ON COLUMN island.sale_owner_link.owner_created_within_6m_before_sale IS 'The owner company was created within 6 months before the sale.';
COMMENT ON COLUMN island.sale_owner_link.note IS 'Builder''s note.';
COMMENT ON COLUMN island.sale_owner_link.document_id IS 'Witness: the join file.';
COMMENT ON COLUMN island.sale_owner_link.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE island.hotel (
  hotel_key            text PRIMARY KEY CHECK (hotel_key ~ '^[a-z0-9-]+$'),
  name                 text NOT NULL,
  operator_brand       text,
  siren                text CHECK (siren IS NULL OR siren ~ '^[0-9]{9}$'),
  lieu_dit             text,
  lat                  numeric(10,7),
  lon                  numeric(10,7),
  stars                smallint CHECK (stars IS NULL OR stars BETWEEN 0 AND 5),
  classified           boolean NOT NULL,
  rooms                integer CHECK (rooms IS NULL OR rooms >= 0),
  capacity_persons     integer CHECK (capacity_persons IS NULL OR capacity_persons >= 0),
  villas_or_suites     text,
  source_of_capacity   text,
  booking_engine       text,
  notes                text,
  legal_entity_id      uuid REFERENCES civic.legal_entity(id) ON DELETE SET NULL,
  document_id          uuid NOT NULL REFERENCES island.document(id),
  landed_at            timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE island.hotel IS 'A hotel on the island (availability/hotels.csv), with its Atout France classification and capacity. Capacity is supply, never occupancy.';
COMMENT ON COLUMN island.hotel.hotel_key IS 'Slug of the hotel name.';
COMMENT ON COLUMN island.hotel.name IS 'Hotel name.';
COMMENT ON COLUMN island.hotel.operator_brand IS 'Operator or brand as written.';
COMMENT ON COLUMN island.hotel.siren IS 'SIREN of the operating company.';
COMMENT ON COLUMN island.hotel.lieu_dit IS 'Lieu-dit.';
COMMENT ON COLUMN island.hotel.lat IS 'Latitude (WGS84).';
COMMENT ON COLUMN island.hotel.lon IS 'Longitude (WGS84).';
COMMENT ON COLUMN island.hotel.stars IS 'Atout France stars.';
COMMENT ON COLUMN island.hotel.classified IS 'In the Atout France classified-accommodation export.';
COMMENT ON COLUMN island.hotel.rooms IS 'Rooms (Atout France or the hotel site, see source_of_capacity).';
COMMENT ON COLUMN island.hotel.capacity_persons IS 'Capacity in persons.';
COMMENT ON COLUMN island.hotel.villas_or_suites IS 'Villas or suites as described by the hotel.';
COMMENT ON COLUMN island.hotel.source_of_capacity IS 'Where rooms and capacity were read.';
COMMENT ON COLUMN island.hotel.booking_engine IS 'Booking engine seen on the site and whether availability is readable.';
COMMENT ON COLUMN island.hotel.notes IS 'Agent notes (SIREN alternatives, point source, counts).';
COMMENT ON COLUMN island.hotel.legal_entity_id IS 'Link to civic.legal_entity when that table already holds the SIREN.';
COMMENT ON COLUMN island.hotel.document_id IS 'Witness: the hotels file.';
COMMENT ON COLUMN island.hotel.landed_at IS 'When the row was written.';

CREATE TABLE island.org_edge (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  relation         text NOT NULL CHECK (relation IN ('operates_hotel', 'sponsors_club')),
  from_name        text NOT NULL,
  from_siren       text CHECK (from_siren IS NULL OR from_siren ~ '^[0-9]{9}$'),
  to_name          text NOT NULL,
  to_siren         text CHECK (to_siren IS NULL OR to_siren ~ '^[0-9]{9}$'),
  to_hotel_key     text REFERENCES island.hotel(hotel_key),
  kind             text NOT NULL DEFAULT '',
  evidence_url     text CHECK (evidence_url IS NULL OR evidence_url ~ '^https?://'),
  evidence_date    date,
  evidence_quote   text,
  confidence       text,
  detail           jsonb,
  document_id      uuid NOT NULL REFERENCES island.document(id),
  landed_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT org_edge_key UNIQUE (relation, from_name, to_name, kind)
);
COMMENT ON TABLE island.org_edge IS 'Organisation edge with its evidence: an operator runs a hotel; a sponsor backs a club. Nodes are SIRENs when published (civic.legal_entity holds an entity only once a public record cites it), else the name as written. public.organization_relationships was not used: both its ends must be public.organizations rows, and these clubs, hotels and sponsors are not.';
COMMENT ON COLUMN island.org_edge.id IS 'Surrogate key.';
COMMENT ON COLUMN island.org_edge.relation IS 'operates_hotel | sponsors_club.';
COMMENT ON COLUMN island.org_edge.from_name IS 'Operator or sponsor name as written.';
COMMENT ON COLUMN island.org_edge.from_siren IS 'Operator or sponsor SIREN when published.';
COMMENT ON COLUMN island.org_edge.to_name IS 'Hotel or club name as written.';
COMMENT ON COLUMN island.org_edge.to_siren IS 'Club SIREN (RNA / Sirene) when published.';
COMMENT ON COLUMN island.org_edge.to_hotel_key IS 'island.hotel row for operates_hotel edges.';
COMMENT ON COLUMN island.org_edge.kind IS 'Sponsorship kind as written (jersey, title, partner ...); '''' when none.';
COMMENT ON COLUMN island.org_edge.evidence_url IS 'Page that shows the relation.';
COMMENT ON COLUMN island.org_edge.evidence_date IS 'Date of that page or event.';
COMMENT ON COLUMN island.org_edge.evidence_quote IS 'Quote from the page.';
COMMENT ON COLUMN island.org_edge.confidence IS 'How the relation was seen, as written (named_by_club, seen_on_jersey_photo ...).';
COMMENT ON COLUMN island.org_edge.detail IS 'Other columns of the input row.';
COMMENT ON COLUMN island.org_edge.document_id IS 'Witness: the input file.';
COMMENT ON COLUMN island.org_edge.landed_at IS 'When the row was written.';

CREATE TABLE island.private_note (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id  uuid NOT NULL DEFAULT public.owner_delegation_owner_id(),
  kind           text NOT NULL CHECK (kind IN ('existing_relationship', 'prospect')),
  subject        text NOT NULL CHECK (subject <> ''),
  siren          text CHECK (siren IS NULL OR siren ~ '^[0-9]{9}$'),
  body           jsonb NOT NULL,
  recorded_on    date,
  document_id    uuid NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT private_note_key UNIQUE (owner_user_id, kind, subject)
);
COMMENT ON TABLE island.private_note IS 'The owner''s private business notes about island organisations: relationships he holds and prospects. Owner-only: RLS lets a signed-in session read only its own rows, and the schema is not exposed or granted to anon or authenticated.';
COMMENT ON COLUMN island.private_note.id IS 'Surrogate key.';
COMMENT ON COLUMN island.private_note.owner_user_id IS 'Whose note this is (auth user id).';
COMMENT ON COLUMN island.private_note.kind IS 'existing_relationship | prospect.';
COMMENT ON COLUMN island.private_note.subject IS 'The organisation or prospect the note is about, as written.';
COMMENT ON COLUMN island.private_note.siren IS 'Its SIREN when written.';
COMMENT ON COLUMN island.private_note.body IS 'The input row, column -> value.';
COMMENT ON COLUMN island.private_note.recorded_on IS 'Date the note was recorded.';
COMMENT ON COLUMN island.private_note.document_id IS 'Witness: the input file.';
COMMENT ON COLUMN island.private_note.landed_at IS 'When the row was written.';

-- RLS on everywhere; the only policy lets an owner read his own private notes.
ALTER TABLE island.document            ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.host                ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.villa               ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.identity_method     ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.listing_villa       ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.calendar_kind       ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.calendar_kind_alias ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.calendar_read       ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.calendar_span       ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.rate_period         ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.parcel              ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.building            ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.house               ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.dvf_row             ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.sale_owner_link     ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.hotel               ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.org_edge            ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.private_note        ENABLE ROW LEVEL SECURITY;
CREATE POLICY private_note_owner_read ON island.private_note
  FOR SELECT TO authenticated USING (owner_user_id = (SELECT auth.uid()));
COMMENT ON POLICY private_note_owner_read ON island.private_note IS 'A signed-in session reads only its own notes. No grant reaches authenticated today, so this is the ceiling, not an opening.';

-- ---------------------------------------------------------------------------------------------------------
-- Writers. Each takes an array of row objects, upserts on the table key and returns counts. Each names itself in
-- app.writer so write receipts on public.properties carry it.

CREATE FUNCTION public.island_land_document(p jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN
    RAISE EXCEPTION 'island_land_document: expects a JSON object' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.document (path, sha1, byte_size, file_mtime, origin_url, title)
  VALUES (p->>'path', lower(p->>'sha1'), (p->>'byte_size')::bigint, (p->>'file_mtime')::timestamptz,
          nullif(p->>'origin_url', ''), p->>'title')
  ON CONFLICT ON CONSTRAINT document_path_sha1_key DO UPDATE
    SET title = coalesce(EXCLUDED.title, island.document.title),
        origin_url = coalesce(EXCLUDED.origin_url, island.document.origin_url)
  RETURNING id INTO v_id;
  RETURN v_id;
END
$$;
COMMENT ON FUNCTION public.island_land_document(jsonb) IS 'Sanctioned writer for island.document. p = {path, sha1, byte_size, file_mtime?, origin_url?, title?}. Idempotent on (path, sha1); returns the document id. service_role only.';

CREATE FUNCTION public.island_link_hosts(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  r jsonb;
  v_org uuid;
  n int := 0;
  n_org int := 0;
  n_le int := 0;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_link_hosts: expects an array' USING ERRCODE = '22023';
  END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    IF NOT EXISTS (SELECT 1 FROM island.host WHERE code = r->>'code') THEN
      RAISE EXCEPTION 'island_link_hosts: unknown host %', r->>'code' USING ERRCODE = '23503';
    END IF;
    SELECT CASE WHEN count(*) = 1 THEN min(o.id::text)::uuid END INTO v_org
    FROM public.organizations o
    WHERE nullif(r->>'domain', '') IS NOT NULL
      AND split_part(lower(regexp_replace(coalesce(o.website, ''), '^https?://(www\.)?', '')), '/', 1) = r->>'domain';
    UPDATE island.host h SET
      domain = nullif(r->>'domain', ''),
      siren = nullif(r->>'siren', ''),
      registry_name = nullif(r->>'registry_name', ''),
      organization_id = v_org,
      legal_entity_id = (SELECT le.id FROM civic.legal_entity le WHERE le.siren = nullif(r->>'siren', '')),
      linked_at = now()
    WHERE h.code = r->>'code'
      AND (h.domain, h.siren, h.registry_name, h.organization_id, h.legal_entity_id) IS DISTINCT FROM
          (nullif(r->>'domain', ''), nullif(r->>'siren', ''), nullif(r->>'registry_name', ''), v_org,
           (SELECT le.id FROM civic.legal_entity le WHERE le.siren = nullif(r->>'siren', '')));
    n := n + 1;
  END LOOP;
  SELECT count(organization_id), count(legal_entity_id) INTO n_org, n_le FROM island.host;
  RETURN jsonb_build_object('hosts', n, 'with_organization', n_org, 'with_legal_entity', n_le);
END
$$;
COMMENT ON FUNCTION public.island_link_hosts(jsonb) IS 'Sets the link columns of seeded island.host rows. p = [{code, domain, siren?, registry_name?}]. organization_id = the one public.organizations row whose website host equals domain (null when none or several); legal_entity_id = civic.legal_entity by SIREN. Refuses an unknown code. service_role only.';

CREATE FUNCTION public.island_land_villas(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_ins int;
  n_all int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_villas: expects an array' USING ERRCODE = '22023';
  END IF;
  WITH up AS (
    INSERT INTO island.villa AS v (villa_key, canonical_name, area, bedrooms, bedrooms_source, lat, lon, point_precision,
                                  point_source, parcel, parcel_raw, parcel_confidence, parcel_flags, owner_siren, owner_company,
                                  identity_flag, legacy_property_id, build_detail, document_id)
    SELECT r.villa_key, r.canonical_name, nullif(r.area, ''), r.bedrooms, nullif(r.bedrooms_source, ''), r.lat, r.lon,
           nullif(r.point_precision, ''), nullif(r.point_source, ''), island.parcel_norm(r.parcel_raw), nullif(r.parcel_raw, ''),
           nullif(r.parcel_confidence, ''), nullif(r.parcel_flags, ''), nullif(r.owner_siren, ''), nullif(r.owner_company, ''),
           nullif(r.identity_flag, ''),
           (SELECT pr.id FROM public.properties pr WHERE pr.id = r.legacy_property_id),
           coalesce(r.build_detail, '{}'::jsonb), r.document_id
    FROM jsonb_to_recordset(p) AS r(villa_key text, canonical_name text, area text, bedrooms smallint, bedrooms_source text,
                                    lat numeric, lon numeric, point_precision text, point_source text, parcel_raw text,
                                    parcel_confidence text, parcel_flags text, owner_siren text, owner_company text,
                                    identity_flag text, legacy_property_id uuid, build_detail jsonb, document_id uuid)
    ON CONFLICT (villa_key) DO UPDATE SET
      canonical_name = EXCLUDED.canonical_name, area = EXCLUDED.area, bedrooms = EXCLUDED.bedrooms,
      bedrooms_source = EXCLUDED.bedrooms_source, lat = EXCLUDED.lat, lon = EXCLUDED.lon,
      point_precision = EXCLUDED.point_precision, point_source = EXCLUDED.point_source, parcel = EXCLUDED.parcel,
      parcel_raw = EXCLUDED.parcel_raw, parcel_confidence = EXCLUDED.parcel_confidence, parcel_flags = EXCLUDED.parcel_flags,
      owner_siren = EXCLUDED.owner_siren, owner_company = EXCLUDED.owner_company, identity_flag = EXCLUDED.identity_flag,
      legacy_property_id = EXCLUDED.legacy_property_id, build_detail = EXCLUDED.build_detail,
      document_id = EXCLUDED.document_id, updated_at = now()
    WHERE (v.canonical_name, v.area, v.bedrooms, v.bedrooms_source, v.lat, v.lon, v.point_precision, v.point_source, v.parcel,
           v.parcel_raw, v.parcel_confidence, v.parcel_flags, v.owner_siren, v.owner_company, v.identity_flag,
           v.legacy_property_id, v.build_detail)
      IS DISTINCT FROM
          (EXCLUDED.canonical_name, EXCLUDED.area, EXCLUDED.bedrooms, EXCLUDED.bedrooms_source, EXCLUDED.lat, EXCLUDED.lon,
           EXCLUDED.point_precision, EXCLUDED.point_source, EXCLUDED.parcel, EXCLUDED.parcel_raw, EXCLUDED.parcel_confidence,
           EXCLUDED.parcel_flags, EXCLUDED.owner_siren, EXCLUDED.owner_company, EXCLUDED.identity_flag,
           EXCLUDED.legacy_property_id, EXCLUDED.build_detail)
    RETURNING (v.xmax = 0) AS inserted
  )
  SELECT count(*) FILTER (WHERE inserted), count(*) INTO n_ins, n_all FROM up;
  RETURN jsonb_build_object('villas_inserted', n_ins, 'villas_updated', n_all - n_ins);
END
$$;
COMMENT ON FUNCTION public.island_land_villas(jsonb) IS 'Sanctioned writer for island.villa. p = [{villa_key, canonical_name, area, bedrooms, bedrooms_source, lat, lon, point_precision, point_source, parcel_raw, parcel_confidence, parcel_flags, owner_siren, owner_company, identity_flag, legacy_property_id, build_detail, document_id}]. Idempotent on villa_key; unchanged rows are not rewritten. service_role only.';

CREATE FUNCTION public.island_land_listings(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  r jsonb;
  v_host text;
  v_key text;
  v_id uuid;
  v_cur_host text;
  v_cur_key text;
  v_via text;
  v_villa uuid;
  v_method text;
  v_conf text;
  v_edge island.listing_villa%ROWTYPE;
  v_new_edge uuid;
  v_doc uuid;
  n_new int := 0;
  n_upd int := 0;
  n_claim int := 0;
  n_same int := 0;
  n_edge int := 0;
  n_edge_super int := 0;
  n_edge_unresolved int := 0;
  n_rate int := 0;
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_listings: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_listings', true);
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    v_host := r->>'host';
    v_key := nullif(btrim(r->>'listing_key'), '');
    v_doc := (r->>'document_id')::uuid;
    IF v_key IS NULL OR v_doc IS NULL THEN
      RAISE EXCEPTION 'island_land_listings: listing_key and document_id are required (host %)', v_host USING ERRCODE = '23502';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM island.host WHERE code = v_host) THEN
      RAISE EXCEPTION 'island_land_listings: unknown host %', v_host USING ERRCODE = '23503';
    END IF;

    IF r ? 'claim_property_id' THEN
      -- An existing properties row (the concierge build) is this host's listing: key it once, change nothing else.
      v_id := (r->>'claim_property_id')::uuid;
      SELECT listing_host, listing_key INTO v_cur_host, v_cur_key FROM public.properties WHERE id = v_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'island_land_listings: claim of a missing property %', v_id USING ERRCODE = '23503';
      END IF;
      IF v_cur_host IS NULL THEN
        UPDATE public.properties SET listing_host = v_host, listing_key = v_key WHERE id = v_id;
        n_claim := n_claim + 1;
      ELSIF (v_cur_host, v_cur_key) IS DISTINCT FROM (v_host, v_key) THEN
        RAISE EXCEPTION 'island_land_listings: property % is already keyed as (%, %)', v_id, v_cur_host, v_cur_key USING ERRCODE = '23505';
      ELSE
        n_same := n_same + 1;
      END IF;
    ELSE
      SELECT id, discovered_via INTO v_id, v_via FROM public.properties WHERE listing_host = v_host AND listing_key = v_key;
      IF v_id IS NULL THEN
        INSERT INTO public.properties (name, property_type, listing_type, region, country, latitude, longitude, specs,
                                       sale_price, sale_price_currency, external_id, source_url, discovered_via, is_public,
                                       status, listing_host, listing_key, metadata)
        VALUES (coalesce(nullif(r->>'name', ''), v_key), 'island_listing',
                coalesce(nullif(r->>'listing_type', ''), 'rental'), nullif(r->>'area', ''), 'BL',
                (r->>'lat')::numeric, (r->>'lon')::numeric, coalesce(r->'specs', '{}'::jsonb),
                (r->>'sale_price')::numeric, coalesce(nullif(r->>'sale_currency', ''), 'USD'), nullif(r->>'external_id', ''),
                nullif(r->>'url', ''), 'island_landing', false, 'active', v_host, v_key,
                jsonb_build_object('island', coalesce(r->'island', '{}'::jsonb)))
        RETURNING id INTO v_id;
        n_new := n_new + 1;
      ELSIF v_via = 'island_landing' THEN
        UPDATE public.properties pr SET
          name = coalesce(nullif(r->>'name', ''), v_key),
          listing_type = coalesce(nullif(r->>'listing_type', ''), 'rental'), region = nullif(r->>'area', ''),
          latitude = (r->>'lat')::numeric, longitude = (r->>'lon')::numeric, specs = coalesce(r->'specs', '{}'::jsonb),
          sale_price = (r->>'sale_price')::numeric, sale_price_currency = coalesce(nullif(r->>'sale_currency', ''), 'USD'),
          external_id = nullif(r->>'external_id', ''), source_url = nullif(r->>'url', ''),
          metadata = jsonb_build_object('island', coalesce(r->'island', '{}'::jsonb))
        WHERE pr.id = v_id
          AND (pr.name, pr.listing_type, pr.region, pr.latitude, pr.longitude, pr.specs, pr.sale_price,
               pr.sale_price_currency, pr.external_id, pr.source_url, pr.metadata)
            IS DISTINCT FROM
              (coalesce(nullif(r->>'name', ''), v_key),
               coalesce(nullif(r->>'listing_type', ''), 'rental'), nullif(r->>'area', ''), (r->>'lat')::numeric,
               (r->>'lon')::numeric, coalesce(r->'specs', '{}'::jsonb), (r->>'sale_price')::numeric,
               coalesce(nullif(r->>'sale_currency', ''), 'USD'), nullif(r->>'external_id', ''), nullif(r->>'url', ''),
               jsonb_build_object('island', coalesce(r->'island', '{}'::jsonb)));
        GET DIAGNOSTICS n = ROW_COUNT;
        IF n > 0 THEN n_upd := n_upd + 1; ELSE n_same := n_same + 1; END IF;
      ELSE
        n_same := n_same + 1;  -- a claimed concierge row: its fields stay as the concierge build wrote them
      END IF;
    END IF;

    -- Identity edge (listing -> villa), supersedable.
    IF r ? 'identity' AND jsonb_typeof(r->'identity') = 'object' THEN
      v_method := r->'identity'->>'method';
      SELECT confidence INTO v_conf FROM island.identity_method WHERE method = v_method;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'island_land_listings: unknown identity method % (host %, key %)', v_method, v_host, v_key USING ERRCODE = '23503';
      END IF;
      v_villa := NULL;
      IF v_method <> 'unmatched' THEN
        SELECT id INTO v_villa FROM island.villa WHERE villa_key = r->'identity'->>'villa_key';
        IF v_villa IS NULL THEN
          n_edge_unresolved := n_edge_unresolved + 1;
          v_method := 'unmatched';
          v_conf := 'none';
        END IF;
      END IF;
      SELECT * INTO v_edge FROM island.listing_villa WHERE property_id = v_id AND superseded_by IS NULL;
      IF (FOUND AND (v_edge.villa_id IS DISTINCT FROM v_villa OR v_edge.method <> v_method))
         OR (NOT FOUND AND v_villa IS NOT NULL) THEN
        IF FOUND THEN
          UPDATE island.listing_villa SET superseded_by = gen_random_uuid(), superseded_at = now() WHERE id = v_edge.id
          RETURNING superseded_by INTO v_new_edge;
          n_edge_super := n_edge_super + 1;
        ELSE
          v_new_edge := gen_random_uuid();
        END IF;
        INSERT INTO island.listing_villa (id, property_id, villa_id, method, method_raw, confidence, asserted_by, document_id)
        VALUES (v_new_edge, v_id, v_villa, v_method, nullif(r->'identity'->>'method_raw', ''), v_conf,
                coalesce(r->'identity'->>'asserted_by', 'unknown'), v_doc);
        n_edge := n_edge + 1;
      END IF;
    END IF;

    -- Rates of this read.
    IF jsonb_typeof(r->'rates') = 'array' AND jsonb_array_length(r->'rates') > 0 THEN
      INSERT INTO island.rate_period AS rp (property_id, source, fetched_at, ordinal, label, start_on, end_on, amount, currency,
                                            per, bedrooms, min_nights, detail, document_id)
      SELECT v_id, x.source, x.fetched_at, x.ordinal, nullif(x.label, ''), x.start_on, x.end_on, x.amount, upper(x.currency),
             x.per, x.bedrooms, x.min_nights, x.detail, coalesce(x.document_id, v_doc)
      FROM jsonb_to_recordset(r->'rates') AS x(source text, fetched_at timestamptz, ordinal int, label text, start_on date,
                                              end_on date, amount numeric, currency text, per text, bedrooms smallint,
                                              min_nights smallint, detail jsonb, document_id uuid)
      ON CONFLICT (property_id, source, fetched_at, ordinal) DO UPDATE SET
        label = EXCLUDED.label, start_on = EXCLUDED.start_on, end_on = EXCLUDED.end_on, amount = EXCLUDED.amount,
        currency = EXCLUDED.currency, per = EXCLUDED.per, bedrooms = EXCLUDED.bedrooms, min_nights = EXCLUDED.min_nights,
        detail = EXCLUDED.detail, document_id = EXCLUDED.document_id
      WHERE (rp.label, rp.start_on, rp.end_on, rp.amount, rp.currency, rp.per, rp.bedrooms, rp.min_nights, rp.detail)
        IS DISTINCT FROM (EXCLUDED.label, EXCLUDED.start_on, EXCLUDED.end_on, EXCLUDED.amount, EXCLUDED.currency, EXCLUDED.per,
                          EXCLUDED.bedrooms, EXCLUDED.min_nights, EXCLUDED.detail);
      GET DIAGNOSTICS n = ROW_COUNT;
      n_rate := n_rate + n;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('listings_inserted', n_new, 'listings_updated', n_upd, 'listings_claimed', n_claim,
                            'listings_unchanged', n_same, 'edges_written', n_edge, 'edges_superseded', n_edge_super,
                            'edges_villa_unresolved', n_edge_unresolved, 'rates_written', n_rate);
END
$$;
COMMENT ON FUNCTION public.island_land_listings(jsonb) IS 'Sanctioned writer for island listings (public.properties rows keyed by listing_host + listing_key), their identity edge (island.listing_villa) and their rates (island.rate_period). p = [{host, listing_key, claim_property_id?, url, name, area, lat, lon, listing_type, specs (property_type_raw inside), sale_price, sale_currency, external_id, island (metadata), document_id, identity?: {villa_key, method, method_raw, asserted_by}, rates?: [{source, fetched_at, ordinal, label, start_on, end_on, amount, currency, per, bedrooms, min_nights, detail}]}]. claim_property_id keys an existing concierge row once and changes nothing else on it. New rows are is_public = false, discovered_via island_landing and property_type island_listing (the agency''s own type stays in specs.property_type_raw), so the concierge views over property_type = ''villa'' (v_villa_listing, v_villa, v_villa_canonical, villa_inventory) do not pick them up; reruns rewrite only changed rows. An identity change supersedes the current edge; an unknown villa_key lands as an unmatched tombstone only when an edge existed. service_role only.';

CREATE FUNCTION public.island_land_calendar(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  r jsonb;
  v_id uuid;
  v_sem text;
  v_fetched timestamptz;
  v_doc uuid;
  v_bad text;
  n_read int := 0;
  n_span int := 0;
  n_defect int := 0;
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_calendar: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_calendar', true);
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    SELECT h.end_semantics INTO v_sem FROM island.host h WHERE h.code = r->>'host';
    IF v_sem IS NULL THEN
      RAISE EXCEPTION 'island_land_calendar: unknown host %', r->>'host' USING ERRCODE = '23503';
    END IF;
    SELECT id INTO v_id FROM public.properties WHERE listing_host = r->>'host' AND listing_key = r->>'listing_key';
    IF v_id IS NULL THEN
      RAISE EXCEPTION 'island_land_calendar: no listing (%, %)', r->>'host', r->>'listing_key' USING ERRCODE = '23503';
    END IF;
    v_fetched := (r->>'fetched_at')::timestamptz;
    v_doc := (r->>'document_id')::uuid;
    SELECT x.kind_raw INTO v_bad
    FROM jsonb_to_recordset(coalesce(r->'spans', '[]'::jsonb)) AS x(kind_raw text)
    WHERE NOT EXISTS (SELECT 1 FROM island.calendar_kind_alias a WHERE a.kind_raw = x.kind_raw)
    LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'island_land_calendar: unmapped kind "%" (host %)', v_bad, r->>'host' USING ERRCODE = '23503';
    END IF;

    INSERT INTO island.calendar_read AS cr (property_id, fetched_at, status, status_raw, n_spans, horizon_start, horizon_end, document_id)
    VALUES (v_id, v_fetched, r->>'status', nullif(r->>'status_raw', ''), coalesce(jsonb_array_length(r->'spans'), 0),
            (r->>'horizon_start')::date, (r->>'horizon_end')::date, v_doc)
    ON CONFLICT (property_id, fetched_at) DO UPDATE SET
      status = EXCLUDED.status, status_raw = EXCLUDED.status_raw, n_spans = EXCLUDED.n_spans,
      horizon_start = EXCLUDED.horizon_start, horizon_end = EXCLUDED.horizon_end, document_id = EXCLUDED.document_id
    WHERE (cr.status, cr.status_raw, cr.n_spans, cr.horizon_start, cr.horizon_end, cr.document_id)
      IS DISTINCT FROM (EXCLUDED.status, EXCLUDED.status_raw, EXCLUDED.n_spans, EXCLUDED.horizon_start, EXCLUDED.horizon_end,
                        EXCLUDED.document_id);
    GET DIAGNOSTICS n = ROW_COUNT;
    n_read := n_read + n;

    WITH s AS (
      SELECT x.start_on, x.end_raw, x.kind_raw, x.label, x.detail,
             CASE v_sem WHEN 'inclusive' THEN x.end_raw + 1 ELSE x.end_raw END AS end_exclusive
      FROM jsonb_to_recordset(coalesce(r->'spans', '[]'::jsonb)) AS x(start_on date, end_raw date, kind_raw text, label text, detail jsonb)
    ), ins AS (
      INSERT INTO island.calendar_span (property_id, fetched_at, start_on, end_exclusive, end_raw, kind, kind_raw, label, detail, document_id)
      SELECT v_id, v_fetched, s.start_on, s.end_exclusive, s.end_raw, a.kind, s.kind_raw, nullif(s.label, ''), s.detail, v_doc
      FROM s JOIN island.calendar_kind_alias a ON a.kind_raw = s.kind_raw
      WHERE s.end_exclusive > s.start_on
      ON CONFLICT ON CONSTRAINT calendar_span_key DO NOTHING
      RETURNING 1
    )
    SELECT (SELECT count(*) FROM ins), (SELECT count(*) FROM s WHERE s.end_exclusive <= s.start_on) INTO n, v_bad;
    n_span := n_span + n;
    n_defect := n_defect + v_bad::int;
  END LOOP;
  RETURN jsonb_build_object('reads_written', n_read, 'spans_inserted', n_span, 'spans_empty_or_reversed_skipped', n_defect);
END
$$;
COMMENT ON FUNCTION public.island_land_calendar(jsonb) IS 'Sanctioned writer for island.calendar_read and island.calendar_span. p = [{host, listing_key, fetched_at, status, status_raw, horizon_start, horizon_end, document_id, spans: [{start_on, end_raw, kind_raw, label, detail}]}]. The listing must exist; every kind_raw must have an island.calendar_kind_alias row (refused otherwise); end_exclusive follows the host''s end_semantics; a range that is empty or reversed after that is skipped and counted. Idempotent on (listing, fetched_at) and the span key. service_role only.';

CREATE FUNCTION public.island_land_parcels(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_ins int;
  n_all int;
  v_bad text;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_parcels: expects an array' USING ERRCODE = '22023';
  END IF;
  SELECT x.parcel_raw INTO v_bad FROM jsonb_to_recordset(p) AS x(parcel_raw text) WHERE island.parcel_norm(x.parcel_raw) IS NULL LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'island_land_parcels: not a parcel id: %', v_bad USING ERRCODE = '22023';
  END IF;
  WITH src AS (
    SELECT island.parcel_norm(x.parcel_raw) AS parcel, x.parcel_raw, x.layer, x.document_id,
           public.ST_Multi(public.ST_SetSRID(public.ST_GeomFromGeoJSON(x.geometry), 4326)) AS geom
    FROM jsonb_to_recordset(p) AS x(parcel_raw text, layer text, document_id uuid, geometry jsonb)
  ), up AS (
    INSERT INTO island.parcel AS pa (parcel, idu, section, numero, parcel_raw, geom, layer, document_id)
    SELECT s.parcel, '97701000' || lpad(substring(s.parcel FROM '^[A-Z]+'), 2, '0') || lpad(substring(s.parcel FROM '[0-9]+$'), 4, '0'),
           substring(s.parcel FROM '^[A-Z]+'), substring(s.parcel FROM '[0-9]+$')::int, s.parcel_raw, s.geom, s.layer, s.document_id
    FROM src s
    ON CONFLICT (parcel) DO UPDATE SET geom = EXCLUDED.geom, parcel_raw = EXCLUDED.parcel_raw, layer = EXCLUDED.layer,
                                      document_id = EXCLUDED.document_id
    WHERE NOT public.ST_Equals(pa.geom, EXCLUDED.geom) OR pa.layer <> EXCLUDED.layer
    RETURNING (pa.xmax = 0) AS inserted
  )
  SELECT count(*) FILTER (WHERE inserted), count(*) INTO n_ins, n_all FROM up;
  RETURN jsonb_build_object('parcels_inserted', n_ins, 'parcels_updated', n_all - n_ins);
END
$$;
COMMENT ON FUNCTION public.island_land_parcels(jsonb) IS 'Sanctioned writer for island.parcel. p = [{parcel_raw, layer, geometry (GeoJSON Polygon or MultiPolygon, CRS84), document_id}]. Refuses a parcel id island.parcel_norm cannot read. Idempotent on the parcel key; an unchanged polygon is not rewritten. service_role only.';

CREATE FUNCTION public.island_land_buildings(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_buildings: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.building AS b (building_id, lon, lat, footprint_m2, height_m, usage, nature, light, parcel, parcel_raw, document_id)
  SELECT x.building_id, x.lon, x.lat, x.footprint_m2, x.height_m, nullif(x.usage, ''), nullif(x.nature, ''), x.light,
         island.parcel_norm(x.parcel_raw), nullif(x.parcel_raw, ''), x.document_id
  FROM jsonb_to_recordset(p) AS x(building_id text, lon numeric, lat numeric, footprint_m2 int, height_m numeric, usage text,
                                  nature text, light boolean, parcel_raw text, document_id uuid)
  ON CONFLICT (building_id) DO UPDATE SET lon = EXCLUDED.lon, lat = EXCLUDED.lat, footprint_m2 = EXCLUDED.footprint_m2,
    height_m = EXCLUDED.height_m, usage = EXCLUDED.usage, nature = EXCLUDED.nature, light = EXCLUDED.light,
    parcel = EXCLUDED.parcel, parcel_raw = EXCLUDED.parcel_raw, document_id = EXCLUDED.document_id
  WHERE (b.lon, b.lat, b.footprint_m2, b.height_m, b.usage, b.nature, b.light, b.parcel)
    IS DISTINCT FROM (EXCLUDED.lon, EXCLUDED.lat, EXCLUDED.footprint_m2, EXCLUDED.height_m, EXCLUDED.usage, EXCLUDED.nature,
                      EXCLUDED.light, EXCLUDED.parcel);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('buildings_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_buildings(jsonb) IS 'Sanctioned writer for island.building. p = [{building_id, lon, lat, footprint_m2, height_m, usage, nature, light, parcel_raw, document_id}]. Idempotent on building_id. service_role only.';

CREATE FUNCTION public.island_land_houses(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_houses: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.house AS h (parcel, parcel_raw, parcel_m2, n_buildings, main_building_m2, total_built_m2, max_height_m, lon, lat,
                                 ban_addresses, n_permits, latest_permit_on, agency_villas, company_owner, permit_destinations,
                                 permit_erp, document_id)
  SELECT island.parcel_norm(x.parcel_raw), x.parcel_raw, x.parcel_m2, x.n_buildings, x.main_building_m2, x.total_built_m2,
         x.max_height_m, x.lon, x.lat, nullif(x.ban_addresses, ''), x.n_permits, x.latest_permit_on, nullif(x.agency_villas, ''),
         nullif(x.company_owner, ''), coalesce(x.permit_destinations, '{}'), coalesce(x.permit_erp, false), x.document_id
  FROM jsonb_to_recordset(p) AS x(parcel_raw text, parcel_m2 int, n_buildings int, main_building_m2 int, total_built_m2 int,
                                  max_height_m numeric, lon numeric, lat numeric, ban_addresses text, n_permits int,
                                  latest_permit_on date, agency_villas text, company_owner text, permit_destinations text[],
                                  permit_erp boolean, document_id uuid)
  ON CONFLICT (parcel) DO UPDATE SET parcel_raw = EXCLUDED.parcel_raw, parcel_m2 = EXCLUDED.parcel_m2,
    n_buildings = EXCLUDED.n_buildings, main_building_m2 = EXCLUDED.main_building_m2, total_built_m2 = EXCLUDED.total_built_m2,
    max_height_m = EXCLUDED.max_height_m, lon = EXCLUDED.lon, lat = EXCLUDED.lat, ban_addresses = EXCLUDED.ban_addresses,
    n_permits = EXCLUDED.n_permits, latest_permit_on = EXCLUDED.latest_permit_on, agency_villas = EXCLUDED.agency_villas,
    company_owner = EXCLUDED.company_owner, permit_destinations = EXCLUDED.permit_destinations, permit_erp = EXCLUDED.permit_erp,
    document_id = EXCLUDED.document_id
  WHERE (h.parcel_m2, h.n_buildings, h.main_building_m2, h.total_built_m2, h.max_height_m, h.lon, h.lat, h.ban_addresses,
         h.n_permits, h.latest_permit_on, h.agency_villas, h.company_owner, h.permit_destinations, h.permit_erp)
    IS DISTINCT FROM (EXCLUDED.parcel_m2, EXCLUDED.n_buildings, EXCLUDED.main_building_m2, EXCLUDED.total_built_m2,
                      EXCLUDED.max_height_m, EXCLUDED.lon, EXCLUDED.lat, EXCLUDED.ban_addresses, EXCLUDED.n_permits,
                      EXCLUDED.latest_permit_on, EXCLUDED.agency_villas, EXCLUDED.company_owner, EXCLUDED.permit_destinations,
                      EXCLUDED.permit_erp);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('houses_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_houses(jsonb) IS 'Sanctioned writer for island.house. p = [{parcel_raw, parcel_m2, n_buildings, main_building_m2, total_built_m2, max_height_m, lon, lat, ban_addresses, n_permits, latest_permit_on, agency_villas, company_owner, permit_destinations, permit_erp, document_id}]. Idempotent on the parcel key. service_role only.';

CREATE FUNCTION public.island_land_dvf(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_dvf: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.dvf_row (row_key, source, file_year, id_mutation, date_mutation, numero_disposition, nature_mutation,
                              valeur_fonciere, id_parcelle_raw, parcel, type_local, surface_reelle_bati, nombre_pieces,
                              nature_culture, surface_terrain, nombre_lots, lon, lat, raw, document_id)
  SELECT x.row_key, x.source, x.file_year, nullif(x.id_mutation, ''), x.date_mutation, nullif(x.numero_disposition, ''),
         x.nature_mutation, x.valeur_fonciere, nullif(x.id_parcelle_raw, ''), island.parcel_norm(x.id_parcelle_raw),
         nullif(x.type_local, ''), x.surface_reelle_bati, x.nombre_pieces, nullif(x.nature_culture, ''), x.surface_terrain,
         x.nombre_lots, x.lon, x.lat, x.raw, x.document_id
  FROM jsonb_to_recordset(p) AS x(row_key text, source text, file_year smallint, id_mutation text, date_mutation date,
                                  numero_disposition text, nature_mutation text, valeur_fonciere numeric, id_parcelle_raw text,
                                  type_local text, surface_reelle_bati int, nombre_pieces int, nature_culture text,
                                  surface_terrain int, nombre_lots int, lon numeric, lat numeric, raw jsonb, document_id uuid)
  ON CONFLICT (row_key) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('dvf_rows_inserted', n);
END
$$;
COMMENT ON FUNCTION public.island_land_dvf(jsonb) IS 'Sanctioned writer for island.dvf_row. p = [{row_key, source, file_year, id_mutation, date_mutation, numero_disposition, nature_mutation, valeur_fonciere, id_parcelle_raw, type_local, surface_reelle_bati, nombre_pieces, nature_culture, surface_terrain, nombre_lots, lon, lat, raw, document_id}]. Insert-only on row_key (a line is immutable). service_role only.';

CREATE FUNCTION public.island_land_sale_owner_links(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_sale_owner_links: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.sale_owner_link AS s (sale_on, nature, value_eur, parcels, parcels_raw, owner_id_raw, owner_siren, owner_name,
                                           legal_form, owner_created_on, owner_naf, owner_created_within_6m_before_sale, note, document_id)
  SELECT x.sale_on, nullif(x.nature, ''), x.value_eur,
         ARRAY(SELECT island.parcel_norm(t) FROM regexp_split_to_table(btrim(x.parcels_raw), '\s+') t WHERE island.parcel_norm(t) IS NOT NULL),
         x.parcels_raw, x.owner_id_raw, CASE WHEN x.owner_id_raw ~ '^[0-9]{9}$' THEN x.owner_id_raw END, nullif(x.owner_name, ''),
         nullif(x.legal_form, ''), x.owner_created_on, nullif(x.owner_naf, ''), x.owner_created_within_6m_before_sale,
         nullif(x.note, ''), x.document_id
  FROM jsonb_to_recordset(p) AS x(sale_on date, nature text, value_eur numeric, parcels_raw text, owner_id_raw text, owner_name text,
                                  legal_form text, owner_created_on date, owner_naf text,
                                  owner_created_within_6m_before_sale boolean, note text, document_id uuid)
  ON CONFLICT ON CONSTRAINT sale_owner_link_key DO UPDATE SET nature = EXCLUDED.nature, owner_name = EXCLUDED.owner_name,
    legal_form = EXCLUDED.legal_form, owner_created_on = EXCLUDED.owner_created_on, owner_naf = EXCLUDED.owner_naf,
    owner_created_within_6m_before_sale = EXCLUDED.owner_created_within_6m_before_sale, note = EXCLUDED.note,
    document_id = EXCLUDED.document_id
  WHERE (s.nature, s.owner_name, s.legal_form, s.owner_created_on, s.owner_naf, s.owner_created_within_6m_before_sale, s.note)
    IS DISTINCT FROM (EXCLUDED.nature, EXCLUDED.owner_name, EXCLUDED.legal_form, EXCLUDED.owner_created_on, EXCLUDED.owner_naf,
                      EXCLUDED.owner_created_within_6m_before_sale, EXCLUDED.note);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('sale_owner_links_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_sale_owner_links(jsonb) IS 'Sanctioned writer for island.sale_owner_link. p = [{sale_on, nature, value_eur, parcels_raw, owner_id_raw, owner_name, legal_form, owner_created_on, owner_naf, owner_created_within_6m_before_sale, note, document_id}]. Idempotent on (sale_on, parcels_raw, owner_id_raw, value_eur). service_role only.';

CREATE FUNCTION public.island_land_hotels(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_hotels: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.hotel AS h (hotel_key, name, operator_brand, siren, lieu_dit, lat, lon, stars, classified, rooms, capacity_persons,
                                 villas_or_suites, source_of_capacity, booking_engine, notes, legal_entity_id, document_id)
  SELECT x.hotel_key, x.name, nullif(x.operator_brand, ''), nullif(x.siren, ''), nullif(x.lieu_dit, ''), x.lat, x.lon, x.stars,
         x.classified, x.rooms, x.capacity_persons, nullif(x.villas_or_suites, ''), nullif(x.source_of_capacity, ''),
         nullif(x.booking_engine, ''), nullif(x.notes, ''),
         (SELECT le.id FROM civic.legal_entity le WHERE le.siren = nullif(x.siren, '')), x.document_id
  FROM jsonb_to_recordset(p) AS x(hotel_key text, name text, operator_brand text, siren text, lieu_dit text, lat numeric, lon numeric,
                                  stars smallint, classified boolean, rooms int, capacity_persons int, villas_or_suites text,
                                  source_of_capacity text, booking_engine text, notes text, document_id uuid)
  ON CONFLICT (hotel_key) DO UPDATE SET name = EXCLUDED.name, operator_brand = EXCLUDED.operator_brand, siren = EXCLUDED.siren,
    lieu_dit = EXCLUDED.lieu_dit, lat = EXCLUDED.lat, lon = EXCLUDED.lon, stars = EXCLUDED.stars, classified = EXCLUDED.classified,
    rooms = EXCLUDED.rooms, capacity_persons = EXCLUDED.capacity_persons, villas_or_suites = EXCLUDED.villas_or_suites,
    source_of_capacity = EXCLUDED.source_of_capacity, booking_engine = EXCLUDED.booking_engine, notes = EXCLUDED.notes,
    legal_entity_id = EXCLUDED.legal_entity_id, document_id = EXCLUDED.document_id
  WHERE (h.name, h.operator_brand, h.siren, h.lieu_dit, h.lat, h.lon, h.stars, h.classified, h.rooms, h.capacity_persons,
         h.villas_or_suites, h.source_of_capacity, h.booking_engine, h.notes, h.legal_entity_id)
    IS DISTINCT FROM (EXCLUDED.name, EXCLUDED.operator_brand, EXCLUDED.siren, EXCLUDED.lieu_dit, EXCLUDED.lat, EXCLUDED.lon,
                      EXCLUDED.stars, EXCLUDED.classified, EXCLUDED.rooms, EXCLUDED.capacity_persons, EXCLUDED.villas_or_suites,
                      EXCLUDED.source_of_capacity, EXCLUDED.booking_engine, EXCLUDED.notes, EXCLUDED.legal_entity_id);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('hotels_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_hotels(jsonb) IS 'Sanctioned writer for island.hotel. p = [{hotel_key, name, operator_brand, siren, lieu_dit, lat, lon, stars, classified, rooms, capacity_persons, villas_or_suites, source_of_capacity, booking_engine, notes, document_id}]. Idempotent on hotel_key. service_role only.';

CREATE FUNCTION public.island_land_org_edges(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_org_edges: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.org_edge AS e (relation, from_name, from_siren, to_name, to_siren, to_hotel_key, kind, evidence_url,
                                    evidence_date, evidence_quote, confidence, detail, document_id)
  SELECT x.relation, x.from_name, nullif(x.from_siren, ''), x.to_name, nullif(x.to_siren, ''), nullif(x.to_hotel_key, ''),
         coalesce(x.kind, ''), nullif(x.evidence_url, ''), x.evidence_date, nullif(x.evidence_quote, ''), nullif(x.confidence, ''),
         x.detail, x.document_id
  FROM jsonb_to_recordset(p) AS x(relation text, from_name text, from_siren text, to_name text, to_siren text, to_hotel_key text,
                                  kind text, evidence_url text, evidence_date date, evidence_quote text, confidence text,
                                  detail jsonb, document_id uuid)
  ON CONFLICT ON CONSTRAINT org_edge_key DO UPDATE SET from_siren = EXCLUDED.from_siren, to_siren = EXCLUDED.to_siren,
    to_hotel_key = EXCLUDED.to_hotel_key, evidence_url = EXCLUDED.evidence_url, evidence_date = EXCLUDED.evidence_date,
    evidence_quote = EXCLUDED.evidence_quote, confidence = EXCLUDED.confidence, detail = EXCLUDED.detail,
    document_id = EXCLUDED.document_id
  WHERE (e.from_siren, e.to_siren, e.to_hotel_key, e.evidence_url, e.evidence_date, e.evidence_quote, e.confidence, e.detail)
    IS DISTINCT FROM (EXCLUDED.from_siren, EXCLUDED.to_siren, EXCLUDED.to_hotel_key, EXCLUDED.evidence_url, EXCLUDED.evidence_date,
                      EXCLUDED.evidence_quote, EXCLUDED.confidence, EXCLUDED.detail);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('org_edges_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_org_edges(jsonb) IS 'Sanctioned writer for island.org_edge. p = [{relation, from_name, from_siren, to_name, to_siren, to_hotel_key, kind, evidence_url, evidence_date, evidence_quote, confidence, detail, document_id}]. Idempotent on (relation, from_name, to_name, kind). service_role only.';

CREATE FUNCTION public.island_land_private_notes(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_private_notes: expects an array' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.private_note AS pn (owner_user_id, kind, subject, siren, body, recorded_on, document_id)
  SELECT public.owner_delegation_owner_id(), x.kind, x.subject, CASE WHEN x.siren ~ '^[0-9]{9}$' THEN x.siren END, x.body,
         x.recorded_on, x.document_id
  FROM jsonb_to_recordset(p) AS x(kind text, subject text, siren text, body jsonb, recorded_on date, document_id uuid)
  ON CONFLICT ON CONSTRAINT private_note_key DO UPDATE SET siren = EXCLUDED.siren, body = EXCLUDED.body,
    recorded_on = EXCLUDED.recorded_on, document_id = EXCLUDED.document_id
  WHERE (pn.siren, pn.body, pn.recorded_on) IS DISTINCT FROM (EXCLUDED.siren, EXCLUDED.body, EXCLUDED.recorded_on);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('private_notes_written', n);
END
$$;
COMMENT ON FUNCTION public.island_land_private_notes(jsonb) IS 'Sanctioned writer for island.private_note; the owner is always the account owner (public.owner_delegation_owner_id()), never an argument. p = [{kind, subject, siren, body, recorded_on, document_id}]. Idempotent on (owner, kind, subject). service_role only.';

DO $$
DECLARE
  f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['island_land_document', 'island_link_hosts', 'island_land_villas', 'island_land_listings',
                           'island_land_calendar', 'island_land_parcels', 'island_land_buildings', 'island_land_houses',
                           'island_land_dvf', 'island_land_sale_owner_links', 'island_land_hotels', 'island_land_org_edges',
                           'island_land_private_notes']
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM PUBLIC', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(jsonb) TO service_role', f);
  END LOOP;
END
$$;
REVOKE ALL ON FUNCTION island.parcel_norm(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION island.parcel_norm(text) TO service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Views (judgments; each rule stated in its COMMENT)

CREATE VIEW island.v_listing WITH (security_invoker = true) AS
SELECT pr.id AS property_id,
       pr.listing_host AS host,
       coalesce(h.mirror_of, h.code) AS upstream_host,
       h.calendar_quality,
       u.calendar_quality AS upstream_calendar_quality,
       pr.listing_key,
       pr.listing_type,
       pr.name,
       pr.source_url,
       pr.discovered_via,
       e.villa_id,
       e.method AS identity_method,
       e.confidence AS identity_confidence,
       coalesce(m.counts, false) AS identity_counts
FROM public.properties pr
JOIN island.host h ON h.code = pr.listing_host
JOIN island.host u ON u.code = coalesce(h.mirror_of, h.code)
LEFT JOIN island.listing_villa e ON e.property_id = pr.id AND e.superseded_by IS NULL
LEFT JOIN island.identity_method m ON m.method = e.method;
COMMENT ON VIEW island.v_listing IS 'Every island listing (public.properties row with a listing_host) with its upstream host (mirror_of collapsed: a reseller counts as the agency whose calendar it republishes), both hosts'' calendar_quality, and its current identity edge. identity_counts = the edge''s method is one island.identity_method counts.';

CREATE VIEW island.v_calendar_latest WITH (security_invoker = true) AS
SELECT DISTINCT ON (cr.property_id) cr.*
FROM island.calendar_read cr
ORDER BY cr.property_id, cr.fetched_at DESC;
COMMENT ON VIEW island.v_calendar_latest IS 'The latest calendar read of each listing; only its spans are current.';

CREATE VIEW island.v_listing_week WITH (security_invoker = true) AS
WITH weeks AS (
  SELECT w::date AS week_start FROM generate_series(date '2026-12-19', date '2027-04-17', interval '7 days') w
), lr AS (
  SELECT l.*, r.fetched_at, r.status AS read_status, r.horizon_start, r.horizon_end
  FROM island.v_listing l
  JOIN island.v_calendar_latest r ON r.property_id = l.property_id
  WHERE l.listing_type = 'rental'
)
SELECT lr.property_id, lr.host, lr.upstream_host, lr.upstream_calendar_quality, lr.villa_id, lr.identity_counts,
       lr.fetched_at, w.week_start,
       CASE
         WHEN lr.read_status IN ('stale', 'empty_unmaintained') THEN 'unknown'
         WHEN lr.read_status = 'blocked_all' THEN 'booked'
         WHEN lr.horizon_end IS NOT NULL AND w.week_start + 7 > lr.horizon_end THEN 'unknown'
         WHEN lr.horizon_start IS NOT NULL AND w.week_start < lr.horizon_start THEN 'unknown'
         WHEN EXISTS (SELECT 1 FROM island.calendar_span s JOIN island.calendar_kind k ON k.kind = s.kind
                      WHERE s.property_id = lr.property_id AND s.fetched_at = lr.fetched_at
                        AND k.class IN ('booked', 'held', 'closed')
                        AND s.start_on < w.week_start + 7 AND s.end_exclusive > w.week_start) THEN 'booked'
         WHEN EXISTS (SELECT 1 FROM island.calendar_span s JOIN island.calendar_kind k ON k.kind = s.kind
                      WHERE s.property_id = lr.property_id AND s.fetched_at = lr.fetched_at
                        AND k.class = 'unclear'
                        AND s.start_on < w.week_start + 7 AND s.end_exclusive > w.week_start) THEN 'unknown'
         ELSE 'open'
       END AS state
FROM lr CROSS JOIN weeks w;
COMMENT ON VIEW island.v_listing_week IS 'Per rental listing with a calendar read, per Saturday week [week_start, week_start + 7) from 2026-12-19 to 2027-04-17, from its latest read: booked = a booked, held or closed span overlaps any night of the week; unknown = an unclear span overlaps it, the week is outside the read''s stated horizon, or the read is stale / unmaintained; a read flagged blocked_all is booked (not open) every week; open = none of these. A listing with no read has no rows (unknown, never open).';

CREATE VIEW island.v_villa_week WITH (security_invoker = true) AS
WITH weeks AS (
  SELECT w::date AS week_start FROM generate_series(date '2026-12-19', date '2027-04-17', interval '7 days') w
), src AS (
  SELECT lw.villa_id, lw.upstream_host, lw.week_start,
         CASE WHEN bool_or(lw.state = 'booked') THEN 'booked'
              WHEN bool_or(lw.state = 'open') THEN 'open'
              ELSE 'unknown' END AS state
  FROM island.v_listing_week lw
  WHERE lw.villa_id IS NOT NULL AND lw.identity_counts AND lw.upstream_calendar_quality = 'live'
  GROUP BY lw.villa_id, lw.upstream_host, lw.week_start
), agg AS (
  SELECT villa_id, week_start,
         count(*) FILTER (WHERE state = 'open') AS n_open,
         count(*) FILTER (WHERE state = 'booked') AS n_booked,
         count(*) FILTER (WHERE state = 'unknown') AS n_unknown,
         array_agg(upstream_host ORDER BY upstream_host) FILTER (WHERE state = 'open') AS sources_open,
         array_agg(upstream_host ORDER BY upstream_host) FILTER (WHERE state = 'booked') AS sources_booked
  FROM src
  GROUP BY villa_id, week_start
)
SELECT v.id AS villa_id, v.villa_key, v.canonical_name, v.area, v.bedrooms, w.week_start,
       CASE WHEN a.n_booked > 0 AND a.n_open > 0 THEN 'conflict'
            WHEN a.n_booked > 0 THEN 'booked'
            WHEN a.n_open >= 2 THEN 'open_confirmed'
            WHEN a.n_open = 1 THEN 'open_one_source'
            ELSE 'unknown' END AS status,
       coalesce(a.n_open, 0) AS n_sources_open,
       coalesce(a.n_booked, 0) AS n_sources_booked,
       coalesce(a.n_unknown, 0) AS n_sources_unknown,
       coalesce(a.sources_open, '{}') AS sources_open,
       coalesce(a.sources_booked, '{}') AS sources_booked
FROM island.villa v
CROSS JOIN weeks w
LEFT JOIN agg a ON a.villa_id = v.id AND a.week_start = w.week_start;
COMMENT ON VIEW island.v_villa_week IS 'Per villa entity per Saturday week (2026-12-19 .. 2027-04-17). Sources are upstream hosts (mirrors collapsed onto the agency they republish) whose calendar_quality is live, reached through listings whose current identity edge counts; listings without a villa identity are not counted. Per source: booked if any of its listings of the villa is booked that week (Bucket List lists one villa once per bedroom configuration), else open if one is open, else unknown. status: booked = at least one source booked and none open; conflict = at least one booked and at least one open; open_confirmed = two or more independent sources open and none booked; open_one_source = exactly one open, none booked; unknown = no live source has a usable read (shown so the denominator stays visible). bedrooms come only from the villa entity.';

CREATE VIEW island.v_island_beds_week WITH (security_invoker = true) AS
WITH h AS (
  SELECT count(*) AS n_hotels, sum(rooms) AS rooms, sum(capacity_persons) AS capacity_persons,
         count(*) FILTER (WHERE rooms IS NULL) AS n_without_rooms
  FROM island.hotel WHERE classified
)
SELECT vw.week_start,
       count(*) FILTER (WHERE vw.status = 'booked') AS villas_booked,
       sum(vw.bedrooms) FILTER (WHERE vw.status = 'booked') AS bedrooms_booked,
       count(*) FILTER (WHERE vw.status = 'booked' AND vw.bedrooms IS NULL) AS villas_booked_without_bedrooms,
       count(*) FILTER (WHERE vw.status = 'conflict') AS villas_conflict,
       sum(vw.bedrooms) FILTER (WHERE vw.status = 'conflict') AS bedrooms_conflict,
       count(*) FILTER (WHERE vw.status IN ('open_confirmed', 'open_one_source')) AS villas_open,
       sum(vw.bedrooms) FILTER (WHERE vw.status IN ('open_confirmed', 'open_one_source')) AS bedrooms_open,
       count(*) FILTER (WHERE vw.status = 'unknown') AS villas_unknown,
       count(*) FILTER (WHERE vw.bedrooms IS NULL AND vw.status <> 'unknown') AS villas_read_without_bedrooms,
       h.n_hotels AS classified_hotels,
       h.rooms AS classified_hotel_rooms,
       h.capacity_persons AS classified_hotel_capacity_persons,
       h.n_without_rooms AS classified_hotels_without_rooms
FROM island.v_villa_week vw
CROSS JOIN h
GROUP BY vw.week_start, h.n_hotels, h.rooms, h.capacity_persons, h.n_without_rooms;
COMMENT ON VIEW island.v_island_beds_week IS 'Per Saturday week: villas and bedrooms booked (island.v_villa_week status booked; conflict reported apart, never added), open, unknown, and how many villas with a read have no bedroom count (those add 0 bedrooms). The classified hotels'' rooms and capacity are supply carried as separate columns, not occupancy and not added to villa bedrooms.';

CREATE VIEW island.v_agency_share WITH (security_invoker = true) AS
WITH e AS (
  SELECT DISTINCT l.upstream_host, l.villa_id
  FROM island.v_listing l
  WHERE l.listing_type = 'rental' AND l.villa_id IS NOT NULL AND l.identity_counts
), tot AS (
  SELECT count(DISTINCT villa_id) AS n FROM e
), lst AS (
  SELECT upstream_host, count(*) AS n_listings, count(*) FILTER (WHERE villa_id IS NOT NULL AND identity_counts) AS n_listings_matched
  FROM island.v_listing WHERE listing_type = 'rental'
  GROUP BY upstream_host
)
SELECT e.upstream_host,
       h.calendar_quality,
       count(*) AS villas,
       round(100.0 * count(*) / nullif(tot.n, 0), 1) AS share_pct,
       count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM e e2 WHERE e2.villa_id = e.villa_id AND e2.upstream_host <> e.upstream_host))
         AS villas_only_here,
       lst.n_listings,
       lst.n_listings_matched,
       tot.n AS villas_total
FROM e
CROSS JOIN tot
JOIN island.host h ON h.code = e.upstream_host
LEFT JOIN lst ON lst.upstream_host = e.upstream_host
GROUP BY e.upstream_host, h.calendar_quality, tot.n, lst.n_listings, lst.n_listings_matched;
COMMENT ON VIEW island.v_agency_share IS 'Share of deduplicated villas per upstream agency (mirrors collapsed onto the agency they republish): villas = distinct villa entities with a counted identity edge from that agency''s rental listings; share_pct = villas / all villas with any counted edge; villas_only_here = villas no other agency lists. Footnote: island.villa (villas.csv) is itself built from these agency listings, so a villa exists only if some agency lists it and the shares are circular: they measure overlap among agencies, not market share of the island''s housing.';

CREATE VIEW island.v_house WITH (security_invoker = true) AS
WITH hb AS (
  SELECT b.parcel,
         bool_or(b.usage = 'Commercial et services' AND NOT coalesce(b.light, false) AND b.footprint_m2 >= 40) AS any_commercial,
         bool_or(b.usage = 'Industriel' AND NOT coalesce(b.light, false) AND b.footprint_m2 >= 40) AS any_industrial,
         bool_or(b.usage IN ('Religieux', 'Sportif')) AS any_public,
         bool_or(b.usage = 'Résidentiel') AS any_residential
  FROM island.building b
  WHERE b.parcel IS NOT NULL
  GROUP BY b.parcel
), ho AS (
  SELECT DISTINCT ON (hs.parcel) hs.parcel, ht.hotel_key
  FROM island.house hs
  JOIN island.hotel ht ON ht.lat IS NOT NULL AND ht.lon IS NOT NULL
  LEFT JOIN island.parcel pa ON pa.parcel = hs.parcel
  WHERE public.ST_Contains(pa.geom, public.ST_SetSRID(public.ST_MakePoint(ht.lon::float8, ht.lat::float8), 4326))
     OR (hs.lon IS NOT NULL AND public.ST_DWithin(public.ST_SetSRID(public.ST_MakePoint(hs.lon::float8, hs.lat::float8), 4326)::public.geography,
                                                  public.ST_SetSRID(public.ST_MakePoint(ht.lon::float8, ht.lat::float8), 4326)::public.geography, 30))
  ORDER BY hs.parcel, ht.hotel_key
)
SELECT hs.*,
       ho.hotel_key,
       CASE
         WHEN ho.hotel_key IS NOT NULL OR 'hebergement_hotelier' = ANY (hs.permit_destinations) THEN 'hotel'
         WHEN hs.agency_villas IS NOT NULL OR EXISTS (SELECT 1 FROM island.villa v WHERE v.parcel = hs.parcel) THEN 'rental_villa'
         WHEN hb.any_commercial OR hs.permit_destinations && ARRAY['commerce', 'restauration', 'bureaux'] OR hs.permit_erp THEN 'commercial'
         WHEN hb.any_industrial THEN 'industrial'
         WHEN hb.any_public THEN 'public_or_religious'
         WHEN hb.any_residential OR 'habitation' = ANY (hs.permit_destinations) THEN 'residential'
         ELSE 'unknown'
       END AS use_hint,
       concat_ws('; ',
         CASE WHEN ho.hotel_key IS NOT NULL THEN 'hotel point ' || ho.hotel_key END,
         CASE WHEN cardinality(hs.permit_destinations) > 0 THEN 'permits: ' || array_to_string(hs.permit_destinations, ',') END,
         CASE WHEN hs.permit_erp THEN 'permit ERP' END,
         CASE WHEN hs.agency_villas IS NOT NULL THEN 'agency villa on parcel' END,
         CASE WHEN hb.any_commercial THEN 'BD TOPO commercial building' END,
         CASE WHEN hb.any_industrial THEN 'BD TOPO industrial building' END,
         CASE WHEN hb.any_residential THEN 'BD TOPO residential building' END) AS use_hint_basis
FROM island.house hs
LEFT JOIN hb ON hb.parcel = hs.parcel
LEFT JOIN ho ON ho.parcel = hs.parcel;
COMMENT ON VIEW island.v_house IS 'island.house with use_hint (judgment, first rule that fires): hotel = a hotels.csv point falls in the parcel or within 30 m of its main building, or a permit names hotel accommodation; rental_villa = an agency villa sits on the parcel; commercial = a BD TOPO Commercial et services building of 40 m2+, a permit for commerce / restaurant / offices, or an ERP permit; industrial; public_or_religious; residential = a BD TOPO Résidentiel building or a permit for habitation; unknown otherwise (most BD TOPO buildings here are Indifférencié). use_hint_basis lists every signal seen.';

-- ---------------------------------------------------------------------------------------------------------
-- Reinforced booking loop (owner, 2026-12-08): every inquiry checks a prediction. Tables are empty until a human
-- sends inquiries; the views below fold them. Owner and service only.
CREATE TABLE island.inquiry (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  villa_id          uuid NOT NULL REFERENCES island.villa(id) ON DELETE RESTRICT,
  listing_id        uuid REFERENCES public.properties(id) ON DELETE RESTRICT,
  week_start        date NOT NULL CHECK (extract(isodow FROM week_start) = 6),
  party_size        integer CHECK (party_size IS NULL OR party_size > 0),
  asked_via_host    text REFERENCES island.host(code),
  asked_via_org_id  uuid REFERENCES public.organizations(id) ON DELETE RESTRICT,
  asked_at          timestamptz NOT NULL,
  created_by        uuid NOT NULL DEFAULT public.owner_delegation_owner_id(),
  landed_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT inquiry_asked_via CHECK (asked_via_host IS NOT NULL OR asked_via_org_id IS NOT NULL)
);
CREATE INDEX inquiry_villa_week_idx ON island.inquiry (villa_id, week_start);
COMMENT ON TABLE island.inquiry IS 'An availability question sent for one villa and one Saturday week through an agency host or an organisation contact. A human sends it (agents draft only). Each inquiry tests the calendar prediction in island.v_villa_week.';
COMMENT ON COLUMN island.inquiry.id IS 'Surrogate key.';
COMMENT ON COLUMN island.inquiry.villa_id IS 'The villa asked about.';
COMMENT ON COLUMN island.inquiry.listing_id IS 'The listing the question was sent from, when it was sent through one.';
COMMENT ON COLUMN island.inquiry.week_start IS 'Saturday the asked week starts.';
COMMENT ON COLUMN island.inquiry.party_size IS 'Guests in the party.';
COMMENT ON COLUMN island.inquiry.asked_via_host IS 'Agency host the question went to.';
COMMENT ON COLUMN island.inquiry.asked_via_org_id IS 'Organisation (contact) the question went to.';
COMMENT ON COLUMN island.inquiry.asked_at IS 'When the question was sent.';
COMMENT ON COLUMN island.inquiry.created_by IS 'Account that sent it (auth user id).';
COMMENT ON COLUMN island.inquiry.landed_at IS 'When the row was written.';

CREATE TABLE island.inquiry_outcome (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquiry_id          uuid NOT NULL REFERENCES island.inquiry(id) ON DELETE RESTRICT,
  answered_at         timestamptz NOT NULL,
  answer              text NOT NULL CHECK (answer IN ('available', 'booked', 'option', 'no_reply')),
  quoted_price        numeric(14,2) CHECK (quoted_price IS NULL OR quoted_price >= 0),
  currency            text CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
  answered_by_org_id  uuid REFERENCES public.organizations(id) ON DELETE RESTRICT,
  evidence_ref        text NOT NULL CHECK (evidence_ref <> ''),
  landed_at           timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT inquiry_outcome_key UNIQUE (inquiry_id, answered_at),
  CONSTRAINT inquiry_outcome_price CHECK ((quoted_price IS NULL) OR (currency IS NOT NULL AND answer <> 'no_reply'))
);
COMMENT ON TABLE island.inquiry_outcome IS 'What came back for an inquiry: available, booked, option, or no_reply (recorded when the wait ran out). The ground truth a calendar is graded against. A later answer is a new row; the latest per inquiry is current.';
COMMENT ON COLUMN island.inquiry_outcome.id IS 'Surrogate key.';
COMMENT ON COLUMN island.inquiry_outcome.inquiry_id IS 'The inquiry.';
COMMENT ON COLUMN island.inquiry_outcome.answered_at IS 'When the answer came (for no_reply: when the wait was closed).';
COMMENT ON COLUMN island.inquiry_outcome.answer IS 'available | booked | option | no_reply.';
COMMENT ON COLUMN island.inquiry_outcome.quoted_price IS 'Price quoted for the week, when one was quoted.';
COMMENT ON COLUMN island.inquiry_outcome.currency IS 'Currency of the quote.';
COMMENT ON COLUMN island.inquiry_outcome.answered_by_org_id IS 'Organisation that answered (it may differ from the one asked).';
COMMENT ON COLUMN island.inquiry_outcome.evidence_ref IS 'Where the answer is kept (message thread or mail id); the thread is the record.';
COMMENT ON COLUMN island.inquiry_outcome.landed_at IS 'When the row was written.';

CREATE TABLE island.booking (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquiry_id    uuid NOT NULL UNIQUE REFERENCES island.inquiry(id) ON DELETE RESTRICT,
  confirmed_at  timestamptz NOT NULL,
  nights        integer NOT NULL CHECK (nights > 0),
  price         numeric(14,2) CHECK (price IS NULL OR price >= 0),
  currency      text CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
  commission    numeric(14,2) CHECK (commission IS NULL OR commission >= 0),
  landed_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT booking_price_currency CHECK ((price IS NULL AND commission IS NULL) OR currency IS NOT NULL)
);
COMMENT ON TABLE island.booking IS 'A confirmed stay that closed an inquiry: occupancy truth for its villa and week.';
COMMENT ON COLUMN island.booking.id IS 'Surrogate key.';
COMMENT ON COLUMN island.booking.inquiry_id IS 'The inquiry it closed (one booking per inquiry).';
COMMENT ON COLUMN island.booking.confirmed_at IS 'When the booking was confirmed.';
COMMENT ON COLUMN island.booking.nights IS 'Nights booked.';
COMMENT ON COLUMN island.booking.price IS 'Price of the stay.';
COMMENT ON COLUMN island.booking.currency IS 'Currency of price and commission.';
COMMENT ON COLUMN island.booking.commission IS 'Commission earned on the stay.';
COMMENT ON COLUMN island.booking.landed_at IS 'When the row was written.';

ALTER TABLE island.inquiry         ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.inquiry_outcome ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.booking         ENABLE ROW LEVEL SECURITY;
CREATE POLICY inquiry_owner_read ON island.inquiry FOR SELECT TO authenticated USING (created_by = (SELECT auth.uid()));
CREATE POLICY inquiry_outcome_owner_read ON island.inquiry_outcome FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM island.inquiry i WHERE i.id = inquiry_id AND i.created_by = (SELECT auth.uid())));
CREATE POLICY booking_owner_read ON island.booking FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM island.inquiry i WHERE i.id = inquiry_id AND i.created_by = (SELECT auth.uid())));
COMMENT ON POLICY inquiry_owner_read ON island.inquiry IS 'A signed-in session reads only inquiries it sent. No grant reaches authenticated today.';
COMMENT ON POLICY inquiry_outcome_owner_read ON island.inquiry_outcome IS 'Outcomes of the session''s own inquiries only. No grant reaches authenticated today.';
COMMENT ON POLICY booking_owner_read ON island.booking IS 'Bookings of the session''s own inquiries only. No grant reaches authenticated today.';

CREATE VIEW island.v_host_day_agreement WITH (security_invoker = true) AS
WITH days AS (
  SELECT d::date AS day FROM generate_series(date '2026-12-19', date '2027-04-23', interval '1 day') d
), lr AS (
  SELECT l.villa_id, l.upstream_host, l.property_id, r.fetched_at, r.status
  FROM island.v_listing l
  JOIN island.v_calendar_latest r ON r.property_id = l.property_id
  WHERE l.listing_type = 'rental' AND l.villa_id IS NOT NULL AND l.identity_counts
    AND l.upstream_calendar_quality = 'live' AND r.status IN ('spans', 'open', 'blocked_all')
), vd AS (
  SELECT lr.villa_id, lr.upstream_host, d.day,
         bool_or(lr.status = 'blocked_all' OR EXISTS (
           SELECT 1 FROM island.calendar_span s JOIN island.calendar_kind k ON k.kind = s.kind
           WHERE s.property_id = lr.property_id AND s.fetched_at = lr.fetched_at AND k.class IN ('booked', 'held', 'closed')
             AND s.start_on <= d.day AND s.end_exclusive > d.day)) AS booked
  FROM lr CROSS JOIN days d
  GROUP BY lr.villa_id, lr.upstream_host, d.day
)
SELECT a.upstream_host AS host_a, b.upstream_host AS host_b,
       count(DISTINCT a.villa_id) AS villas_shared,
       count(*) AS villa_days,
       round(100.0 * count(*) FILTER (WHERE a.booked = b.booked) / count(*), 1) AS agree_pct,
       count(*) FILTER (WHERE a.booked AND b.booked) AS both_booked,
       count(*) FILTER (WHERE NOT a.booked AND NOT b.booked) AS both_open,
       count(*) FILTER (WHERE a.booked <> b.booked) AS disagree
FROM vd a
JOIN vd b ON b.villa_id = a.villa_id AND b.day = a.day AND b.upstream_host > a.upstream_host
GROUP BY a.upstream_host, b.upstream_host;
COMMENT ON VIEW island.v_host_day_agreement IS 'Cross-agency day agreement measured from the landed calendars: for each pair of live upstream hosts, over villas both list (counted identity edges, latest reads) and the nights 2026-12-19 .. 2027-04-23, the share of villa-nights on which both say booked or both say open (booked = a booked, held or closed span, or a blocked_all read). This is the prior island.v_source_reliability starts from before inquiries exist; it measures agreement between calendars, not truth.';

CREATE VIEW island.v_source_reliability WITH (security_invoker = true) AS
WITH o AS (
  SELECT DISTINCT ON (io.inquiry_id) io.*, i.villa_id, i.week_start, i.asked_at
  FROM island.inquiry_outcome io
  JOIN island.inquiry i ON i.id = io.inquiry_id
  WHERE io.answer IN ('available', 'booked', 'option')
  ORDER BY io.inquiry_id, io.answered_at DESC
), said AS (
  SELECT o.inquiry_id, o.answer, l.upstream_host,
         bool_or(r.status = 'blocked_all' OR EXISTS (
           SELECT 1 FROM island.calendar_span s JOIN island.calendar_kind k ON k.kind = s.kind
           WHERE s.property_id = r.property_id AND s.fetched_at = r.fetched_at AND k.class IN ('booked', 'held', 'closed')
             AND s.start_on < o.week_start + 7 AND s.end_exclusive > o.week_start)) AS calendar_booked
  FROM o
  JOIN island.v_listing l ON l.villa_id = o.villa_id AND l.identity_counts AND l.listing_type = 'rental'
  JOIN LATERAL (
    SELECT cr.* FROM island.calendar_read cr
    WHERE cr.property_id = l.property_id AND cr.fetched_at <= o.asked_at AND cr.status IN ('spans', 'open', 'blocked_all')
    ORDER BY cr.fetched_at DESC LIMIT 1
  ) r ON true
  GROUP BY o.inquiry_id, o.answer, l.upstream_host
)
SELECT h.code AS upstream_host,
       h.calendar_quality,
       count(s.inquiry_id) AS outcomes_graded,
       count(s.inquiry_id) FILTER (WHERE (s.answer = 'available') = (NOT s.calendar_booked)) AS outcomes_matched,
       round(100.0 * count(s.inquiry_id) FILTER (WHERE (s.answer = 'available') = (NOT s.calendar_booked))
             / nullif(count(s.inquiry_id), 0), 1) AS match_pct
FROM island.host h
LEFT JOIN said s ON s.upstream_host = h.code
WHERE h.mirror_of IS NULL
GROUP BY h.code, h.calendar_quality;
COMMENT ON VIEW island.v_source_reliability IS 'Per upstream host: of the inquiries answered available, booked or option, how many matched what that host''s calendar said for the asked villa and week in its latest read taken before the inquiry was sent (available = calendar open; booked or option = calendar booked). Empty until inquiries are answered; until then island.v_host_day_agreement is the measured prior (cross-agency agreement, not truth). Day agreement measured 2026-12-08 by the agency-calendar crawl before this landing: Corcoran/Sibarth 97%, Corcoran/Eden Rock 95%, Barnes/Sibarth 90%, Corcoran/Barnes 88%, Barnes/Eden Rock 87%.';

CREATE VIEW island.v_contact_yield WITH (security_invoker = true) AS
WITH first_answer AS (
  SELECT DISTINCT ON (io.inquiry_id) io.inquiry_id, io.answered_at, io.answer
  FROM island.inquiry_outcome io
  WHERE io.answer <> 'no_reply'
  ORDER BY io.inquiry_id, io.answered_at
)
SELECT coalesce('org:' || i.asked_via_org_id::text, 'host:' || i.asked_via_host) AS contact_key,
       i.asked_via_org_id,
       i.asked_via_host,
       count(*) AS inquiries,
       count(fa.inquiry_id) AS replied,
       round(100.0 * count(fa.inquiry_id) / count(*), 1) AS reply_rate_pct,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM fa.answered_at - i.asked_at) / 3600.0)
         FILTER (WHERE fa.inquiry_id IS NOT NULL) AS median_reply_hours
FROM island.inquiry i
LEFT JOIN first_answer fa ON fa.inquiry_id = i.id
GROUP BY 1, 2, 3;
COMMENT ON VIEW island.v_contact_yield IS 'Per contact an inquiry was sent to (organisation, else agency host): inquiries sent, inquiries that got an answer other than no_reply, the reply rate, and the median hours from asking to the first answer. Empty until inquiries exist.';

-- View column comments: a column named as in its base table carries that comment; derived columns are described here.
DO $$
DECLARE
  r record;
  v_text text;
  derived constant jsonb := jsonb_build_object(
    'v_listing.property_id', 'The listing (public.properties id).',
    'v_listing.host', 'Host that publishes the listing.',
    'v_listing.upstream_host', 'Host whose calendar the listing carries: mirror_of when the host is a mirror, else the host.',
    'v_listing.upstream_calendar_quality', 'calendar_quality of the upstream host.',
    'v_listing.villa_id', 'Villa of the current identity edge (null when none or an unmatched tombstone).',
    'v_listing.identity_method', 'Method of the current identity edge.',
    'v_listing.identity_confidence', 'Confidence of the current identity edge.',
    'v_listing.identity_counts', 'Whether views count the current identity edge (island.identity_method.counts).',
    'v_listing.listing_key', 'The listing''s key inside its host (public.properties.listing_key).',
    'v_listing.listing_type', 'rental or sale (public.properties.listing_type).',
    'v_listing.name', 'Listing name as published (public.properties.name).',
    'v_listing.source_url', 'Listing page (public.properties.source_url).',
    'v_listing.discovered_via', 'island_landing for rows this loader created; the concierge import''s value for claimed rows.',
    'v_listing.calendar_quality', 'calendar_quality of the listing''s own host.',
    'v_listing_week.read_status', 'Status of the latest read.',
    'v_listing_week.week_start', 'Saturday the week starts (nights week_start .. week_start + 6).',
    'v_listing_week.state', 'open | booked | unknown for this listing and week (rule in the view comment).',
    'v_listing_week.host', 'Host that publishes the listing.',
    'v_listing_week.upstream_host', 'Upstream host (mirrors collapsed).',
    'v_listing_week.upstream_calendar_quality', 'calendar_quality of the upstream host.',
    'v_listing_week.villa_id', 'Villa of the current identity edge.',
    'v_listing_week.identity_counts', 'Whether views count the identity edge.',
    'v_listing_week.fetched_at', 'fetched_at of the latest read used.') || jsonb_build_object(
    'v_villa_week.villa_id', 'The villa.',
    'v_villa_week.week_start', 'Saturday the week starts.',
    'v_villa_week.status', 'open_confirmed | open_one_source | conflict | booked | unknown (rule in the view comment).',
    'v_villa_week.n_sources_open', 'Live upstream sources that say open.',
    'v_villa_week.n_sources_booked', 'Live upstream sources that say booked.',
    'v_villa_week.n_sources_unknown', 'Live upstream sources with a read that cannot tell for this week.',
    'v_villa_week.sources_open', 'Those open sources.',
    'v_villa_week.sources_booked', 'Those booked sources.',
    'v_island_beds_week.week_start', 'Saturday the week starts.',
    'v_island_beds_week.villas_booked', 'Villas with status booked.',
    'v_island_beds_week.bedrooms_booked', 'Sum of villa-entity bedrooms over villas booked.',
    'v_island_beds_week.villas_booked_without_bedrooms', 'Villas booked whose entity has no bedroom count (they add 0).',
    'v_island_beds_week.villas_conflict', 'Villas with status conflict.',
    'v_island_beds_week.bedrooms_conflict', 'Bedrooms of villas in conflict (not added to booked).',
    'v_island_beds_week.villas_open', 'Villas open_confirmed or open_one_source.',
    'v_island_beds_week.bedrooms_open', 'Bedrooms of those open villas.',
    'v_island_beds_week.villas_unknown', 'Villas with no live read for the week.',
    'v_island_beds_week.villas_read_without_bedrooms', 'Villas with a live read but no bedroom count.',
    'v_island_beds_week.classified_hotels', 'Hotels in the Atout France classified export.',
    'v_island_beds_week.classified_hotel_rooms', 'Their rooms (supply, not occupancy).',
    'v_island_beds_week.classified_hotel_capacity_persons', 'Their capacity in persons (supply, not occupancy).',
    'v_island_beds_week.classified_hotels_without_rooms', 'Classified hotels with no room count.',
    'v_agency_share.upstream_host', 'Agency (mirrors collapsed onto the agency they republish).',
    'v_agency_share.calendar_quality', 'The agency''s calendar_quality.',
    'v_agency_share.villas', 'Distinct villas with a counted identity edge from the agency''s rental listings.',
    'v_agency_share.share_pct', 'villas / villas_total, percent (circular: see the view comment).',
    'v_agency_share.villas_only_here', 'Of those villas, how many no other agency lists.',
    'v_agency_share.n_listings', 'Rental listings of the agency (mirrors included).',
    'v_agency_share.n_listings_matched', 'Of those, listings with a counted identity edge.',
    'v_agency_share.villas_total', 'Distinct villas with any counted edge across agencies.',
    'v_house.hotel_key', 'Hotel whose point falls in the parcel or within 30 m of its main building.',
    'v_house.use_hint', 'hotel | rental_villa | commercial | industrial | public_or_religious | residential | unknown (rule in the view comment).',
    'v_house.use_hint_basis', 'Every signal seen for the parcel.') || jsonb_build_object(
    'v_host_day_agreement.host_a', 'First host of the pair (alphabetical).',
    'v_host_day_agreement.host_b', 'Second host of the pair.',
    'v_host_day_agreement.villas_shared', 'Villas both hosts list with a usable latest read.',
    'v_host_day_agreement.villa_days', 'Villa-nights compared.',
    'v_host_day_agreement.agree_pct', 'Share of villa-nights on which both say booked or both say open, percent.',
    'v_host_day_agreement.both_booked', 'Villa-nights both say booked.',
    'v_host_day_agreement.both_open', 'Villa-nights both say open.',
    'v_host_day_agreement.disagree', 'Villa-nights one says booked and the other open.',
    'v_source_reliability.upstream_host', 'Agency host (mirrors excluded: they are graded as their upstream).',
    'v_source_reliability.outcomes_graded', 'Answered inquiries for villas this host lists, with a read before the inquiry.',
    'v_source_reliability.outcomes_matched', 'Of those, answers that matched the host''s calendar.',
    'v_source_reliability.match_pct', 'outcomes_matched / outcomes_graded, percent; null until graded.',
    'v_contact_yield.contact_key', 'org:<organization id> or host:<host code>.',
    'v_contact_yield.inquiries', 'Inquiries sent to the contact.',
    'v_contact_yield.replied', 'Inquiries with an answer other than no_reply.',
    'v_contact_yield.reply_rate_pct', 'replied / inquiries, percent.',
    'v_contact_yield.median_reply_hours', 'Median hours from asked_at to the first answer.');
BEGIN
  FOR r IN
    SELECT c.relname AS view_name, a.attname AS col
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    WHERE n.nspname = 'island' AND c.relkind = 'v'
  LOOP
    v_text := derived ->> (r.view_name || '.' || r.col);
    IF v_text IS NULL THEN
      SELECT col_description(t.oid, a.attnum) INTO v_text
      FROM pg_class t JOIN pg_namespace tn ON tn.oid = t.relnamespace
      JOIN pg_attribute a ON a.attrelid = t.oid AND a.attname = r.col
      WHERE ((tn.nspname = 'island' AND t.relname IN ('house', 'calendar_read', 'villa', 'host', 'inquiry'))
             OR (tn.nspname = 'public' AND t.relname = 'properties'))
        AND col_description(t.oid, a.attnum) IS NOT NULL
      ORDER BY array_position(ARRAY['house', 'calendar_read', 'villa', 'properties', 'host', 'inquiry'], t.relname::text)
      LIMIT 1;
    END IF;
    IF v_text IS NULL THEN
      RAISE EXCEPTION 'island view column %.% has no comment', r.view_name, r.col;
    END IF;
    EXECUTE format('COMMENT ON COLUMN island.%I.%I IS %L', r.view_name, r.col, v_text);
  END LOOP;
END
$$;

GRANT SELECT ON ALL TABLES IN SCHEMA island TO service_role;

-- ---------------------------------------------------------------------------------------------------------
-- civic.v_open_notices: one row per consultation (buyer_ref), not one per source record.
-- 2026-12-08: 26MF27 appeared three times (two BOAMP notices and the buyer-profile listing) with two deadlines.
DROP VIEW civic.v_open_notices;
CREATE VIEW civic.v_open_notices WITH (security_invoker = true) AS
WITH n AS (
  SELECT c.*, le.siren AS buyer_siren,
         CASE WHEN c.buyer_ref IS NOT NULL THEN 'ref:' || c.buyer_ref
              ELSE 'rec:' || c.source_code || ':' || c.source_id END AS fold_key
  FROM civic.contract c
  LEFT JOIN civic.legal_entity le ON le.id = c.buyer_entity_id
  WHERE c.stage = 'notice'
), g AS (
  SELECT n.fold_key,
         min(n.deadline_at) AS deadline_min,
         max(n.deadline_at) AS deadline_max,
         count(DISTINCT n.deadline_at) AS n_deadlines,
         count(DISTINCT n.source_code || ':' || n.source_id) AS n_records,
         array_agg(DISTINCT n.source_code || ':' || n.source_id) AS member_records,
         count(DISTINCT civic.lot_norm(n.lot_no)) FILTER (WHERE n.lot_no <> '') AS n_lots,
         min(n.published_on) AS first_published_on,
         max(n.buyer_siren) AS any_buyer_siren
  FROM n
  GROUP BY n.fold_key
  HAVING max(n.deadline_at) > now()
), rep AS (
  SELECT DISTINCT ON (n.fold_key) n.*
  FROM n
  ORDER BY n.fold_key, n.published_on DESC NULLS LAST,
           CASE n.source_code WHEN 'boamp' THEN 1 WHEN 'marches_securises' THEN 2 WHEN 'ted' THEN 3 WHEN 'place' THEN 4 ELSE 5 END,
           civic.lot_norm(n.lot_no), n.id
)
SELECT g.fold_key,
       rep.buyer_ref,
       rep.buyer_entity_id,
       coalesce(rep.buyer_siren, g.any_buyer_siren) AS buyer_siren,
       rep.buyer_name,
       rep.object, rep.cpv, rep.nature, rep.contract_form, rep.procedure,
       rep.published_on,
       g.first_published_on,
       rep.deadline_at,
       g.deadline_min,
       g.deadline_max,
       (g.n_deadlines > 1) AS deadline_disagrees,
       (SELECT jsonb_agg(DISTINCT jsonb_build_object('record', x.source_code || ':' || x.source_id, 'published_on', x.published_on,
                                                     'deadline_at', x.deadline_at))
          FROM n x WHERE x.fold_key = g.fold_key) AS deadlines,
       rep.duration_months, rep.renewals, rep.url,
       g.n_records,
       g.member_records,
       g.n_lots,
       (SELECT jsonb_agg(DISTINCT jsonb_build_object('lot', civic.lot_norm(x.lot_no), 'lot_title', x.lot_title))
          FROM n x WHERE x.fold_key = g.fold_key AND x.lot_no <> '') AS lots,
       (SELECT jsonb_agg(jsonb_build_object('record', x.source_code || ':' || x.source_id, 'lot', civic.lot_norm(x.lot_no),
                                            'kind', a.kind, 'amount_eur', a.amount_eur, 'basis', a.basis,
                                            'period_scope', a.period_scope, 'period_no', a.period_no)
                         ORDER BY x.source_code, x.source_id, civic.lot_norm(x.lot_no), a.kind, a.period_scope, a.period_no)
          FROM n x JOIN civic.amount a ON a.contract_id = x.id WHERE x.fold_key = g.fold_key) AS amounts
FROM g
JOIN rep ON rep.fold_key = g.fold_key;
COMMENT ON VIEW civic.v_open_notices IS 'One row per open consultation: notice records (every source, every lot) folded on buyer_ref (records without one stand alone), kept while the latest deadline any member states is still ahead. Descriptive fields and deadline_at come from the most recently published member (then BOAMP > buyer profile > TED > PLACE). When members state different deadlines, deadline_disagrees is true and deadlines lists each record''s; nothing picks the right one. Amounts of every member are listed, never added.';
COMMENT ON COLUMN civic.v_open_notices.fold_key IS 'ref:<buyer_ref>, or rec:<source>:<source_id> for a notice without buyer_ref.';
COMMENT ON COLUMN civic.v_open_notices.buyer_ref IS 'Buyer''s consultation reference (e.g. 26MF27).';
COMMENT ON COLUMN civic.v_open_notices.buyer_entity_id IS 'Buyer legal entity of the representative record.';
COMMENT ON COLUMN civic.v_open_notices.buyer_siren IS 'Buyer SIREN of the representative record, else of any member.';
COMMENT ON COLUMN civic.v_open_notices.buyer_name IS 'Buyer name as published on the representative record.';
COMMENT ON COLUMN civic.v_open_notices.object IS 'Object of the consultation (representative record).';
COMMENT ON COLUMN civic.v_open_notices.cpv IS 'Main CPV (representative record).';
COMMENT ON COLUMN civic.v_open_notices.nature IS 'Type of purchase (representative record).';
COMMENT ON COLUMN civic.v_open_notices.contract_form IS 'Contract form (representative record).';
COMMENT ON COLUMN civic.v_open_notices.procedure IS 'Procedure (representative record).';
COMMENT ON COLUMN civic.v_open_notices.published_on IS 'Publication date of the representative (most recently published) record.';
COMMENT ON COLUMN civic.v_open_notices.first_published_on IS 'Earliest publication date among members.';
COMMENT ON COLUMN civic.v_open_notices.deadline_at IS 'Offer deadline stated by the representative record.';
COMMENT ON COLUMN civic.v_open_notices.deadline_min IS 'Earliest deadline any member states.';
COMMENT ON COLUMN civic.v_open_notices.deadline_max IS 'Latest deadline any member states.';
COMMENT ON COLUMN civic.v_open_notices.deadline_disagrees IS 'Members state more than one deadline.';
COMMENT ON COLUMN civic.v_open_notices.deadlines IS 'Each member record''s publication date and deadline: [{record, published_on, deadline_at}].';
COMMENT ON COLUMN civic.v_open_notices.duration_months IS 'Duration in months (representative record).';
COMMENT ON COLUMN civic.v_open_notices.renewals IS 'Renewal periods (representative record).';
COMMENT ON COLUMN civic.v_open_notices.url IS 'Public page of the representative record.';
COMMENT ON COLUMN civic.v_open_notices.n_records IS 'Source records folded into the consultation.';
COMMENT ON COLUMN civic.v_open_notices.member_records IS 'Those records as source:source_id.';
COMMENT ON COLUMN civic.v_open_notices.n_lots IS 'Distinct normalised lots across members (0 when none publishes lots).';
COMMENT ON COLUMN civic.v_open_notices.lots IS 'Distinct lots: [{lot, lot_title}].';
COMMENT ON COLUMN civic.v_open_notices.amounts IS 'Every amount of every member: [{record, lot, kind, amount_eur, basis, period_scope, period_no}]; not added together.';
GRANT SELECT ON civic.v_open_notices TO service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;
