# scripts/stacks

Local stack generator: asks the free local model (the Odysseus workspace with Qwen 3.5 9B on this Mac, no API spend) for new data stacks in the nine-layer grammar of `docs/ledger/theory/data-machine-cases.md` section 13.2, measures each proposal read-only against the live data model, and writes `~/nuke-logs/stacks/proposals/<UTC>.jsonl` and a ranked `~/nuke-logs/stacks/INDEX.md`; review by reading INDEX.md (sorted by coverage) and opening the JSONL line of any proposal worth a look, where every need carries its verdict and evidence.

```bash
dotenvx run -q -- node scripts/stacks/propose.mjs       # STACKS_N proposals (default 10) through `ody ask`; the Odysseus workspace must be running
STACKS_ASKER=auto node scripts/stacks/propose.mjs       # ody first, then the running Ollama (same model) if ody is down or answers empty; ollama alone: STACKS_ASKER=ollama
node scripts/stacks/propose.mjs --dry-run               # print the prompt it would send; asks nothing
node scripts/stacks/measure.mjs --in stacks.json        # measure hand-written or earlier proposals (JSON array or JSONL)
node scripts/stacks/promote.mjs 1                       # migration-ready INSERTs for INDEX row 1 (or a proposal id, registry id, name) into promote/<name>.sql; nothing is applied
node scripts/stacks/check-registry-parity.mjs           # do the local verdicts equal the live stack_coverage() verdicts? (read-only)
node --test scripts/stacks/stacks.test.mjs              # offline tests, no database and no model
```

`ag.nuke.stack-generator.plist` runs it nightly at 03:30 with `STACKS_N=20`, `STACKS_ASKER=auto` and a 30 minute cap; it is not loaded by default (see the comments inside it). The registry (`stacks`, `stack_needs`, `stack_substrates`) is append-only and written only by migration files, with no writer function, so the generator never writes it: proposals stay in the JSONL and INDEX.md as `proposed`. `promote.mjs` (or `--registry` on a run) writes `~/nuke-logs/stacks/promote/<name>.sql` for a chosen proposal: the INSERT text with no BEGIN or COMMIT, for a reviewer's migration, citing which registered stacks already need the same tables, columns or substrates (live `v_stacks` coverage). Tables and columns are measured with the registry's own rules (row estimate, fill of at least 0.9, a foreign key on a key), and a stack's needs are only what it stands on, never its own fold, baseline, residual, feature or prediction.

## Compose and compare a question

Use `trace.mjs` when the evidence already exists and the question might be new. A reader or agent chooses the unit of comparison (`grain`), the conditions that must hold together (one inner array) and alternative ways to meet them (the outer array). Each step passes **only original records in the selected groups** to the next step. This makes it possible to move between units without quietly bringing in other records for the same project.

For example, find jobs with either parts and a workspace, or an outside provider. Within those jobs, find teams with an inspection record. Save this as `question.json` in a private directory.

```json
{
  "steps": [
    {"grain":"job", "routes":[["parts","space"],["provider"]]},
    {"grain":"team", "routes":[["inspection"]]}
  ],
  "current": {
    "scope":"shop-demo/authorized-set-v1/one-week/availability-v2",
    "as_of":"2026-03-05T00:00:00Z",
    "records":[
      {"id":"a","subjects":{"job":"A","team":"T"},"keys":["parts"]},
      {"id":"b","subjects":{"job":"A","team":"T"},"keys":["space"]},
      {"id":"c","subjects":{"job":"B","team":"T"},"keys":["parts","inspection"]},
      {"id":"d","subjects":{"job":"C","team":"U"},"keys":["provider","inspection"]}
    ]
  }
}
```

Jobs A and C pass. Job B lacks space or a provider. Team U passes. Team T cannot use the inspection from B. Add `"opposed":["provider"]` to record d to see the dispute on C. To compare times, include an optional `previous` snapshot alongside `current` with the same scope and an earlier or equal zoned timestamp.

Now add `"carry":"one_missing"` to the first step of the original question. Team T has the inspection for B. A and C are outside this second inquiry. The result retains B's original unresolved verdict. The default is `supported`. Authors can also follow `unresolved`, `disputed` or `opposed` groups. A group can have more than one alternative one condition away. Its members pass through once.

```sh
# Use a private local database with the stack_condition_matches functions installed.
node scripts/stacks/trace.mjs --input question.json --socket "$PGHOST" --database dm_example
node --test scripts/stacks/trace.test.mjs
# For an empty disposable local test database only, including fixture setup and rollback
psql -X -v ON_ERROR_STOP=1 -d dm_empty -f supabase/sql/test_stack_condition_matches.sql
```

The CLI issues one read-only parameterized statement on a local Unix socket. It does not install functions or save results. Use the same functions in a trusted reader with `public.stack_match_conditions(routes, present, opposed)` for a single subject or `public.stack_match_cohorts(steps, records)` for a sequence. Both helpers are internal. Per-question tables, model calls and background refreshes are unnecessary.

### What the author supplies

- Establish visibility, source version, time window, applicable units, authority and an actual relationship to each subject **before** projecting records. The scope string labels that decision for comparison. It cannot grant access. Recheck access for both snapshots. Keep the input and result private.
- Give each record a stable unique ID traceable to its source, an object mapping grains to exact subject IDs, a list of supported keys, and optionally explicitly opposed keys. Omit a dimension or use null if the relationship is unknown. Use a compound ID where the relationship requires co-occurrence, e.g. one vehicle on one local day. A missing subject never forms an “unknown” group.
- Key meanings belong to the supplying reader. Distinct labels do not imply independent corroboration. Missing evidence is unresolved, explicit opposition is separate, and a key with both kinds of evidence is disputed. No route with a disputed or opposed requirement passes. Support is about the specified conditions only. It grants no authority to act.
- With no records for a subject the evaluator has no candidate to test. Include a permitted candidate with empty keys to ask about completely unsupported conditions. Never invent an observation to fill a gap. Limits are 8,192 records, five steps, eight alternatives per step and eight keys per alternative.
- Read `routes` in the verdict for exact reasons, `opens_with` for single missing keys that would create a match and `relies_on` for keys shared by every supported alternative. `depends_on` includes all named keys, even those absent today. A result can change with the same total. The CLI shows the current source IDs for each requested condition under `evidence`. It compares terms, witnesses and membership per surviving subject and counts disappeared subjects separately. A disappearance can mean an earlier filter or a change in visibility.

### Owner photo reader

The four-argument overload of `photo_work_proof_read(p_person, p_from, p_to, p_query)` uses the signed-in person's own current eligible evidence. The three-argument summary is unchanged. Dates are inclusive in `zone`. A query can include earlier `within` steps and a final `grain` and `routes`. For example, find photos explicitly referenced as session starts within vehicle-days that have both recorded skills.

```json
{
  "zone":"America/Los_Angeles",
  "include_endpoints":true,
  "within":[{"grain":"vehicle_day","routes":[["skill:paint.prep","skill:paint.refinish"]]}],
  "grain":"image",
  "routes":[["session:start"]]
}
```

- Supported grains are `image`, `day`, `vehicle_day` and `vehicle`. A `vehicle_id` restricts every step. Explicitly enabling `include_endpoints` adds eligible session start/end photos without work labels. A same-day session never admits a photo by itself. Unreviewed and withdrawn links cannot support vehicle grouping. Legacy filings remain identifiable.
- In `within`, each prior step can use `"carry":"one_missing"` or the default `supported`. For example, take photographs missing `photo:work` and regroup by day to see where session references add coverage. A gap means a key is absent in this scope. It says nothing about whether the work took place.
- Use the returned `conditions` for observed `skill:` and `activity:` keys and the reasons that could change support. `photo:any` selects all admitted records. `photo:work` requires a work reading. `session:coincides` requires a recorded day and a usable vehicle link. `session:start` and `session:end` require the exact photo and a consistent session relationship. None establishes a performer, duration, ownership or contract.
- Repeat the question with a returned `subject` and zero-based `offset` for up to 40 source rows. Each condition in `detail.proof` gives its first supporting position and count. Resolve pictures separately under the viewer's access rules. The reader returns current interpretations by capture date. Historical interpretations require a separately authorized dated snapshot.
