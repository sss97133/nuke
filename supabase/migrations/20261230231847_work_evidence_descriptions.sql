-- Document work attribution, tools, receipt matching, invoices and payment statements.
-- Compare each prior description under the same lock COMMENT takes. Keep concurrent edits.
-- Revert with supabase/rollbacks/20261230231847_work_evidence_descriptions_down.sql.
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
      ('public', 'equipment', NULL, NULL, 'Shop equipment ledger. current_value_computed depreciates from purchase_cost × (1 - hours_used_observed / est_useful_life_hours). hours_used_observed is accumulated from equipment_usage_evidence rows (photo-derived). See encyclopedia chapter 05 "How it depreciates assets".', 'Equipment records include inferred tools and declared facility assets. Check source before treating a label as reservable capacity or a recorded cost as a purchase. Photo-based hours and the generated asset value are estimates.'),
      ('public', 'equipment', 'id', 'uuid', NULL, 'Equipment record key. A reservation cites the declared asset by this ID. A photo matched to this key can still leave the physical unit uncertain.'),
      ('public', 'equipment', 'name', 'text', NULL, 'Equipment label. The facility writer matches a declaration within one shop and asset kind by case-insensitive label. The photo resolver searches names across shops.'),
      ('public', 'equipment', 'category', 'text', NULL, 'Descriptive equipment group. The declaration writer copies the asset kind here. Tool matching can use this group with the name, while facility reservations require a declaration.'),
      ('public', 'equipment', 'manufacturer', 'text', NULL, 'Recorded maker, if known. The private work-order image reader can show this alongside a matched item. A shared maker cannot identify an individual tool.'),
      ('public', 'equipment', 'model', 'text', NULL, 'Reported equipment model. Multiple physical units can share this value. The photo name resolver does not compare the model field.'),
      ('public', 'equipment', 'serial_number', 'text', NULL, 'Optional serial label for the item. The image reader returns the recorded label without independently checking it against the photo. The table permits repeated values.'),
      ('public', 'equipment', 'purchase_date', 'date', NULL, 'Reported acquisition date when known. The generated value calculation uses estimated hours and leaves elapsed calendar time out.'),
      ('public', 'equipment', 'purchase_cost', 'numeric(10,2)', NULL, 'Recorded acquisition amount. Some photo-based entries carry an estimated price. Check source and supporting records before counting a purchase. This table has no currency field.'),
      ('public', 'equipment', 'est_useful_life_hours', 'numeric(10,1)', NULL, 'Estimated lifetime in hours used as the depreciation denominator. If missing or zero, the generated value falls to zero even with a recorded cost.'),
      ('public', 'equipment', 'est_useful_life_years', 'numeric(5,1)', NULL, 'Optional estimate of useful life in years. The generated value uses the separate hours estimate and does not convert years to hours.'),
      ('public', 'equipment', 'hours_used_observed', 'numeric(10,1)', NULL, 'Stored estimate of operating hours. refresh_equipment_hours sums linked minute estimates and divides by 60 without rechecking the photos. Rows with no evidence retain their prior value.'),
      ('public', 'equipment', 'hours_used_last_computed_at', 'timestamp with time zone', NULL, 'Transaction time of the hours refresh for an item with linked evidence. It can advance even when all minute estimates are missing and the prior total is kept.'),
      ('public', 'equipment', 'current_value_computed', 'numeric(10,2)', NULL, 'Generated cost remaining after estimated hours consume a share of useful life, floored at zero. Missing cost counts as zero and missing hours used count as zero. Check the inputs before interpreting a zero as exhausted value.'),
      ('public', 'equipment', 'status', 'text', NULL, 'Recorded service state. The default is in_service, including on some inferred items. The facility reader also requires a member declaration for the shop.'),
      ('public', 'equipment', 'notes', 'text', NULL, 'Context for this entry, including estimation assumptions or an unresolved historical shop reference. Check these before relying on identity or purchase cost.'),
      ('public', 'equipment', 'source', 'text', NULL, 'Basis of the equipment record. photo_evidence_inferred can describe a tool inferred by name. member_declaration identifies a facility asset backed by a signed observation.'),
      ('public', 'equipment', 'created_at', 'timestamp with time zone', NULL, 'Equipment row creation time, defaulting to the start of the transaction. An acquisition or the first appearance in a photo may be earlier.'),
      ('public', 'equipment', 'updated_at', 'timestamp with time zone', NULL, 'Row timestamp initialized at insertion and refreshed on a changed facility declaration. The hours refresh writes hours_used_last_computed_at separately.'),
      ('public', 'equipment', 'declared_by_user_id', 'uuid', NULL, 'Account that signed the current facility declaration as an active owner or member. A later changed declaration can replace this signer. This field leaves the tool operator unknown.'),
      ('public', 'equipment', 'evidence', 'jsonb', NULL, 'Optional array of supporting links or image references for a declaration. The facility reader shows the count. Separate equipment_usage_evidence rows supply estimated hours.'),
      ('public', 'equipment_usage_evidence', NULL, NULL, 'Per-photo equipment-visible atoms. The cascade target for "tool X is visible in photo Y → +1 use-evidence". Aggregated to update equipment.hours_used_observed.', 'Reported association between equipment and an image or work context. A photo can represent a whole day. Check the writer before relying on minutes, operator or state. The hours refresh can count estimates that the work-order reader excludes.'),
      ('public', 'equipment_usage_evidence', 'id', 'uuid', NULL, 'Key of one equipment association. The private image reader reports it as evidence_id. A sighting within the photo has its own observation and source pointer.'),
      ('public', 'equipment_usage_evidence', 'equipment_id', 'uuid', NULL, 'Linked equipment entry, if identified. A caller can supply it or the SQL writer can infer it from a name without checking the shop. Deleting the equipment cascades to these rows.'),
      ('public', 'equipment_usage_evidence', 'derived_from_image_id', 'uuid', NULL, 'Source image reference. The SQL writer can choose any representative frame for the equipment and capture day. Check the image and its current vehicle before using the association.'),
      ('public', 'equipment_usage_evidence', 'vehicle_id', 'uuid', NULL, 'Vehicle attributed to this evidence by the writer. The job image reader requires it to match the vehicle of the qualifying frame. That match alone cannot assign a job.'),
      ('public', 'equipment_usage_evidence', 'technician_id', 'uuid', NULL, 'Optional technician reference copied by the photo script from the person visible in the frame. The SQL photo writer leaves it empty. Presence cannot establish who operated the tool.'),
      ('public', 'equipment_usage_evidence', 'observed_at', 'timestamp with time zone', NULL, 'Time assigned to the evidence. The script uses the supplied capture timestamp. The SQL writer reduces the image time to a date before storing it, losing time-of-day precision.'),
      ('public', 'equipment_usage_evidence', 'use_context', 'text', NULL, 'Reported setting for the tool. The script can default to observed_in_frame. The SQL writer labels a recognized tool in a labor frame observed_in_labor_frame.'),
      ('public', 'equipment_usage_evidence', 'estimated_use_minutes', 'integer', NULL, 'Estimated minutes. The SQL writer takes one matching work session duration or 30. The photo script substitutes 30 even for a supplied zero. An insert omitting the field gets the table default of 60.'),
      ('public', 'equipment_usage_evidence', 'visible_state', 'text', NULL, 'Reported state in the frame. Both photo paths can assign in_use by default. Check the underlying image and work evidence before inferring operation.'),
      ('public', 'equipment_usage_evidence', 'notes', 'text', NULL, 'Optional writer context. The photo script can include the source filename. Use the image reference to check the frame.'),
      ('public', 'equipment_usage_evidence', 'source_method', 'text', NULL, 'Writer label that distinguishes the per-photo classification path from the grouped labor-day estimate. Check this before interpreting timestamps or minutes.'),
      ('public', 'equipment_usage_evidence', 'confidence', 'numeric(3,2)', NULL, 'Writer-supplied score. The SQL photo writer assigns 0.7 and the script copies the classification score. Neither verifies the operator or the estimated duration.'),
      ('public', 'equipment_usage_evidence', 'created_at', 'timestamp with time zone', NULL, 'Evidence row insertion time, defaulting to transaction start. A later processing run can create the association long after the recorded observation.'),
      ('public', 'receipt_relation_rules', NULL, NULL, NULL, 'Public rules for comparing two receipts from the same user and vendor. Several rules can apply to one pair. Vehicle spend uses only established same_purchase links whose other document is also eligible on that vehicle.'),
      ('public', 'receipt_relation_rules', 'rule_key', 'text', NULL, 'Stable key cited by receipt_relations. The purchase comparison selects separate keys for equal totals with shared item words and for pages that add up to one invoice.'),
      ('public', 'receipt_relation_rules', 'relation', 'text', NULL, 'Meaning of the match. same_purchase identifies repeated cost, returns connects a credit to a purchase, and shares_invoice_number records a common printed number.'),
      ('public', 'receipt_relation_rules', 'establishes', 'boolean', NULL, 'Whether the rule treats the relationship as established. Vehicle spend also requires same_purchase, a current link and eligibility of the other receipt on the same vehicle before dropping a copy.'),
      ('public', 'receipt_relation_rules', 'params', 'jsonb', NULL, 'Rule settings. The purchase and return tests use days as an inclusive date window, defaulting to zero when absent. The shared invoice number test uses no date limit.'),
      ('public', 'receipt_relation_rules', 'description', 'text', NULL, 'Human explanation of the comparison. Check the rule key, parameters and receipt_relations_due for the exact tests and tie handling.'),
      ('public', 'receipt_relations', NULL, NULL, 'receipt_relations_v1: receipt -> receipt edges by rule row (receipt_relation_rules). Written only by receipt_relations_fold; retired, never deleted.', 'One directed link between two receipts under a named rule. The service fold retires links that cease to qualify. Deleting either parent receipt also deletes its links, including retired ones.'),
      ('public', 'receipt_relations', 'id', 'bigint', NULL, 'Identifier of one recorded match. The same ordered pair and rule can get a new ID if the match returns after retirement.'),
      ('public', 'receipt_relations', 'receipt_id', 'uuid', NULL, 'Starting receipt. For a repeated purchase this is the copy or continuation page. For a return it is the negative document. For a shared number it has the lower ID in text order.'),
      ('public', 'receipt_relations', 'related_receipt_id', 'uuid', NULL, 'Other receipt. For a repeated purchase this is the preferred document or grand total page. A return points to the purchase with the most shared item words, then the shortest date gap. A tied best match stays unlinked.'),
      ('public', 'receipt_relations', 'rule_key', 'text', NULL, 'Reference to the comparison rule. Only one live link can exist for the same ordered pair and rule. Another rule can describe the same two papers.'),
      ('public', 'receipt_relations', 'basis_ref', 'jsonb', NULL, 'Evidence recorded when the match was added, including the day gap, count of distinct shared item words and, for invoice pages, whether the lines add up. A missing date can leave the gap unknown.'),
      ('public', 'receipt_relations', 'run_id', 'text', NULL, 'Label of the fold that inserted the link. A caller can supply it. Otherwise the fold generates a label using the UTC clock. Several matches can share one label.'),
      ('public', 'receipt_relations', 'created_at', 'timestamp with time zone', NULL, 'Transaction time when the fold recorded this match. The paper dates used to compare purchases come from the receipts.'),
      ('public', 'receipt_relations', 'retired_at', 'timestamp with time zone', NULL, 'Null while the fold still treats the link as current. Set to transaction time when the ordered pair and rule cease to qualify. Vehicle spend ignores retired links.'),
      ('public', 'receipt_source_custody_rules', NULL, NULL, NULL, 'Rules that label the location of a held receipt for a possible reread. The service worklist matches the selected source against these patterns in rank order. File availability and the person''s permission require separate checks.'),
      ('public', 'receipt_source_custody_rules', 'custody_state', 'text', NULL, 'Rule key returned for the first matching source on receipt_reread_worklist. A source with no matching rule gets a null state.'),
      ('public', 'receipt_source_custody_rules', 'rank', 'integer', NULL, 'Unique order of evaluation, lowest number first. The protected folder rule precedes the broader rule for absolute local paths.'),
      ('public', 'receipt_source_custody_rules', 'source_pattern', 'text', NULL, 'Case-sensitive PostgreSQL regular expression matched against the source already selected for the worklist. It classifies the location without fetching the file.'),
      ('public', 'receipt_source_custody_rules', 'unattended_readable', 'boolean', NULL, 'Whether the rule expects the source to be readable without someone present. The document reader checks source kind, local options and path restrictions independently of this flag.'),
      ('public', 'receipt_source_custody_rules', 'description', 'text', NULL, 'Explanation of the expected custody and reading conditions for this kind of source. Check the attempted read separately for missing files or access errors.'),
      ('public', 'receipt_vendor_specialties', NULL, NULL, NULL, 'One cited part of a vendor''s vehicle range. A vendor can have several rows. The document classifier uses vendor evidence to suggest a category. The receipt resolver also checks the candidate vehicle against each applicable restriction.'),
      ('public', 'receipt_vendor_specialties', 'id', 'bigint', NULL, 'Key for one specialty row. When several rows match the specialty step of document classification, the lowest ID supplies the cited match.'),
      ('public', 'receipt_vendor_specialties', 'vendor_slug', 'text', NULL, 'Short name shared by a vendor''s range entries. The classifier returns it as the match and the resolver keeps it in the link evidence.'),
      ('public', 'receipt_vendor_specialties', 'vendor_pattern', 'text', NULL, 'Case-insensitive regular expression. The link resolver tests the vendor name alone. The document classifier tests the vendor name joined to the supplied text.'),
      ('public', 'receipt_vendor_specialties', 'make', 'text', NULL, 'Optional candidate make. The resolver compares names without regard to case and accepts Chevrolet and GMC for each other. A null rule value leaves the make open.'),
      ('public', 'receipt_vendor_specialties', 'model_pattern', 'text', NULL, 'Optional regular expression tested against the lowercased vehicle model. A missing model is tested as an empty string. A null pattern leaves the model open.'),
      ('public', 'receipt_vendor_specialties', 'year_min', 'integer', NULL, 'Inclusive earliest vehicle year for this range. A null bound leaves earlier years open. An unknown vehicle year cannot satisfy a specified bound.'),
      ('public', 'receipt_vendor_specialties', 'year_max', 'integer', NULL, 'Inclusive latest vehicle year for this range. A null bound leaves later years open. An unknown vehicle year cannot satisfy a specified bound.'),
      ('public', 'receipt_vendor_specialties', 'vehicle_class', 'text', NULL, 'Optional truck or car restriction. The resolver uses receipt_vehicle_class on body style and model. An unknown class cannot satisfy either restriction.'),
      ('public', 'receipt_vendor_specialties', 'citation_url', 'text', NULL, 'Public source for the claimed vendor range. Both the specialty classification and the vehicle match can retain this URL for review.'),
      ('public', 'receipt_vendor_specialties', 'citation_quote', 'text', NULL, 'Source wording supporting this range. The resolver includes it in the vehicle evidence so a reviewer can check why the vendor matched.'),
      ('public', 'receipt_vendor_specialties', 'fetched_at', 'date', NULL, 'Date recorded for retrieving the specialty source, copied into the link evidence. The receipt and the vehicle work have their own dates.'),
      ('public', 'technician_work_evidence', NULL, NULL, 'Per-photo technician work evidence: one row per photo or observation that shows a technician doing an operation, with specialty, duration and tools visible (grain: technician x source photo). Writer: SQL cascade_technician_evidence (20260523080100_technicians_table). Event time = observed_at; rows 2026-05-29 .. 2026-07-11.', 'Evidence attributing an operation or time to a technician. A row can pair a representative image with work session minutes or carry a separate photo interpretation. Check how it was produced and whether the image still supports the vehicle before crediting work.'),
      ('public', 'technician_work_evidence', 'id', 'uuid', NULL, 'Identifier of this evidence entry. The worth reader keeps eligible row identifiers, so two operations citing one photo may contribute two durations.'),
      ('public', 'technician_work_evidence', 'technician_id', 'uuid', NULL, 'Profile credited with this work. A daily place heuristic can choose the profile. Confirm the person''s identity separately. Deleting the profile removes its evidence rows.'),
      ('public', 'technician_work_evidence', 'derived_from_image_id', 'uuid', NULL, 'Optional cited image. The worth reader excludes missing, duplicate and superseded citations and checks the vehicle match. With no image key, a row may still supply time.'),
      ('public', 'technician_work_evidence', 'derived_from_observation_id', 'uuid', NULL, 'Optional observation reference supplied by the photo script. The session writer can leave it empty. The worth reader checks image currency independently of this reference.'),
      ('public', 'technician_work_evidence', 'vehicle_id', 'uuid', NULL, 'Vehicle attributed to the work. A cited photo with only one side assigned fails the worth check. An authorized merge resolution may preserve the match. Deleting the vehicle clears this key.'),
      ('public', 'technician_work_evidence', 'observed_at', 'timestamp with time zone', NULL, 'Evidence time used to include minutes in an inclusive date range. The script uses the supplied capture time and the daily writer uses the session date. The vehicle day calculation uses the image clock.'),
      ('public', 'technician_work_evidence', 'specialty', 'text', NULL, 'Specialty inferred for the visible person by the photo script. An individual classification supplies no verified professional credential.'),
      ('public', 'technician_work_evidence', 'operation', 'text', NULL, 'Reported action or session work type. The unique key combines technician, image and operation. Missing key values can allow repeated entries.'),
      ('public', 'technician_work_evidence', 'duration_minutes', 'integer', NULL, 'Estimated minutes from the classification or a copied session duration. The worth reader sums eligible values without removing overlaps. Provider productivity excludes them.'),
      ('public', 'technician_work_evidence', 'tier_signal', 'text', NULL, 'Skill level suggested by the photo classification. The profile stores a separate tier estimate. A single suggestion cannot establish certification.'),
      ('public', 'technician_work_evidence', 'tools_visible', 'jsonb', NULL, 'Tools reported in this frame, initially an empty array. A sighting alone cannot identify the operator or establish time using the tool.'),
      ('public', 'technician_work_evidence', 'ppe_visible', 'jsonb', NULL, 'Protective equipment reported in this frame. An empty array can reflect missing classification and says nothing conclusive about what was worn.'),
      ('public', 'technician_work_evidence', 'notes', 'text', NULL, 'Optional explanatory text. The photo script copies its classification caption here. Check who supplied the wording before treating it as a technician statement.'),
      ('public', 'technician_work_evidence', 'source_method', 'text', NULL, 'How the attribution was made. Use this to distinguish photo classification from daily matching of session time to a representative image.'),
      ('public', 'technician_work_evidence', 'source_model', 'text', NULL, 'Model label recorded by the writer. Both observed writers supply a fixed label. The label alone cannot attest to a model run for this entry.'),
      ('public', 'technician_work_evidence', 'confidence', 'numeric(3,2)', NULL, 'Writer-supplied score. The photo script copies the classification score and the daily routine uses a fixed value. The worth reader applies no confidence weighting.'),
      ('public', 'technician_work_evidence', 'created_at', 'timestamp with time zone', NULL, 'Evidence insertion time by default. For period totals use observed_at for minutes and the current image capture date for vehicle days.'),
      ('public', 'technicians', NULL, NULL, 'Technician entity: one row per technician with certifications, specializations, shop and claimed and inferred hourly rate (grain: one technician); 3 tables key to it. Created by 20260523080100_technicians_table; read by api-v1-business-data. Contact columns are private.', 'Technician profile with optional account and shop references. Provider setup lets the linked user confirm selected fields. Claimed rates, inferred skills and individual work records require separate evidence.'),
      ('public', 'technicians', 'id', 'uuid', NULL, 'Identifier of the technician profile. Work evidence and assignments can cite it. Use user_id separately to test the signed-in account.'),
      ('public', 'technicians', 'name', 'character varying(255)', NULL, 'Required profile name. The worth calculation reads this name. The confirmation snapshot uses display_name instead.'),
      ('public', 'technicians', 'license_number', 'character varying(255)', NULL, 'Optional license identifier supplied with the profile. Check the issuing authority and validity separately before relying on a credential.'),
      ('public', 'technicians', 'certification_level', 'character varying(255)', NULL, 'Recorded certification label displayed for self-confirmation. The inferred skill tier is a separate assessment.'),
      ('public', 'technicians', 'specializations', 'character varying(255)[]', NULL, 'List of stated specialties shown in provider setup. These labels enter the confirmation snapshot. The richer specialty summary has its own field.'),
      ('public', 'technicians', 'shop_id', 'uuid', NULL, 'Optional reference to the archived shop record. Provider setup attempts to label this key as an organization. Verify the current organization and membership before assigning work.'),
      ('public', 'technicians', 'hourly_rate_cents', 'integer', NULL, 'Profile rate in cents per hour. This field enters the confirmation snapshot even when the summary omits it. Confirmation creates no billing terms.'),
      ('public', 'technicians', 'experience_years', 'integer', NULL, 'Recorded years of experience shown in the confirmation summary when present. The value carries no start date or evidence of continuous employment.'),
      ('public', 'technicians', 'contact_info', 'jsonb', NULL, 'Contact details stored with the profile. The account policy governs direct reads. The provider confirmation snapshot omits this object.'),
      ('public', 'technicians', 'active', 'boolean', NULL, 'Profile activity flag, true by default. The suggestion query filters by account without testing this flag. Verify availability separately.'),
      ('public', 'technicians', 'inserted_at', 'timestamp(0) without time zone', NULL, 'Original profile insertion time supplied without a time zone. Establish the source zone before comparing with photo times.'),
      ('public', 'technicians', 'updated_at', 'timestamp(0) without time zone', NULL, 'Profile update time stored without a time zone. Use the snapshot hash to check whether the selected facts still match a confirmation.'),
      ('public', 'technicians', 'contact_id', 'uuid', NULL, 'Optional contact reference. The live profile table has no foreign key or uniqueness constraint on this value. Check the association before joining people.'),
      ('public', 'technicians', 'user_id', 'uuid', NULL, 'Account key used by the direct read policy and the provider suggestion query. A missing key leaves that route unlinked. Multiple profiles may point to one account.'),
      ('public', 'technicians', 'display_name', 'text', NULL, 'Optional presentation name included in the confirmation snapshot separately from the required profile name. The setup summary can omit it.'),
      ('public', 'technicians', 'tier_inferred', 'text', NULL, 'Estimated skill category reported by the worth reader. Allowed levels are apprentice, journeyman, master and specialist. Credentials require separate support.'),
      ('public', 'technicians', 'tier_multiplier', 'numeric(4,2)', NULL, 'Stored multiplier associated with the inferred tier, defaulting to one. The worth reader calculates claimed value from minutes and the claimed rate without applying this factor.'),
      ('public', 'technicians', 'tier_evidence_count', 'integer', NULL, 'Recorded count supporting the tier estimate. Zero is also the initial value. Recheck the underlying evidence before interpreting it as an inventory of work.'),
      ('public', 'technicians', 'tier_last_computed_at', 'timestamp with time zone', NULL, 'Recorded time of the latest tier calculation. An empty value leaves the freshness of the estimate unknown.'),
      ('public', 'technicians', 'claimed_hourly_rate', 'numeric(8,2)', NULL, 'Stated rate per hour used directly with hours in the worth calculation. The calculation substitutes zero for a missing claim. The generated rate difference preserves a missing value.'),
      ('public', 'technicians', 'inferred_hourly_rate', 'numeric(8,2)', NULL, 'Estimated hourly rate stored for comparison against the claim. The worth reader apportions vehicle value by cited days separately.'),
      ('public', 'technicians', 'inferred_rate_confidence', 'text', NULL, 'Category describing how much evidence supports the estimated rate. It can explicitly mark a fallback to the claimed rate, which supplies no independent estimate.'),
      ('public', 'technicians', 'specialties_jsonb', 'jsonb', NULL, 'Optional summary by specialty, intended for hours, evidence counts and skill estimates. Provider setup uses the separate specializations list.'),
      ('public', 'technicians', 'pace_metrics', 'jsonb', NULL, 'Optional summary of estimated time and sample size by operation. Check the underlying durations before using a typical time to price work.'),
      ('public', 'technicians', 'geography_history', 'jsonb', NULL, 'Optional history of places associated with work. A location entry alone leaves the employer, client and duration unconfirmed.'),
      ('public', 'technicians', 'vehicle_makes_touched', 'jsonb', NULL, 'Optional summary of vehicles or hours by make. Recheck current vehicle assignments before attributing experience with a particular make.'),
      ('public', 'technicians', 'tool_usage_summary', 'jsonb', NULL, 'Optional aggregate of tool sightings and dates. A pictured tool alone cannot establish that this person operated it.'),
      ('public', 'technicians', 'ppe_compliance', 'jsonb', NULL, 'Stored summary intended for protective equipment sightings. Visibility varies by frame. Missing detail supplies no finding about compliance.'),
      ('public', 'technicians', 'vehicles_touched_count', 'integer', NULL, 'Stored vehicle count, initially zero. The worth reader computes its vehicle breakdown from current photo citations independently.'),
      ('public', 'technicians', 'clients_served_count', 'integer', NULL, 'Stored client count, initially zero. Verify client and job relationships before treating it as a count of paying customers.'),
      ('public', 'technicians', 'certifications_jsonb', 'jsonb', NULL, 'Optional list of certification claims and supporting references. Check the underlying document, issuer and dates separately.'),
      ('public', 'technicians', 'source', 'text', NULL, 'Profile origin label included in the self-confirmation snapshot. A label alone leaves the individual credentials and employment dates unverified.'),
      ('public', 'technicians', 'rate_delta', 'numeric', NULL, 'Generated as the claimed hourly rate minus the inferred hourly rate. A positive result means the claim is higher. Either missing input leaves the difference unknown.'),
      ('public', 'work_order_invoices', 'id', 'uuid', NULL, 'ID shared with the signed vehicle_observations work_record. A payment statement names this invoice version by ID, job and invoice hash.'),
      ('public', 'work_order_invoices', 'work_order_id', 'uuid', NULL, 'Job being billed. The source observation must identify the same vehicle as the job. Invoice numbering starts separately for each job.'),
      ('public', 'work_order_invoices', 'version', 'integer', NULL, 'One above the highest version already recorded for this job. The current reader takes the highest version whose source observation remains unsuperseded.'),
      ('public', 'work_order_invoices', 'issuer_user_id', 'uuid', NULL, 'Account that signed the invoice, copied from the source observation. The invoice reader returns this account ID only to job parties.'),
      ('public', 'work_order_invoices', 'issuer_role', 'text', NULL, 'Authority used at issue. The signer check excludes the customer and tests accepted provider, active organization owner and active member in that order.'),
      ('public', 'work_order_invoices', 'issuer_organization_id', 'uuid', NULL, 'Job organization when the signer acted as its owner or member. An accepted provider can issue an invoice with this field empty even on an organization job.'),
      ('public', 'work_order_invoices', 'quote_id', 'uuid', NULL, 'Quote with current customer acceptance at issue, selected even when the caller omits the ID. Empty with no accepted quote. A supplied ID must match the selection.'),
      ('public', 'work_order_invoices', 'quote_hash', 'text', NULL, 'Fingerprint of the accepted quote at issue. Together with quote_id and work_order_id it identifies the exact quote used for the comparison. Absent when quote_id is empty.'),
      ('public', 'work_order_invoices', 'currency', 'text', NULL, 'Three uppercase letters shared by every invoice line. The billed total, any comparable quote total and new payment statements use this currency.'),
      ('public', 'work_order_invoices', 'lines', 'jsonb', NULL, 'One to 200 priced lines with zero-based positions, computed totals and change details. A line may refer to a zero-based accepted quote position. Each quote position can be used once.'),
      ('public', 'work_order_invoices', 'total', 'numeric', NULL, 'Sum of flat charges and rates multiplied by their quantities, in invoice currency. A zero total is allowed. Check reconciliation separately for amounts still due.'),
      ('public', 'work_order_invoices', 'changes_from_quote', 'jsonb', NULL, 'Counts of unchanged, changed and added lines plus omitted quote positions. The quote total and invoice minus quote difference require every quote line to be priced in the invoice currency.'),
      ('public', 'work_order_invoices', 'due_at', 'timestamp with time zone', NULL, 'Optional payment deadline supplied by the issuer. A missing deadline leaves the due date unknown. The payment reader determines the balance separately.'),
      ('public', 'work_order_invoices', 'invoice_hash', 'text', NULL, 'SHA-256 fingerprint of the job, version, quote hash, normalized lines, currency, total, due value and issue time. Payment statements retain it to identify the version they concern.'),
      ('public', 'work_order_invoices', 'issued_at', 'timestamp with time zone', NULL, 'Time of issue from the signed observation. The invoice function uses the transaction start as the observation and source event time.'),
      ('public', 'work_order_invoices', 'recorded_at', 'timestamp with time zone', NULL, 'Database clock when the invoice projection was inserted. Use issued_at to date the provider''s statement.'),
      ('public', 'work_order_payment_witnesses', 'id', 'uuid', NULL, 'ID of the signed vehicle_observations work_record behind this statement. The reader excludes statements whose source has been superseded.'),
      ('public', 'work_order_payment_witnesses', 'work_order_id', 'uuid', NULL, 'Job whose current balance can include this statement. Reconciliation considers qualifying amounts across this job''s invoice versions.'),
      ('public', 'work_order_payment_witnesses', 'invoice_id', 'uuid', NULL, 'Invoice that was current when the party submitted the statement. A new statement against an older version is refused even when the party reports an earlier payment date.'),
      ('public', 'work_order_payment_witnesses', 'invoice_hash', 'text', NULL, 'Fingerprint copied from the invoice. The foreign key matches this hash, invoice ID and job ID together, preserving which version the party referenced.'),
      ('public', 'work_order_payment_witnesses', 'witness_user_id', 'uuid', NULL, 'Authenticated account that submitted the statement. The party reader can identify this witness. The account alone cannot establish who controlled a payment instrument.'),
      ('public', 'work_order_payment_witnesses', 'witness_side', 'text', NULL, 'The customer reports paying as payer. An eligible provider or shop representative confirms receiving as payee. Only payee statements contribute to confirmed receipts from this table.'),
      ('public', 'work_order_payment_witnesses', 'witness_role', 'text', NULL, 'Role verified against the job at submission. The customer is always the payer. Accepted providers, organization owners and eligible members speak for the receiving side.'),
      ('public', 'work_order_payment_witnesses', 'amount', 'numeric', NULL, 'Positive amount reported in invoice currency. A statement may cover only part of the invoice. The reader tracks excess confirmed receipts separately from the remaining balance.'),
      ('public', 'work_order_payment_witnesses', 'currency', 'text', NULL, 'Must match the invoice currency when submitted. After a currency change the reader counts other-currency statements separately and excludes their amounts from the current balance.'),
      ('public', 'work_order_payment_witnesses', 'method', 'text', NULL, 'Payment channel selected by the witness. Choosing card records a statement. A processor confirmation has its own source in work_order_processor_payments.'),
      ('public', 'work_order_payment_witnesses', 'paid_at', 'timestamp with time zone', NULL, 'When the witness says the payment occurred. This becomes the source event time. Web and iOS reject future times. The database function allows up to one day beyond witnessed_at.'),
      ('public', 'work_order_payment_witnesses', 'reference', 'text', NULL, 'Optional reference supplied by the witness, one to 200 characters when present. Returned to job parties. A shared reference alone cannot identify a unique transfer.'),
      ('public', 'work_order_payment_witnesses', 'witnessed_at', 'timestamp with time zone', NULL, 'When the party recorded the statement. The writer uses the transaction start for the observation time. The reported payment may have occurred earlier.'),
      ('public', 'work_order_payment_witnesses', 'recorded_at', 'timestamp with time zone', NULL, 'Database clock when this statement was projected into the table. Use paid_at for the reported payment and witnessed_at for the statement.')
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
