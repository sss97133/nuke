-- Restore only text installed by 20261230223147_work_history_sources.sql.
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
      ('public', 'organization_images', NULL, NULL, '098769651b1d5a9a9582e29e54b77d4346b9b775623c7eb173fcedfde62e62bb', 'Like vehicle_images: photo uploads tied to orgs with GPS for auto-tagging'),
      ('public', 'organization_images', 'id', 'uuid', '0ce306ee754004a229b73641f4ccb886893fc774e987a86b4efc14c510497aaa', NULL),
      ('public', 'organization_images', 'organization_id', 'uuid', 'eed5a0f3b336449d12d7a8b113ca51db291505e97ee884f29c96538f9381c5c1', NULL),
      ('public', 'organization_images', 'user_id', 'uuid', '741fe139abfc81c4d0b48ecf053216a41dc7c155c49de1697955a185f3b4a2cc', NULL),
      ('public', 'organization_images', 'image_url', 'text', '3cac30bdfd58eb9099192468e33651cec9bb61a135cc6ba14c0969c788611202', NULL),
      ('public', 'organization_images', 'thumbnail_url', 'text', 'd00be04ebcb64d2138b381e5d97296cb968eee43f8e7a2f0232671140f0a5fe3', NULL),
      ('public', 'organization_images', 'medium_url', 'text', 'f481e192eb9a0e68036b9ac4dff76acfe5391732d7d570c776d4569c3eb83cee', NULL),
      ('public', 'organization_images', 'large_url', 'text', 'ca4bac84934f5873f076362f0df06324adeca26878cfa2f1c785a6ee1deab3c3', NULL),
      ('public', 'organization_images', 'taken_at', 'timestamp with time zone', '973efc4906d5a63000201afc3fcc6f80125eca0b87561552801a4caef0e734c1', NULL),
      ('public', 'organization_images', 'uploaded_at', 'timestamp with time zone', 'aba00a5870993b7bb1bcefc92d905c2defc200a28177ec9799babc9ba516ae88', NULL),
      ('public', 'organization_images', 'caption', 'text', '2e8984bbeb7b8edc4fb751c6c68811242af43aa6e50e3df894b0cc41b2a3b3d9', NULL),
      ('public', 'organization_images', 'is_primary', 'boolean', '7866ea14159917646bd62465d663f0d389da9493123124775310a227e907e94f', NULL),
      ('public', 'organization_images', 'category', 'text', '607aec576b4a7c586750e8ce2cdc95c986f330c0d6294f272e0d67ee6a62b477', NULL),
      ('public', 'organization_images', 'exif_data', 'jsonb', 'd1d30aaa872a92367f8da5cd48b59029b71c3c4bf89442221cae32a60b863261', NULL),
      ('public', 'organization_images', 'latitude', 'numeric(10,8)', '9bf87fcd5a20ee0a24adefb94bae7a8a111a1ae0b48f33efd46eba3b53dadd51', NULL),
      ('public', 'organization_images', 'longitude', 'numeric(11,8)', '3772080ebd7e3bb3a78626a0b8decb343c005f26ca05466da95e35e6ccbc1cf8', NULL),
      ('public', 'organization_images', 'location_name', 'text', '870e8ce1b057cbc39a9d3a92dae03ac02b926d0a64cb9eefe7ade2f1ba1fc451', NULL),
      ('public', 'organization_images', 'timeline_event_id', 'uuid', 'd7307ace36e5a6dee9ae772b52c69254df365a2c08c9a462c4c19ad15e91a1f3', NULL),
      ('public', 'organization_images', 'created_at', 'timestamp with time zone', 'ed7bdf342132e855091afd5ee24ac0910e31e3fdd1f58a0cf2132fce3320fa14', NULL),
      ('public', 'organization_images', 'updated_at', 'timestamp with time zone', '3c64f431f370c405c15dd492ceeba5ad8814da22e8a2f57ec704297f4056c509', NULL),
      ('public', 'organization_images', 'ai_scanned', 'boolean', '27d2b301d3ae151f3bad0abc869c866517acb15292fd606189248bd9c0532930', NULL),
      ('public', 'organization_images', 'ai_scan_date', 'timestamp with time zone', 'c72d839e720261832e2b8bcc45eca57865d65c3effa1412eb515c156ad9ea39a', NULL),
      ('public', 'organization_images', 'ai_description', 'text', '4d1c02cfef729f5a3c73f74f4a988799271560ee529fb5add38f67df65e8a06c', NULL),
      ('public', 'organization_images', 'ai_confidence', 'numeric(3,2)', '3aa66950d51336141b01fe4860a5847abdbe998e70ae91a19632f276be6bf72c', NULL),
      ('public', 'organization_images', 'is_sensitive', 'boolean', '6e9b4f050ec958efcfc84fe1464fc37ab3c9615be3186cacca4b8e170b6f19b6', 'Marks image as containing sensitive/private information'),
      ('public', 'organization_images', 'sensitivity_type', 'text', '1adddbb18fc7254b0a3800e21d16d53aa027fa987c4c335befb84765a55960e7', 'Type of sensitive data: work_order, financial, internal_only, proprietary'),
      ('public', 'organization_images', 'visibility_level', 'text', 'fde0ed5e538a288b8bdb0c2e439fc2c6b0740468617fcff93b40fc81b8f9ba42', 'Who can see this image: public, internal_only (org members), owner_only, contributor_only'),
      ('public', 'organization_images', 'blur_preview', 'boolean', '91e0f641d859394d57fb8d52b88a606b2fb103c49bb119851be17a179228aae2', 'Show blurred thumbnail until clicked to reveal'),
      ('public', 'organization_images', 'contains_financial_data', 'boolean', '17a7fc51ded4998bd2bc34cd75a8133be4bab9721794a3733d3bdc682c6ada14', 'Quick flag for images containing pricing/invoice data'),
      ('public', 'organization_images', 'ai_analysis', 'jsonb', 'd9c4a7fa003173d117a40eca1c1a853d627399bf49a35277cca8fcb07d45deb0', NULL),
      ('public', 'organization_images', 'ai_tags', 'text[]', '867aaec870d111d16d52321418ef56421a8c78d929fad245fc142494491a51dd', NULL),
      ('public', 'organization_images', 'processed_at', 'timestamp with time zone', 'd57fecc418db7e60075e8ae2b2805e75004de1be282206013dd30c3103f56ecd', NULL),
      ('public', 'organization_images', 'queued_for_analysis', 'boolean', '3771444f9cd07675c5941566d62c4c4d3b218d24f8b279944fd72f025f2056d0', NULL),
      ('public', 'organization_images', 'analysis_attempts', 'integer', 'c2b71abf93aff7c16469708ae54090ca58afb272d663790a67d07a71420218bd', NULL),
      ('public', 'organization_images', 'last_analysis_attempt', 'timestamp with time zone', '3b9c8f3609b8e377381743e91e5535aeb39571f7a57e84a79dde5b1a69d39f88', NULL),
      ('public', 'receipt_document_kind_rules', NULL, NULL, '95364d529b747dc825316d9f07d986051d31a5ec0e1734af243bdb2e2fb83556', 'Ordered case-insensitive regex rules; first match by priority wins. vendor = vendor_name, doctype = extracted document_type, text = first 400 chars of OCR text (whitespace collapsed).'),
      ('public', 'receipt_document_kind_rules', 'rule_id', 'text', 'a6a08af465e43d847c5e4fc4354cc0b6cb3320d6eda556522e965a1d4786e236', NULL),
      ('public', 'receipt_document_kind_rules', 'priority', 'integer', 'b1b25288b3eb7432a9e8125dc6619e5c29d3c6ea35b7c20810c7c81cf9b2288d', NULL),
      ('public', 'receipt_document_kind_rules', 'kind', 'public.receipt_doc_kind', '96790f25d6460fc964992a66ec3c7becf3a5e6f03c3296e108cf9ae98c7f98ef', NULL),
      ('public', 'receipt_document_kind_rules', 'pattern', 'text', '1dd24918ff11e1980489c87a19b8b3179e54c1eed9ef1ce6844255adf8b5da18', NULL),
      ('public', 'receipt_document_kind_rules', 'note', 'text', '34729dd4e8646a2deb29a0cac06813b59fba16a4427d34a87956bd53d1da4558', NULL),
      ('public', 'receipt_document_kind_rules', 'created_at', 'timestamp with time zone', '40cde9d558a5d9fd26c6d58b33f505edc6a5079586fab4d6105fb7d89854af73', NULL),
      ('public', 'receipt_document_kind_rules', 'amount_min', 'numeric', '43ed5a5261dbf722876ecb24fcb7c3db914440701de818fa0d35b07890e7ed18', NULL),
      ('public', 'receipt_document_kind_rules', 'amount_max', 'numeric', '1f623d9c4e1334b81564ef8e015e270ad8346cc7b3039b05a699fe2733ac0391', NULL),
      ('public', 'receipt_itemisation_outcomes', NULL, NULL, 'b5aa75e372446d6842f8cf35877c84cccee6fae8c2bb979433fece4270caba56', 'What receipt_itemise_retained() decided for a receipt''s current stored reading (grain: one receipt; input_md5 = md5 of raw_extraction || raw_json, so a re-read reopens it). Outcomes other than itemised are the re-read work list. Service only; counts are safe to publish, rows are not.'),
      ('public', 'receipt_itemisation_outcomes', 'receipt_id', 'uuid', '6683638e34beba0acf7e15ba583d1a148ab81ebf60f4eecd33f267cf63ad6909', NULL),
      ('public', 'receipt_itemisation_outcomes', 'outcome', 'text', '588faa4fff691ee4530df12ecfed2934c121662df51101413611c4be2a49b2bb', NULL),
      ('public', 'receipt_itemisation_outcomes', 'source_key', 'text', 'c0eecc5ac13c6a89ccb8268789666d658698dffb8ca3e30df3d75f484303a0ca', NULL),
      ('public', 'receipt_itemisation_outcomes', 'sibling_receipt_id', 'uuid', '89084c4aec0d7bb3ef92d577a8721f01c2bfa5eb5ea2487019097fc51513ce19', NULL),
      ('public', 'receipt_itemisation_outcomes', 'lines', 'integer', 'd92b61b048ad2385f9f1271619bd858b6c81a1be42e97b6b4e33e72cc44955e4', NULL),
      ('public', 'receipt_itemisation_outcomes', 'input_md5', 'text', '307311c79aef1606057e4e0ec75470ddfdf24941d47dd991e566bda5e43ca9e0', NULL),
      ('public', 'receipt_itemisation_outcomes', 'run_id', 'text', '6d26dfb9e3b3c82b122eb6cbb9d30e9f0208810939f8b7c6dd652969b4d89234', NULL),
      ('public', 'receipt_itemisation_outcomes', 'decided_at', 'timestamp with time zone', 'a91d5f2407d5e408868c90577bff10aee8514886d147b898484688091b39590a', NULL),
      ('public', 'receipt_line_sources', 'source_key', 'text', '2c1e4706f54d8ec5115abb74b3aaf8b143555eaced4c2796c7b0774a12b7f538', NULL),
      ('public', 'receipt_line_sources', 'json_root', 'text', '8ab636ae50ea9da7f646a5f72167d51054e3db07125af6b6c5b59c20136b55ef', NULL),
      ('public', 'receipt_line_sources', 'json_path', 'text[]', '3fefcd6afac3439edb4dc4271585f114c95b5da100b4ddffc6d7e7fc1a9bd996', NULL),
      ('public', 'receipt_line_sources', 'priority', 'integer', '6286d7c7ae3eaf99faf269cbb248ecfd438f4e4083fb0d1844bb309992a4a4bb', NULL),
      ('public', 'receipt_line_sources', 'requires_reconcile', 'boolean', '243edb66d32a24d4b2e6c4c98db915a08595d1ea08a45dd608cae04ceff7f76c', NULL),
      ('public', 'receipt_line_sources', 'description_keys', 'text[]', '6e458eb15ae1e4a597eda8fb36f8e0ee7a1c61287a06d866ba93014ab7175972', NULL),
      ('public', 'receipt_line_sources', 'part_number_keys', 'text[]', '7f28b0eb43fb786023a7d1c4a5d2ff696c96c5ef6b871d1f332dbb40e548d36b', NULL),
      ('public', 'receipt_line_sources', 'quantity_keys', 'text[]', '3cdc571feb48fc1dc5a1dfcc69a148ef882dcccb70a2a5644690142da9bf114e', NULL),
      ('public', 'receipt_line_sources', 'unit_price_keys', 'text[]', '61b0c23b7414e4d82dd5cc7e9570ff6e1a09b78bd871f8d860767705ee750b67', NULL),
      ('public', 'receipt_line_sources', 'total_keys', 'text[]', '575fcee0caf386e4389de8bf0682548d4e6641cd82de031ed7f711567bda8da0', NULL),
      ('public', 'receipt_line_sources', 'category_keys', 'text[]', '2fa27c445e5efd48c810ad2eedc30a8f92f044b37505081c5a5a40e4824dfb49', NULL),
      ('public', 'receipt_line_sources', 'active', 'boolean', 'f4e60393ecdd8f0f1d4720c38cb7b5ba27325f26df654e0de1f2c23939200ade', NULL),
      ('public', 'receipt_line_sources', 'note', 'text', 'fdf8ec59ab9a48993e51cc8b1fa0e5e926eba1df9382cb01182d3cb46d4dec79', NULL),
      ('public', 'receipt_line_sources', 'created_at', 'timestamp with time zone', '3d27cb4611a7f7c63fd2ca615cc527326eda7266f906ed7c77baa46951f6dec3', NULL)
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
