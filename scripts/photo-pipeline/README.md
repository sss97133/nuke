# Photo evidence

Start with the retained readings. The PostgreSQL registry defines each question and its
discriminator. A projection keeps the original observation, selector, quote digest, image
witness and box. Rendering, joining or reprocessing it adds no independent support.

## Operate the existing pipeline

* Inventory library assets, filed vehicle photographs and external source URLs separately.
  Reconcile them by stable asset identifiers or verified original bytes. Duplicate imports,
  videos, edits and missing originals make ratios between those totals misleading.
  See [source disposition](SOURCE_DISPOSITION.md) for retrieval and holds.
* Check `v_job_health`, the live scope in `platform_config` and
  `select assay_photo_reading_flow(false)`. Inspect reconciliation, pending age, claimable
  work, reader heartbeat, refusals and successful receipts. The image stage reconciler and
  the Mac subscription reader handle scoped arrivals. A thin pass cannot supply boxed parts.
  The photo-keys Actions workflow is dispatch-only. Preserve existing spend and schedule holds.
* Use `scripts/data/q.sh "select image_stage_coverage('$VEHICLE'::uuid)"` for witnessed
  frames, keyed rows and claims after folding. Use `visual_work_gate_report` for work evidence.
  A key, a connection and proof answer different questions. A complete stage receipt alone
  cannot establish that the image was filed correctly or a particular subject was seen.
  Inspect individual failures and confirm the result in the consumer.

### Diagnose an empty queue with outstanding keys

Start with the configured queue room and the last two lane scans. Run this read-only
query through `scripts/data/q.sh` as a service operator.

```sql
select lane, last_run_at, last_scanned, last_enqueued, cursor_created_at, wrapped_at,
       image_stage_stage_room('keyed_values') as cached_room,
       image_stage_stage_room('deep_reading') as deep_room,
       image_stage_backfill_cap_left('deep_reading') as deep_backfill_left
from image_stage_reconciler_state;
```

Room counts free slots after queued and leased work. The Mac can take 60 cached
photos per full run, in claims of at most 25. `image_stage_deep_reading.keyed_max_open`
in `platform_config` controls that queue separately. With no override it shares
`max_open`. Setting the shared limit to zero stops both refills. Cached projection
uses existing readings and the original witnesses. Deep reading still has its own
daily allowance and live reserve.

A partially filled cached batch leaves the cursor before the first omitted key.
When a stage has zero room the scan can move on to other work. Compare the next
scan with `image_stage_work` and `image_stage_receipts` for the same image and stage.
Verify the current source, admitted value and same-image witness before crediting a
successful write. Use the backlog measurement below for work outside the queue.

## Measure a library or arrival window

Start from the repository root in an environment configured for `scripts/data/q.sh`.
Use a fresh private checkpoint for each measurement. This reads PostgreSQL records and
calls the same gap function as the scheduler. It fetches no images and starts no work.

```sh
umask 077
mkdir -p "$HOME/nuke-logs"
run_dir="$(mktemp -d "$HOME/nuke-logs/photo-coverage.XXXXXXXX")"
node scripts/photo-library-coverage.mjs --analysis --user "$USER_ID" \
  --checkpoint "$run_dir/scan.json" --backlog --all > "$run_dir/result.json"
```

For a slice, add `--from YYYY-MM-DD --to YYYY-MM-DD` (UTC arrival dates, start inclusive,
end exclusive). Inventory remains account-wide. Omit `--all` for one page. During a pass
replace `--all` with `--status` and omit redirection to read progress without a database call.
After an interruption rerun the original command with the same checkpoint and scope. Add
`--small` for smaller pages after a timeout. Use only one writer per checkpoint.

* `reconciled` compares the frame count with the fixed arrival population. Each page sees
  live evidence. The inventory, active frames, current links and outstanding jobs can change
  between pages. Refresh with a new checkpoint.
* `dispositions` accounts for holds and unfiled arrivals. A held-only window has zero
  approved frames. `backlog.frames_with_work` counts approved, active frames with URLs
  that still have an eligible stage. Its per-stage counts can overlap. An empty queue
  can coexist with a large backlog. A stage may legitimately close without a value.
* `keyed_from_reading` counts frames with a current typed source link and witnesses.
  `legacy_link_only` identifies older JSON links separately. Treat possible source drift
  and `successful_receipt_without_link` as cases to investigate before repair.
  Compare two passes with the same explicit arrival dates to follow a cohort.

## Project a retained component sighting

Use Node with native TypeScript stripping (22.18+ or 24+) in a checkout with the usual
database environment. The command uses the existing ingest handler's validator. No model,
new taxonomy, filing decision or bulk write is involved. Keep output private, including UUID
cursors. From the repository root, set USER_ID and VEHICLE to the scoped owner and public
vehicle UUIDs.

```sh
tool=scripts/photo-pipeline/project-components.mjs
node "$tool" --user "$USER_ID" --vehicle "$VEHICLE"
node "$tool" --user "$USER_ID" --vehicle "$VEHICLE" --private
```

Each page examines up to 50 current reviewed readings on the vehicle. Continue with
`--after "$NEXT"` using the previous page's `next` until null. Keep the **incoming** cursor
for each review and apply. A pass is a moving view. Start from the beginning to pick up
later arrivals with lower UUIDs. The SQL returns only exact active display-name matches
(case insensitive) from eligible readings. Unmatched labels are outside the held count.
Inspect the actual original and selected region, subject position, filing and privacy
before accepting a candidate. Reject guesses and negations. Multiple different subjects
can share one frame. Competing regions for one subject stay out. Prior children, including
withdrawals, stay out. A full fold requires reconciliation.

For one approved public sighting, supply the review token and the same scope and cursor.
Use an operator-private directory outside the checkout. The command verifies anonymous
reader availability, reserves a single-use journal, invokes `ingest-observation` and checks
the returned observation against the anonymous build log.

```sh
umask 077
journal="$HOME/nuke-logs/retained-components"
mkdir -p "$journal"
NUKE_PHOTO_KEYS_APPLY=1 dotenvx run -q -- node "$tool" --user "$USER_ID" --vehicle "$VEHICLE" \
  --apply "$TOKEN" --journal "$journal"
```

A changed candidate must be reviewed again. On timeout, duplicate or missing readback,
stop and reconcile the journal against the parent, child and public fold before proceeding.
Never erase a reservation to retry. Repeat the read-only plan and confirm the sighting
is excluded. Open **Parts on the car** on the vehicle profile and follow the box back to
the same photo. A sighting describes a position. It cannot establish purchase, installation,
physical unit identity or agreement.

## Reverse a cohort query

Run the same tool with the same owner and vehicle, with no review token or cursor.

```sh
node "$tool" --user "$USER_ID" --vehicle "$VEHICLE" --cohorts
node "$tool" --user "$USER_ID" --vehicle "$VEHICLE" --cohorts --private
```

This read-only query starts with current positive sightings. For each position it
counts distinct frames, other positions on those frames and the registered frame
conditions linked to the **same parent and image**. For example, an alternator may
appear in a frame that shows surface rust. Locate the rust separately before
attributing it to a part. Missing answers contribute no value. A conflict stays
visible and cannot vote for either state. The private form includes observation
IDs, selectors and boxes for replay. A truncated fold stops the query.

These are overlapping query results. They create no new permanent membership,
independent corroboration or proof. For a held arrival with no vehicle yet, use
`scripts/capture-sessions.mjs --held-evidence` to investigate candidates separately.

Count distinct vehicle IDs across vehicles, distinct frames for coverage and distinct
independent evidence roots for corroboration. Report the scope and missing links.
Do not sum overlapping memberships.

## Regression tests

`node --test scripts/photo-pipeline/project-components.test.mjs` covers planning, conflicts,
replay and readback. The disposable PostgreSQL contracts
`supabase/sql/test_component_supersession_currentness.sql` and
`supabase/functions/ingest-observation/componentEvidencePostgres.test.ts` exercise intake and
withdrawal. Run them only against their isolated fixtures.
