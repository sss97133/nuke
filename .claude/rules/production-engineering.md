# Production Engineering Rules (SRE practice)

The discipline: **measure, don't guess.** Probe the live system → measure →
hypothesize → verify → fix the MEASURED bottleneck → re-measure → put the
numbers in the commit message. A fix without before/after numbers is a guess
that compiled.

## The Laws

1. **The repo is not prod.** This codebase has confirmed drift: SQL functions
   and cron jobs applied directly to the live DB that exist in no migration
   (`count_vehicles_search`, `search_vehicles_deep`, jobs applied "via
   execute_sql RPC"). Any reasoning done purely from the repo may be fiction.
   Verify the load-bearing claim against the live system before acting.

2. **Time it before you theorize.** One `curl -w "%{http_code} %{time_total}"`
   is worth an hour of code reading. Measure twice — cold AND warm — they are
   different bugs.

3. **Audit reports are hypotheses, not facts.** Agent and human audits in this
   repo have been wrong in both directions (claimed-missing things that exist,
   claimed-broken things already fixed). Verify the one claim your fix depends
   on. Everything else can stay unverified.

4. **Fix the measured bottleneck, not the plausible one.** If the profile says
   5.2s is a broken count query, do not start by refactoring the UI.

5. **Re-measure after deploy.** The fix isn't done when it merges; it's done
   when the same probe shows the new number. Put before → after in the commit.

6. **Silent failure is the house style of broken systems.** The three biggest
   stalls found here (photo pipeline, BaT ingestion, MCP attach) were all
   *silent*: catch-and-continue, 404ing cron workflows, SPA swallowing API
   routes. When adding any fire-and-forget path, also add the thing that
   notices it failing (cron drain, health check, funnel event).

## The Probe Kit

The anon key is public by design (it's shipped in the frontend bundle); find
it in `nuke_frontend/src/lib/supabase.ts` env fallbacks. Project URL:
`https://qkgaybvrernstplzjaam.supabase.co`.

```bash
# Time an edge function (run twice: cold, then warm)
curl -sS -o /dev/null -w "%{http_code} %{time_total}s\n" --max-time 30 \
  -X POST "$SUPA/functions/v1/universal-search" \
  -H "Authorization: Bearer $ANON" -H "apikey: $ANON" \
  -H "Content-Type: application/json" -d '{"query":"porsche 911","limit":20}'

# Time a single RPC in isolation (pinpoints which piece burns the time)
curl -sS -o /dev/null -w "%{http_code} %{time_total}s\n" --max-time 30 \
  -X POST "$SUPA/rest/v1/rpc/<rpc_name>" \
  -H "Authorization: Bearer $ANON" -H "apikey: $ANON" \
  -H "Content-Type: application/json" -d '{...args}'

# Check a domain route serves an API, not the SPA (HTML response = rewrite bug)
curl -sS https://nuke.ag/<path> | head -c 200

# Is the function even deployed? (404 = no; 401 = yes, wants auth)
curl -sS -o /dev/null -w "%{http_code}\n" "$SUPA/functions/v1/<name>"
```

## Case Law (what these rules already caught, 2026-06-10)

- **MCP "could not attach"**: server healthy; the DEPLOYED vercel.json lacked
  the /mcp + OAuth rewrites (they existed only in the root config Vercel
  ignores). Found by curling the domain, not by reading code.
- **universal-search 20s warm**: 5.2s broken count RPC (returns 0) + ~13s
  ILIKE seq scan (trigram indexes existed but as lower() expression indexes
  the query shape can't use) + 2.9s deep search on every query. Found by
  timing each RPC separately.
- **BaT ingestion dead for months**: scheduled workflow called an edge
  function that never existed — silent 404 every 6 hours.

## Drift Repair (standing task)

Until prod SQL is dumped back into the repo (`supabase db dump` of functions
+ cron jobs, committed), treat every "function doesn't exist" conclusion as
unverified. When you discover an applied-but-uncommitted object, commit its
definition or note it here.

Noted drift:

- 2026-11-13: `api-v1-export` answers 401 in production (a made-up function
  name answers 404), but its source left the repo in 9871ee4fb (2026-03-31,
  the dead-function cleanup). `docs/QUICKSTART.md` and the OpenAPI files
  (`docs/api/openapi.yaml`, `nuke_frontend/public/v1/openapi.json`,
  `nuke_frontend/api/v1/openapi.json`) still list it. It is deployed without
  source: restore the source, or retire the deployment and the spec entries.
- 2026-11-13: 115 of the 341 deployed edge functions have no folder on main
  (`supabase functions list` compared with `git ls-tree origin/main
  supabase/functions/`). 89 were removed from the repo and never undeployed
  (77 in 2026-03, 10 in 2026-04, one each in 2025-11 and 2026-07); 26 were
  never on main. Three active cron jobs call one of them: `concierge-notify`,
  `concierge-partner-sync` (calls `concierge-partner`) and
  `instagram-feed-sync` (calls `instagram-connect`). No cron job calls a
  function that is not deployed, by a text search of the command and name
  of all 231 `cron.job` rows; a job that reaches a function through a SQL
  helper holding the name elsewhere would not show. All 341 report status
  ACTIVE. The write guard reads source in this repository, so it covers
  none of the 115. `docs/ledger/facts.json` holds both lists
  (`deployed`, `fn_dirs`); refresh it with `npm run ledger:facts`. Do not
  sweep them: `docs/ledger/CAPABILITY_MAP.md` marks the ones whose source
  must be recovered from git history before anything is touched.
- 2026-11-21: `ingest-artifact` and `ingest-video-frame` (both never on main) are back in the repository,
  recovered from their deployed bundles (versions 36 and 35) with the write guard added, so 113 remain.
  A function recovered this way goes through `scripts/guardrails/check-write-guard.mjs` like any other.
- 2026-11-21: `classify-receipt-scope`, `get-auction-briefing`, `geo-cross-check` and `document-pipeline-status` are
  back the same way (deployed versions 35, 36, 23 and 80), each answering the service key only, so 109 remain.
  CI deploys every function with the gateway's token check off, so a function that was deployed by hand with the
  check on (`geo-cross-check`) is protected by its handler alone once it is recovered: the caller check ships in
  the same merge as the source, never after.
- 2026-11-21: `fb-photo-upload` and `upload-fb-image` are back the same way (deployed versions 37 and 36), each
  answering the service key only, so 107 remain. The caller of the first is
  `scripts/photos/upload-listing-photos.mjs`, which sends the project secret key.
- 2026-12-03: `instagram-connect` is back, recovered from its deployed bundle (identical but for two
  `guardrail-allow` comments), allowlisted in the write guard with its own auth per route, so 106 remain.
- 2026-12-30: `concierge-partner` is on main for the first time, from the concierge branch's copy rather than the deployed
  bundle (version 33, which wrote EUR for every shop), answering the service key only, so 105 remain.

## Fleet Rules (workflows / crons / daemons)

- **Probe before you schedule.** A workflow may only call endpoints verified
  to exist in PROD (curl it; 404 = you are scheduling a void). 9 workflows
  died of this on 2026-06-10.
- **Success = rows landed, not exit 0.** Every acquisition automation must
  check its own throughput after running (did the count move?) or it is
  theater. The pulse board (get_pipeline_pulse) is the arbiter.
- **One workflow per organ.** One-off chores are scripts run once, not
  schedules. If it won't run monthly forever, it doesn't get a cron.
- **Deploys belong to supabase-deploy.yml** — never hand-applied, never a
  new bespoke deploy workflow.
