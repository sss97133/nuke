-- One historical batch. The review matched each archived body to its hash,
-- native lot, public subject, recorded sale and dated description. Do not
-- infer a drivetrain from a make, or a lot number from a URL suffix.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid =
    'public._pf_update(uuid,text,text,uuid,text,jsonb,uuid,jsonb,boolean)'::regprocedure
    AND NOT prosecdef AND md5(prosrc) = '3163be639722c6ac87da8bb0fe074425')
  THEN RAISE EXCEPTION 'Profile repair writer changed since review'; END IF;
END
$guard$;

-- Each row pins a lot, vehicle, typed claim, archived sale, body SHA-256,
-- bad drive value (if any) and fingerprint of the exact prose fragment.
-- The sale day and capture timestamp are independent clocks.
CREATE TEMP TABLE cited_bat_fix ON COMMIT DROP AS
WITH reviewed(lot, vehicle, child, sale, capture, former_drive, fragment_hash) AS (VALUES
    ('224290', '03ad5550-24b5-4dbf-addf-fb34fe25d67d', 'e06196c0-2961-44b3-9640-cd92f4629e40', '418f4aa5-63a9-490e-8c58-cb769658d8a6',
     '97b5a5a83f2c9f6210ea6c5a6ea2a09da54208c951a8f8a0d28dc44d336b0f15', '4X4', NULL),
    ('224487', '09aab491-773b-491d-84f2-5df56052236c', '6eb01805-5a20-42d5-8b82-51c575c26546', '360ef220-3048-427d-a2ef-162c042e629b',
     '4b3acd165af67b208c524e4dd4ea79b2ba4a5634bd008858c21ca1b821522d28', 'undefined', NULL),
    ('224336', '0bb346cf-f7d7-4947-92c4-5ccd0f269858', '8f4983a4-6897-4620-8524-ccaa73042415', 'e6a2c950-123e-471b-9962-93698c7fc524',
     '23fe2326ad9f05aa4436c9f3b81e0d437ba8c782c287b5ff0849fb9f89b94196', NULL, '7b9a0fbcd2c96de28086c0492c292bde'),
    ('223960', '25c388d8-158d-469a-94d3-c4a9edc45594', '854da7b0-393e-4b0d-8a79-05beb1c9383e', 'ee63d71d-34d9-41ee-9494-2aac07b52ca0',
     'e424d0c04f3602058dc618ddc826a0de4fc73f54be643cc6c27a59b6e098df61', 'undefined', NULL),
    ('224454', '29b999db-a537-49dc-aefb-e71762bb8c71', '6b8c868d-b7d2-4aa9-bd4b-805c6b8d733c', '771d23b9-30b8-4388-a758-85d4b8b30d12',
     'bcf6538b7c305cb92fb962c1f5edb87953ebc21cfc9266a11270663c1cdd437f', '4X4', NULL),
    ('224281', '2d845832-f552-410b-a386-f54f6e2ef3f2', '60f74f53-23e6-47e2-80ee-9a72a5c706f8', 'ae788486-edcb-4789-8dea-3577b9f78825',
     '55b8af3877127a7b7b823b156937a2e80e11f14179ac1fabf1fb4f326f2bb79b', '4X4', NULL),
    ('223902', '304773b1-2009-4d3f-bbc5-6a9473e85af5', '0eacdcfb-0df8-446e-805c-cbe8f63c396b', '558ffdab-9245-458d-b525-4f7c0b153cb7',
     'c3263403e1434acd940577ff9e6faf822913fe954213dedd89ff466ba331d16b', '4x4', NULL),
    ('224145', '304cc68c-aa0f-4ba1-bd9a-2653b60d6a53', 'af2b4550-a55e-4df5-a697-1fb724db6a2c', '2c6183e9-9250-430a-a4cb-e2681a4a148b',
     '59ed09cabfce6edda489242ac8eab360696158a5b2c21a268cfd7d723581a801', 'undefined', NULL),
    ('224447', '44a1d9e0-a82c-45a9-bbb3-3dd738b3bbd1', '699a05d7-6bbd-47d8-b78d-556dfed4f9dc', 'f260cd27-0d75-4046-840a-827f39a97997',
     '20d00aa4113aa0936f0908fe3a488fd386785624eea882814a0c760397fb9a82', '4x4', 'addf1e15c2d19f1d5ade0e89185417c6'),
    ('224223', '6e5f76b2-b745-4f43-b527-dafb2a03612a', 'c4465494-ae71-46cc-821a-cf845f130119', '6be2ba86-af76-402b-a070-1ceb0567e327',
     'da1ad8db7a16df537f864ba8cb16a361eb1fac498ed608546ce282c5ee4d152b', '4x4', '88a89aeda14992b435144d0b58dc5a31'),
    ('224082', '7b300149-06f6-45ba-b9ec-decce60578f7', '91a5355e-3ca9-40d8-8495-36b6ba3322c2', '0494ae2c-6be7-41f7-acc9-5fd7575ec206',
     'ae87b1013ff945e96fd046c916ed0d36a479804cc01660d9e3e08f74aaeaade2', '4X4', '1b6b97cc5868b3184970db45de4b04a9'),
    ('224053', '80791141-b399-401a-8c31-471995afc505', '34f98708-8b34-47c4-9442-d2474e8416c7', 'eb98a4e2-f4ce-49e5-98ed-b95cf015c569',
     '39550ff1778aee21159bb1a22724ad0174d7a02ee72187ba7e47ee6f11944751', '4x4', 'e4f8266b4eba3cf50fbd94e0f2f3bd36'),
    ('224229', '87d6717a-c054-459a-85fd-0ad861d7bb02', 'eb23bc18-0c6a-4d13-bc20-136d6ab68767', 'e2e092e5-ba63-460f-b2c2-f59c5e95029d',
     '05cfeaf54ff6cd63ccc440c704ff8a06c21f694d653980d4c99d335b2edc53ab', '4x4', '187f7e05f41a26c0e4ca6f4599f5a7b7'),
    ('224210', 'af4b4949-305d-4b47-a231-04392094feb2', 'd888dc81-f3f9-4aae-8fa2-dd08a3d9b457', '33e7aae6-91c3-4e40-aeef-76c046997a19',
     '4097e66a412f008649f0b3421abe7ba5ef142fb73df3d169c7dd3a2ff88f2541', '4x4', NULL),
    ('224415', 'c6737208-5990-451d-b8a8-d44b770655af', '73c085e5-6901-4eb5-bfce-ff41b7ad33cd', '320a08d0-6598-4a55-b502-1d76b0341776',
     '489d25bc11753c2ae4caf6e478228402a8dc3342372d3440810697f01d56ef25', NULL, '83d0b9d31d190f640f507bdb456aa856'),
    ('224183', 'd6a2a2be-8be9-4124-acd1-2719731a25f7', '77901017-d90f-489b-99c9-528402e2591b', 'e59bbac6-df9d-45b3-86b1-f66f31b30c3f',
     '37f5280dd3e5159adcf5d4dc091f427574fe423c0b74ab7b5a11a6477bd88cec', '4x4', '8f3e1ce792f6f3ff9d42c9be95b18ab5')
), pinned AS MATERIALIZED (
  SELECT r.*, v.id AS vehicle_id, v.drivetrain, v.transmission, v.bat_lot_number,
         v.transmission_source, v.transmission_model, v.transmission_code,
         v.sale_date, s.id AS snapshot, s.fetched_at, s.listing_url, p.id AS parent,
         c.property_id, c.structured_data->>'property_key' AS property_key,
         c.structured_data->>'source_value' AS quote,
         public.retained_description_property_witness(p, c.structured_data->>'property_key') AS witness
  FROM reviewed r
  JOIN public.vehicles v ON v.id = r.vehicle::uuid
  JOIN public.vehicle_observations c ON c.id = r.child::uuid AND c.vehicle_id = v.id
  JOIN public.vehicle_observations p ON p.id = c.source_observation_id AND p.vehicle_id = v.id
  JOIN public.vehicle_observations a ON a.id = r.sale::uuid AND a.vehicle_id = v.id
  JOIN public.listing_page_snapshots s ON s.id = (a.structured_data#>>'{source_sale_receipt,snapshot_id}')::uuid
  CROSS JOIN LATERAL (SELECT rtrim(s.listing_url,'/') AS url, a.structured_data->'source_sale_receipt' AS receipt) u
  WHERE v.is_public AND v.status = 'active' AND v.listing_kind = 'vehicle'
    AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.owner_id IS NULL AND v.user_id IS NULL AND v.created_by_user_id IS NULL AND v.uploaded_by IS NULL
    AND v.owner_shop_id IS NULL AND v.ownership_verified IS FALSE AND v.ownership_confirmed_at IS NULL
    AND v.ownership_verification_id IS NULL AND v.verification_status = 'unverified'
    AND NOT EXISTS (SELECT FROM public.vehicle_contributors vc WHERE vc.vehicle_id = v.id)
    AND v.listing_source IN ('bat','bring a trailer')
    AND rtrim(v.bat_auction_url,'/') = u.url AND rtrim(v.listing_url,'/') = u.url
    AND u.url ~ '^https://bringatrailer[.]com/listing/[a-zA-Z0-9-]+$'
    AND (v.bat_lot_number = r.lot OR v.bat_lot_number = substring(u.url FROM '-([0-9]+)$'))
    AND s.platform = 'bat' AND s.success AND s.http_status = 200 AND s.html_sha256 = r.capture
    AND s.metadata->>'vehicle_id' = r.vehicle AND s.metadata->>'vehicle_matched' = 'true'
    AND (v.vin IS NULL OR coalesce(length(s.metadata->>'chassis'),0) < 6
      OR upper(regexp_replace(s.metadata->>'chassis','[^a-zA-Z0-9]','','g')) =
         upper(regexp_replace(v.vin,'[^a-zA-Z0-9]','','g')))
    AND NOT a.is_superseded AND a.kind = 'sale_result' AND a.extraction_method = 'protected_archived_sale_observation_v1'
    AND a.raw_source_ref = 'listing_page_snapshots:' || s.id::text AND rtrim(a.source_url,'/') = u.url
    AND u.receipt->>'source_sha256' = r.capture AND u.receipt->>'vehicle_id' = r.vehicle
    AND u.receipt->>'outcome' = 'sold' AND u.receipt->>'event_day' = v.sale_date::text
    AND (a.observed_at AT TIME ZONE 'UTC')::date = v.sale_date
    AND (u.receipt->>'captured_at')::timestamptz = s.fetched_at
    AND u.receipt->>'amount' = v.sale_price::text AND v.sale_price > 0
    AND NOT p.is_superseded AND p.kind = 'listing' AND p.extraction_method = 'html_description_capture'
    AND p.source_identifier = a.raw_source_ref AND p.raw_source_ref = a.raw_source_ref
    AND p.observed_at = s.fetched_at AND rtrim(p.source_url,'/') = u.url
    AND p.structured_data->>'source_capture_sha256' = r.capture
    AND NOT EXISTS (
      SELECT FROM public.vehicle_observations o WHERE o.vehicle_id = v.id AND NOT o.is_superseded
        AND ((o.kind = 'listing' AND o.id <> p.id
                AND o.extraction_method IS DISTINCT FROM 'vehicle_events_migration'
                AND o.extraction_method IS DISTINCT FROM 'date_recovery_v1')
          OR (o.kind = 'specification' AND o.source_observation_id IS DISTINCT FROM p.id
                AND (o.structured_data->>'property_key' IN ('drivetrain_layout','transmission_type')
                  OR o.structured_data ?| ARRAY['transmission','drivetrain']))))
    AND NOT c.is_superseded AND c.kind = 'specification' AND c.extraction_method = 'retained_listing_property_projection_v1'
    AND c.structured_data->>'source_capture_sha256' = r.capture AND c.structured_data->>'claim_role' = 'listing_claim'
    AND c.structured_data->>'current_configuration_status' = 'unknown'
    AND c.structured_data->>'factory_configuration_status' = 'unknown'
    AND c.structured_data->>'property_key' IN ('drivetrain_layout','transmission_type')
    AND (SELECT bool_and((b.bat_lot_number = r.lot AND rtrim(b.bat_listing_url,'/') = u.url
             AND b.sale_date = v.sale_date AND b.sale_price = v.sale_price) IS TRUE)
         FROM public.bat_listings b WHERE b.vehicle_id = v.id)
    AND (SELECT count(*) FILTER (WHERE e.source_listing_id = r.lot) = 1
           AND bool_and((e.event_status = 'sold' AND rtrim(e.source_url,'/') = u.url
             AND (e.ended_at AT TIME ZONE 'UTC')::date = v.sale_date AND e.final_price = v.sale_price
             AND (e.lot_number IS NULL OR e.lot_number = r.lot)) IS TRUE)
         FROM public.vehicle_events e WHERE e.vehicle_id = v.id AND e.source_platform = 'bat')
  ORDER BY v.id
  FOR UPDATE OF v SKIP LOCKED
), checked AS MATERIALIZED (
  SELECT p.*, regexp_match(quote,
    '\m(?:(ZF|Tremec) )?(four|five|six|seven)-speed (?:(M[ -]DCT) )?(dual-clutch automatic|dual-clutch|automatic|manual) (transmission|transaxle|gearbox)\M','i') AS gear
  FROM pinned p
  WHERE witness->>'source_value' = quote
    AND public.retained_listing_property_result_matches(parent, property_id, child::uuid)
), proposed AS (
  SELECT c.*, x.field, x.before_value, x.after_value
  FROM checked c CROSS JOIN LATERAL (VALUES
    ('bat_lot_number', c.bat_lot_number, c.lot),
    ('drivetrain', c.drivetrain, CASE WHEN c.property_key = 'drivetrain_layout'
      AND c.witness->>'value' = 'RWD' AND c.drivetrain = c.former_drive THEN 'RWD' END),
    ('transmission', c.transmission, CASE WHEN md5(c.transmission) = c.fragment_hash AND c.gear IS NOT NULL
      AND c.transmission_source IS NULL AND c.transmission_model IS NULL AND c.transmission_code IS NULL
      AND (c.property_key = 'drivetrain_layout' OR lower(c.gear[4]) = c.witness->>'value') THEN
        concat_ws(' ', c.gear[1], CASE lower(c.gear[2]) WHEN 'four' THEN '4-Speed' WHEN 'five' THEN '5-Speed'
          WHEN 'six' THEN '6-Speed' WHEN 'seven' THEN '7-Speed' END, c.gear[3], initcap(c.gear[4])) END)
  ) AS x(field,before_value,after_value)
  WHERE x.before_value <> x.after_value
)
SELECT x.*, f.id AS imported_evidence, f.xmin::text AS imported_version
FROM proposed x
LEFT JOIN public.field_evidence f ON f.vehicle_id = x.vehicle_id AND f.field_name = x.field
  AND f.status = 'accepted' AND f.source_type = 'bat_listing' AND f.proposed_value = x.before_value
  AND f.source_confidence = 80 AND f.provenance_role = 'asserted' AND f.derived_from IS NULL
  AND f.assigned_by IS NULL AND f.assigned_at IS NULL
  AND f.extracted_at >= '2026-03-24 07:45Z' AND f.extracted_at < '2026-03-24 08:30Z'
WHERE (x.field <> 'drivetrain' OR f.id IS NOT NULL)
  AND NOT EXISTS (
    SELECT FROM public.field_evidence other
    WHERE other.vehicle_id = x.vehicle_id AND other.id IS DISTINCT FROM f.id
      AND other.field_name IN (x.field, CASE x.field WHEN 'drivetrain' THEN 'drivetrain_layout'
        WHEN 'transmission' THEN 'transmission_type' ELSE 'lot_number' END)
      AND (other.status IN ('accepted','conflicted') OR other.assigned_by IS NOT NULL OR other.assigned_at IS NOT NULL))
ORDER BY x.vehicle_id, x.field;

-- Reuse the reversible profile writer, including for the status of the old
-- import. Preserve the literal proposal and all competing pending evidence.
DO $apply$
DECLARE
  fix record;
  run_key constant uuid := '09a673f1-fc4c-44a3-9b52-e15057c64dbb';
  why jsonb;
  changed integer := 0;
  superseded integer := 0;
BEGIN
  IF (SELECT count(*) FROM cited_bat_fix) > 27 OR EXISTS (
    SELECT FROM cited_bat_fix GROUP BY vehicle_id, field HAVING count(*) > 1)
  THEN RAISE EXCEPTION 'Unexpected or ambiguous profile corrections'; END IF;

  FOR fix IN SELECT * FROM cited_bat_fix ORDER BY vehicle_id, field LOOP
    why := jsonb_build_object(
      'source_url', fix.listing_url, 'snapshot_id', fix.snapshot, 'source_sha256', fix.capture,
      'captured_at', fix.fetched_at, 'sale_day', fix.sale_date, 'sale_observation_id', fix.sale,
      'lot', fix.lot, 'source_observation_id', fix.parent, 'property_observation_id', fix.child,
      'property_key', fix.property_key, 'superseded_evidence_id', fix.imported_evidence,
      'claim_role', 'listing_claim', 'current_configuration_status', 'unknown',
      'factory_configuration_status', 'unknown',
      'basis', CASE WHEN fix.field = 'bat_lot_number' THEN 'archive_lot_and_sold_event'
                    ELSE 'retained_description_sentence' END,
      'source_value', CASE WHEN fix.field = 'bat_lot_number' THEN fix.lot ELSE fix.quote END);

    IF fix.imported_evidence IS NOT NULL THEN
      -- A curator may have changed the import while the statement ran.
      PERFORM FROM public.field_evidence f WHERE f.id = fix.imported_evidence
        AND f.xmin::text = fix.imported_version FOR UPDATE SKIP LOCKED;
      IF NOT FOUND THEN CONTINUE; END IF;
      PERFORM public._pf_update(run_key, 'bat_archive_spec_v1', 'field_evidence',
        fix.imported_evidence, 'status', '"superseded"', fix.vehicle_id, why, false);
      superseded := superseded + 1;
    END IF;
    PERFORM public._pf_update(run_key, 'bat_archive_spec_v1', 'vehicles',
      fix.vehicle_id, fix.field, to_jsonb(fix.after_value), fix.vehicle_id, why, false);
    changed := changed + 1;
  END LOOP;
  RAISE NOTICE 'BaT archived listing corrections: % profile fields, % superseded imports', changed, superseded;
END
$apply$;
COMMIT;
