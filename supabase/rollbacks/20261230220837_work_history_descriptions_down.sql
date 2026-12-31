-- Restore only text installed by 20261230220837_work_history_descriptions.sql.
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
      ('public', 'contractor_work_contributions', 'id', 'uuid', 'c62f714f65b7130cf395a8b1743ab64a4028023fa5253ad1483cd9dd6e64051b', NULL),
      ('public', 'contractor_work_contributions', 'contractor_user_id', 'uuid', '74c79fdc73dbd96e348cad6f20014e1be69389410247f35a65a5a64e31a39064', NULL),
      ('public', 'contractor_work_contributions', 'organization_id', 'uuid', 'c0ddb907ae6504faff177b69e235668fd390d799c33e5e1eaf1cd4903025fb2b', NULL),
      ('public', 'contractor_work_contributions', 'work_description', 'text', '53c84a0bd82751dfacf694121ac9121ec3a519a9ee14239c1f1c37d753b28d4d', NULL),
      ('public', 'contractor_work_contributions', 'work_category', 'text', '3e30d8bbec5663d0ffd5b8b4263d51c9c406da8e03c8b9015c03a1401d95a5a3', NULL),
      ('public', 'contractor_work_contributions', 'work_date', 'date', '6466f5387657fddddd42d6247e72925ade9e733078278c01006709a7dbbeccca', NULL),
      ('public', 'contractor_work_contributions', 'labor_hours', 'numeric', '206d32bba41173d7fe891b52a8431d60b1e3bb91f948a27c5cceaa1da66165af', NULL),
      ('public', 'contractor_work_contributions', 'hourly_rate', 'numeric', '8e7a71e2df54525e2f3e59b3886e20da4a6449e1311c6b88676f8e914ccab5a7', NULL),
      ('public', 'contractor_work_contributions', 'total_labor_value', 'numeric', '837eaf373ad1e3a7bc880e1ecb812eb1a68ad07231072f669e8c692d5fb72cf7', NULL),
      ('public', 'contractor_work_contributions', 'materials_cost', 'numeric', 'feb2d4eaf4feb3038fbe4b43edba15e6aeb40315b51e5cdb118f44a7902bed5a', NULL),
      ('public', 'contractor_work_contributions', 'total_value', 'numeric', '4ad572d30be3d0eda4d8eb07e2917a17f24c5bf3ab26321ddc84bd96f56ec631', NULL),
      ('public', 'contractor_work_contributions', 'source_image_id', 'uuid', '3c084fd1e5695dfd7dfd9b8e827de90920534604a6471bf3ec00780c8bdb0397', NULL),
      ('public', 'contractor_work_contributions', 'source_document_url', 'text', '73758dba17b30bee1c07eb293dcbbcc1089191f37b11284cbbed0dcd96d36554', NULL),
      ('public', 'contractor_work_contributions', 'extracted_from_ocr', 'boolean', '034258d7cbe18ac01aa356a17b7c78c4199b9dd31a8306ed71389c04228c6e58', NULL),
      ('public', 'contractor_work_contributions', 'vehicle_id', 'uuid', '4988c093565913f98de473ad17c1b92905677191bcc533d86d9addb7522a65df', NULL),
      ('public', 'contractor_work_contributions', 'vehicle_name', 'text', 'e7d2fc58719baff5a9cbcbce1ef865d60b756c7155d0b726e232acd2d86f2c05', NULL),
      ('public', 'contractor_work_contributions', 'is_public', 'boolean', '8e847784efe58cb3b0391f280323f1514f5f792b578d9c179e78ee34e35c1208', NULL),
      ('public', 'contractor_work_contributions', 'show_financial_details', 'boolean', 'b2fe4c9f79f1709540323e04aea153acdd7a3b85025b4562ff1b46ad6dbe8e71', NULL),
      ('public', 'contractor_work_contributions', 'show_on_contractor_profile', 'boolean', '68f2a5c20df9f12e1109e65952b488f1f33e6e2aa4d6e8eb226a8d0322f1c515', NULL),
      ('public', 'contractor_work_contributions', 'verified_by_shop', 'boolean', '60606582dd7f2d51cd2d816a93699117a005afddb3175138fd9b13c0038585a8', NULL),
      ('public', 'contractor_work_contributions', 'verified_at', 'timestamp with time zone', '75402cab615d6b19ad5c4ff6c6f0c8405db8f04fc8b54ba27255a9efc020b159', NULL),
      ('public', 'contractor_work_contributions', 'confidence_score', 'integer', 'ea602290abdf7c50699a5d2479915003c741255f17bacb65105ac1c3687e184f', NULL),
      ('public', 'contractor_work_contributions', 'metadata', 'jsonb', '6d13237948fe442425f37fb8e714bd0adad66e7889ca1a22f5df79e656416122', NULL),
      ('public', 'contractor_work_contributions', 'created_at', 'timestamp with time zone', '9ecbf9a4d22b5c5eebdf3d09249217b8d2f891221c264aaacd07e5d20078bed8', NULL),
      ('public', 'contractor_work_contributions', 'updated_at', 'timestamp with time zone', 'b911fd5bc9fd296a6cd68174064935b3eca1289cffe141131b9c04a23796c658', NULL),
      ('public', 'contractor_work_contributions', 'contractor_hourly_rate', 'numeric', '2516ff935e19d1899d41db2da2398d264045801795e7001ca615474da19c1db5', 'What the contractor was actually paid per hour (e.g., €30-35)'),
      ('public', 'provider_record_confirmations', NULL, NULL, 'c769dbf1816de094152ea938b42c8b4a37204e9373569c491e8e649b760e95ce', 'An account''s signed confirmation of its own legacy provider record (contractor_work_contributions, technicians) as shown. Rung self_confirmed; not skill evidence. Immutable.'),
      ('public', 'provider_record_confirmations', 'id', 'uuid', '001ab75086bdbf9c5c29532415edfeef5d2d0e9e941da4f12d1e442c7ed73fbd', NULL),
      ('public', 'provider_record_confirmations', 'user_id', 'uuid', 'e76902e871f3aa4cdbc9267badb360148b8e8cb3192e0f9b2aa9b1511d6c8620', NULL),
      ('public', 'provider_record_confirmations', 'source_kind', 'text', '1a3082668d59353bd105f5ed40f84b7927dd967ef3203d53714939460bbaab3f', NULL),
      ('public', 'provider_record_confirmations', 'source_id', 'uuid', 'f6dbe72de86d749d5b1c9426248d009914f74eb27845164515129317f10715e1', NULL),
      ('public', 'provider_record_confirmations', 'snapshot', 'jsonb', 'b05fce5ca39795d5d698e24321e34ba426b84e06add203bb037d2bad0fc02ae5', NULL),
      ('public', 'provider_record_confirmations', 'snapshot_hash', 'text', 'f135ce7bf9ca82fbc936e9ef78961d1cc80e7b8badbd3c3c895a253c2e84f932', NULL),
      ('public', 'provider_record_confirmations', 'rung', 'text', 'f93dec0d378e16598de8fdda8d6058ce7d071562bfb9a127557dc63fd2fc70ce', NULL),
      ('public', 'provider_record_confirmations', 'signed_at', 'timestamp with time zone', '80bf83adaa35616ee13e5a3c8b9baf94dd95fc320c9795edebfe22e89dac3178', NULL),
      ('public', 'receipt_items', NULL, NULL, 'a3777b590b0f9ef25293f191113f52922396192a0d2bc972c52eefe85ce543d4', 'Line items parsed from receipt OCR (grain: receipt x line). Writer: SQL extract_parts_from_ocr; read by forensic-deal-jacket. Rows 2026-05-03 .. 2026-05-08. Amounts are private.'),
      ('public', 'receipt_items', 'id', 'uuid', 'd4cbf7df1d4f88c026b95a1352a3ecf0f50fec35c3a4fb1a7c07d13b96f15a05', NULL),
      ('public', 'receipt_items', 'receipt_id', 'uuid', '62d76a261ee2dab916431a2a7d6d6f29ab19a269aa5a8bde0dbca9e2aa9c0c20', NULL),
      ('public', 'receipt_items', 'line_number', 'integer', '4601a2a19526dca3c391cc918d55ed7845d364fd3840101f0cab51fceb5a6f3c', NULL),
      ('public', 'receipt_items', 'description', 'text', 'db3276aa3750bf8fb37e9dd4964036bf111904e638b852a06a00520ce239d9a8', NULL),
      ('public', 'receipt_items', 'part_number', 'text', 'f352aa65dbf1385bc59c81156fec2c4ea240f5153746b1386a7aa877ab67c3b5', NULL),
      ('public', 'receipt_items', 'vendor_sku', 'text', '82e145c3e6790242b602ea3dfd1ebc238d1cbbceaf5be92b06468ef2cb5454f3', NULL),
      ('public', 'receipt_items', 'category', 'text', '1d347cbbba4554ebe8535a34fb83af45fb8793ce18fe1c4678e42ed244d4f73e', NULL),
      ('public', 'receipt_items', 'quantity', 'numeric', 'a97c8df096cf76f093d508b4b731fc30929c946a1b55111cc499aa810ec40891', NULL),
      ('public', 'receipt_items', 'unit_price', 'numeric', '8408ce6dd8fe343efc5cb9e27f1dfe85dc017ec951b5e3ed5cb1aa67d0721218', NULL),
      ('public', 'receipt_items', 'total_price', 'numeric', 'edaaad5e8533135475029fe0a4da7f047f14fb2682c5199aab7c22fe595f78a7', NULL),
      ('public', 'receipt_items', 'created_at', 'timestamp with time zone', 'c33ef5016a87a7ef82609c12bb90c207bd1490e280a620e5561ac4fed0d2f986', NULL),
      ('public', 'receipt_vehicle_links', NULL, NULL, 'c4915a7f6b4f3277aa08fadada3b5e17aecf09d814ddc0ee2bc3625778bc479d', NULL),
      ('public', 'receipt_vehicle_links', 'id', 'uuid', 'ba5b849869e52eda1e2e6747860a9a79d999cab0bce78f980909488f9cf55534', NULL),
      ('public', 'receipt_vehicle_links', 'receipt_id', 'uuid', '40395c606d430e3490df34c7b610201503be37eca4f997e27c3402445955ce95', NULL),
      ('public', 'receipt_vehicle_links', 'vehicle_id', 'uuid', '5d17cac8049eb8ef9432ea48fa92901d7497ab11ec3c9ef9f02d6642ae8b4672', NULL),
      ('public', 'receipt_vehicle_links', 'user_id', 'uuid', 'd66ee760657109e927965632380e1fe2e7640430b6f80e65da61b7c4c4d2fc47', NULL),
      ('public', 'receipt_vehicle_links', 'status', 'text', 'e8497ec1a7f2a79be8dfbb9eae5a3b3ed6c5f42aef810665dbbb2a1da4f67cfd', NULL),
      ('public', 'receipt_vehicle_links', 'basis', 'text', '5a5ede04571048ecbb4cd703f7257d384afac470a644138aa4d86fd4142006ec', NULL),
      ('public', 'receipt_vehicle_links', 'basis_ref', 'jsonb', 'fecc3e5716c22fbc51dca6ecb56b2c1d758ed709eea9c7a46e1314798a49ec26', NULL),
      ('public', 'receipt_vehicle_links', 'confidence', 'numeric', '4b643937ac58562ef0818edf680dc851d71c6da1cc860e3ba95eabfcceb1605a', NULL),
      ('public', 'receipt_vehicle_links', 'hold_reason', 'text', 'b8bdd928b61cccfcb7c487f997e239206a2e77abdd58d64a871c613da9b5aa1d', NULL),
      ('public', 'receipt_vehicle_links', 'tie_kind', 'text', '718da7cb307b096159f70d7eb02a38777a4c74ef50984fd3e6e668be06ef8ffe', NULL),
      ('public', 'receipt_vehicle_links', 'type_gate', 'text', 'fa783b5b9d59269c12fd4f862a61f2ccaf09ef9e8ff2db8bad2d58a4b69feda9', NULL),
      ('public', 'receipt_vehicle_links', 'page_date', 'date', '9a22915b3486047764d86e0ebe934c5bcd9cd897444b2f87759536ab452c37ec', NULL),
      ('public', 'receipt_vehicle_links', 'page_date_source', 'text', '7fc9e521d8ff083000cc871164baf4d9092cd1bbf932439df927ade07814b019', NULL),
      ('public', 'receipt_vehicle_links', 'run_id', 'text', 'be96279537e613937257462b23d8cf48f93abdf75de3f730ed9dc5dd38baf786', NULL),
      ('public', 'receipt_vehicle_links', 'created_at', 'timestamp with time zone', 'd4763bfd3daa3aaf2635dbd8da087bf43960366098722a61c8d3684598be33cc', NULL),
      ('public', 'receipt_vehicle_links', 'retired_at', 'timestamp with time zone', 'a93c8919af6f40f5dc661b5562878b90d04c972f29c50820c10d40b43ad97000', NULL)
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
