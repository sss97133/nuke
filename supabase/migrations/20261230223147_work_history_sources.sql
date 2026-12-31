-- Explain which receipt readings supply lines and when an upload can suggest work.
-- Compare each prior description under the same lock COMMENT takes. Keep concurrent edits.
-- Revert with supabase/rollbacks/20261230223147_work_history_sources_down.sql.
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
      ('public', 'organization_images', NULL, NULL, 'Like vehicle_images: photo uploads tied to orgs with GPS for auto-tagging', 'One image entry for an organization, with its uploader, storage locator, optional capture details and visibility settings. A contractor may cite the image as a work document. This table carries no vehicle key and the GPS assignment function skips these rows.'),
      ('public', 'organization_images', 'id', 'uuid', NULL, 'Identifies this organization image. A contractor contribution can cite it through source_image_id. The link alone leaves the vehicle and receipt line unresolved.'),
      ('public', 'organization_images', 'organization_id', 'uuid', NULL, 'Organization whose gallery received the image. Uploaders select the organization independently of GPS. The reference specifies cascading deletion with the organization.'),
      ('public', 'organization_images', 'user_id', 'uuid', NULL, 'Account that supplied the image. The gallery checks this ID before offering Log Work. Uploading a photo does not establish who took it or performed the work.'),
      ('public', 'organization_images', 'image_url', 'text', NULL, 'Required storage locator supplied after upload. The gallery can use it when a display variant is missing. A stored URL alone cannot establish file availability.'),
      ('public', 'organization_images', 'thumbnail_url', 'text', NULL, 'Optional preview locator. AddOrganizationData can reuse the original URL here, so a separate thumbnail may never have been generated.'),
      ('public', 'organization_images', 'medium_url', 'text', NULL, 'Optional medium-size image locator selected by the gallery. The two web upload forms can leave this empty even when an original exists.'),
      ('public', 'organization_images', 'large_url', 'text', NULL, 'Optional larger display locator. The work form preview falls back to image_url. AddOrganizationData can supply the original URL for both.'),
      ('public', 'organization_images', 'taken_at', 'timestamp with time zone', NULL, 'Reported capture time, often from file metadata. The gallery sorts newer captures first and places undated entries last. A capture clock alone cannot date the pictured work.'),
      ('public', 'organization_images', 'uploaded_at', 'timestamp with time zone', NULL, 'Upload time recorded on the row, defaulting to database transaction time. The web upload stores bytes before inserting this row. Capture may have occurred much earlier.'),
      ('public', 'organization_images', 'caption', 'text', NULL, 'Supplied image description. AddOrganizationData copies the filename here. A case-insensitive substring match can send even an ordinary filename through work-order handling before insertion.'),
      ('public', 'organization_images', 'is_primary', 'boolean', NULL, 'Preferred image flag. The web page clears earlier choices and sets the new flag separately from updating the organization logo. Check the current selection before displaying it.'),
      ('public', 'organization_images', 'category', 'text', NULL, 'Gallery classification such as facility, equipment or work. Both web upload paths initially use facility. This label alone cannot establish what the image depicts.'),
      ('public', 'organization_images', 'exif_data', 'jsonb', NULL, 'Optional file metadata supplied by the uploader, potentially including coordinates. The gallery requests it through organization_image_locations under separate viewer checks.'),
      ('public', 'organization_images', 'latitude', 'numeric(10,8)', NULL, 'Optional capture latitude in degrees. Location access is checked separately from gallery access. The GPS assignment trigger skips organization images.'),
      ('public', 'organization_images', 'longitude', 'numeric(11,8)', NULL, 'Optional capture longitude in degrees. Read with latitude through the location reader. These coordinates alone cannot establish a vehicle or job association.'),
      ('public', 'organization_images', 'location_name', 'text', NULL, 'Optional place label. AddOrganizationData can derive it from file coordinates. Check the location reader before displaying it. The label does not establish where the work was done.'),
      ('public', 'organization_images', 'timeline_event_id', 'uuid', NULL, 'Optional link to business_timeline_events. Deleting the event clears this reference. A web upload can record image URLs on a separate event without setting this field.'),
      ('public', 'organization_images', 'created_at', 'timestamp with time zone', NULL, 'Image row creation time by default. The gallery uses this as a secondary sort key after capture time. The analysis queue uses row creation to measure age.'),
      ('public', 'organization_images', 'updated_at', 'timestamp with time zone', NULL, 'Row timestamp that defaults to insertion time. Check the writer for later changes. The gallery''s primary-image update does not explicitly refresh this field.'),
      ('public', 'organization_images', 'ai_scanned', 'boolean', NULL, 'Scan flag, initially false. The batch scanner considers false or missing flags on eligible unqueued rows. It sets this flag when writing results.'),
      ('public', 'organization_images', 'ai_scan_date', 'timestamp with time zone', NULL, 'Time assigned by the batch scanner when saving its result. The image may have been taken and uploaded on different dates.'),
      ('public', 'organization_images', 'ai_description', 'text', NULL, 'Generated description stored separately from the supplied caption. Ordinary gallery reads exclude it. Verify any resulting work claim against supporting evidence.'),
      ('public', 'organization_images', 'ai_confidence', 'numeric(3,2)', NULL, 'Optional numeric confidence supplied by the analysis writer. The batch scanner uses zero when no score is returned. The column imposes no probability range.'),
      ('public', 'organization_images', 'is_sensitive', 'boolean', 'Marks image as containing sensitive/private information', 'Sensitivity flag used with visibility_level by image policies. A caption match alone can set it before insertion. Check viewer access separately from the gallery blur.'),
      ('public', 'organization_images', 'sensitivity_type', 'text', 'Type of sensitive data: work_order, financial, internal_only, proprietary', 'Reason for handling an image as sensitive. The caption detector assigns work_order before the bundle trigger runs. Match the stored image and resulting contribution separately before attributing work.'),
      ('public', 'organization_images', 'visibility_level', 'text', 'Who can see this image: public, internal_only (org members), owner_only, contributor_only', 'Image row audience, interpreted with sensitivity and viewer relationship. Internal images allow the uploader, active owners and active contributors. Both owner_only and contributor_only allow the uploader and active owners. Location fields have additional checks.'),
      ('public', 'organization_images', 'blur_preview', 'boolean', 'Show blurred thumbnail until clicked to reveal', 'Display hint for the organization gallery. The preview blurs when both this flag and is_sensitive are true. Access depends on the viewer and the image policies.'),
      ('public', 'organization_images', 'contains_financial_data', 'boolean', 'Quick flag for images containing pricing/invoice data', 'A caption match can set this flag before anyone reads the contents. The gallery offers Log Work for a flagged image to its uploader. Costs and payment require evidence beyond this flag.'),
      ('public', 'organization_images', 'ai_analysis', 'jsonb', NULL, 'Optional structured analysis. The batch scanner can include a model label, scan time and raw result. The pending queue requires this field to be null.'),
      ('public', 'organization_images', 'ai_tags', 'text[]', NULL, 'Optional text labels proposed by the analysis writer. A label alone cannot establish a vehicle match, shop capability or verified repair.'),
      ('public', 'organization_images', 'processed_at', 'timestamp with time zone', NULL, 'Processing timestamp. The batch scanner writes it with the scan date. It cannot establish when a person reviewed or confirmed a result.'),
      ('public', 'organization_images', 'queued_for_analysis', 'boolean', NULL, 'Queue flag set on insert for eligible image categories without a result. The queue also checks the attempt count and ai_analysis before counting a pending image.'),
      ('public', 'organization_images', 'analysis_attempts', 'integer', NULL, 'Recorded analysis attempt count, initially zero. The pending queue includes null counts or counts below three when the image is queued and no result exists.'),
      ('public', 'organization_images', 'last_analysis_attempt', 'timestamp with time zone', NULL, 'Optional timestamp of the most recently recorded attempt. The queue tests the count and result separately. A timestamp alone cannot establish successful processing.'),
      ('public', 'receipt_document_kind_rules', NULL, NULL, 'Ordered case-insensitive regex rules; first match by priority wins. vendor = vendor_name, doctype = extracted document_type, text = first 400 chars of OCR text (whitespace collapsed).', 'Rules for classifying a receipt from the vendor, document type, text, line descriptions or a vendor specialty. Test amount bounds first. Among eligible matches the lowest priority number wins, then the earliest rule_id in database sort order. Existing classifications need a separate review when rules change.'),
      ('public', 'receipt_document_kind_rules', 'rule_id', 'text', NULL, 'Stable rule key recorded in the classifier result. When priorities tie, the first matching rule in ascending rule_id order wins.'),
      ('public', 'receipt_document_kind_rules', 'priority', 'integer', NULL, 'Search order, lowest number first. A rule must meet its amount bounds and match its designated input before it can win.'),
      ('public', 'receipt_document_kind_rules', 'kind', 'public.receipt_doc_kind', NULL, 'Document category returned by a match. A quote can have a vehicle link while being excluded from receipt work and spend totals.'),
      ('public', 'receipt_document_kind_rules', 'pattern', 'text', NULL, 'Case-insensitive regular expression for the designated input. A specialty rule uses the matching vendor specialty pattern instead.'),
      ('public', 'receipt_document_kind_rules', 'note', 'text', NULL, 'Optional explanation of the classification rule. The classifier tests the selected input and any amount bounds. It does not evaluate this note.'),
      ('public', 'receipt_document_kind_rules', 'created_at', 'timestamp with time zone', NULL, 'Database insertion time for the rule by default. A receipt records its own classification time separately.'),
      ('public', 'receipt_document_kind_rules', 'amount_min', 'numeric', NULL, 'Inclusive minimum for testing this rule. An empty minimum applies no lower bound. The classifier compares a missing document amount as zero.'),
      ('public', 'receipt_document_kind_rules', 'amount_max', 'numeric', NULL, 'Inclusive maximum for testing this rule. An empty maximum applies no upper bound. A positive maximum can admit a missing amount because it is compared as zero.'),
      ('public', 'receipt_itemisation_outcomes', NULL, NULL, 'What receipt_itemise_retained() decided for a receipt''s current stored reading (grain: one receipt; input_md5 = md5 of raw_extraction || raw_json, so a re-read reopens it). Outcomes other than itemised are the re-read work list. Service only; counts are safe to publish, rows are not.', 'Latest decision by receipt_itemise_retained for one receipt. A changed reading can reopen an eligible receipt with no items. The service reread worklist considers only no_lines_held and held_unreconciled, subject to current receipt, link, source and prior reread checks. A same-file hold reopens separately if no qualifying sibling remains. Individual results are service records. Publish only safe aggregates.'),
      ('public', 'receipt_itemisation_outcomes', 'receipt_id', 'uuid', NULL, 'Parent receipt and unique key for its latest itemisation decision. A new attempt replaces the prior outcome for this receipt.'),
      ('public', 'receipt_itemisation_outcomes', 'outcome', 'text', NULL, 'Result of the attempt. itemised means lines were written. Other states distinguish no usable lines, failed reconciliation, a conflicting total, private text or a same-file sibling.'),
      ('public', 'receipt_itemisation_outcomes', 'source_key', 'text', NULL, 'Reading location selected before the final checks. It can remain set on a hold. No selection leaves this empty, including when every usable source fails required reconciliation.'),
      ('public', 'receipt_itemisation_outcomes', 'sibling_receipt_id', 'uuid', NULL, 'Other linked receipt with the same custodian and matching file reference that already had items. Deleting that receipt clears this reference. A retry checks for any qualifying sibling.'),
      ('public', 'receipt_itemisation_outcomes', 'lines', 'integer', NULL, 'Number of items added by this attempt. Holds and refusals record zero even when the reading contained line candidates.'),
      ('public', 'receipt_itemisation_outcomes', 'input_md5', 'text', NULL, 'Fingerprint of the stored raw_extraction and raw_json text used to skip repeat work. A change can reopen an otherwise eligible receipt without items. Changes to rules alone leave this fingerprint unchanged.'),
      ('public', 'receipt_itemisation_outcomes', 'run_id', 'text', NULL, 'Label for the batch that last decided this receipt. The writer uses the supplied nonempty label or generates one from UTC time. Several outcomes can share it.'),
      ('public', 'receipt_itemisation_outcomes', 'decided_at', 'timestamp with time zone', NULL, 'Transaction timestamp of the latest decision, replaced on retry. It dates processing independently of the document and the underlying work.'),
      ('public', 'receipt_line_sources', 'source_key', 'text', NULL, 'Stable name of a retained line location. Join it to receipt_items.line_source for recovered lines or receipt_itemisation_outcomes.source_key for a selection that may have ended in a hold.'),
      ('public', 'receipt_line_sources', 'json_root', 'text', NULL, 'Receipt column holding the reading, either raw_extraction or raw_json. The same nested field can appear in both.'),
      ('public', 'receipt_line_sources', 'json_path', 'text[]', NULL, 'One to four path components under json_root. The writer proceeds only when the selected value is an array.'),
      ('public', 'receipt_line_sources', 'priority', 'integer', NULL, 'Unique search order, lowest number first. Earlier locations can be skipped. The writer selects a single array per attempt.'),
      ('public', 'receipt_line_sources', 'requires_reconcile', 'boolean', NULL, 'When true, require a document amount and a sum of line amounts. Compare sum plus tax with the amount, or sum with subtotal. Tolerance is the larger of 0.05 and one percent of the relevant absolute amount.'),
      ('public', 'receipt_line_sources', 'description_keys', 'text[]', NULL, 'Ordered field names for the line description. Only elements with a nonblank description contribute to the count and line sum.'),
      ('public', 'receipt_line_sources', 'part_number_keys', 'text[]', NULL, 'Field names in preference order for the part identifier. The writer checks the selected value alongside the description for private text.'),
      ('public', 'receipt_line_sources', 'quantity_keys', 'text[]', NULL, 'Ordered fields for unit count. The first nonblank value is parsed as a number. An unparseable value leaves quantity unknown.'),
      ('public', 'receipt_line_sources', 'unit_price_keys', 'text[]', NULL, 'Ordered fields for the price per unit. An empty list supplies no unit price. The line amount is read independently.'),
      ('public', 'receipt_line_sources', 'total_keys', 'text[]', NULL, 'Ordered fields for each line amount. The writer sums parseable amounts on described lines and stores the selected number as total_price.'),
      ('public', 'receipt_line_sources', 'category_keys', 'text[]', NULL, 'Ordered fields for the source''s line category. The first nonblank value is retained up to 60 characters.'),
      ('public', 'receipt_line_sources', 'active', 'boolean', NULL, 'Whether to consider this location on a new attempt. Disabling a rule leaves earlier item references intact.'),
      ('public', 'receipt_line_sources', 'note', 'text', NULL, 'Explanation of the reading format and the reason for this mapping. Any measurements in the note describe the sample taken then.'),
      ('public', 'receipt_line_sources', 'created_at', 'timestamp with time zone', NULL, 'Time this mapping row was added, defaulting to transaction start. A receipt can predate the mapping.')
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
