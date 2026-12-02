# iOS UI control registry

Design consistency for `apps/nuke-capture-ios` checked by data, not by repeated judgment passes. Skylar, 2026-12-01: a
full review per change does not scale to 10 years or 10,000 pages, so every control is a row and every rule is a row.

```
Swift sources ──scan.mjs──▶ ui_registry.controls ──┐
                                                   ├─▶ violating_controls() ─▶ v_open_violations, violations (history)
scripts/ui-registry/rules.json ──seed──▶ ui_registry.rules ┘
```

| Piece | Where |
|---|---|
| Schema, views, functions, RLS, rule seed | `supabase/migrations/20261201220000_ui_control_registry.sql` (not yet applied; needs Skylar's heads-up first) |
| Rollback | `supabase/rollbacks/20261201220000_ui_control_registry_rollback.sql` (drops the `ui_registry` schema, nothing else) |
| Scanner | `scripts/ui-registry/swift-scan.mjs` (pure) and `scan.mjs` (CLI) |
| Rules (source of truth) | `scripts/ui-registry/rules.json`; a test fails when the migration's seed differs |
| Contract test | `node --test scripts/ui-registry/scan.test.mjs` (fixtures in `fixtures/`) |
| PR check (non-blocking) | `scripts/ci/ui-registry-check.sh`, also run by `scripts/ci/verify.sh` |

## Use

```bash
node scripts/ui-registry/scan.mjs --full --summary          # controls by role/style, violations by rule, current checkout
node scripts/ui-registry/scan.mjs --full                    # every violation, file:line, rule, reason
node scripts/ui-registry/scan.mjs --changed --base origin/main   # only the Swift files this branch changes (git diff), splits lines it adds
node scripts/ui-registry/scan.mjs --full --ndjson           # one JSON control row per line
node scripts/ui-registry/scan.mjs --full --sql              # upsert script for ui_registry.controls (for the loader, never by hand)
node scripts/ui-registry/scan.mjs --rules-sql               # the rules seed block the migration embeds
```

After the migration is applied, the loader runs `--sql` as the service role, then
`SELECT ui_registry.retire_unseen(NULL); SELECT * FROM ui_registry.sync_violations('<sha>');` in the same transaction
(use `retire_unseen(ARRAY[...files])` after a `--changed` load). Read back with:

```sql
select * from ui_registry.v_open_violations;      -- what breaks a rule now, worst first
select * from ui_registry.v_multi_style_roles;    -- roles that exist in more than one style
select * from ui_registry.v_style_census;         -- every role x style with counts
select * from ui_registry.violations where resolved_at is null;   -- history, who broke what at which commit
```

## Adding or changing a rule

Edit `rules.json` (role, `canonical_style`, `allowed_styles`, optional `allowed_labels` / `allowed_symbols`, `exceptions` as
`{file, reason}`, severity, rationale). Regenerate the seed with `scan.mjs --rules-sql` and paste it between the SEED markers
in a **new** migration for a changed rule (this one only seeds; it never updates rows). The test names any drift. A control
exists in a style no rule allows → one violation row. To allow a deliberate exception, add an `exceptions` entry with a reason;
the reason is what a future review reads.

## What the scanner is, and is not

A heuristic text scanner: it masks comments and strings, finds call sites, measures each site's argument and closure region
with bracket matching, and reads role/style from buttonStyle, `.glassEffect`, SF Symbol, label text, toolbar placement and
the enclosing presenter. It matches the 2026-12-01 inventory call-site counts (Button 435, NavigationLink 142, sheet 78, …).
Known limits, all visible in the data rather than hidden:

- It sees the *presence* of a control, not its absence. "A scrolling remote list with no `.refreshable`" is not a row.
- A style applied by a parent (`VStack { Button… }.buttonStyle(.plain)`) is read as `default`.
- Labels that are variables are `null` (label rules are skipped for them); `cond ? "A" : "B"` labels are read as `A / B`.
- Custom page indicators drawn next to a `.never` TabView are flagged `hidden`; the exception is a rule row, not a guess.
- Picker/Menu "filter" vs "form field" is a name hint (lens, filter, sort, scope, range, window, period, segment, mode, tune,
  facet, group by, color by) or `.segmented`.
- `open_vehicle` is decided at the `VehicleDetailView(` call by its nearest presenter (`.sheet`/`.fullScreenCover` vs
  `NavigationLink`/`navigationDestination`); a view handed to a sheet from elsewhere reads as `embedded_root`.
