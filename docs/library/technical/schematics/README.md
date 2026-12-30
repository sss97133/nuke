# SCHEMATICS

## The Nuke System Architecture Reference

This is the technical schematic book for the Nuke vehicle data platform. These documents describe the actual system as implemented in code and database, with enough detail that the entire architecture could be rebuilt from them.

Each document covers one architectural dimension of the system. Together they form a complete engineering blueprint.

The private garage source path also retains testimony without a physical identity:
the existing account correction writer → `vehicle_observations` with NULL vehicle
and property → explicit unresolved-reader opt-in → web/native identity-pending
section. An account-keyed native derived cache preserves the source offline. No
canonical asset is minted; named identified supersession retains the raw source.
See [the garage evidence contract](../../../design/GARAGE_EVIDENCE_MODEL.md).

Garage inventory grouping follows the same private correction writer and reader:
optional relationship `inventory_status` → account observation →
`applyGarageOwnerCorrections` → Current vehicles / Previous vehicles. Roles and
title qualifications remain on each card. Without an explicit inventory statement,
current/past personal ownership provides a fallback; other roles remain unclassified.

### Checking what a record establishes

| Question | Follow the evidence | Check before using the result |
|---|---|---|
| Did the shop hold a bay for this job? | `facility_reservations` → `facility_reservation_confirmations` → `facility_asset_occupancy` | Check `facility_reservation_state`, the interval, `released_at` and any `facility_reservation_cancellations`. A retry can return a past confirmation. Count the worker’s time separately. |
| What did the provider start under? | `work_order_start_terms` → `start_work` → `work_order_work_starts` → `read_work_order_job_path` → `work_order_job_path_read` | Check the assignment, basis and hash. An offer-based start can coexist with a pending quote. Confirm the current quote separately before relying on its acceptance. |
| Who signed off on the result? | `work_order_completion_attestations` → `work_order_completion_acceptances` | Match the provider statement to the customer's acceptance by ID and hash. Attached images and a completed status cannot substitute for either signature. Payment is separate. |
| What does the contractor stand behind? | `contractor_work_contributions` → `provider_record_snapshot` → `confirm_provider_record` → `my_suggested_provider_links` | Changing reported hours invalidates the old match. Changing only the image leaves it intact. An image and a vehicle label do not identify a receipt line. |
| Can this photo support the technician’s time? | `technicians` → `technician_work_evidence` → `technician_worth_proof` | Check the writer, caller and current vehicle. Minutes use the observation date. Vehicle days use the image capture date. Provider setup confirms selected profile fields separately. |
| Can I book this tool? | `equipment_usage_evidence` → `equipment` → `facility_read` | A sighting can carry estimated minutes without a known operator. Look for an active declaration and remaining capacity before requesting a reservation. |
| Is the receipt usable and counted once? | `receipt_source_custody_rules` and `receipt_vendor_specialties` inform separate checks. `receipt_relation_rules` → `receipt_relations` → `vehicle_spend_lines_due` | Access to the paper, vehicle matching and duplicate exclusion are independent. Verify that the preferred copy also qualifies on this vehicle. |
| What did the customer pay? | `work_order_invoices` + `work_order_payment_witnesses` → `work_order_invoice_reconciliation` → `work_order_invoices_read` | Use the current invoice and currency. Separate payer reports from payee and processor receipts. Check overlapping evidence before counting transfers. |
| Who supplied the image? | `organization_images` → `contractor_work_contributions.source_image_id` | Check for both records. A filename can trigger work-order handling. An uploader and a technician can be different people. |
| Why are the lines missing? | `receipt_line_sources` → `receipt_itemise_retained` → `receipt_itemisation_outcomes` | A duplicate can be held while a sibling carries the items. A changed rule alone leaves the saved reading unchanged. Check `receipt_document_kind_rules` separately. A quote can have lines yet supply no work. |
| Which paper supports a work day? | `receipt_vehicle_links` + `receipt_items` → `receipt_work_lines` → proposed correlations in `garage_derivation_evidence` → `get_vehicle_receipt_work_context` | Check the active link and document kind. A quote can have a vehicle link and still contribute no work. The day reader filters images and limits amounts by viewer. |
| Whose work appears on this day? | `library_inventory` → `library_place_cells` → `library_career_map`. Vehicle sessions separately use `work_session_capture_sources`. | A private place name cannot establish employment. A received photo can depict work someone else performed. |
| Which car does a phone album stand for? | `image_sets` list → `library_inventory` → `vehicle_images` filings → `evidence_links` → `v_photo_album_cars` | Only `verdict = 'settled'` on the leading row answers it. `read_at` is when the phone last sent the album. `album_sync_map.vehicle_id` can name a deleted car. |
| How much did the parts cost? | Receipt extraction → `work_session_parts.total_cost` → `finalize_work_session` | A missing line total can fall back to a single unit price even for multiple units. Verify the receipt. |
| Who has evidence of a skill? | `capability_evidence_map` → `actor_capability_basis` → `actor_capabilities` → provider profile | Check attribution and conflicts. A pending technician affiliation in `organization_contributors` grants no active membership. |
| Did the worker act? | `agent_registry` → `agent_tasks` → claimed result → check the affected record | The SQL claimant checks known prerequisites. The direct launcher can skip them. A read message or a claim alone cannot prove completion. |
| What did the assistant contribute? | `vehicle_observations` → `agent_usage_tick` → `agent_vehicle_facts` → `my_agent_outputs` | Look for a dated `agent_vehicle_fact_folds` record before interpreting zero. The signed-in reader can show a subset. |
| Does the production number apply here? | `vehicle_production_data` → `private.card_production_scope_reviews` → `vehicle_card_production_evidence` → `card_production_rarity_scale` | A reference can appear without a mark. The valuation function reads the underlying table separately. |

[Source locations and counterexamples](../../../../scripts/discovery/purpose-traces.json) accompany the PostgreSQL table and column descriptions. [Check the catalog](../../../../supabase/sql/test_evidence_field_descriptions.sql) after changing these tables.

The existing daily `application-descriptions` check in `v_done_checks` counts missing PostgreSQL descriptions across public, private, civic, island, lofficiel and ui_registry. Each table and each live column counts once. Partition children are excluded and retained backups are included. A smaller gap can also reflect dropped fields. Verify the changed descriptions against the cited source.

### Checking a market comparison or a wiring plan

| Question | Follow the evidence | Check before using the result |
|---|---|---|
| Did someone pay this amount? | `listing_snapshots` → match the listing and vehicle → `vehicle_events` and `auction_events` → comparable sale reader | A listing ask, a high bid without a sale and seller proceeds represent different amounts. A later listing can belong to the same car. |
| Has the market moved? | Qualifying sales → `record_family_price_index` → `family_price_index_read` | Check the mix of cars, fitted range, period and age of the series before comparing with the raw median. |
| Does the proposed wiring exist on this vehicle? | `factory_harness_circuits` and `device_pin_maps` → compare with design endpoints, wire ends and routing → check `harness_evidence` and `harness_build_events` | A catalog part, designed route or recorded build step cannot establish installed condition. Unknown stock can appear unavailable in the browser. |

---

## Table of Contents

### [1. Data Flow](./data-flow.md)
The complete path from URL entry to structured database record. Every step, every function, every table touched. Covers the current production flow, the domain-specific extractor routes, the generic AI fallback, the archive-first fetching strategy, and the quality gate pipeline. Includes ASCII flow diagrams for all major paths.

### [2. Entity Relationships](./entity-relationships.md)
Every entity type in the system and how they relate. vehicles, vehicle_images, vehicle_observations, observation_sources, import_queue, auction_comments, vehicle_events, auction_events, field_evidence, extraction_metadata, pipeline_registry, listing_page_snapshots, bat_quarantine. Full ER diagrams with foreign keys, cardinality, and column inventories.

### [3. Pipeline Architecture](./pipeline-architecture.md)
The extraction pipeline in detail: the three-tier AI agent hierarchy (Haiku/Sonnet/Opus), the routing logic that selects extractors per domain, the quality gate that validates data before writes, the Tetris provenance write layer, escalation paths, retry logic, and cost controls. How a URL becomes structured data through which models at which costs.

### [4. Observation System](./observation-system.md)
The observation architecture: how ingest-observation works, the trust scoring mechanism, content hashing for deduplication, vehicle resolution logic (VIN match, URL match, fuzzy match), the relationship between observation_sources and vehicle_observations, and the path toward a fully source-agnostic data model.

### Source-qualified sale episodes (staged 2026-10-04)

The existing `valuation_by_ymm` extension follows current public cohort members → native `vehicle_events` / compatibility `bat_listings` episode URLs → exact indexed protected `listing_page_snapshots` aliases → independently verified source tuples. Native price/outcome/row clocks are locators and context; they do not supply an earlier sale's amount, units or availability. Already-admitted canonical archived observations retain their separate snapshot/observation ingestion and typed ancestry checks. Agreeing captures deduplicate by source episode; different episodes of a persistent vehicle survive. Member, native-presentation and capture sentinels refuse sampled distributions. The additive receipt declares current membership, capture/DB-ingestion/parse knowledge clocks, unavailable historical native availability and exact subject-episode exclusion; unknown subject identity withholds comparison while retaining evidence. No source admission or permissions change. Deployment and runtime stages are recorded separately from the executable contract: `scripts/discovery/valuation-source-sale-receipt-test.sql`.

---

## Truck market membership (2026-10-18 implementation)

`mv_family_market` name scope + `mv_treemap_outcomes` priced records → current public
`vehicles` gate + eligible selected drivetrain testimony/rooted record → bounded existing
`treemap_family_models` overload → complete membership read → intersecting filters → one
partition → map/phone choices. The same selected IDs feed chart eligibility and photos.
No new testimony store or canonical identity rewrite is introduced; missing/conflicting
configuration remains unresolved. The function migration ships only through existing CI.

## How to Read These Documents

### Work-order resource evidence (2026-10-19)

Retained private work record → explicitly attributed interpretation through
`ingest-observation` → `project_work_order_resource_observation` validates the
same-vehicle operation, original excerpt and clock → immutable requirement → candidate
resource arrangements → scoped reported attestations. `read_work_order_resources`
excludes chains whose original basis was superseded or reattributed. Unstated quantities
remain null; booking readiness, provider authority and compensation remain unassessed.
For skill/inspection, an existing canonical actor can be a candidate independently of
the contracting user/shop. Retained operation attribution → exact full-row snapshot →
derived actor candidate; a changed operation withholds that candidate and its descendants.
Other arrangements survive independently. Actor identity is not an authenticated account,
skill certification, accepted assignment or permission grant.
Payload and limitations: [Work Order Intelligence](../work-order-intelligence.md).

Work order → vehicle → current canonical deep-image observation → approved same-vehicle
private image → each tool/component occurrence (source observation + JSON pointer).
The service-only `read_work_order_image_objects` exposes these repeated sightings and
joins existing image/equipment evidence to its asset endpoint. Legacy usage and purchase
claims stay qualified; computed depreciation value is separate from market value,
allocated job cost and labor value. No new observation, physical identity or usage is minted.

Retained request excerpt / operation `component_events` row / installed or quoted
`work_order_parts` row → derived specification through `ingest-observation` →
projector checks verbatim labels and exact row snapshot → immutable material/process
claim (requested, supplied, proposed, reported_performed) → `read_work_order_resources`
compares requested pairs with current claims by role and dotted key. Part claims stay
work-order scoped; a changed basis row withholds its claim. Conflict ≠ adjudication.

These schematics describe the system as it exists in code, not as an aspirational design. Where the current implementation diverges from the encyclopedia specification, both states are documented and the gap is called out.

ASCII diagrams use the following conventions:

```
[Entity]          -- A database table or named concept
(Function)        -- An edge function or RPC
{Decision}        -- A branching decision point
-->               -- Data flow direction
==>               -- Async/fire-and-forget flow
~~~>              -- Degraded/fallback path
|                 -- Vertical flow continuation
*                 -- Cardinality marker (many)
1                 -- Cardinality marker (one)
```

All file paths are relative to `~/nuke/` unless otherwise noted.

## Source Files

The code described in these schematics lives in:

| Area | Path |
|------|------|
| Edge functions | `supabase/functions/` |
| Shared utilities | `supabase/functions/_shared/` |
| Migrations | `supabase/migrations/` |
| Scripts | `scripts/` |
| Frontend | `src/` |

## Last Updated

2026-03-20. Based on codebase state as of this date.
