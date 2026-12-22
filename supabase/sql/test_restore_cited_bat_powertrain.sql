-- Only for a fresh, disposable PG17 cluster. Test actual repair and revert
-- functions against synthetic relations and four pinned manifest entries.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;
CREATE TABLE public.vehicle_identifiers(kind text);
\ir ../migrations/20261103201000_profile_fix_infra_plate_rule_v1.sql
SET timezone = 'America/Los_Angeles';

CREATE TABLE cases AS
WITH cells(lot, v, child, sale, capture) AS (VALUES
    ('224290', '03ad5550-24b5-4dbf-addf-fb34fe25d67d', 'e06196c0-2961-44b3-9640-cd92f4629e40', '418f4aa5-63a9-490e-8c58-cb769658d8a6',
     '97b5a5a83f2c9f6210ea6c5a6ea2a09da54208c951a8f8a0d28dc44d336b0f15'),
    ('224336', '0bb346cf-f7d7-4947-92c4-5ccd0f269858', '8f4983a4-6897-4620-8524-ccaa73042415', 'e6a2c950-123e-471b-9962-93698c7fc524',
     '23fe2326ad9f05aa4436c9f3b81e0d437ba8c782c287b5ff0849fb9f89b94196'),
    ('224053', '80791141-b399-401a-8c31-471995afc505', '34f98708-8b34-47c4-9442-d2474e8416c7', 'eb98a4e2-f4ce-49e5-98ed-b95cf015c569',
     '39550ff1778aee21159bb1a22724ad0174d7a02ee72187ba7e47ee6f11944751'),
    ('224229', '87d6717a-c054-459a-85fd-0ad861d7bb02', 'eb23bc18-0c6a-4d13-bc20-136d6ab68767', 'e2e092e5-ba63-460f-b2c2-f59c5e95029d',
     '05cfeaf54ff6cd63ccc440c704ff8a06c21f694d653980d4c99d335b2edc53ab')
)
SELECT lot, v::uuid AS id, child::uuid AS child_id, sale::uuid AS sale_id, capture,
       gen_random_uuid() AS snapshot, gen_random_uuid() AS parent, gen_random_uuid() AS prop,
       'https://bringatrailer.com/listing/fixture-' || lot || '-57/' AS url,
       date '2025-12-20' AS sold, timestamptz '2026-01-21 01:00Z' AS captured,
       CASE lot WHEN '224336' THEN 'transmission_type' ELSE 'drivetrain_layout' END AS key,
       CASE lot WHEN '224336' THEN 'automatic' ELSE 'RWD' END AS val,
       CASE lot WHEN '224336' THEN 'Engine paired with a six-speed automatic transmission.'
         WHEN '224229' THEN 'Power to the rear wheels via a seven-speed M-DCT dual-clutch transmission.'
         ELSE 'Power to the rear wheels via a four-speed manual transaxle.' END AS quote,
       'control'::text AS fault
FROM cells;
CREATE TABLE public.vehicles AS
SELECT id, lot, true AS is_public, 'active'::text AS status, 'vehicle'::text AS listing_kind,
       NULL::timestamptz AS deleted_at, NULL::uuid AS merged_into_vehicle_id,
       NULL::uuid AS owner_id, NULL::uuid AS user_id, NULL::uuid AS created_by_user_id,
       NULL::uuid AS uploaded_by, NULL::uuid AS owner_shop_id, false AS ownership_verified,
       NULL::timestamptz AS ownership_confirmed_at, NULL::uuid AS ownership_verification_id,
       'unverified'::text AS verification_status, 'bat'::text AS listing_source,
       url AS bat_auction_url, rtrim(url,'/') AS listing_url,
       CASE WHEN lot = '224229' THEN '57' ELSE lot END AS bat_lot_number,
       'ABC123'::text AS vin, sold AS sale_date, 1000 AS sale_price,
       CASE WHEN lot = '224290' THEN '4X4' ELSE '4x4' END AS drivetrain,
       CASE lot WHEN '224336' THEN '. Equipment includes a power-retractable hardtop,'
         WHEN '224229' THEN 'and is finished in BMW Individual Fire Orange over'
         WHEN '224053' THEN 'svc manual, etc.' ELSE '4-Speed Manual' END AS transmission,
       NULL::text AS transmission_source, NULL::text AS transmission_model, NULL::text AS transmission_code
FROM cases;
ALTER TABLE public.vehicles ADD PRIMARY KEY (id);
CREATE TABLE public.vehicle_contributors(vehicle_id uuid NOT NULL REFERENCES public.vehicles(id));
CREATE VIEW public.listing_page_snapshots AS
SELECT snapshot AS id, url AS listing_url, captured AS fetched_at, 'bat'::text AS platform, true AS success,
       200 AS http_status, CASE WHEN fault = 'changed bytes' THEN 'changed' ELSE capture END AS html_sha256,
       jsonb_build_object('vehicle_id', id, 'vehicle_matched', true,
         'chassis', CASE WHEN fault = 'wrong vin' THEN 'XYZ987' ELSE 'ABC-123' END) AS metadata
FROM cases;
CREATE VIEW public.bat_listings AS
SELECT id AS vehicle_id, url AS bat_listing_url, lot AS bat_lot_number, sold AS sale_date, 1000 AS sale_price FROM cases
UNION ALL SELECT id, url, '999999', sold, 1000 FROM cases WHERE fault = 'other auction';
CREATE VIEW public.vehicle_events AS
SELECT id AS vehicle_id, 'bat'::text AS source_platform, lot AS source_listing_id, 'sold'::text AS event_status,
       url AS source_url, sold::timestamp AT TIME ZONE 'UTC' AS ended_at, 1000 AS final_price,
       CASE WHEN fault = 'other event' THEN '999999' END AS lot_number FROM cases;

CREATE VIEW public.vehicle_observations AS
SELECT o.*, c.id AS vehicle_id, c.url AS source_url, 'listing_page_snapshots:' || c.snapshot AS raw_source_ref,
       'listing_page_snapshots:' || c.snapshot AS source_identifier
FROM cases c CROSS JOIN LATERAL (VALUES
  (c.sale_id, 'sale_result', 'protected_archived_sale_observation_v1', c.sold::timestamp AT TIME ZONE 'UTC',
    false, NULL::uuid, NULL::uuid, jsonb_build_object('source_sale_receipt',jsonb_build_object(
      'snapshot_id',c.snapshot,'source_sha256',c.capture,'captured_at',c.captured,
      'vehicle_id',c.id,'outcome','sold','event_day',c.sold,'amount',1000))),
  (c.parent, 'listing', 'html_description_capture', c.captured, c.fault='old parent', NULL, NULL,
    jsonb_build_object('source_capture_sha256',c.capture)),
  (c.child_id, 'specification', 'retained_listing_property_projection_v1', c.captured, false, c.parent, c.prop,
    jsonb_build_object('source_capture_sha256',c.capture,'claim_role','listing_claim',
      'current_configuration_status','unknown','factory_configuration_status','unknown','property_key',c.key,
      'source_value',CASE WHEN fault='other sentence' THEN 'unrelated' ELSE c.quote END))
) o(id,kind,extraction_method,observed_at,is_superseded,source_observation_id,property_id,structured_data);
CREATE FUNCTION public.retained_description_property_witness(public.vehicle_observations,text)
RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('source_value',quote,'value',val) FROM cases WHERE parent=($1).id AND key=$2
$$;
CREATE FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT FROM cases WHERE parent=$1 AND prop=$2 AND child_id=$3 AND fault<>'invalid receipt')
$$;
CREATE TABLE public.field_evidence AS
SELECT gen_random_uuid() AS id, v.id AS vehicle_id, f.field_name, f.proposed_value, f.status,
       'bat_listing'::text AS source_type, 80 AS source_confidence, 'asserted'::text AS provenance_role,
       NULL::uuid AS derived_from, NULL::text AS assigned_by, NULL::timestamptz AS assigned_at,
       timestamptz '2026-03-24 08:05Z' AS extracted_at
FROM public.vehicles v CROSS JOIN LATERAL (VALUES
  ('drivetrain', v.drivetrain, 'accepted'),
  ('transmission', CASE WHEN v.lot = '224053' THEN v.transmission ELSE 'manual' END,
    CASE WHEN v.lot = '224053' THEN 'accepted' ELSE 'pending' END)
) f(field_name,proposed_value,status);
CREATE TABLE original AS SELECT id, drivetrain, transmission, bat_lot_number FROM public.vehicles;
CREATE TABLE originals AS SELECT * FROM public.field_evidence;
CREATE FUNCTION pg_temp.ok(label text, sufficient boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF sufficient IS NOT TRUE THEN RAISE EXCEPTION 'Failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

UPDATE cases SET fault=CASE lot WHEN '224290' THEN 'other auction' WHEN '224229' THEN 'changed bytes'
  WHEN '224336' THEN 'wrong vin' ELSE 'other event' END;
\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
SELECT pg_temp.ok('reject another lot, changed bytes, VIN mismatch and event mismatch',
  NOT EXISTS (SELECT FROM public.profile_fix_log));
UPDATE cases SET fault=CASE lot WHEN '224290' THEN 'old parent' WHEN '224229' THEN 'invalid receipt'
  WHEN '224336' THEN 'other sentence' ELSE 'control' END;
UPDATE public.vehicles SET user_id=id WHERE lot='224053';
\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
SELECT pg_temp.ok('reject superseded parent, invalid projection, wrong quote and user record',
  NOT EXISTS (SELECT FROM public.profile_fix_log));
UPDATE cases SET fault='control';
UPDATE public.vehicles SET user_id=NULL, owner_id=id;
\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
SELECT pg_temp.ok('never modify an owned vehicle', NOT EXISTS (SELECT FROM public.profile_fix_log));
UPDATE public.vehicles SET owner_id=NULL;
INSERT INTO public.vehicle_contributors SELECT id FROM cases;
\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
SELECT pg_temp.ok('contributors protect imported records too', NOT EXISTS (SELECT FROM public.profile_fix_log));
DELETE FROM public.vehicle_contributors;

\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
SELECT pg_temp.ok('seven field repairs, four superseded imports, no double count',
  (SELECT count(*)=11 AND count(*) FILTER (WHERE target_table='vehicles')=7
    AND count(DISTINCT run_id)=1 FROM public.profile_fix_log));
SELECT pg_temp.ok('the trim fragment is replaced, the lot comes from the auction',
  (SELECT transmission='7-Speed M-DCT Dual-Clutch' AND drivetrain='RWD' AND bat_lot_number='224229'
   FROM public.vehicles WHERE lot='224229'));
SELECT pg_temp.ok('a transmission claim alone cannot decide the drive',
  (SELECT transmission='6-Speed Automatic' AND drivetrain='4x4' FROM public.vehicles WHERE lot='224336'));
SELECT pg_temp.ok('transaxle supported, unaffected transmission unchanged',
  (SELECT count(*)=2 FROM public.vehicles WHERE lot IN ('224290','224053')
   AND transmission='4-Speed Manual' AND drivetrain='RWD'));
SELECT pg_temp.ok('literal and pending inputs preserved, only legacy status changes',
  (SELECT count(*)=8 AND bool_and(o.proposed_value=f.proposed_value)
    AND count(*) FILTER (WHERE f.status='superseded')=4
    AND bool_and(o.status<>'pending' OR f.status='pending')
   FROM originals o JOIN public.field_evidence f USING (id)));
SELECT pg_temp.ok('source and sale linked with distinct clocks, no factory or current warranty',
  (SELECT count(*)=11 AND bool_and((l.evidence->>'source_sha256'=c.capture
    AND l.evidence->>'property_observation_id'=c.child_id::text AND l.evidence->>'sale_observation_id'=c.sale_id::text
    AND l.evidence->>'source_observation_id'=c.parent::text AND l.evidence->>'source_url'=c.url
    AND (l.evidence->>'captured_at')::timestamptz=c.captured AND (l.evidence->>'sale_day')::date=c.sold
    AND l.evidence->>'current_configuration_status'='unknown'
    AND l.evidence->>'factory_configuration_status'='unknown') IS TRUE)
   FROM public.profile_fix_log l JOIN cases c ON c.id=l.vehicle_id));
SELECT public.profile_fix_revert('09a673f1-fc4c-44a3-9b52-e15057c64dbb');
SELECT pg_temp.ok('the standard rollback restores all original fields and imports',
  NOT EXISTS (SELECT * FROM original EXCEPT SELECT id,drivetrain,transmission,bat_lot_number FROM public.vehicles)
  AND NOT EXISTS (SELECT * FROM originals EXCEPT SELECT * FROM public.field_evidence));

-- An in-scope auction is insufficient when the old value or origin changed.
UPDATE public.vehicles SET transmission='New replacement', bat_lot_number=lot;
UPDATE public.field_evidence SET assigned_by='reviewer' WHERE field_name='drivetrain';
\ir ../migrations/20261222042120_restore_cited_bat_powertrain.sql
SELECT pg_temp.ok('preserve a replacement and a human-assigned drive',
  NOT EXISTS (SELECT FROM public.profile_fix_log WHERE reverted_at IS NULL));
