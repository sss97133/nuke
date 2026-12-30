-- Restore only text installed by 20261230233749_facility_evidence_descriptions.sql.
-- Compare the exact UTF-8 digest to preserve subsequent edits.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;

DO $descriptions$
DECLARE
  item record;
  relation_name text;
  locked_name text;
  target oid;
  existing text;
  actual_type text;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('public', 'facility_asset_occupancy', 'reservation_id', 'uuid', 'cd63ee445c035c5fdbebac58664bb82a316dca61ca79d2a4502522a9c1f9ae89', NULL),
      ('public', 'facility_asset_occupancy', 'asset_id', 'uuid', '2ecbe9c55130a63dcc3c981365cd8cd305bd598821b373c74f05761165e4bae0', NULL),
      ('public', 'facility_asset_occupancy', 'slot', 'integer', '5dabd86a1d9b42a280877d7710a5405814492c58683ee73d53f7d1a8704ab4e4', NULL),
      ('public', 'facility_asset_occupancy', 'occupied', 'tstzrange', '847ec74a4863532f3f92fcd298dc27242cae99f96cddedf707e386b3ad09665a', NULL),
      ('public', 'facility_asset_occupancy', 'released_at', 'timestamp with time zone', '163f363b83bc91747d19380b9be3b55b7684358d1ee32890017e0304e921e412', NULL),
      ('public', 'facility_reservation_cancellations', 'id', 'uuid', '1c695e27bf4b1f7c3449277c7628e32554e4fde40ee22d91a49c2fab5ca41ed1', NULL),
      ('public', 'facility_reservation_cancellations', 'reservation_id', 'uuid', '35d36f44be90b86e8495195d0a58e54c17372d2ebcd510c2eb47b3ee3cbecf11', NULL),
      ('public', 'facility_reservation_cancellations', 'signer_user_id', 'uuid', '65ad0d14cee7d359adc3ed199330a1aba7920e8061165f8d2fb55614c907184b', NULL),
      ('public', 'facility_reservation_cancellations', 'signer_role', 'text', 'bee5980f0ab0bf26741b3ab76ee8f250043c4fe4dfd9944f40bb8496c1a25958', NULL),
      ('public', 'facility_reservation_cancellations', 'cancelled_at', 'timestamp with time zone', '5d9e02182eea03324cf153c26702b93ee037561da5c1cb2562a613d9f748ba16', NULL),
      ('public', 'facility_reservation_cancellations', 'recorded_at', 'timestamp with time zone', '9e9316d50421d4d3cda7c133198701327a2c52bfd8a9bf62cdd3fb16d21a10d1', NULL),
      ('public', 'facility_reservation_confirmations', 'id', 'uuid', '783f4c024b94b1a452a9de031e8e305419b44a8403d6a1da24fc0519aaf84370', NULL),
      ('public', 'facility_reservation_confirmations', 'reservation_id', 'uuid', 'dd8a7a6fe49731fc5efd2920208d8357225b076bac1b57c6dd817dff91984638', NULL),
      ('public', 'facility_reservation_confirmations', 'reservation_hash', 'text', 'fcbde3a43432babbef3d3b7a7888f5b1bf776e3d7b9851d285fe0f44c6bb113c', NULL),
      ('public', 'facility_reservation_confirmations', 'signer_user_id', 'uuid', '34d26db05bcb435be549548de4179fb070af47d24f668fcdd77083edb8048ac0', NULL),
      ('public', 'facility_reservation_confirmations', 'signer_role', 'text', 'e2bee902fffd51321868eb8c49ff421a191baa7f8b6547fb1e1a6acb15b657a1', NULL),
      ('public', 'facility_reservation_confirmations', 'offer_id', 'uuid', '7bbb049883c2938390c9303f9833dd79079a100727aeb017a91863cb45c845a1', NULL),
      ('public', 'facility_reservation_confirmations', 'confirmed_at', 'timestamp with time zone', '998aee8afbc5c32099f6086c729c04456c88963b051d83991acf2e666110bd0a', NULL),
      ('public', 'facility_reservation_confirmations', 'recorded_at', 'timestamp with time zone', '562b2ba57e0a2d562763e83203d667a70429dbe1fc5b669360ada73723e3a5bd', NULL),
      ('public', 'facility_reservations', NULL, NULL, '90f71cbfd0d009537a3e4846323c4626e3ca0aed5133142edc61ba0b81681974', 'Facility reservation requests (reserve_facility), one per owner-input work_record; immutable. State is derived: confirmed, cancelled, expired or requested.'),
      ('public', 'facility_reservations', 'id', 'uuid', 'f726cfa60686e3f367a5339bd9f79f7a8686ed1530347f948bdf62096f722321', NULL),
      ('public', 'facility_reservations', 'work_order_id', 'uuid', '025da68f2d8964cdd289a58b5fca050ea5ee476cb15aa3930079b3a7d386bb4f', NULL),
      ('public', 'facility_reservations', 'asset_id', 'uuid', '74b58360b4bf40e747a0d6eeb5dae6a750858f696c6e099b5f6c15237ba1c469', NULL),
      ('public', 'facility_reservations', 'organization_id', 'uuid', '5c9fe3d206e6e4b56a2152c6702c4aacab81a5651f7f7a23afb76f9e6f72ce85', NULL),
      ('public', 'facility_reservations', 'requirement_id', 'uuid', '56e79e21e69e3642b29afb8e7f210d67b6320dc34cefce5bc2ab0a0b7c4c25f4', NULL),
      ('public', 'facility_reservations', 'requested_by_user_id', 'uuid', 'fd117c37df1a72b078026b3079d21bc1dbf0a7c1eb30e4cbf78a7a714523edda', NULL),
      ('public', 'facility_reservations', 'requester_role', 'text', '694a87697d148288adbca93df629e269ea59250a0bb1c147d9e0274f87747dc6', NULL),
      ('public', 'facility_reservations', 'window_from', 'timestamp with time zone', '821e0b38d47c376d23fe5cbd9ef784292d4b655532525f6d4e215a2f1a5b2e18', NULL),
      ('public', 'facility_reservations', 'window_until', 'timestamp with time zone', '504085b51898c0a676668eac12ba8b6e11bb61ee8f2f87029b7d06e853586dcc', NULL),
      ('public', 'facility_reservations', 'terms', 'jsonb', 'ceffc71a16b8992db70e578704abb89998aefaf893f4da417e97f494ee28940c', NULL),
      ('public', 'facility_reservations', 'reservation_hash', 'text', 'cc2e7ad85bbe6eddefb8deb4e92899fc5e65079a7c1792ca1b9eb635be3400ce', NULL),
      ('public', 'facility_reservations', 'requested_at', 'timestamp with time zone', '1d4afacbac9154e9995ca5c6694eb0fc2b69965912c51db8e7e6ec44376cfc93', NULL),
      ('public', 'facility_reservations', 'recorded_at', 'timestamp with time zone', 'e6bfe3017dec608e744d71658d0e385b959475c4296b409c74a746c425ee45ff', NULL)
    ) AS edits(ns, rel, field, expected_type, prior, replacement)
    ORDER BY ns, rel, field NULLS FIRST
  LOOP
    relation_name := format('%I.%I', item.ns, item.rel);
    IF locked_name IS DISTINCT FROM relation_name THEN
      EXECUTE format('LOCK TABLE ONLY %s IN SHARE UPDATE EXCLUSIVE MODE', relation_name);
      target := relation_name::regclass;
      locked_name := relation_name;
    END IF;
    IF item.field IS NULL THEN
      existing := obj_description(target, 'pg_class');
    ELSE
      SELECT col_description(target, attnum), format_type(atttypid, atttypmod)
        INTO STRICT existing, actual_type
        FROM pg_attribute
       WHERE attrelid = target AND attname = item.field AND attnum > 0 AND NOT attisdropped;
      IF actual_type IS DISTINCT FROM item.expected_type THEN
        RAISE EXCEPTION 'Review changed type of %.%', relation_name, item.field;
      END IF;
    END IF;
    IF encode(sha256(convert_to(existing, 'UTF8')), 'hex') IS DISTINCT FROM item.prior THEN
      CONTINUE;
    END IF;
    IF item.field IS NULL THEN
      EXECUTE format('COMMENT ON TABLE %s IS %L', relation_name, item.replacement);
    ELSE
      EXECUTE format('COMMENT ON COLUMN %s.%I IS %L', relation_name, item.field, item.replacement);
    END IF;
  END LOOP;
END;
$descriptions$;

COMMIT;
