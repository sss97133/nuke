-- Parcel and owner edges as foreign keys.
--
-- Parcels: villa, dvf_row, building and unit named their cadastral parcel in text with no
-- foreign key to island.parcel. Measured 2026-12-10: building 8,546 parcels, 0 orphans;
-- house 3,892, 0 orphans; unit 0; villa 525, 19 orphans; dvf_row 1,632, 140 orphans. The clean
-- ones are validated; villa and dvf_row are NOT VALID (new rows are checked, the orphans stay
-- as landed until their parcels land or the parcel is corrected through the lander).
--
-- Owner: villa.owner_siren and sale_owner_link.owner_siren were text. Each gains
-- owner_legal_entity_id -> civic.legal_entity, set on insert or siren change by a trigger, and
-- for rows landed before their legal entity by island_link_owner_entities(). Owner fields stay
-- private: the island schema is not granted to anon or authenticated, and no anon-readable view
-- or function reads them.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

ALTER TABLE island.building ADD CONSTRAINT building_parcel_fkey
  FOREIGN KEY (parcel) REFERENCES island.parcel(parcel) ON DELETE RESTRICT;
ALTER TABLE island.house ADD CONSTRAINT house_parcel_fkey
  FOREIGN KEY (parcel) REFERENCES island.parcel(parcel) ON DELETE RESTRICT;
ALTER TABLE island.unit ADD CONSTRAINT unit_parcel_fkey
  FOREIGN KEY (parcel) REFERENCES island.parcel(parcel) ON DELETE RESTRICT;
ALTER TABLE island.villa ADD CONSTRAINT villa_parcel_fkey
  FOREIGN KEY (parcel) REFERENCES island.parcel(parcel) ON DELETE RESTRICT NOT VALID;
ALTER TABLE island.dvf_row ADD CONSTRAINT dvf_row_parcel_fkey
  FOREIGN KEY (parcel) REFERENCES island.parcel(parcel) ON DELETE RESTRICT NOT VALID;

CREATE INDEX IF NOT EXISTS villa_parcel_idx ON island.villa (parcel) WHERE parcel IS NOT NULL;
CREATE INDEX IF NOT EXISTS dvf_row_parcel_idx ON island.dvf_row (parcel) WHERE parcel IS NOT NULL;
CREATE INDEX IF NOT EXISTS building_parcel_idx ON island.building (parcel) WHERE parcel IS NOT NULL;

ALTER TABLE island.villa
  ADD COLUMN owner_legal_entity_id uuid REFERENCES civic.legal_entity(id) ON DELETE SET NULL;
ALTER TABLE island.sale_owner_link
  ADD COLUMN owner_legal_entity_id uuid REFERENCES civic.legal_entity(id) ON DELETE SET NULL;
CREATE INDEX villa_owner_legal_entity_idx ON island.villa (owner_legal_entity_id) WHERE owner_legal_entity_id IS NOT NULL;
CREATE INDEX sale_owner_link_owner_legal_entity_idx ON island.sale_owner_link (owner_legal_entity_id) WHERE owner_legal_entity_id IS NOT NULL;
COMMENT ON COLUMN island.villa.owner_legal_entity_id IS 'Private. The owning company (civic.legal_entity) by owner_siren. Never exposed to anon.';
COMMENT ON COLUMN island.sale_owner_link.owner_legal_entity_id IS 'Private. The buying company (civic.legal_entity) by owner_siren.';

CREATE FUNCTION island.owner_legal_entity_resolve() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  NEW.owner_legal_entity_id := (SELECT le.id FROM civic.legal_entity le WHERE le.siren = NEW.owner_siren);
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION island.owner_legal_entity_resolve() FROM PUBLIC;

CREATE TRIGGER villa_owner_legal_entity
  BEFORE INSERT OR UPDATE OF owner_siren ON island.villa
  FOR EACH ROW EXECUTE FUNCTION island.owner_legal_entity_resolve();
CREATE TRIGGER sale_owner_link_owner_legal_entity
  BEFORE INSERT OR UPDATE OF owner_siren ON island.sale_owner_link
  FOR EACH ROW EXECUTE FUNCTION island.owner_legal_entity_resolve();

CREATE FUNCTION public.island_link_owner_entities() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n_villa int; n_sale int;
BEGIN
  PERFORM set_config('app.writer', 'island_link_owner_entities', true);
  UPDATE island.villa v SET owner_legal_entity_id = le.id
    FROM civic.legal_entity le
   WHERE le.siren = v.owner_siren AND v.owner_legal_entity_id IS DISTINCT FROM le.id;
  GET DIAGNOSTICS n_villa = ROW_COUNT;
  UPDATE island.sale_owner_link s SET owner_legal_entity_id = le.id
    FROM civic.legal_entity le
   WHERE le.siren = s.owner_siren AND s.owner_legal_entity_id IS DISTINCT FROM le.id;
  GET DIAGNOSTICS n_sale = ROW_COUNT;
  RETURN jsonb_build_object(
    'villas_linked', n_villa, 'sales_linked', n_sale,
    'villas_with_entity', (SELECT count(owner_legal_entity_id) FROM island.villa),
    'villas_with_siren', (SELECT count(owner_siren) FROM island.villa),
    'sales_with_entity', (SELECT count(owner_legal_entity_id) FROM island.sale_owner_link),
    'sales_with_siren', (SELECT count(owner_siren) FROM island.sale_owner_link));
END
$$;
REVOKE ALL ON FUNCTION public.island_link_owner_entities() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_link_owner_entities() FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_link_owner_entities() TO service_role;
COMMENT ON FUNCTION public.island_link_owner_entities() IS 'Sanctioned writer: sets owner_legal_entity_id on island.villa and island.sale_owner_link from owner_siren, for rows landed before their legal entity. Idempotent. service_role only.';
