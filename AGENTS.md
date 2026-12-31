# AGENTS.md — how to work in this repo

Rules for every coding agent here. Claude Code loads this file through `CLAUDE.md`; Cursor, Codex and
other tools read it directly. It holds what is true everywhere and points to the rest.

## Session start
Owner rule, 2026-12-01 (call): every agent works from the same product context.
1. Read [`docs/PRODUCT_BRIEF.md`](docs/PRODUCT_BRIEF.md) first. It says what Nuke is, what the vehicle card should
   feel like, what the ledger model means for the app, and what "done" looks like on each surface.
2. Run `python3 scripts/discovery/purpose-book.py --review` to read the current question and the first ten
   repairs from `v_stack_needs_open` together. If the ranking is withheld, inspect the clock and registry
   mismatches. Follow the current question and reuse evidence while the ranking is unavailable.
   Use `--lookup S03` for one question. In `registry_only` mode, follow the live question and retry for rankings and checks.
   `stacks` holds the registered questions and `stack_needs` what each one sits on; a job checks every need nightly.
   `building` names the question being built now (`stacks.status`): its needs come first. `note` carries what is
   already known about a need, dead ends included. `completes` names the questions that one repair would finish.
   `nearest_table` is the closest table that exists and `nearest_lacks` what keeps it from closing the need: extend
   that table, do not build a second one. `worked_out_in` is the document that already designs it: read it first.
   If you find something closer, update the row in your migration. A new block is refused until its row says what you
   found when you looked (`nearest_lacks`, `nearest_checked_on`).
   If your job can close a row, close it and name it in the PR. If a table you build is what a substrate was waiting
   for, declare it (`stack_substrates.declared_table`) in the same migration. `v_stack_need_changes` shows what was
   gained and lost, and when.
   For an assigned work history documentation run, use `documentation_work` from the full review.
   Only `open` supplies a next batch. Check open PRs for overlap. A role is not a running session.
   After deployment read the live fields and rerun the review. Missing comments, evidence quality and
   whether a person can confirm their work are separate checks. Leave unrelated tasks alone.
3. Before starting any job, write one sentence on how it serves the brief: in your plan, and as the
   `Serves the brief:` line of the PR body.
4. After finishing, write one sentence on what you learned that belongs back in the brief, as the
   `Learned for the brief:` line of the PR body (or "none"). On merge, `.github/workflows/brief-learnings.yml`
   copies it to `docs/brief/learnings.md` on one rolling PR. The coordinating agent promotes those lines into
   the brief in a curation pass and merges that PR.

Closing a question's last measured dependency still leaves the user action and its counterexample
to verify through the permitted reader.

## What this is
Nuke (nuke.ag) is a data machine for physical assets: every observation about an asset is kept with its
source, its clocks and its trust, and state, baselines and predictions are computed from that log, point-in-time,
so every number can be replayed and graded. Vehicles are the first asset class (see `README.md`). The stack:
- Supabase project `qkgaybvrernstplzjaam`: Postgres, plus edge functions in `supabase/functions/`.
- Web frontend in `nuke_frontend/` (Vite), deployed by Vercel.
- iOS app in `apps/`.

Nuke is pre-launch, and production is the test environment.

**Start at the atlas.** It is computed from the live database, so it is always current:
- `v_schema_atlas` has one row per table: live activity (written / read-only / idle), rows, size,
  description, columns described, owners, writers, triggers and links.
- `v_job_health` does the same for scheduled jobs. `passed` means a fresh check of the job's output passed; `unchecked`
  means it ran without an error and nothing has checked what it produced, so do not report it as working.

For example: `scripts/data/q.sh "select * from v_schema_atlas where table_name = 'vehicles'"`.
`docs/ledger/` is an older snapshot. Before you decide any function or table is alive or dead, check
the atlas, then `docs/ledger/README.md`. Before you touch the database, a monitor, a fold or a page that shows
data, read `docs/ledger/theory/data-machine.md` and its case ledger `data-machine-cases.md` (the owner's
vocabulary, the open cases, the compass). Before you make
a new function, table or folder, check `docs/ledger/CAPABILITY_MAP.md`
(`node scripts/guardrails/check-capability-before-mint.mjs "<name>"`) and extend what already exists.

## The working language

Owner rule, 2026-11-24: "only solve code thru the languages we are writing for"; "i need keyed rows i need folds i
need edges all working in perfect unison". The system is written in SQL, so its problems are stated and solved there.
- State a defect, a design or a handoff as the rows involved: table and grain, keys, foreign keys into the center
  (`vehicles`, `vehicle_images`, `vehicle_observations`, `vehicle_events`), clocks, the writer, the fold, the reader,
  and what recomputes when a row lands. Give the SQL or the schema, then the prose.
- A fix is a constraint, a rule row, a trigger, a fold or a scheduled job, with a test. A paragraph, a prompt, a doc
  line or a hand run that makes one vehicle look right is not a fix.
- A value is promoted only through its witnesses. Everything lands; a text mention lands as a claim. A fact, a set
  membership or a priced segment is established only by keyed witness rows of the classes its rule row names (a photo
  reading, a cited document page, shop paper, a VIN decode), and a property that can hold one value per vehicle and
  slot shows a conflict, not two values. Readers return counts by grade.
- Report every surface as three gauges: edges, keys and folds, each with rows per 24 hours and the newest timestamp,
  beside the population. If they move without an agent, the pipeline behind them works; if one is flat, that is the
  defect, whatever the upstream jobs report.
- A link held in text or jsonb is a debt: name the existing keyed table it should point at before adding a column.

## Reading the system

The documents have different jobs. Use the relevant entry point instead of treating every file as
an equally current description of the system:

| Question | Where to start | What it establishes |
|---|---|---|
| How should I work on this task? | Current owner instructions, this file and the applicable rules below | Scope, authorization and development procedure |
| What is the data machine meant to do? | `docs/ledger/theory/data-machine.md` | The owner's model, vocabulary and design invariants |
| Which problem is open, and what would close it? | `docs/ledger/theory/data-machine-cases.md`, the relevant handoff and recent `DONE.md` entries | Work direction and dated acceptance evidence |
| What exists and operates now? | Live `v_schema_atlas`, `v_job_health` and a bounded probe of the affected writer/reader | Current schema, ownership, activity and behavior |
| What is mechanically enforced? | Constraints and permissions; `scripts/ci/verify.sh`; the applicable `.github/workflows/` | The actual checks and their execution paths |
| What was found in earlier audits? | The inventories in `docs/ledger/` | Historical evidence and candidate capabilities to verify |

Read the documents needed for the task; loading the whole documentation tree is unnecessary.
Keep the date and limits of a measurement when citing it. A historical inventory cannot establish
current health or authorize removal. A stated invariant cannot establish enforcement: name the
constraint, permission, test or gate that implements it, or record the missing mechanism.
Documentation changes should preserve owner intent while correcting stale navigation and status
claims. See `docs/ledger/README.md` for the distinction between active guidance and audit outputs.

Data-model progress reports must put the full population and its measurement date beside the
numerator, then show the eligible population, net usable coverage gained and remaining backlog.
Choose the measurement from the intended public activity before counting. Follow the
public-use readiness criteria in `docs/ledger/theory/data-machine.md`: per-capability ready,
blocked and not-assessed populations, anonymous source-to-reader acceptance, quality/freshness
evidence and net supported-answer gain. Any-binding coverage, eleven-field fullness and
canonical-claim presence are diagnostics, not public readiness. For Facebook/source collection,
declare intended channels/markets, target enumeration, capture depth and revisit obligations;
recent capture batches are neither platform nor retained-population denominators.
Label estimates and unknown denominators explicitly. A fixed cohort is validation scope; completed
source-property work and distinct vehicles touched are processing measures, not modeled-fleet
coverage. Follow the fleet-relative reporting contract in `docs/ledger/theory/data-machine.md`.

## Answering vehicle and opportunity questions

Read the existing database and reader contracts first. Reuse stored source captures and extraction
results before fetching the same evidence again. Report the retrieval boundary and the specific
missing relation or field; do not turn an incomplete reader into a claim that the data does not exist.

A listing first establishes a **blip**, with attributed text, photos, source identity and clocks.
Retain unresolved vehicle matches. A badge is evidence of a badge; a seller's specification is an
attributed claim. Ask for the next evidence needed for the current decision, at its current stage.

Keep the wider market available as supporting evidence. A thin configuration slice sits inside
model, generation and broader purpose-specific cohorts. Market volume, movement, liquidity, price
and configuration rank have different eligibility rules. Incomplete price evidence can still support
an observed presentation count; it cannot become a confirmed sale. Return coverage, unresolved
members and exclusion reasons alongside each measure. A candidate's asking-price percentile does
not establish its vehicle's expected value or rank.

The owner made this an all-vehicle repair requirement on 2026-10-04. Before changing an appraisal,
comparable, market or opportunity reader, read **C27 / §11** in
[`data-machine-cases.md`](docs/ledger/theory/data-machine-cases.md#11-whole-market-evidence-and-immediate-vehicle-questions)
and the existing [`market reader contract`](docs/market/MARKET_MEASUREMENT_UI_CONTRACT.md).
For the delivered reader repairs, remaining evidence relationships, acceptance cases and private
receipt locations, use the [`retained evidence repair guide`](docs/market/RETAINED_EVIDENCE_REPAIR_GUIDE.md).
Its dated findings are a starting point; verify the affected owner before a new repair.

For ongoing database repair, follow the **schema-aware repair loop** in `data-machine.md`:
recognize relationships from retained evidence, find the existing owner, implement an authorized
repair and prove its consumer. Configuration is one application; a diagnostic report alone does
not close the work. The bounded discovery assays are operator tools, not autonomous write authority.

Recursive work must return to its original failed question after each repair. Test the actual intake,
PostgreSQL admission and consumer together; a registered property or a successful duplicate lookup is
insufficient. Recheck withdrawal, supersession and source visibility through every affected reader.
Carry the next observed gap into code and the methodology together, preserving deployment holds.
Roles such as artist, buyer and researcher describe evidenced behavior in context; do not turn them
into permanent identity types or mandatory arrival choices without a separate model decision.

## What the owner has already told an agent

For product requirements, `python3 scripts/agent-intent.py packet --scope <scope>` retrieves the
reviewed requirements, original conversation context, declared implementation links and open outcomes
from the existing private `~/nuke-logs/design-memory/` archive. `doctor` checks availability and frozen
input identity; `doctor --verify-inputs` rehashes exports within a bounded budget. The code is versioned
here; transcripts and receipts stay private. A missing scope, a
partial archive or an unavailable source is unreviewed context, not abandonment or permission to
invent a replacement. A retrievable packet does not establish deployment or owner acceptance.

A person's statements about organisations (their own companies, brands, shops and the dealings between them) are
stored whole by `record_owner_statement` and read back by the connector tool `read_owner_statements` (database
reader `get_my_owner_statements`). Before answering a question about the account's organisations, read the stored
statements through that tool when you are connected through a connector the owner authorised with his own login,
and say what was found with its count; a session without that connector says it cannot read them and does not reach
for `q.sh` or another service-key path instead. When the owner states such a fact to you as something to keep, and
you hold that connector, record the message verbatim with `record_owner_statement` in the same turn and tell him in
the same reply that it was stored, under which id, and that he can correct or withdraw it. Do not store asides,
hypotheticals or questions. This is the Observe tier: an unsigned, private transcript that decides nothing and
creates no organisation, ownership or value; it is not a Sign and nothing may treat it as one. Quote a stored
statement as what he said and when, never as a verified fact. Do not copy a statement into this repository, a commit
message or a pull request.

## Reading photos

For retained component sightings start with the [existing producer and runbook](scripts/photo-pipeline/README.md).
Use the live registry and the original selector and box. Never key a partial phrase by substring.
Carry multiple subjects on one frame separately through the fold. Reverse the query from the
component or cohort to the observation and its original photograph. A derived row adds no
independent witness. Test replay and withdrawal and show the actual profile action.
Read the live eligibility, retrieval and schedule definitions before a run. Keep source inventory,
disposition, qualified readings, cohort membership and verified reader output separate.

Owner direction, 2026-11-10. A photo reading is finished when it is keyed in the model's own vocabulary
with its photo as witness, not when it is stored. The data model asks: the questions for a photo come
from registry rows (`observation_properties`), chosen by the vehicle, the job in hand and the view.
Answers are closed (a listed value, not visible, cannot tell). An answer becomes a fact only by
agreement across photos and readers, by a receipt, or by the owner's word. Where the model has no place
for what a reading found, look for an existing key and its aliases first, then propose the place
through `schema_proposals`. Do not add a reader, a prompt vocabulary or a per-reader table for photos.
Report what the model gained (keyed, connected, proven rows), not photos analysed. When the owner asks
for faster reading, a reading order, a new detector or a count of photos, answer from this direction:
tell him what he would get, where the request cuts against it and why, and what you will do instead.
Do not obey it as worded and do not refuse. Before any photo
work read "Image analysis is the model asking" at the top of
[`data-machine.md`](docs/ledger/theory/data-machine.md) and C17's 2026-11-10 entries in
[`data-machine-cases.md`](docs/ledger/theory/data-machine-cases.md). The acceptance is the owner's three
questions there. A pull request that adds a photo reader or a table keyed by a photo fails
`scripts/guardrails/no-new-photo-reader.mjs`. The card lists the other gates and which are not built.
Keying readings that already exist is a dedicated role: give an agent `skills/image-keys/SKILL.md` as its
brief, with the registry snapshot and the decisions made so far.

## Model access

Owner rule, 2026-11-08 and again 2026-11-20 ("ai read should be fueled by my subscription"; "im asked every session
to go fetch one"). AI reading (photos, receipts, documents, doubts) runs on the owner's Claude subscription, not on a
metered key, and a failed key is never handed to the owner as a task.
- On the Mac: `claude -p` under his login, with `CLAUDECODE*`, `ANTHROPIC_API_KEY` and `ANTHROPIC_AUTH_TOKEN` removed
  from the child's environment (`scripts/doubts/readers.mjs`, `scripts/photo-pipeline/subscription-frame-classifier.mjs`).
- In GitHub Actions: the repo secret `CLAUDE_CODE_OAUTH_TOKEN` (`.github/workflows/photo-keys.yml`). Never set
  `ANTHROPIC_API_KEY` beside it: the key wins and bills the API.
- A new reader defaults to that route. A metered provider runs only when a flag names it.
- The metered Anthropic key for work the CLI cannot do is `NUKE_ANTHROPIC_API_KEY` in the repo's encrypted `.env`
  (read it only through `dotenvx run`). Console keys default to a 30-day expiry, which is how the earlier names
  (`NUKE_PHOTO_ANTHROPIC_API_KEY`, `NUKE_CLAUDE_API`, `CLAUDE_API_KEY`, `ANTHROPIC_API_KEY`) all came to answer 401:
  treat those names as dead and do not add another. This one was made on 2026-11-20 with no expiry.
- Before saying a key is missing or dead, run `scripts/ops/model-access-check.mjs` (its header has the command) and use
  a route it shows answering. Measured 2026-11-20: the subscription CLI and `NUKE_ANTHROPIC_API_KEY` answer; OpenAI is
  out of quota, Gemini refuses on billing, xAI answers 403. Re-measure; do not trust this line.
- A reading that needs agreement from a second model family waits for one. Two runs of the same model under two agent
  names are one reader. Topping up a provider is spending, which is the owner's decision: name it once, do not block on it.

## Invariants
### Data-machine-first design — owner rule, 2026-11-11

Every datum must be a planned, functional line item in the existing data machine
before it reaches the UI. Establish its entity/episode grain, canonical data
definition and owner, source/admission path, event and knowledge clocks, fold,
withdrawal/supersession behavior, sanctioned reader, and useful inspection/action.
Prove that path with representative real records before designing its presentation.

The UI renders those supported line items through shared tools. Do not invent a
page-local state machine, appraisal, direct source query, fact, or explanatory
prose card to bypass missing admission, folds, line items or readers. Resolve the
missing machine relationship with its existing owner first. A compact restyling
of a bypass is still a bypass. Current owner intent: "every line item is planned
out and like a functional tool before anything touches the ui"; "the ui is never
raw text." This is a construction rule, not an additional owner-approval gate.

For functional item planning, use
[`SOURCE_AWARE_ACQUISITION_CONTRACT.md`](docs/market/SOURCE_AWARE_ACQUISITION_CONTRACT.md).
For vehicle header work, the **existing header is the banner**: its form comes
from the qualified reader, not an additional card. Read the executable rules,
delivery boundary and open pickup in
[`VEHICLE_HEADER_FORM_RULES.md`](docs/market/VEHICLE_HEADER_FORM_RULES.md)
and the dated auction-header entry in **C27 / §11** of the case ledger. The
machine-layer delivery does not close the unfinished renderer or estimate work.

1. **Facts are never invented.** Every datum carries its source, method, observed_at and trust.
   "Unknown" is an answer; a guess is not.
2. **Testimony is never overwritten or deleted.** It is superseded, and the original is kept.
3. **The repo is not prod.** Verify a claim against the live system before acting on it. The probe kit is in
   `.claude/rules/production-engineering.md`.
4. **This repo is public.**
   - Secrets never enter it.
   - Private data (people's contact details, invoices, amounts) doesn't either. It lives in the database,
     and code and docs refer to it by id.
   - `VITE_*` values ship to browsers, so no secret gets that prefix. `npm run build` fails if one does.
5. **Numbers are cited from the database or they are not stated.** A price, band, score or count in a reply,
   a page or a row comes from a reader over the ledger's rows (the reader's name, its population, n, the
   as-of date and the keys it used), never from a constant an agent typed into a seed, a doc or a markdown
   table built for the reply. A status such as proven or contradicted exists only with a proof reference.
   An agent's own judgment is labelled as judgment and never seeded into a table. (Skylar, 2026-10-29:
   "you can only cite from the db".)
6. **Where a value came from decides who sees it, not what it looks like.** (Skylar, 2026-12-30: "if you find a phone
   number, rather than calling it private information it first has to be categorized as a phone number, source cited and
   connected to the data. then its as simple as labeling that".)
   - From a public page: file it as a typed value with its source, page, row and car. A phone number or email address in an
     ad or an auction comment is a row of `contact_points`, and the label on its type (`observation_properties.visibility`:
     shown, masked or hidden) decides what a visitor gets from its reader, `vehicle_contact_points`, and in the words a page
     is quoted with. A database reader that hands a visitor such words calls `viewer_text.public_words(words, relation, row id)`,
     naming the row they come from: a page's follow the label, and a person's, a paper's and our own notes stay masked.
     `viewer_text.is_page` is the one place that tells them apart. An API function asks through `wordsForReader`
     (`_shared/vehicleReader.ts`), and the web server reads a description with `vehicle_descriptions_read` as a visitor. What does
     not follow the label yet is listed at the top of `supabase/migrations/20261231002500_contact_label_reaches_page_text.sql`.
     Do not call such a value private or a leak, and do not write another mask or hide another row for it.
   - From a user: land the row with the user's key, so row-level security closes it there. Do not sort it later by what it
     looks like.

## Writes and deploys
Merging to `main` auto-deploys, and that is intended; see **Merge policy**.
- **Schema, cron and SQL functions.** A migration file in a PR, merged like any other change (see **Merge policy**).
  Merges may follow each other quickly: `supabase-deploy.yml` diffs from the last run that reached its apply step
  (`scripts/ci/deploy-base.mjs`), so a run GitHub replaced while pending rides the next one.
  - Set `statement_timeout` and `lock_timeout` in any migration that can wait on a lock (the pooler
    default is 10 s).
  - Create a simple view in `public` (one table, no aggregate) `WITH (security_invoker = true)`. The
    `view_write_guard` event trigger fails a statement that leaves a view there running as its owner
    while anon or authenticated can write through it; its migration,
    `supabase/migrations/20261014214500_view_write_guard.sql`, lists the cases.
  - Verify it live after the run.
  - A new pg_cron job is registered in the same migration with `job_registry_register()`: owner, purpose and a budget
    (runtime, runs per hour, failure rate, daily share of cron DB time) whose `budget_basis` cites what was measured.
    `job_governor_tick` (every 5 min) flags, or with `job_governor_settings.enforce` pauses, any active job that is
    unregistered or over budget; a paused job comes back only through `job_governor_resume()`, after
    `job_registry_set_budget()`. Rules and evidence: `supabase/migrations/20261216203000_cron_governor_observe.sql`, `job_governor_ledger`,
    `v_job_cost_daily`.
- **Edge functions.** Same path; CI deploys the function folders the commit changed. A function that
  writes calls `requireWriteAuth` (`supabase/functions/_shared/writeGuard.ts`), and
  `scripts/guardrails/check-write-guard.mjs` fails the deploy otherwise. Signed in is anyone (sign-up is open), so a
  function that then writes with the service client also has one row in `scripts/guardrails/edge-caller-classes.json`
  saying who may call it (service, self, row_owner, by_mode, public); a service row needs `requireAdminOrService`,
  `requireOwnerOrService` or `isServiceCaller` as the handler's first statement after `requireWriteAuth`, and a
  function that hands the service key to another function says in `relay` how it checks the caller first.
- **Row writes.** Only through the sanctioned writers: `ingest-observation`,
  `correct_vehicle_sale_provenance_batch`, `correct_vehicle_event_attribution` (a BaT event's organization,
  seller identity and metadata, by merge, with the before-image kept on the row), and the supersession functions.
  - Image evidence store (from M1w, `20261021221000`; not live until it deploys). These writers write only the evidence
    store and touch no existing testimony table. Jobs call `evidence_open_run`, `evidence_close_run`,
    `evidence_record_answers`, `propose_image_candidates`, `propose_capture_time_claims`,
    `confirm_capture_times_by_rule`, `propose_evidence_links`, `propose_account_entities`, `propose_change_claim`,
    `propose_claim_support` and `record_day_context` as top-level PostgREST RPC with the service-role key under
    `dotenvx run`, never from q.sh; `evidence_record_answers` stores his chat answers and decides nothing.
    `decide_evidence` is called only from the owner's own aal2 session. No job can call it (it is not granted to the
    service role and its body refuses a job caller), and a delegated Sign (`owner_delegated_sign_register`) never
    stands in for it.
    One writer of this store is live (from `20261230193000`): `fold_photo_evidence(person)`, called the same way. It works
    its rows out from what is stored and takes none from its caller. First step: which car each phone album stands for
    (`v_photo_album_cars`).
  - What people say in auction comments about having had the car (from `20261231085500`): `land_comment_ownership_claims(comment
    ids)` is the only writer of `ownership_claim_v1` rows. It takes comments, not claims: it reads each one itself and files,
    supersedes, withdraws or moves what it says. The job `comment-ownership-walk` calls it; do not file such a row yourself. A
    changed rule (`evidence_claim_patterns`) makes the claims it stands under due again by itself. A statement without a time, found
    by a rule marked `second_reading`, is filed only after an agent has read the whole comment (from `20261231211500`): the writer asks
    (`evidence_judgment_requests`, kind `ownership_statement`) and `scripts/doubts/answer-ownership-statements.mjs` answers.
    The 25 million comments are read once, by the job `contact-points-fill`, which asks each comment every question there is and
    hands it on (`contact_points_fill_tick`, from `20261231121500`). A new question for all comments goes in there, not into a
    second walk over the table.
  - A person's own statement, said in conversation (from `20261117150000`): `record_owner_statement` stores the message
    whole, uninterpreted and unsigned (it is a transcribed claim, not a Sign) as a private `vehicle_observations` row;
    `record_owner_statement_link` stores the recording agent's resolution of a name in it to an organisation, on its
    own row. The speaker comes only from the caller's authentication (a signed-in session, or the OAuth token the
    connector's caller presented); no argument names a speaker and the service key alone cannot write one. A correction
    or withdrawal is a successor row. Read back with `get_my_owner_statements`. Only the speaker reads these rows
    through the API; do not read them through `q.sh` or another service-key path.
  - A person's statement about a vehicle (from `20261120100000`): `record_vehicle_statement` stores what a representative,
    seller's agent, shop, previous owner or the owner said about a car, whole and unsigned, as that person's claim, with
    speaker_role, statement_kind (assertion, estimate, recollection), the said-on date and an optional target key (pending
    until the key is ratified). Same speaker rules as `record_owner_statement`; the speaker must be tied to the vehicle, and
    role `owner` only when the vehicle record names the speaker. The page reads it with `vehicle_statements(vehicle_id)`:
    words and amounts only for tied viewers, anon sees role, kind, date and "amount private". Never copy a statement or its
    amount into this repository.
  - Cached image property projections (from `20261125211500`): a row names its source reading in the typed
    `source_observation_id`, checked on insert by `validate_retained_listing_property_source`; never set in place. Rows
    landed before that key are re-landed as keyed successors only by `supersede_untyped_cached_image_properties`
    (service role), which `project-cached` calls after its vehicle walk.
  - No raw INSERT, UPDATE or DELETE on testimony tables.
  - No `DISABLE TRIGGER`.
  - No `statement_timeout = 0`.
- **Reads.** Use `scripts/data/q.sh "SELECT …"`.
- **Frontend.** Open a PR to `main` (never as a draft) and merge it on green (Merge policy).
  Merging starts `deploy-vercel.yml`, which deploys production and takes 8–10 min. That auto-deploy
  is intended. Check the live page afterwards.
- **Grants, policies and public reads.** A migration that revokes or narrows a grant or policy on a table the public
  site reads (`vehicle_images`, `vehicles`, `vehicle_events`) is not done at "tests pass". Before it merges, grep every
  consumer: PostgREST filters and computed-column functions that take the whole row (`vehicle_image_gallery_eligible`;
  a whole-row reference needs every column, so column grants break it), `select=*`, joins, and policies on other
  tables. After it deploys, run `node scripts/ci/logged-out-live.mjs` (it also runs after every deploy
  and opens an issue, "Live site broken for logged-out visitors"); say "live" only with its output.
  2026-10-19: #2293 limited anon to column grants and every logged-out gallery failed for hours while every check was
  green (fixed in #2320, #2322; the live check is #2323).
- **Never** hand-apply a migration or function deploy, and never change compute, plan or disk.

## Books and tax work
- Start with `books_year_state(owner, year)` (RPC; migration `20261101170000`): Schedule C lines per schedule, owner
  rulings, return-level facts (filing status, residency and credits, CFC/GILTI, Form 5471), the newest return result
  and open items with what closes each. Settled facts live there, not in local files; do not re-derive them.
- Write results, rulings and facts only through `ingest_financial_evidence`: Schedule C rulings with
  `scripts/books/schedule_c_rulings.py`, return-level facts and results with `scripts/books/return_facts.py`.
- A return builder passes `db-books/drift_check.py` before its result is reported, and
  `scripts/books/books_year_state_check.py` (line 31 from the API equals the drift-check totals, 2022-2025) after.
- A year is trusted only when `books_year_gate(owner, year)` passes every rule (R1-R9: one treatment per movement,
  credits are revenue unless proven, no double count, cash method, evidence on expenses of $75+, depreciation from an
  asset register, monthly mixed-use percentages, SE tax/credits/GILTI computed from stored inputs, no drift). Run
  `scripts/books/books_year_gate_check.py` and list the failures; never fix them silently. After the last landing, record
  the gate (`books_year_gate_check.py --record`, bounded at 120 s a year) so the books docket at `/accounting` can show it:
  a page never calls the gate, and any landing marks every stored run stale. Land filing state first, record the gate last.
  The docket's first screen lists the large sums rule R12 flags (`books_large_sum_rows`); a paper the owner adds for a row waits as a
  `supports_record_*` cell until `scripts/books/pending_attachments.py` and `schedule_c_rulings.py correct` cite it in the decision's `proof_links`.
  The docket's spec and its owner-only rules are in `docs/books-docket.md`.

## PR titles and commit messages
The repo is public, and a squash merge puts the PR title (or a single commit's subject) on `main` as the
permanent record. Write both as `type(scope): summary`, at most 72 characters. The PR gate in
`pre-deploy-check.yml` fails any other form. Check a title before `gh pr create` with
`node scripts/ci/pr-title-check.mjs "<title>"`; with no argument it checks the branch's open PR, and
`scripts/ci/verify.sh` (the pre-push gate) warns when that title would fail. After a retitle,
`gh run rerun <run> --failed` passes: the gate reads the live title.
- **type**: `feat`, `fix`, `perf`, `refactor`, `data` (backfills and corrections), `docs`, `test`, `ci`,
  `build`, `chore` or `revert`.
- **scope**: the component, by its code name. That can be a table (`vehicle_events`), a function
  (`extract-gooding`) or an area (`db`, `ingest`, `frontend`, `ios`, `cad`, `ci`).
- **summary**: lowercase and imperative, with no trailing period. Name the mechanism (index, writer,
  trigger, parser, view, migration).
- Keep these out of titles and put them in the body: narration, internal case numbers (C28, §13.3),
  personal vehicles, people and money.
- Examples: `feat(extract-craigslist): parse listing attributes into vehicle fields`,
  `perf(db): partial index on vehicle_observations.source_vehicle_event_id`,
  `data(vehicle_events): backfill listing_key on Gooding and RM episodes`,
  `feat(cad): engine assembly mesh at 1:1 scale`.

## Merge policy

Owner rule, 2026-12-01 (1:44 PM AST; extends the 1:30 PM AST no-draft and auto-merge rule from the
same day). This applies to every agent.

Owner rule, 2026-12-02 (Skylar: "id rather be working on the product than the delivery of code. we need
to ship those prs and merge them faster than what our md files state"). It replaces the auto-merge step
below.

Do not open a draft PR. Every PR is opened ready to merge (`gh pr create`, never `--draft`). Merge your
own PR the moment every check is green:

```sh
scripts/ci/merge-when-green.sh <n>
```

Not `gh pr checks --watch`: it returns at once when Actions has not registered a check yet, and reads as green
(2026-12-02: #4285 merged untested that way). The script waits for the Actions checks to exist and settle,
and holds a green PR while the train's `HALT` file exists or the PR carries `hold` (`MERGE_THROUGH_HALT=1` for the PR that
fixes a red deploy).

Never `gh pr merge --auto`: main has no required status checks, so it merges before CI runs. A green PR
left open is merged by the merge train (`scripts/ci/merge-train.mjs`, launchd `ag.nuke.merge-train` every
15 minutes, log `~/nuke-logs/merge-train/train.log`; a file at `~/nuke-logs/merge-train/HALT` stops it). An
idea not ready to merge is an issue, not a PR.

The train runs every 5 minutes and merges, oldest first, every ready PR from a branch of this repository (never a fork) whose checks are all green (no idle wait). It re-runs CI on a PR whose
checks are over 24 h old and behind main. Before merging an owner PR with a migration it runs its first migration file's `DO` guard
blocks that precede its first DDL against live in a READ ONLY transaction and skips the PR while one refuses (rebuild
it on the current definition, or let its prerequisite merge first). It merges up to 4 PRs that start
`supabase-deploy.yml`, then waits for their deploy runs and one logged-out live check, and halts on a red one. It labels and skips `train:stale-object`
(main redefined a function, policy, view or trigger the PR defines; merging would put the older body back live: rebuild
the PR's body on main's current one, then swap the label for `stale-checked`; merging main in alone changes nothing) and
`train:index` (a plain `CREATE INDEX` on a table over 2M rows: pre-build it `CONCURRENTLY`); remove the label after
the fix. A `hold` label keeps a PR out. A migration whose deploy refused is fixed in place (it never applied) and
dispatched by name: `gh workflow run supabase-deploy.yml -f migration_file=<file>`, one at a time.

The repo allows squash only for merges (`allow_merge_commit` and `allow_rebase_merge` are off).
Opening a draft, or holding a green PR for a second yes except where this section requires Skylar,
is a failure mode.

Standing approval, 2026-12-01 (1:44 PM AST): all work discussed with Skylar on November 30 and
December 1 2026 ships without his individual approval. That covers all UI fixes, iOS vehicle card
consolidation (NukeVehicleCard), the iOS Explore top-area compaction, ingest pipeline changes, feed
and filter work, and any PR tied to those conversations. Agents merge these on green under the
auto-merge policy and do not ask Skylar. This supersedes any earlier per-job "wait for Skylar's yes"
hold on those items, including the Explore compaction hold.

Only two things still need Skylar:
- Anything that deletes user data.
- Production deploys that touch payments.

Schema migrations do not wait for him (2026-12-02): the automatic backup runs, and the PR body names what
the migration changes and which tables it touches; that is the heads-up. For everything else, there is no
human approval step and no waiting for Skylar. His checkpoint is the live product, plus the two exceptions
above.

Merging to `main` auto-deploys, and that is intended. `deploy-vercel.yml` deploys the site when a push changes a file it
is built from (its `paths`). `supabase-deploy.yml` applies new migrations and deploys changed edge functions when
those paths change. After a merge, verify the live surface and say which stage was reached:
implemented, tested, merged, deployed or runtime-verified. Green means every job the workflows define
ran and passed: "nothing pending" with jobs missing is a broken workflow, not a pass (2026-10-13,
four PRs merged while `frontend-tests` ran zero jobs). Do not wait for deploy idle and do not merge one at
a time: `scripts/ci/deploy-base.mjs` applies every migration in each merge commit (fixed 2026-11-25 after
#3919).

The only hard rails:
- Before any database-touching migration is applied, `supabase-deploy.yml` takes an automatic backup
  first (schema plus touched-table dump, encrypted and stored as a workflow artifact). Supabase's own
  daily backups and point-in-time recovery, when enabled on the project, remain the whole-database
  restore path; they do not replace this step.
- Never force-push to `main`.

Secrets and private data never enter the repository (see Invariants). Never hand-apply a migration or
function deploy, and never change compute, plan or disk.

## Working alongside other agents

- Preserve the owner's original outcome and later corrections in one current pickup;
  a new detail does not replace the integrated task. Use existing tools for routine
  checks, Luna for suitable small jobs, Sol for scoped engineering and Astra for gist,
  difficult decisions and deep iteration. These are starting preferences, not automatic
  routing or permission to spawn paid work. The [workspace workflow](docs/AGENT_WORKFLOW.md)
  provides installed commands and a compact handoff; load it when routing or resuming
  substantial work, not before every edit.

- On the proof vehicle (the 1973 Firebird named in `data-machine.md`) and the code around it, every lane reads
  [`proof-vehicle-pickup.md`](docs/ledger/theory/proof-vehicle-pickup.md) first (owner, 2026-11-13: "i need all my
  agents working on the firebird and adjacent code to start collaborating"). It names the two readers that say
  whether the vehicle is done, what the writer gate refuses and the legal move for each refusal, the lanes seen
  and the open collisions. Report both readers before and after your change.

- Work in your own worktree:
  `git worktree add ~/.worktrees/<task> -b <branch> origin/main`, then
  `ln -s ~/nuke/nuke_frontend/node_modules ~/.worktrees/<task>/nuke_frontend/node_modules` so the
  pre-commit type check finds `tsc` (a fresh worktree has no dependencies installed). Before pushing a
  migration run `scripts/hooks/pre-push` (or set `git config core.hooksPath scripts/hooks` once per clone): it fails
  when a migration version is shared within your branch or with origin/main. CI enforces the same check
  (`validate` runs it against a freshly fetched latest main) and fails the PR. When the PR is
  merged, `git worktree remove ~/.worktrees/<task>`; the branch may stay. A worktree is about 500 MB,
  and on 2026-10-13 the laptop held 404 of them (382 GB) with 14 GB of disk left.
- Before you change a file, see which open PRs already change it:
  `GH_TOKEN=$(gh auth token) node scripts/ci/pr-surfaces.mjs list <path>` (live from GitHub; without a path, every file
  held by open PRs of more than one lineage). `v_surface_contention` and `v_agent_open_work` are a copy reloaded only by
  hand and raise an error once it is over 30 minutes old. `.github/workflows/pr-surfaces.yml` comments on each PR the
  files it shares. Work that is not pushed to a branch on GitHub is invisible to every other agent:
  push a branch and open the PR early, whatever tool you run in (Claude, Codex, Cursor, Grok, Muse).
- For an owner-requested close-out of inactive unfinished work, use
  `scripts/agent-worktree-closeout.py`: private `snapshot`, independent `verify`,
  guarded `retire`, and `restore`. Keep records outside the public checkout under
  `~/nuke-logs/workspace-archive/`. Recovery commits preserve working and staging
  state; they are private backups, not reviewed changes or completed requirements.
  Keep active task/runtime paths in the required protected-path manifest.
- `.claude/LANES.md` is retired (2026-12-02): the `list` command above is the lane list, and there is
  no pre-push messaging. Handoffs go in `.claude/handoffs/`; finished work is logged to `DONE.md` with
  `claude-log-done` (both local). Codex lanes keep their working receipts under `~/nuke-logs/<lane>/`.
  What your work leaves undone, when one query can count it, goes into `done_checks` in the same PR (key, what will be
  true, the query): it is counted every day and rings when it stops going down. `v_done_checks` shows what is left. Not
  when it is about a person or shows where private data can still be read, because the migration, the pull request and the
  ticket are public: that goes in `DONE.md`.
- Merge policy is above: open the PR ready to merge, merge it on green, and do not open a draft or wait
  for a yes, except for the two Skylar checkpoints in Merge policy (user-data deletion and
  payment-touching production deploys). If it cannot land, write
  the blocker on the PR in one line, then
  fix it or close it with the reason (the branch stays). Before a session ends, every PR it opened is
  merged, green and left for the merge train, closed with a reason, or carries its blocker in one line on
  the PR. An open PR that is neither green nor blocked hides whether
  the implementation landed. This does not widen any authority: the decisions that are the owner's
  (spending, permanent deletion, messages to other people, credentials, anything signed in his name)
  stay as they are in this file. Name such a decision to him once; it is not a merge gate.
- Read a file before changing it, and keep changes surgical. A fix is a few lines, not a rewrite.

## Rules by area
`.claude/rules/` holds rules that Claude Code loads when you touch their folders. Other tools should
open them by path:
- `frontend.md` for `nuke_frontend/src`.
- `db-safety.md`, `edge-functions.md` and `extraction.md` for `supabase/`.
- `library.md` and `supply-side.md`.
- `wiring-receipt.md` and `wiring-wire-closure-protocol.md` for `docs/wiring/`.
- `apps/nuke-capture-ios/README.md`, section "The room", for the iOS app (sub-folder `CLAUDE.md` files are
  gitignored, so the README is the tracked home).
- `production-engineering.md` and `liveness-and-intent.md`, which apply everywhere.
