# SCHEMA LAW — the stable expansion methodology

*Skylar, 2026-07-02: "what I'm concerned about is if we have a stable schema
expansion methodology. it's in development for image analysis but should be
db wide." This document generalizes what the image pipeline learned into law
for every domain on the mainframe. Each rule cites the incident that earned it.*

The mainframe is one substrate wearing many skins (vehicles, concierge, next).
Expansion is how it dies or compounds. These rules are the difference.

---

## 1. SEARCH BEFORE MINT — and never `IF NOT EXISTS` a new organ

Before any `CREATE TABLE`, enumerate what exists:

```sql
SELECT table_name FROM information_schema.tables
WHERE table_schema='public' AND (table_name ILIKE '%<concept>%'
   OR table_name ILIKE '%<synonym1>%' OR table_name ILIKE '%<synonym2>%');
```

Read the candidates' shapes before concluding "no fit." The mainframe is
older than your session; the organ you're about to invent probably exists
under the vehicle domain's name for it.

**`CREATE TABLE IF NOT EXISTS` is BANNED for new organs.** A name collision
must ERROR so you *discover* the existing organ — a silent no-op leaves you
believing your schema exists when prod has something else.
*(Case law 2026-07-02: `publication_pages` already existed with an OCR
work-queue; an `IF NOT EXISTS` no-op'd silently and the loader failed one
step later on a missing column. The Guest Book then landed correctly in the
EXISTING publications organ — one organ, two domains, which was the point of
the mainframe all along.)*

## 2. FACTS ARE OBSERVATIONS FIRST; TABLES ARE EARNED

A new *fact class* (a closure, a price, a capability, an endorsement) lands
first as an observation row with the canonical DNA tuple. It earns a dedicated
table only when a query pattern demands one (window scans, bind checks,
ranking joins) — and that table MIRRORS the grammar (§3), it doesn't invent one.
*(Case law: operating-status closures needed no new table — two INSERTs into
user_observations quarantined Al Mare and Shellona from every surface.
price_observations earned its table because bindability needs window/ceiling
predicates.)*

## 3. ONE DNA GRAMMAR, ONE TRUST VOCABULARY

Every fact-bearing row carries the same columns with the same names:
`source, method, observed_at, trust, confidence_score, is_superseded,
superseded_by, structured_data`. No synonyms, no re-inventions.

**Trust speaks ONE dialect DB-wide: `T1` (operator/owner-confirmed), `T2`
(attributed/relayed), `T3` (scraped/inferred).** Free-text trust labels are a
schema failure.
*(Confessed drift, 2026-07-02: price_observations shipped with
'unverified'/'operator_confirmed' strings while user_observations speaks
T1/T2/T3 — same concept, two dialects, three days old. Alignment migration
owed. This document exists because that happened under time pressure with
the grammar sitting one table away.)*

Vocabulary-bearing columns use CHECK constraints against a written list, and
the list lives in the migration comment. Discovering the vocabulary by
insert-failure (the `user_observations_source_check` surprise) means the last
expansion didn't document it.

## 4. SUPERSEDE, NEVER OVERWRITE; QUARANTINE, NEVER DELETE

Corrections are new rows (`superseded_by`), never UPDATEs of fact columns.
Bad data is excluded by VIEWS reading testimony, never deleted.
Derived surfaces are views (`v_villa_canonical`, `concierge_supply_stbarth`);
a view change is a soft, reversible expansion — always prefer it.
*(Case law: the closure quarantine is a NOT EXISTS clause; a reopening is a
superseding observation. Nothing was destroyed becoming correct.)*

## 5. INVARIANTS LIVE AT THE DATA LAYER, WITH ATTACK TESTS

A business invariant ("a stale price can be shown, never bound"; "money facts
only inside payable states") becomes a constraint or trigger — never UI or
edge-function discipline. Every gate ships with:
- an adversarial review of the draft (the bind gate's review confirmed 17
  findings including 3 critical holes in the first draft),
- a dry-run harness on the PROD major version (PG17 container, live-shape
  stubs, one attack test per finding — `supabase/sql/helpers/concierge_p1_*`),
- the tests committed next to the migration.

A gate without attack tests is a hope.

## 6. WRITERS ARE DISJOINT; REGISTRIES RIDE ALONG

Every writer owns named columns/rows and COALESCE-fills, never `.replace`
(the LocalStore law, applied server-side). If the expansion writes to a table
with an FK registry (`agent_tasks.agent_type → agent_registry`), the
expansion INCLUDES its registry row.
*(Case law: the first assemble() probe died on the agent_registry FK; the fix
was a registry row plus a compensating delete for the non-transactional pair.)*

## 7. THE LEDGER IS THE METHODOLOGY'S MEMORY

- Every expansion is a migration FILE in the repo, applied through a recorded
  path (apply_migration), never a naked execute_sql DDL.
- The migration's comment block states WHY and cites what was verified live
  ("legacy rows conform", "no live writers — probed 404").
- The repo is not prod (SRE law #1): verify the load-bearing claim against
  the live system before acting; a superseded-before-use migration file is
  rewritten as a ledger note, never deleted.
- RLS posture is explicit in every new table's migration: deny-by-default
  with the intended reader named in a comment, or policies shipped.

## 8. NAMING

Domain prefix for domain organs (`concierge_*`, `partner_*`), house grammar
for shared organs (`publications`, `*_observations`, `*_features`). Never a
synonym of an existing concept — if you need a thesaurus, you needed §1.

---

## The pre-mint checklist (run it, every time)

1. §1 search — candidates read, no fit proven?
2. §2 — is this a fact class that should be observation rows instead?
3. §3 — DNA columns named canonically, trust in T1/T2/T3, vocabularies CHECKed + documented?
4. §4 — could a view do this? corrections modeled as supersession?
5. §5 — invariants as constraints/triggers, attack tests written?
6. §6 — writer disjointness stated, registry rows included?
7. §7 — migration file, WHY comment, live-verification notes, RLS posture?

Seven questions, two minutes, and the schema compounds instead of forking.

---

## 10. DOMAIN BOUNDARIES — copy the grammar, never the table

*Earned 2026-07-03: the concierge lead proposed rerouting trip events into
`timeline_events` (1M vehicle rows) because the shape fit. The operator's
instinct was right: that is pollution. Name the anti-pattern: **spine envy**
— reaching for the big table because it is big.*

Three moves exist when a new domain needs an organ the vehicle domain
already has. A pro picks by this ladder:

**1. SHARE only the commons.** Tables that are genuinely cross-domain by
IDENTITY, not by shape: `organizations`, auth/users, `vault`,
`agent_registry`/`agent_tasks`, `publications`/`publication_pages` (media
library), `user_observations` (testimony), `geocoding_cache`. A domain may
FK into the commons. Nothing else is shared.

**2. COPY THE GRAMMAR (the default).** High-volume domain organs — events,
evidence, milestones, executions, media — get a domain-prefixed table that
ADOPTS the proven column grammar verbatim: `evidence_id` on milestones,
`supporting_signals`/`contradicting_signals` on evidence, `price_paid`/
`payment_id` on executions, the DNA quintuple everywhere. Shared shape means
tooling, drills, and mental models transfer; disjoint storage means disjoint
writers, disjoint migrations, disjoint blast radius. The mainframe is a
mainframe OF THOUGHT — the thought transfers through this file, not through
shared rows.

Never share a write table across domains when: row cardinalities differ by
~1000×; hot paths differ (batch scrape-hammering vs. client-facing p99); a
migration on one domain could lock or reindex the other; or domain-specific
NOT NULL columns (`vehicle_id`, `mileage_at_event`) would go nullable to
accommodate the guest. Any one of these = separate table.

**3. GENERALIZE only bottom-up, at the third tenant.** The entity-generic
spine is extracted FROM working, parallel, same-grammar organs when a third
domain proves the abstraction — never speculated in advance (speculative
generality is how frameworks eat products). Even then, prefer a read-side
union (views, search indexes) over a storage merge.

**FORK the project (separate database) on any of:** an external licensee
whose books must be provably separate; compliance separation (client
identity, payments/KYC); operational divergence (one domain's batch load
threatens the other's latency); spin-out/sale of the engine. **Design for
fork-day now**: a domain's tables FK only into the commons, so the domain
slice lifts out with a schema-filtered dump. Fork-ready, not forked.
