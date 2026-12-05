-- Issuer of the original card design. The photo and the vehicle's manufacturer
-- retain their independent credit zones. No print editions or copies are seeded.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '8s';

CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE public.card_design_imprints (
  design_key text NOT NULL,
  frame_key text NOT NULL REFERENCES public.card_frames(key),
  issuer_mark text NOT NULL CHECK (btrim(issuer_mark) <> ''),
  rights_holder text NOT NULL CHECK (btrim(rights_holder) <> ''),
  publication_year integer NOT NULL CHECK (publication_year BETWEEN 1900 AND 9999),
  design_source_url text NOT NULL CHECK (design_source_url LIKE 'https://%'),
  rights_url text NOT NULL CHECK (rights_url LIKE 'https://%'),
  PRIMARY KEY (design_key,frame_key)
);
ALTER TABLE public.card_design_imprints ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.card_design_imprints FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.card_design_imprints TO anon,authenticated,service_role;
CREATE POLICY published_card_designs ON public.card_design_imprints FOR SELECT USING (true);
INSERT INTO public.card_design_imprints
SELECT 'nuke-frame-2026-v1', f.key, 'NUKE', 'NUKE LTD', 2026,
       'https://github.com/sss97133/nuke/commit/e8e2ae42d69ded4b4a7573c974d768ec408056a5',
       'https://nuke.ag/TERMS_OF_SERVICE.md'
FROM public.card_frames f WHERE f.key IN ('house','creature','battle','stages','tech','arcane');

-- These are published issuer records. A run groups identical printed faces of
-- ONE vehicle, with the finished artwork fingerprint frozen at print time.
CREATE TABLE private.card_print_editions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  design_key text NOT NULL,
  frame_key text NOT NULL,
  set_code text NOT NULL CHECK (btrim(set_code) <> ''),
  edition_code text NOT NULL CHECK (btrim(edition_code) <> ''),
  edition_name text NOT NULL CHECK (btrim(edition_name) <> ''),
  first_edition boolean NOT NULL,
  released_on date NOT NULL,
  edition_source_url text NOT NULL CHECK (edition_source_url LIKE 'https://%'),
  withdrawn_at timestamptz,
  FOREIGN KEY (design_key,frame_key) REFERENCES public.card_design_imprints(design_key,frame_key),
  UNIQUE (design_key,frame_key,set_code,edition_code)
);
CREATE TABLE private.card_print_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  edition_id uuid NOT NULL REFERENCES private.card_print_editions(id),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  run_code text NOT NULL CHECK (btrim(run_code) <> ''),
  run_size integer CHECK (run_size > 0),
  artwork_url text NOT NULL CHECK (artwork_url LIKE 'https://%'),
  artwork_sha256 text NOT NULL CHECK (artwork_sha256 ~ '^[a-f0-9]{64}$'),
  printed_on date NOT NULL,
  run_source_url text NOT NULL CHECK (run_source_url LIKE 'https://%'),
  withdrawn_at timestamptz,
  UNIQUE (edition_id,vehicle_id,run_code)
);
CREATE INDEX card_print_runs_vehicle_idx ON private.card_print_runs(vehicle_id);
CREATE TABLE private.card_print_copies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id uuid NOT NULL REFERENCES private.card_print_runs(id),
  serial_no integer NOT NULL CHECK (serial_no > 0),
  issued_on date NOT NULL,
  issue_source_url text NOT NULL CHECK (issue_source_url LIKE 'https://%'),
  withdrawn_at timestamptz,
  UNIQUE (run_id,serial_no)
);
-- Stable identity, dates, measurements and source pointers are insert-only for
-- application roles. A publisher can withdraw an erroneous receipt from reads.
CREATE FUNCTION private.validate_card_print_copy() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE printed date; edition_released date; numbered_through integer;
BEGIN
  SELECT r.printed_on,e.released_on,r.run_size INTO STRICT printed,edition_released,numbered_through
  FROM private.card_print_runs r JOIN private.card_print_editions e ON e.id=r.edition_id
  WHERE r.id=NEW.run_id AND r.withdrawn_at IS NULL AND e.withdrawn_at IS NULL;
  IF NEW.serial_no > numbered_through OR NEW.issued_on < greatest(printed,edition_released) THEN
    RAISE EXCEPTION 'Copy falls outside its documented issue date or serial range' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.validate_card_print_copy() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER validate_card_print_copy BEFORE INSERT ON private.card_print_copies
FOR EACH ROW EXECUTE FUNCTION private.validate_card_print_copy();

ALTER TABLE private.card_print_editions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.card_print_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.card_print_copies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.card_print_editions,private.card_print_runs,private.card_print_copies FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON private.card_print_editions,private.card_print_runs,private.card_print_copies TO anon,authenticated,service_role;
GRANT USAGE ON SCHEMA private TO service_role;
GRANT INSERT,UPDATE(withdrawn_at) ON private.card_print_editions,private.card_print_runs,private.card_print_copies TO service_role;
CREATE POLICY visible_editions ON private.card_print_editions FOR SELECT
  USING (withdrawn_at IS NULL AND released_on <= CURRENT_DATE);
CREATE POLICY visible_runs ON private.card_print_runs FOR SELECT USING (
  withdrawn_at IS NULL AND printed_on <= CURRENT_DATE
  AND EXISTS (SELECT FROM private.card_print_editions e WHERE e.id=card_print_runs.edition_id)
  AND EXISTS (SELECT FROM public.vehicles v WHERE v.id=card_print_runs.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
              AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
);
CREATE POLICY visible_copies ON private.card_print_copies FOR SELECT USING (
  withdrawn_at IS NULL AND issued_on <= CURRENT_DATE AND EXISTS (SELECT FROM private.card_print_runs r WHERE r.id=card_print_copies.run_id)
);

-- A live card always receives its own design's credit. Only a caller holding an
-- exact copy ID can display edition/serial; the catalogue ordinal n/N is unrelated.
CREATE FUNCTION public.card_print_credit(p_design_key text,p_frame_key text,p_vehicle_id uuid,p_copy_id uuid DEFAULT NULL)
RETURNS TABLE(design_key text,frame_key text,issuer_mark text,rights_holder text,publication_year integer,
  design_source_url text,rights_url text,copy_id uuid,edition_code text,edition_name text,first_edition boolean,
  run_code text,serial_no integer,run_size integer,issued_on date,issue_source_url text,
  set_code text,edition_source_url text,run_source_url text,artwork_sha256 text,artwork_url text)
LANGUAGE sql STABLE SECURITY INVOKER
BEGIN ATOMIC
  SELECT d.design_key,d.frame_key,d.issuer_mark,d.rights_holder,d.publication_year,d.design_source_url,d.rights_url,
         c.id,c.edition_code,c.edition_name,c.first_edition,c.run_code,c.serial_no,c.run_size,c.issued_on,c.issue_source_url,
         c.set_code,c.edition_source_url,c.run_source_url,c.artwork_sha256,c.artwork_url
  FROM public.card_design_imprints d LEFT JOIN LATERAL (
    SELECT i.id,e.edition_code,e.edition_name,e.first_edition,r.run_code,i.serial_no,r.run_size,i.issued_on,i.issue_source_url,
           e.set_code,e.edition_source_url,r.run_source_url,r.artwork_sha256,r.artwork_url
    FROM private.card_print_copies i JOIN private.card_print_runs r ON r.id=i.run_id
    JOIN private.card_print_editions e ON e.id=r.edition_id
    JOIN public.vehicles v ON v.id=r.vehicle_id
    WHERE i.id=p_copy_id AND r.vehicle_id=p_vehicle_id AND (e.design_key,e.frame_key)=(d.design_key,d.frame_key)
      AND i.withdrawn_at IS NULL AND r.withdrawn_at IS NULL AND e.withdrawn_at IS NULL
      AND greatest(i.issued_on,r.printed_on,e.released_on) <= CURRENT_DATE
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ) c ON true WHERE (d.design_key,d.frame_key)=(p_design_key,p_frame_key);
END;
REVOKE ALL ON FUNCTION public.card_print_credit(text,text,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_print_credit(text,text,uuid,uuid) TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.card_print_credit(text,text,uuid,uuid) IS
  'Credits the given design. Physical edition and serial appear only for an exact published copy, frame and visible vehicle. No copies are inferred or issued on read.';

INSERT INTO public.card_frame_zones (frame_key,zone_key,ord,school_element,conversion,reader,reasoning,run_id)
VALUES ('*','imprint',25,'Publisher imprint','The original maker mark and design copyright. A documented printed copy also carries its issuer edition and serial.',
        'card_print_credit: card_design_imprints → card_print_editions → card_print_runs → card_print_copies',
        'The maker identifies who designed the frame. The dated issue receipt identifies one physical copy.',
        'card-print-imprints-20261205');
INSERT INTO public.card_zone_doctrine
  (zone_key,purpose_class,purpose,shape,label_role,value_role,palette_key,capacity_lines,capacity_figures,
   overflow,absence,density_rank,tap,rule,run_id)
VALUES ('imprint','provenance','Publisher, design copyright and any documented physical issue.',
  'mark','label','spec','cell',1,1,'to_panel','omit',8,'imprint panel',
  'Keep an original NUKE imprint. At small sizes the panel carries the full credit. Print edition and serial require an exact receipt. Photo credit stays with the photograph.',
  'card-print-imprints-20261205');

INSERT INTO public.card_frame_layers
  (frame_key,layer_key,ord,zone_key,material,x_mm,y_mm,w_mm,h_mm,driven_by,reasoning,run_id)
VALUES ('*','publisher_imprint',95,'imprint','mark',0,84.8,63,3.2,'card_print_credit',
  'The publisher mark and original design credit share the bottom edge. Compact screens reserve a legible mark and open the full credit in its panel.',
  'card-print-imprints-20261205');

INSERT INTO public.card_zone_datums(zone_key,datum_key,run_id) VALUES
  ('imprint','design_credit','card-print-imprints-20261205'),
  ('imprint','print_copy','card-print-imprints-20261205');

COMMIT;
