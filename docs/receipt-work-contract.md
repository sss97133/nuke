# Receipt-to-work reconciliation: column contract

Migration `supabase/migrations/20261111210500_receipt_work_reconciliation.sql` (full revert:
`supabase/sql/revert_20261111210000_receipt_work_reconciliation.sql`; schema rollback of the lifecycle amendment to
74916ea18: `supabase/sql/rollback_20261111210000_lifecycle_to_74916ea18.sql`; contract test:
`supabase/sql/test_receipt_work_reconciliation.sql`). Producer `scripts/receipt-work/reconcile-receipt-work.mjs`; sink
mappers `fromReceiptWorkLine` / `fromReceiptWorkWithdrawal` in `scripts/garage/derivation-evidence.mjs`.
The producer makes no model call; it reads and writes the database over the Supabase REST API (service role).

## Three separate concepts

| Concept | Where it lives | What it is |
|---|---|---|
| **Proposed context** | `evidence.relationship` (`status: proposed`, `kind: receipt_time_context`) | This department's computed proposal: a receipt line and photos share a time window. Never independent corroboration, installation proof, payment proof or an owner Sign (`relationship.not_asserted`). |
| **Document testimony** | `evidence.printed_claims` (`attributed_to: document`) | What the paper prints on the line: `line_date`, `hours`, `performer`, exactly as stored on `receipt_items`, including zero or credit (negative) hours, blank performers and historical dates. A claim attributed to the document, not account identity or labor duration. Missing stays null. Kept whether or not the reader can use it. |
| **Source custody** | `evidence.source_custody`, `evidence.lineage` | Who holds the receipt (`receipts.user_id` as `custodian_user_id`) and where it came from (`source_document_table/id`, page, line, link, cited frames). |

**Ownership testimony** (payer / bill-to as named on the paper, `receipts.card_holder`, `bill_to_name`) is not read or
written here, and nothing here touches vehicle ownership or roles.

Reader eligibility is narrower than testimony: a printed date after tomorrow cannot anchor photos taken after it, so it is
listed in `reader_ineligible` (`{"line_date": "after_today"}`) and is not used as the anchor; it is still returned and
stored as printed. Printed hours or a non-blank performer make a line `labor` regardless of sign.

A receipt and the photos it is matched to share source lineage. When the link itself came from those photos
(`link_basis = 'chronology_session'`), a same-day-photo conclusion gets half confidence.

## Pages

`land_document_pages(p_owner, p_vehicle, p_run, p_docs)` exists on main (migration
`20261109110000_receipt_document_pages.sql`). It is a service-only **writer function, not a page table**: it lands
photographed paper as `vehicle_documents` + `receipts` + `receipt_items` (admitting line `line_date`, `hours`,
`performer`) and keeps the document's page metadata in `receipts.raw_json.document_pages.pages`. The **exact line-to-page
mapping is unresolved**: a `receipt_items` row does not say which page printed it. So `lineage.page` /
`source_custody.page` stay null rather than guessed. A null page means "not mapped", not "no page writer".

## Read (never written)

| Table | Columns |
|---|---|
| `receipt_vehicle_links` | `id, receipt_id, vehicle_id, user_id, status (= 'linked'), retired_at (is null), basis, confidence, page_date, page_date_source` |
| `receipts` | `id, user_id, vendor_name, document_kind, receipt_date, is_superseded (not true), duplicate_of (is null), source_document_table, source_document_id` |
| `receipt_items` | `id, receipt_id, line_number, description, part_number, total_price, line_date, hours, performer` |
| `vehicle_images` | `id, vehicle_id, taken_at, vision_gate_status, is_sensitive, is_duplicate, is_superseded, is_document, redaction_level, vehicle_zone, apple_ml_labels, ai_scan_metadata #>> {classification,v2,angle,value}, ai_scan_metadata #>> {byok_deep_analysis,scene_type}, work_session_id` |
| `work_sessions` | `id, vehicle_id, session_date` |
| `timeline_events` | `id, vehicle_id, event_date` |
| `vehicles` | `id, owner_id, user_id` (fallback user only) |

Frame eligibility is one function, `receipt_work_frame_eligible(vehicle_images)`, used by the reader, by claims and by
answers: EXIF-dated, `vision_gate_status = 'approved'` (personal / misattributed / review frames never), not sensitive,
`redaction_level` none, not duplicate, not superseded, not paperwork, and scene not `product_screenshot`,
`cross_reference`, `receipt_document` or `hand_drawn_diagram`.

## Reader functions (service_role only)

`receipt_work_lines(p_vehicle_id, p_window_days = 90, p_max_images = 8)`: one row per current linked line (a line-less
receipt is one row). Returns `vehicle_id, user_id, receipt_id, item_id, link_id, link_basis, link_confidence,
vendor_name, document_kind, line_number, description, part_number, total_price, line_kind, zone, end_hint, anchor_date,
anchor_source, conclusion, confidence, days_to_first_photo, zone_photos_total, zone_photos_in_window, first_photo_day,
image_ids, day_photos, work_session_ids, timeline_event_ids, judgment_needed, logic_version, relationship_status,
source_document_table, source_document_id, source_page, custodian_user_id, printed_line_date, printed_hours,
printed_performer, reader_ineligible, question_context`.

`question_context` is the canonical current context of the question this row would ask, computed in SQL from current
sources: `receipt_id, item_id, line_number, link_id, link_basis, link_confidence, link_page_date, link_page_date_source,
receipt_date, vendor_name, document_kind, source_document_table, source_document_id, custodian_user_id, description,
part_number, total_price, printed_line_date, printed_hours, printed_performer, line_kind, zone, end_hint, anchor_date,
anchor_source, conclusion, candidate_image_ids, zone_photos_total, zone_photos_in_window, first_photo_day, window_days,
max_images, logic_version`. The producer stores it verbatim in `params.context` (so it is part of `question_hash`), and
claims and answers recompute it and compare.

- `line_kind`: `charge | backordered | kit_component | labor | note | part | receipt`.
- `zone`: `engine | dashboard | interior | exterior | wheel | undercarriage | null`; `end_hint`: `front | rear | null`.
- `anchor_source`: `line_date | page_date:<source> | receipt_date | null`.
- `conclusion`: `not_work_evidence | undated_line | work_day_photographed | work_day_unphotographed |
  receipt_day_photographed | receipt_day_unphotographed | part_zone_unknown | install_window_photographed |
  photographed_after_window | no_zone_photo_after_purchase`, plus `source_withdrawn` on retraction rows.

`receipt_work_withdrawals(p_vehicle_id)`: active conclusions whose subject the reader no longer returns, with `reason`:
`line_removed | receipt_removed | receipt_superseded | receipt_duplicate | link_retired | not_returned`.

`receipt_part_next_frames(p_vehicle_id, p_max_images = 8, p_max_rounds = 3, p_least_words = 2, p_least_share = 0.6,
p_window_days = 90)`: one row per bought part no photo has shown on the vehicle yet (the lines of
`vehicle_part_installation_evidence` that are not `seen`). Returns `item_id, link_id, state, round, image_ids, chosen_because,
photos_untried`. `state` is what the line waits for: `ask | waiting | answered_yes | rounds_used | yes_unbacked | one_of_several |
seen_later | name_too_short | no_photo_names_it`. A yes counts here only on photos picked this way (`params.chosen_because`) and only when it says the part
is on the vehicle, and only while that photo may be shown and its reading stands. An earlier yes, on photos no reading had
picked, is a claim to check: the line stays open and its photos can be asked about again (`yes_unbacked` when no photo's reading
names the part). For `ask`, `image_ids` are photos no earlier question about these same words tried, taken within `p_window_days` after
the purchase, whose own standing reading (`vehicle_observations.structured_data.components_seen`) names the part: one thing seen
holds at least `p_least_words` of the part's words and `p_least_share` of their weight, a word weighing more the fewer photos of
the vehicle mention it. `chosen_because` holds, per photo, `image_id, observation_id, seen, share, day`. A one-word part
("bearing") is not looked for this way: it fits too many things. A photo here is a shot, a second of `taken_at`: the same
picture is often stored several times, so one copy is offered, and a copy of a shot already tried is not a new photo.
A yes says that such a part is on the vehicle, not which purchase it is, so two kinds of photo are not asked about: one from later than
the window (`seen_later`: the vehicle may have another by then), and one where a line bought by that day has all the words that matched
(`one_of_several`). Lines with the same words and the same day, such as a left and a right, do not count against each other.
The scheduled run (`scripts/photo-pipeline/subscription-reader-batch.sh`, step 5) raises at most four such questions a vehicle, for
the vehicle in turn and for each one with a part question answered in the last 25 minutes (`justAnswered`): an answer opens the next
question on the next run, about ten minutes later.

A day has a cap, for all vehicles together (migration `20261231002200_receipt_question_daily_cap.sql`): the number under
`receipt_part_visible` in `platform_config.evidence_judgment_daily_caps`, 20 to start with. `claim_evidence_judgments` counts it where a
question is handed to a reader, over the Pacific day, from the `claimed` steps in `lifecycle`: a question handed out twice is read twice
and counts twice, and questions on the area pick count too. The run raises no more than `evidence_judgment_cap_left(kind, true)`, what is
left less what waits, and nothing when it finds no cap. A kind without a number is handed out as before; a value that is not a number
hands out nothing. `select * from receipt_question_yield order by day desc` says what a day was worth: `asked`, `answered`,
`changed_page` (answers by which a part now counts as seen on its vehicle page, by the page's own rule, `receipt_part_answer_photo`) and
`tokens`, over the `tokens_known` readings that reported them. The reader files what each question used in `api_usage_logs`
(`file_evidence_judgment_usage`). The cap is changed by a migration, on what that view says.

## Written

### `garage_derivation_evidence` (append-only; existing table), kind `receipt_work_correlation`

Columns written: `kind, vehicle_id, user_id, session_key (anchor date), subject_key (receipt_item:<id> | receipt:<id>),
image_ids, conclusion, conclusion_detail, confidence, rationale, evidence, producer_agent, producer_script,
producer_version (<git sha12>:<script>), run_id, content_hash, dedupe_key, observed_at`; on the prior row
`superseded_at, superseded_by, superseded_reason`.

`evidence` fields: `receipt_id, item_id, link_id, link_basis, link_confidence, vendor_name, document_kind, line_number,
description, part_number, total_price, zone_photos_total, zone_photos_in_window, day_photos, work_session_ids,
timeline_event_ids, logic_version, relationship, printed_claims {attributed_to, source_table, source_id, line_date, hours,
performer}, source_custody {custodian_user_id, source_document_table, source_document_id, page}, lineage {receipt_id,
source_document_table, source_document_id, page, line_number, item_id, link_id, image_ids}, reader_ineligible`. All of it
is in `content_hash`, so a correction to any printed claim re-derives the row.

Lifecycle: unchanged content is skipped; changed content writes a new row and supersedes the prior; a withdrawn subject
gets a signed `source_withdrawn` retraction (`image_ids` empty, `evidence.withdrawn {reason, prior_evidence_id}`) that
supersedes the prior. Vehicles are discovered from active links **and** from active evidence or live questions, so a
vehicle whose last link was retired is still visited. Undo a run with `rollback_garage_derivation_run(run_id, reason,
dry_run)`. It supersedes the run's active rows; rows the run superseded stay superseded (append-only) and are restored by
re-running the producer.

### `evidence_judgment_requests` (new table)

Columns: `id, department ('receipt_work_reconciliation'), question_kind ('receipt_part_visible'), subject_table
('receipt_items'), subject_id, vehicle_id, user_id (non-null on raise), params, answer_schema, priority, status,
trigger_evidence_dedupe_key, producer_agent, producer_script, producer_version, run_id, dedupe_key (unique), question_hash,
created_at, claimed_at, claimed_by, answered_at, answer, answer_agent, answer_model, answer_version, cancelled_at,
cancelled_reason, cancelled_by_run_id, retire_kind, superseded_by, answer_history, lifecycle`.

- **Identity**: `question_hash = sha256(canonical({params, answer_schema}))`; `dedupe_key = sha256(department, question,
  subject, question_hash)`. Changed description, part number, price, printed claims, dates, lineage or candidate frames
  is a new question; it never inherits the old question's answer.
- **`status`**: `pending | claimed | answered | cancelled | withdrawn`. Only `answered` is a usable answer, and it is a
  model's reading of a proposed context (signed `answer_agent/model/version`), never an owner Sign or proof.
- **Transitions**, each appended to `lifecycle` as `{at, from, to, run_id | actor, kind, reason}`:
  - raised → `pending` (`raise_evidence_judgment`)
  - `pending` → `claimed` (`claim_evidence_judgments`; skips ineligible requests; a claim older than 30 min is re-claimable)
  - `claimed` → `answered` (`answer_evidence_judgment`: refuses unless the holder answers, the source and every
    candidate frame are still eligible, and the answer fits the schema)
  - `pending | claimed` → `cancelled`, `answered` → `withdrawn` with the answer kept (`retire_evidence_judgment`,
    `retire_kind`: `content_changed` (`superseded_by` = the new question), `source_withdrawn`, `frame_withdrawn`,
    `not_asked`). The producer retires every live question it no longer asks, including claimed and answered ones.
  - `cancelled` → `pending`, `withdrawn` → `answered`: identical content re-asked while eligible (revive)
  - `answered | withdrawn` → `pending | cancelled`, with the answer moved to `answer_history`
    (`reopen_evidence_judgment_answers`)
- **Eligibility** (`evidence_judgment_ineligibility(id)`, empty = eligible), checked by `claim_evidence_judgments` and
  again by `answer_evidence_judgment`: `receipt_removed`, `receipt_superseded`, `receipt_duplicate`, `link_retired` (the
  question's **own cited link** `params.context.link_id` is no longer active for this receipt and vehicle; another active
  link does not count), `line_removed`, `line_changed` (description, part number, price, printed date, hours or performer
  differ from the question), `frame_ineligible:<image id>` (privacy or gate withdrawal included),
  `context_mismatch:candidate_image_ids` (stored frames differ from the stored context). Then the reader is re-run for
  the same item and link with the stored window and image cap, and its `question_context` is compared key by key with
  `params.context`: `context_changed:<keys>` (e.g. `receipt_date,anchor_date` when the receipt date changes;
  `source_document_id` or `source_document_table` when the lineage changes; `link_basis,link_confidence`;
  `link_page_date,anchor_date,anchor_source`; `description`; `candidate_image_ids` when a frame enters or leaves the
  computed set or window), `not_asked` (the reader would no longer ask), `context_missing` (the reader no longer returns
  this line through this link). A question without a stored context is `context_unverifiable` and can be neither claimed
  nor answered; re-running the producer re-asks it with a context.
- `params`: `question, receipt_item_id, receipt_id, vehicle_id, vendor_name, description, part_number, total_price,
  purchase_date, anchor_source, zone, end_hint, candidate_image_ids, days_to_first_photo, trigger_conclusion,
  logic_version, relationship, printed_claims, source_custody, lineage, reader_ineligible, context`. A question on next photos
  (`reconcile-receipt-work.mjs --next-photos <n>`) also has `round` and `chosen_because`, and its `context` is the reader's own
  with only `candidate_image_ids` replaced. Neither is shown to whoever looks at the photos (`BLIND_FIELDS`): a reader told what
  an earlier reading said is not a second witness. For such a question the eligibility check leaves out `not_asked` and the
  context keys that only describe the area pick (`candidate_image_ids`, `zone_photos_total`, `zone_photos_in_window`,
  `first_photo_day`, `conclusion`), and `frame_ineligible` also covers a photo hidden from the gallery, taken before the purchase, or
  whose naming reading no longer stands. Its answer qualifies as `historical_photo_context`: it is kept beside the line's other
  answers and is not an answer about the current area pick.
- `answer`: `visible, installed (yes | no | cannot_tell), confidence (0..1), image_id (one of candidate_image_ids;
  required when visible = yes), bbox ([x1,y1,x2,y2], 0..999), quote`. A malformed answer is refused with its problems.
  `installed` is `no` for a part on an engine, gearbox or axle that is itself out of the vehicle: on photos picked by their readings
  this word alone decides whether a page says the part is on the vehicle.
- Undo a producer run: `rollback_evidence_judgment_run(run_id, reason, dry_run)`. Questions it raised are retired;
  questions it retired or revived return to their prior state when that is still their latest transition; others are
  reported `skipped_later_activity`.

## Consumer (read-only)

`vehicle_part_installation_evidence(p_vehicle_id)` is what a vehicle page says about its bought parts, and it counts two kinds of
yes. On the area pick (`receipt_work_current_judgments`): when the photo cited has a reviewed reading that calls the vehicle
assembled. On photos picked by their readings (`params.chosen_because`, migration `20261230234500_receipt_answer_counts_as_seen.sql`):
when the answer says `installed = yes`, the question still qualifies, the photo passes the gallery gates and is from on or after the
purchase, and the reading that named the part in it stands. The line then cites both, `observation_id` and `request_id`. When one
falls the line is not seen again and `receipt_part_next_frames` offers its other photos.

`get_vehicle_receipt_work_context(p_vehicle_id, p_page_date = null)` (migration
`20261113090000_receipt_work_context_reader.sql`, revert `supabase/sql/revert_20261113090000_receipt_work_context_reader.sql`,
contract `supabase/sql/test_receipt_work_context_reader.sql`). Executable by `authenticated` and `service_role` only; returns
data only for a vehicle the caller may view (public, or owner / uploader / granted access). No table is written.

Returns `{vehicle_id, page_date, visible, tied, relationship, lines, withdrawn}`:

- `lines`: active `receipt_work_correlation` rows except retractions: `evidence_id, receipt_id, item_id, line_number,
  description, part_number, amount (tied only), vendor_name, conclusion, confidence, status ('proposed'), kind,
  not_asserted, rationale, anchor_date, anchor_source, zone, days_to_first_photo, zone_photos_in_window, frames,
  frames_hidden, lineage {receipt_id, source_document_table, source_document_id, line_number, item_id, link_id, link_basis,
  link_confidence, page: null, page_reason: 'line-to-page mapping unresolved'}, printed {attributed_to: 'document',
  line_date, hours, performer}, printed_performer {label, value}, custodian {label, user_id (tied only), masked}, judgment`.
- `frames`: only cited frames on this vehicle that pass `receipt_work_frame_eligible` now (vision gate approved, so
  privacy-hold and personal frames never; not sensitive, redacted, duplicate or superseded), each with `photographer
  {label, attribution, documented_by_user_id (tied only)}`; `frames_hidden` counts the rest.
- `judgment`: the line's `pending | claimed | answered` question; `holder {label, claimed_by, claimed_at}` only while
  claimed; `answer` only when answered, its `image_id` only if that frame is visible to the caller.
- `withdrawn`: active `source_withdrawn` retractions with `reason`, the prior conclusion and line number; never in `lines`.

Photographer, printed performer, custodian and holder are distinct labelled fields; none states ownership, payment,
installation or who did the work. Surfaces: the web day drawer (`ReceiptWorkContext.tsx`, behind a CONTEXT tap under each
paper line) and the iOS receipt evidence screen (a "Proposed work context" disclosure under each line).

## Not touched

Photo pipeline, classifier, photo landing, document OCR and `land_document_pages`, library filing, vehicle
ownership/roles, `receipt_vehicle_links` (read only), privacy-hold rows (never cited).
