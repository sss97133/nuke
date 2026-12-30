-- Distinguish reported labor, self-confirmation, vehicle attribution and paper evidence.
-- Compare each prior description under the same lock COMMENT takes. Keep concurrent edits.
-- Revert with supabase/rollbacks/20261230220837_work_history_descriptions_down.sql.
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
      ('public', 'contractor_work_contributions', 'id', 'uuid', NULL, 'Identifies one reported contribution. Provider confirmation pairs this ID with the contractor_work_contribution source kind and a hash of selected fields.'),
      ('public', 'contractor_work_contributions', 'contractor_user_id', 'uuid', NULL, 'Account credited with the work. A generated record can name the image uploader. Only the named account can confirm it. Confirming does not independently establish who performed the work.'),
      ('public', 'contractor_work_contributions', 'organization_id', 'uuid', NULL, 'Organization named as the shop for this entry. On insert the contractor and organization identify the contributor relationship to count or create as pending.'),
      ('public', 'contractor_work_contributions', 'work_description', 'text', NULL, 'Description attributed to the entry. It can come from an image caption or an automatic label. Provider setup uses the text as a title. Inclusion in a confirmation hash alone cannot establish authorship.'),
      ('public', 'contractor_work_contributions', 'work_category', 'text', NULL, 'Optional classification of this work. The web form starts at mechanical. Public profile statistics group distinct categories without testing proficiency.'),
      ('public', 'contractor_work_contributions', 'work_date', 'date', NULL, 'Calendar day assigned to the entry. The form starts with the UTC date. The automatic image writer uses the capture date or current day. The start and end of work require separate evidence.'),
      ('public', 'contractor_work_contributions', 'labor_hours', 'numeric', NULL, 'Reported hours for this entry. The web form saves zero for an empty input. A change affects the confirmation hash. Check independent evidence before treating hours as measured time.'),
      ('public', 'contractor_work_contributions', 'hourly_rate', 'numeric', NULL, 'Rate used by the web form to value labor. The provider confirmation includes this rate. Verify actual compensation and the customer billing rate separately.'),
      ('public', 'contractor_work_contributions', 'total_labor_value', 'numeric', NULL, 'Labor value supplied by the writer. The form multiplies hours by the entered rate. The database does not recompute the amount when either input changes.'),
      ('public', 'contractor_work_contributions', 'materials_cost', 'numeric', NULL, 'Reported materials amount, defaulting to zero. A zero can come from an empty input. The contractor confirmation omits this field.'),
      ('public', 'contractor_work_contributions', 'total_value', 'numeric', NULL, 'Reported value of labor and materials. The web form adds the two amounts. The stored total alone cannot establish earnings, an invoice or settlement.'),
      ('public', 'contractor_work_contributions', 'source_image_id', 'uuid', NULL, 'Optional organization_images reference for the selected work document. This link alone cannot identify a receipt line, prove its contents or verify the person who did the work.'),
      ('public', 'contractor_work_contributions', 'source_document_url', 'text', NULL, 'Optional document locator. The web form submits the image ID instead. A URL alone carries no durable receipt identity or provider confirmation.'),
      ('public', 'contractor_work_contributions', 'extracted_from_ocr', 'boolean', NULL, 'Reported OCR origin, defaulting to false. The image helper can return pending_ocr and request manual entry. Attaching an image alone does not establish extraction.'),
      ('public', 'contractor_work_contributions', 'vehicle_id', 'uuid', NULL, 'Optional vehicle key used for organization contact and distinct vehicle counts. Deleting the linked vehicle cascades to the contribution. The web work form supplies only a label.'),
      ('public', 'contractor_work_contributions', 'vehicle_name', 'text', NULL, 'Free-text vehicle label. The technician day view uses it when no linked vehicle is returned. A matching name alone cannot identify a particular vehicle.'),
      ('public', 'contractor_work_contributions', 'is_public', 'boolean', NULL, 'Publication choice, defaulting to false. Public entries qualify for the public read policy and profile statistics. Separate policies cover the contractor and active organization owners.'),
      ('public', 'contractor_work_contributions', 'show_financial_details', 'boolean', NULL, 'Financial display choice for profile statistics. Only opted-in values contribute to public_revenue. The caller''s own public entries can still count toward their total and average rate.'),
      ('public', 'contractor_work_contributions', 'show_on_contractor_profile', 'boolean', NULL, 'Profile display preference, defaulting to true. The profile statistics view filters on is_public and does not consult this flag.'),
      ('public', 'contractor_work_contributions', 'verified_by_shop', 'boolean', NULL, 'Recorded shop verification flag. Provider setup displays it and includes it in the confirmation hash. Check the underlying shop decision separately because this entry identifies no reviewer.'),
      ('public', 'contractor_work_contributions', 'verified_at', 'timestamp with time zone', NULL, 'Optional recorded time of shop verification. It identifies neither the reviewer nor the contractor''s own confirmation time.'),
      ('public', 'contractor_work_contributions', 'confidence_score', 'integer', NULL, 'Optional score from 0 to 100. The default is 100 even without supporting evidence. The score cannot establish shop approval or independent corroboration.'),
      ('public', 'contractor_work_contributions', 'metadata', 'jsonb', NULL, 'Additional context. Check auto_generated, source and needs_review where present before attributing the statement to a person. Absence of these flags cannot establish authorship. The confirmation hash omits this field.'),
      ('public', 'contractor_work_contributions', 'created_at', 'timestamp with time zone', NULL, 'Insertion time by default. The technician day view selects by work_date but uses created_at to order entries. Delayed entry can put the two on different days.'),
      ('public', 'contractor_work_contributions', 'updated_at', 'timestamp with time zone', NULL, 'Row timestamp that defaults to transaction time on insert. No update trigger advances it here. Compare the current provider snapshot with the signed version to check confirmed fields.'),
      ('public', 'contractor_work_contributions', 'contractor_hourly_rate', 'numeric', 'What the contractor was actually paid per hour (e.g., €30-35)', 'Reported contractor pay rate per hour. This is separate from the customer billing rate and from hourly_rate in the confirmation. Actual payment requires settlement evidence.'),
      ('public', 'provider_record_confirmations', NULL, NULL, 'An account''s signed confirmation of its own legacy provider record (contractor_work_contributions, technicians) as shown. Rung self_confirmed; not skill evidence. Immutable.', 'One account''s immutable confirmation of selected fields on a contractor contribution or technician record. Provider setup shows a summary. Self-confirmation does not establish approval of a rate, a payment or skill.'),
      ('public', 'provider_record_confirmations', 'id', 'uuid', NULL, 'Identifies one immutable confirmation. Confirming an already recorded version again returns its existing ID and signing time.'),
      ('public', 'provider_record_confirmations', 'user_id', 'uuid', NULL, 'Signed-in account that confirmed its own record. The writer checks it against the named contractor or technician account. This is separate from any shop reviewer.'),
      ('public', 'provider_record_confirmations', 'source_kind', 'text', NULL, 'Selects the source of the statement. contractor_work_contribution refers to one reported job entry and technician refers to one technician record. Their snapshots contain different fields.'),
      ('public', 'provider_record_confirmations', 'source_id', 'uuid', NULL, 'Identifier in the table selected by source_kind. The writer resolves it when signing. No foreign key on this column guarantees the source still exists.'),
      ('public', 'provider_record_confirmations', 'snapshot', 'jsonb', NULL, 'Selected source fields at confirmation time. Both source kinds include a rate that the web and iOS summaries omit. A contribution snapshot excludes the supporting image, materials and total.'),
      ('public', 'provider_record_confirmations', 'snapshot_hash', 'text', NULL, 'SHA-256 of the UTF-8 text of the JSONB snapshot. The writer checks the submitted value against the current source and deduplicates by account, source kind, source ID and hash.'),
      ('public', 'provider_record_confirmations', 'rung', 'text', NULL, 'Always self_confirmed. This records the person''s own statement. It confers no independent verification, skill credit or payment authority.'),
      ('public', 'provider_record_confirmations', 'signed_at', 'timestamp with time zone', NULL, 'Database statement time for this confirmation. The reader chooses the latest by signed_at and then ID, both descending. Repeating an earlier version does not advance its time.'),
      ('public', 'receipt_items', NULL, NULL, 'Line items parsed from receipt OCR (grain: receipt x line). Writer: SQL extract_parts_from_ocr; read by forensic-deal-jacket. Rows 2026-05-03 .. 2026-05-08. Amounts are private.', 'One reported line on a receipt, including work read from uploaded documents and retained extractions. Check the parent, current vehicle decision and document kind. A proposed work match cannot establish installation or payment.'),
      ('public', 'receipt_items', 'id', 'uuid', NULL, 'Identity of this line across work reconciliation and spend records. Similar descriptions on the same document can refer to different lines.'),
      ('public', 'receipt_items', 'receipt_id', 'uuid', NULL, 'Parent document that supplies the vehicle link, document kind and access context. Deleting the parent cascades to its lines.'),
      ('public', 'receipt_items', 'line_number', 'integer', NULL, 'Position within the receipt, unique when supplied. The retained reader numbers qualifying descriptions in source order. This can differ from a printed line number.'),
      ('public', 'receipt_items', 'description', 'text', NULL, 'Text read from the document for this line. The work reader uses it to classify the entry and find a relevant area of the vehicle in photos.'),
      ('public', 'receipt_items', 'part_number', 'text', NULL, 'Part identifier as read. It can help classify a line. The document alone cannot establish fitment or installation.'),
      ('public', 'receipt_items', 'vendor_sku', 'text', NULL, 'Optional seller-specific stock code. Interpret it with the vendor on the parent receipt. The work reader uses part_number separately.'),
      ('public', 'receipt_items', 'category', 'text', NULL, 'Category supplied by the line reading. A trade or payment category can distinguish a VIN given in exchange from the subject vehicle. Work classification is computed separately.'),
      ('public', 'receipt_items', 'quantity', 'numeric', NULL, 'Number of units reported for the line. Missing quantity remains unknown. Printed labor hours have a separate field.'),
      ('public', 'receipt_items', 'unit_price', 'numeric', NULL, 'Reported price per unit. The work reader takes the recorded line total separately and does not multiply this value by quantity.'),
      ('public', 'receipt_items', 'total_price', 'numeric', NULL, 'Amount attributed to this line. The spend reader uses nonzero line totals from eligible documents verified against items plus tax. A quoted price alone adds no spend.'),
      ('public', 'receipt_items', 'created_at', 'timestamp with time zone', NULL, 'When this item row was stored, defaulting to transaction start. A retained reading can be itemised long after the document and work dates.'),
      ('public', 'receipt_vehicle_links', NULL, NULL, NULL, 'One decision to link a receipt to a vehicle or hold it for review. At most one decision per receipt can have no retirement time. Check both status and retired_at before using it. A quote can stay linked without counting as spend or work.'),
      ('public', 'receipt_vehicle_links', 'id', 'uuid', NULL, 'ID of one link decision. The work reader cites it alongside receipt and item IDs so a later reassignment can be distinguished from the earlier evidence.'),
      ('public', 'receipt_vehicle_links', 'receipt_id', 'uuid', NULL, 'Parent receipt under review. Multiple historical decisions can refer to it. Only one can remain unretired, including a hold.'),
      ('public', 'receipt_vehicle_links', 'vehicle_id', 'uuid', NULL, 'Vehicle selected for a linked decision. A held row can retain a candidate vehicle. Check status and retirement before attributing the paper.'),
      ('public', 'receipt_vehicle_links', 'user_id', 'uuid', NULL, 'Account copied from the parent receipt by the trigger. Direct reads use this ID. Custody of the document alone cannot identify who paid or performed the work.'),
      ('public', 'receipt_vehicle_links', 'status', 'text', NULL, 'linked admits the vehicle association and held records an unresolved decision. Either state can be historical. A current link can still be excluded from a particular reader.'),
      ('public', 'receipt_vehicle_links', 'basis', 'text', NULL, 'Method supporting the association, such as a matching VIN, a cited document, fitment or chronology. Read basis_ref for the specific evidence.'),
      ('public', 'receipt_vehicle_links', 'basis_ref', 'jsonb', NULL, 'Evidence for this decision, which may include the source identifier, agreeing signals or held candidates. The link trigger rejects an empty object for a linked match.'),
      ('public', 'receipt_vehicle_links', 'confidence', 'numeric', NULL, 'Link score from zero to one. The work reader weighs it alongside the photo and date evidence to evaluate a separate candidate match.'),
      ('public', 'receipt_vehicle_links', 'hold_reason', 'text', NULL, 'Required explanation for a hold. Check for ambiguity, a missing account relationship, duplicate reading or implausible amount before retrying.'),
      ('public', 'receipt_vehicle_links', 'tie_kind', 'text', NULL, 'Relationship found between the receipt account and vehicle when checking the link. An uploader or a previous owner may qualify.'),
      ('public', 'receipt_vehicle_links', 'type_gate', 'text', NULL, 'Vehicle compatibility check against signals such as make, model and class. A linked row can pass or remain unknown. A contradiction blocks the match.'),
      ('public', 'receipt_vehicle_links', 'page_date', 'date', NULL, 'Date selected from the document or receipt fields. The work reader prefers an eligible line date. A page date alone cannot establish when work occurred.'),
      ('public', 'receipt_vehicle_links', 'page_date_source', 'text', NULL, 'Field that supplied page_date. The selector checks extracted transaction dates before receipt, transaction and purchase dates. A fallback matching the UTC upload day is discarded.'),
      ('public', 'receipt_vehicle_links', 'run_id', 'text', NULL, 'Label supplied by the linking pass. Several receipts and retries can share a label. Use id for the exact decision.'),
      ('public', 'receipt_vehicle_links', 'created_at', 'timestamp with time zone', NULL, 'Time the database recorded the link decision, defaulting to transaction start. Keep the document date and work date separate.'),
      ('public', 'receipt_vehicle_links', 'retired_at', 'timestamp with time zone', NULL, 'Time this decision ceased to be current. A replacement can retire the earlier row. An excluded document can arrive already retired.')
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
    IF existing IS DISTINCT FROM item.prior THEN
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
