-- Two lander-side gaps from the island audit (2026-12-10, live 15:55Z).
--
-- A. island.host -> public.organizations. 26 of 41 hosts had no organization_id: island_link_hosts matched an
--    organisation by the host part of its website alone, so every villa organisation on an agency's site
--    (sibarth.com/all-villas/...) made the match ambiguous and nothing was linked. The writer now takes an explicit
--    organization_id the lander resolved (it must exist), and otherwise matches only organisations whose website is
--    the domain root. One organisation per host: UNIQUE partial index on host.organization_id.
--
-- J. Stays are capacity units (capacity/units.csv): an island.villa key, an Airbnb-only group (abg:...) or an agency
--    listing with no villa (agency:...). 85 of 170 booking events had no villa and no keyed unit.
--    - island.unit kind 'stay' (owner columns stay empty: villa owners are never named; the unit is reached through
--      its listings).
--    - island.unit_property(unit_id, property_id): the listings a stay unit reads, resolved from (host, URL) by the
--      writer, never built from strings at read time.
--    - island.unit_villa(unit_id): the villa fold, one row per stay unit, stored by the writer: matched (by villa key, through the
--      villa supersede chain, or by the one villa its listings' current listing_villa edges name), ambiguous (several) or unmatched.
--    - island.booking_event.unit_id -> island.unit, set from unit_key by a BEFORE INSERT trigger and backfilled by
--      the edge writer.
--    The feed's villa_id falls back to the stored fold, with the match status appended as villa_match.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

-- ------------------------------------------------------------------------------------------------- A: host -> org
CREATE OR REPLACE FUNCTION public.island_link_hosts(p jsonb)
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
    IF nullif(r->>'organization_id', '') IS NOT NULL THEN
      SELECT o.id INTO v_org FROM public.organizations o WHERE o.id = (r->>'organization_id')::uuid;
      IF v_org IS NULL THEN
        RAISE EXCEPTION 'island_link_hosts: unknown organization % for host %', r->>'organization_id', r->>'code'
          USING ERRCODE = '23503';
      END IF;
    ELSE
      -- the one organisation whose website is the domain root (a page under the domain is a villa, not the agency)
      SELECT CASE WHEN count(*) = 1 THEN min(o.id::text)::uuid END INTO v_org
      FROM public.organizations o
      WHERE nullif(r->>'domain', '') IS NOT NULL
        AND regexp_replace(lower(coalesce(o.website, '')), '^https?://(www\.)?', '') IN (r->>'domain', (r->>'domain') || '/');
    END IF;
    UPDATE island.host h SET
      domain = nullif(r->>'domain', ''),
      siren = nullif(r->>'siren', ''),
      registry_name = nullif(r->>'registry_name', ''),
      organization_id = coalesce(v_org, h.organization_id),
      legal_entity_id = (SELECT le.id FROM civic.legal_entity le WHERE le.siren = nullif(r->>'siren', '')),
      linked_at = now()
    WHERE h.code = r->>'code'
      AND (h.domain, h.siren, h.registry_name, h.organization_id, h.legal_entity_id) IS DISTINCT FROM
          (nullif(r->>'domain', ''), nullif(r->>'siren', ''), nullif(r->>'registry_name', ''), coalesce(v_org, h.organization_id),
           (SELECT le.id FROM civic.legal_entity le WHERE le.siren = nullif(r->>'siren', '')));
    n := n + 1;
  END LOOP;
  SELECT count(organization_id), count(legal_entity_id) INTO n_org, n_le FROM island.host;
  RETURN jsonb_build_object('hosts', n, 'with_organization', n_org, 'with_legal_entity', n_le);
END
$$;
COMMENT ON FUNCTION public.island_link_hosts(jsonb) IS 'Sanctioned writer for island.host link columns. p = [{code, domain, siren, registry_name, organization_id?}]. organization_id, when given, must exist and wins; otherwise the one organisation whose website is the domain root. A link once made is kept when a later run resolves none. service_role only.';
REVOKE ALL ON FUNCTION public.island_link_hosts(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_link_hosts(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_link_hosts(jsonb) TO service_role;

CREATE UNIQUE INDEX host_organization_id_uniq ON island.host (organization_id) WHERE organization_id IS NOT NULL;

-- ------------------------------------------------------------------------------------------------- J: stay units
ALTER TABLE island.unit DROP CONSTRAINT unit_kind_check;
ALTER TABLE island.unit ADD CONSTRAINT unit_kind_check
  CHECK (kind IN ('stay', 'table_shift', 'car', 'boat', 'seat', 'ticket', 'service', 'person_service', 'room'));
ALTER TABLE island.unit DROP CONSTRAINT unit_owner;
ALTER TABLE island.unit ADD CONSTRAINT unit_owner CHECK (kind = 'stay' OR org_id IS NOT NULL OR person_id IS NOT NULL);
COMMENT ON COLUMN island.unit.kind IS 'stay (a rental capacity unit: villa, Airbnb-only group, agency listing) | table_shift | car | boat | seat | ticket | service | person_service | room.';
COMMENT ON COLUMN island.unit.org_id IS 'Organisation that sells the unit (venue, renter). Empty for stay units: they are reached through their listings (island.unit_property), and villa owners are never named.';

CREATE TABLE island.unit_property (
  unit_id      uuid NOT NULL REFERENCES island.unit(id) ON DELETE RESTRICT,
  property_id  uuid NOT NULL REFERENCES public.properties(id) ON DELETE RESTRICT,
  host         text NOT NULL REFERENCES island.host(code),
  listing_key  text NOT NULL CHECK (listing_key <> ''),
  document_id  uuid NOT NULL REFERENCES island.document(id),
  landed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (unit_id, property_id)
);
CREATE INDEX unit_property_property_idx ON island.unit_property (property_id);
COMMENT ON TABLE island.unit_property IS 'Edge: a stay unit reads these listings (public.properties). Resolved by island_land_unit_properties from (host, listing URL) as the capacity file names them.';
COMMENT ON COLUMN island.unit_property.unit_id IS 'The stay unit.';
COMMENT ON COLUMN island.unit_property.property_id IS 'A listing of the unit.';
COMMENT ON COLUMN island.unit_property.host IS 'The listing''s host (island.host code).';
COMMENT ON COLUMN island.unit_property.listing_key IS 'The rate key the listing is filed under (its listing file''s villa_key: a villa key groups every agency listing of one villa into one rate table), else the capacity key that named it.';
COMMENT ON COLUMN island.unit_property.document_id IS 'Witness: the capacity units file.';
COMMENT ON COLUMN island.unit_property.landed_at IS 'When the edge was written.';

CREATE TABLE island.unit_villa (
  unit_id       uuid PRIMARY KEY REFERENCES island.unit(id) ON DELETE RESTRICT,
  villa_id      uuid REFERENCES island.villa(id) ON DELETE RESTRICT,
  status        text NOT NULL CHECK (status IN ('matched', 'ambiguous', 'unmatched')),
  method        text CHECK (method IN ('unit_key', 'listing_villa')),
  n_properties  integer NOT NULL CHECK (n_properties >= 0),
  n_villas      integer NOT NULL CHECK (n_villas >= 0),
  computed_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unit_villa_status CHECK ((status = 'matched') = (villa_id IS NOT NULL) AND (status = 'matched') = (method IS NOT NULL))
);
CREATE INDEX unit_villa_villa_idx ON island.unit_villa (villa_id);
COMMENT ON TABLE island.unit_villa IS 'Fold: the villa of each stay unit, one row per unit, rewritten by island_land_unit_properties. matched by the unit key being a villa key, or by the one villa named by the current listing_villa edges of its listings; ambiguous when they name several; unmatched when none.';
COMMENT ON COLUMN island.unit_villa.unit_id IS 'The stay unit.';
COMMENT ON COLUMN island.unit_villa.villa_id IS 'The villa, when matched.';
COMMENT ON COLUMN island.unit_villa.status IS 'matched | ambiguous | unmatched.';
COMMENT ON COLUMN island.unit_villa.method IS 'unit_key (the unit key is the villa key) | listing_villa (its listings name one villa).';
COMMENT ON COLUMN island.unit_villa.n_properties IS 'Listings of the unit (island.unit_property).';
COMMENT ON COLUMN island.unit_villa.n_villas IS 'Distinct villas its listings name.';
COMMENT ON COLUMN island.unit_villa.computed_at IS 'When the fold was computed.';

ALTER TABLE island.unit_property ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.unit_villa ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON island.unit_property, island.unit_villa TO service_role;

ALTER TABLE island.booking_event ADD COLUMN unit_id uuid REFERENCES island.unit(id) ON DELETE RESTRICT;
CREATE INDEX booking_event_unit_idx ON island.booking_event (unit_id);
COMMENT ON COLUMN island.booking_event.unit_id IS 'The stay unit (island.unit, kind stay) named by unit_key; set on insert, backfilled when the unit lands later.';

CREATE FUNCTION island.booking_event_set_unit()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.unit_id IS NULL THEN
    SELECT u.id INTO NEW.unit_id FROM island.unit u WHERE u.unit_key = NEW.unit_key;
  END IF;
  RETURN NEW;
END
$$;
COMMENT ON FUNCTION island.booking_event_set_unit() IS 'BEFORE INSERT on island.booking_event: unit_id from unit_key when the unit exists.';
CREATE TRIGGER booking_event_set_unit BEFORE INSERT ON island.booking_event
  FOR EACH ROW EXECUTE FUNCTION island.booking_event_set_unit();

CREATE FUNCTION island.norm_url(u text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path = ''
AS $$
  SELECT rtrim(regexp_replace(regexp_replace(lower(btrim(u)), '^https?://(www[0-9]?\.)?', ''), '[?#].*$', ''), '/')
$$;
COMMENT ON FUNCTION island.norm_url(text) IS 'Listing URL compared without scheme, www, query, fragment or trailing slash.';

CREATE FUNCTION public.island_land_unit_properties(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n_edges int; n_unres int; n_fold int; n_be int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_unit_properties: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_unit_properties', true);
  CREATE TEMP TABLE _up ON COMMIT DROP AS
  SELECT x.unit_key, x.host, island.norm_url(x.url) AS nu, x.listing_key, x.document_id, u.id AS unit_id
  FROM jsonb_to_recordset(p) AS x(unit_key text, host text, url text, listing_key text, document_id uuid)
  LEFT JOIN island.unit u ON u.unit_key = x.unit_key AND u.kind = 'stay';
  IF EXISTS (SELECT 1 FROM _up WHERE unit_id IS NULL) THEN
    RAISE EXCEPTION 'island_land_unit_properties: unknown stay unit %', (SELECT min(unit_key) FROM _up WHERE unit_id IS NULL)
      USING ERRCODE = '23503';
  END IF;

  CREATE TEMP TABLE _pr ON COMMIT DROP AS
  SELECT pr.id, pr.listing_host AS host, island.norm_url(k.u) AS nu
  FROM public.properties pr
  CROSS JOIN LATERAL (VALUES (pr.listing_key), (pr.source_url)) k(u)
  WHERE pr.listing_host IN (SELECT DISTINCT host FROM _up) AND k.u IS NOT NULL;
  CREATE TEMP TABLE _res ON COMMIT DROP AS
  SELECT DISTINCT b.unit_id, pr.id AS property_id, b.host, b.listing_key, b.document_id
  FROM _up b JOIN _pr pr ON pr.host = b.host AND pr.nu = b.nu;
  SELECT count(*) INTO n_unres FROM _up b
  WHERE NOT EXISTS (SELECT 1 FROM _pr pr WHERE pr.host = b.host AND pr.nu = b.nu);

  INSERT INTO island.unit_property (unit_id, property_id, host, listing_key, document_id)
  SELECT DISTINCT ON (unit_id, property_id) unit_id, property_id, host, listing_key, document_id FROM _res
  ORDER BY unit_id, property_id, listing_key
  ON CONFLICT (unit_id, property_id) DO NOTHING;
  GET DIAGNOSTICS n_edges = ROW_COUNT;

  -- villa fold for the units in the payload
  INSERT INTO island.unit_villa AS t (unit_id, villa_id, status, method, n_properties, n_villas, computed_at)
  SELECT u.id,
         CASE WHEN vk.id IS NOT NULL THEN island.villa_current(vk.id) WHEN f.n_villas = 1 THEN f.one_villa END,
         CASE WHEN vk.id IS NOT NULL OR f.n_villas = 1 THEN 'matched' WHEN f.n_villas > 1 THEN 'ambiguous' ELSE 'unmatched' END,
         CASE WHEN vk.id IS NOT NULL THEN 'unit_key' WHEN f.n_villas = 1 THEN 'listing_villa' END,
         f.n_properties, CASE WHEN vk.id IS NOT NULL THEN 1 ELSE f.n_villas END, now()
  FROM (SELECT DISTINCT unit_id FROM _up
        UNION  -- a stay unit none of whose listings resolved still gets its explicit row
        SELECT u0.id FROM island.unit u0
        WHERE u0.kind = 'stay' AND NOT EXISTS (SELECT 1 FROM island.unit_villa x WHERE x.unit_id = u0.id)) d
  JOIN island.unit u ON u.id = d.unit_id
  LEFT JOIN island.villa vk ON vk.villa_key = u.unit_key
  CROSS JOIN LATERAL (
    SELECT count(DISTINCT up.property_id)::int AS n_properties,
           count(DISTINCT lv.villa_id)::int AS n_villas,
           min(lv.villa_id::text)::uuid AS one_villa
    FROM island.unit_property up
    LEFT JOIN island.listing_villa lv ON lv.property_id = up.property_id AND lv.superseded_by IS NULL AND lv.villa_id IS NOT NULL
    WHERE up.unit_id = u.id
  ) f
  ON CONFLICT (unit_id) DO UPDATE SET villa_id = EXCLUDED.villa_id, status = EXCLUDED.status, method = EXCLUDED.method,
    n_properties = EXCLUDED.n_properties, n_villas = EXCLUDED.n_villas, computed_at = EXCLUDED.computed_at
  WHERE (t.villa_id, t.status, t.method, t.n_properties, t.n_villas)
    IS DISTINCT FROM (EXCLUDED.villa_id, EXCLUDED.status, EXCLUDED.method, EXCLUDED.n_properties, EXCLUDED.n_villas);
  GET DIAGNOSTICS n_fold = ROW_COUNT;

  UPDATE island.booking_event e SET unit_id = u.id
  FROM island.unit u WHERE e.unit_id IS NULL AND u.unit_key = e.unit_key;
  GET DIAGNOSTICS n_be = ROW_COUNT;

  RETURN jsonb_build_object('seen', jsonb_array_length(p), 'edges_inserted', n_edges, 'urls_without_listing', n_unres,
                            'unit_villa_written', n_fold, 'booking_events_linked', n_be);
END
$$;
COMMENT ON FUNCTION public.island_land_unit_properties(jsonb) IS 'Sanctioned writer for island.unit_property and the island.unit_villa fold. p = [{unit_key (a stay unit), host, url, listing_key, document_id}]. Resolves each URL to the host''s listing in public.properties (listing_key or source_url, island.norm_url), inserts the edges, refolds unit_villa for the units in the payload and links booking events to their unit. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_unit_properties(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_land_unit_properties(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_unit_properties(jsonb) TO service_role;

-- Feed: villa from the stored fold when the unit key is not a villa key; match status appended.
CREATE OR REPLACE VIEW public.v_island_booking_feed AS
SELECT e.id AS event_id, e.unit_key AS unit_id, coalesce(e.villa_id, uv.villa_id) AS villa_id, e.unit_kind, e.area, e.bedrooms,
       e.night_start, e.night_end, e.nights, e.change,
       e.value_usd, e.value_is_estimate, e.value_rate_source AS rate_source, e.value_method,
       e.seen_by AS first_seen_by, e.observed_on,
       (e.observed_on::timestamp AT TIME ZONE 'America/St_Barthelemy') AS observed_at,
       CASE WHEN e.villa_id IS NOT NULL THEN 'matched' ELSE coalesce(uv.status, 'unmatched') END AS villa_match
FROM island.booking_event e
LEFT JOIN island.unit_villa uv ON uv.unit_id = e.unit_id
WHERE e.superseded_at IS NULL;
COMMENT ON VIEW public.v_island_booking_feed IS 'Live stays that turned booked or released between two daily calendar snapshots (a re-read day replaces its earlier stays), with their value estimate and villa (direct, or through the stay unit''s listings: villa_match). first_seen_by = the calendars that showed the flip. No names.';
COMMENT ON COLUMN public.v_island_booking_feed.villa_id IS 'island.villa id: the unit key''s villa, or the one villa the stay unit''s listings name (island.unit_villa).';
COMMENT ON COLUMN public.v_island_booking_feed.villa_match IS 'matched | ambiguous (its listings name several villas) | unmatched.';

COMMIT;

NOTIFY pgrst, 'reload schema';
