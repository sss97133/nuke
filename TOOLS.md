# Nuke Tool Registry

**Read this before building anything.** Every common operation has an existing tool.
Building a duplicate wastes compute, creates data forks, and breaks pipeline tracking.

---

## Prepared Work ingest (inactive)

`gmail-books-poller` stages private money/books signals and pending job links; it never records payments or completion. Offline entry: `scripts/work-money-dry-run.ts`. Setup, reader contracts and explicit release holds: `docs/work-money-ingest.md`. This is a prepared sibling, not an additional active function; do not retire or enable the listing poller or SMS stub as part of this change.

## How to Use This Document

1. Find your intent in the table below → use the listed function
2. If your intent isn't here → check `supabase/functions/` before writing new code
3. If you're writing to a DB field → query `pipeline_registry` to see who owns it:
   ```sql
   SELECT * FROM pipeline_registry WHERE table_name = 'vehicles' AND column_name = 'nuke_estimate';
   ```

A function marked **not deployed** answers 404 in production and has no folder in `supabase/functions/` (23 functions,
checked 2026-11-13 against the live deploy list). Its rows stay so nobody rebuilds one without knowing it existed; where
a removal date is given, the source is in git history. A function marked "deployed; source not in this repository"
answers in production but cannot be rebuilt from this repository (5 functions). `docs/ledger/facts.json` holds the
current deploy list and is refreshed with `npm run ledger:facts`.

---

## Vehicle Data Extraction

| Intent | Use This | Notes |
|--------|----------|-------|
| Extract any listing URL (unknown source) | `extract-vehicle-data-ai` | Handles generic AI extraction |
| Extract Bring a Trailer listing | `extract-bat-core` | Call directly, then trigger `extract-auction-comments` yourself — not auto-chained. Service-only `mode: live_stream` continuously multiplexes every closing BaT lot through `ingest-observation` `bat_live_events_v1`; `dry_run: true` previews targets. Private `ingest_bat_live_events` admits/folds native frames atomically. Current coverage: `get_live_auction_health().closing_stream` and `v_job_health` `bat-live-pull` assay. `daily_closes` reconciles known BaT URLs for today in Pacific time: expected lots, confirmed results, gaps, native terminal receipts and late admission. Missing overdue results or failed terminal capture fail the existing job assay even after streams settle. The date overload requires caller table privileges. Source-wide inventory and historical continuous capture remain unverified. See `docs/ledger/BAT_CLOSING_STREAM_2026-10-04.md` for rollout stages. (`complete-bat-import` was deleted/404s.) |
| Extract Cars & Bids listing | `extract-cars-and-bids-core` | Handles C&B structure |
| Extract Hagerty Marketplace listing | `extract-hagerty-listing` | |
| Extract PCarMarket listing | `import-pcarmarket-listing` | |
| Extract Craigslist listing | `extract-craigslist` | |
| Extract eBay Motors listing | `extract-ebay-motors` | Firecrawl single URL, or Browse API (action sweep/revisit/aspects/status/preview); actions discover/deep read eBay public pages through Firecrawl; cron jobs ebay-motors-endcheck (daily end states), ebay-motors-discover-t1, -t2, ebay-motors-sweep, ebay-motors-revisit (all INACTIVE until the gate passes) |
| eBay Motors open auctions on the live board | `extract-ebay-motors` action `auctions` (crons `ebay-motors-auctions` every 15 min, one page; `ebay-motors-auctions-pass` every 6 h, the whole open list) | Browse search `buyingOptions:{AUCTION}`, ending soonest: held lots' live state (sale_status auction_live, high_bid only when bidCount > 0, auction_end_date, origin_metadata.currency) through `upsert_live_auction_vehicles`; unheld lots land through `landItem`, vintage first; after a complete pass, held lots absent and past their end become `ended` (`end_live_auctions_absent` + the listing episode), never an outcome. At most 400 Browse calls a day (rate_limits `ebay-auctions:browse:<Pacific date>`), none under 200 left |
| Every open eBay Motors car listing as a record, from search pages | `extract-ebay-motors` action `bulk` (browseBulk.ts; cron `ebay-motors-bulk` every 10 min, at most 8 calls and 60 landings a run) | Walks category 6001 by Model Year aspect filter (a vintage year's Private Seller listings first; eBay ignores a 'Not Specified' filter value, so no chunk uses one), newest first, 200 a call, resuming from system_state `ebay_browse_bulk`; year from the filter, make/model from the listing's eBay category (title claims where it says Other), each with its basis; held and unchanged listings are skipped, a moved price or bid is updated, a new listing lands through `landItem` (a blip when identity is incomplete). Each page that writes is stored once (gzip, listing_page_snapshots `ebay_browse_search_page`, seller objects left out). At most `daily_cap` Browse calls a Pacific day (rate_limits `ebay-bulk:browse:<date>`), never under `floor` left, nothing while `firecrawl_io_gate` is closed. The sweep's `from_held` ranks these for a full getItem read: vintage, auctions ending soonest, private, anchor areas |
| Find exact-fit eBay parts for a job's vehicle | `extract-ebay-motors` action `parts` | POST `{action:'parts', vehicle_id, parts:[{query, part_number?, work_order_part_id?}], delivery_postal_code?}` (signed-in or service). Fitment from eBay Taxonomy value lists; Browse search with compatibility_filter; ranked by fit, names-the-part, usable condition, delivered price, condition, seller feedback (never commission). Writes nothing; at most 300 Browse calls a day (rate_limits `ebay-parts:browse:<Pacific date>`) and none while eBay reports 400 or fewer left. Approval is the Sign `approve_job_part_listing` (part_alternatives approval rows); hand-off page `/jobs/:id/parts` |
| Receive eBay account-deletion notices | `ebay-account-deletion` | Public endpoint eBay requires for production keys; records each notice through `record_ebay_deletion` as sha256 of the handle only (`ebay_deletion_requests`) |
| Honour eBay account deletions | `extract-ebay-motors` action `honour_deletions` (cron `ebay-deletion-honour`, every 6 h) | Scans every place that holds eBay member handles by hash (`ebay_deletion_scan`), redacts a deleted member in place through `redact_ebay_deleted_member` (episodes, observations, inline getItem JSON, vehicles, identities, parts catalog) and rewrites their stored pages in Storage, then `finish_ebay_deletions` sets honoured / no_data with a counts-only receipt. Landers (`landItem`, `landArchived`) check `ebay_deleted_member_hashes` and redact before storing. Action `member_handles` reads stored pages once for the handle hashes they name |
| Extract GR Auto Gallery / Streetside listings | `ingest` → native Car microdata → `ingest-observation` + existing listing projection | Uses registered dealer source, retained HTTP200 capture/hash/stock identity and original source clocks. Asking currency/availability must be explicit; no model or paid-render fallback. Poller resolves actual relative stock anchors with its existing configured regex. |
| Extract GMTV Garage listings, sold and current | `ingest` → `_shared/motorsParser.ts` (`dealer_motors_v1`, WordPress Motors spec table) → the same native dealer capture and landing | Feed is the site's listings sitemap; a sold page is re-read only when its lastmod moves. Sold comes from the page's badge, for sale only from the dealer's current inventory; a page with neither is refused. No sale date or price is stated, so none is written. |
| Capture Gateway public dealer inventory | `scripts/gateway-browser-capture.ts` → retained snapshots → `ingest` → `ingest-observation` | Native browser/JSON-LD; default private staging, `--land` requires deployed adapter and private locked cadence state. Maximum20 details within live source limits; no paid fetch or model fallback. See `scripts/gateway-browser-capture.md`. |
| Extract Facebook Marketplace listing | `extract-facebook-marketplace` | `direct` accepts agent-extracted fields; `browser_capture` retains a bounded permitted browser pass in existing sweep/sighting ledgers with checked landing receipts. Stage/retry using `scripts/fb-import-urls.ts --capture <file>`; `--land` submits to this writer. Source access is separate from landing; no cookies/private endpoints or paid fetch fallback. Local `scripts/fb-browser-capture/extension` is a reviewed-install MV3 rendered-card producer for this same owner; `bridge.mjs` stages immutable packets and calls the existing CLI, with no browser credentials or new testimony store. Initial install disabled; per-cycle200-card/four-scroll budget, 15-minute cadence,96 cycles/day, split into at most50-card packets. See `scripts/fb-browser-capture/README.md` for installation and evidence limits. |
| Measure raw-vs-model landing depth | `measure-landing-depth` | Nightly per source (pg_cron): samples recently landed lots, reads each retained capture with the independent probes in `_shared/landingDepthProbes.ts`, resolves the vehicle, and writes raw-present / model-present / profile-present counts per field to `landing_depth_measurements` (views `v_landing_depth_latest`, `v_landing_depth_drops`). Reads captures and the model; writes only its own table. `{source, sample, dry_run}`. |
| Replay retained listing properties without inference | `scripts/data/replay-retained-properties.mjs` → existing `extract-bat-core` `description_source` / `batch-extract-snapshots` `retained_properties` → `ingest-observation` | Private UUID manifest and resumable receipt; preview by default, `--apply` admits protected same-vehicle BaT descriptions or Mecum/Barrett-Jackson native field claims and enqueues supported deterministic properties. Submits up to50 existing source parents per record through canonical eligibility before archive replay, including BaT, Mecum native/index and other supported retained source methods; archive failure does not discard that queued work. Receipts flag the50-parent scan bound. Use a fresh v3 state to revisit earlier skipped records. A private per-record journal recovers interrupted work and compacts once per invocation; run one writer per state. Stale protected parser matches stay blocked until their source custody is revalidated. At most500 records per invocation; existing queue/drain owns admission/completion. Older unstamped Mecum/Barrett-Jackson captures require an exact current record URL plus literal native year/make/model; explicit match failures and conflicting vehicle IDs stay blocked. Mecum reads its named GraphQL identity fields instead of including body words from the title. Barrett-Jackson publisher style is retained as publisher_style_label, with its source field, instead of being labeled trim. Explicitly matched protected captures can supply absent legacy identity fields; known disagreements remain blocked. Unvisited records run before retries. No publisher fetch, model call, schedule or capacity change. Other source adapters, absent captures, changed custody and newer native evidence remain explicit backlog. Admission is not public-reader readiness. |
| Re-read stored classiccars.com pages for missing specs | `scripts/data/reread-classiccars-pages.mjs` (`seed`, then `drain`) → `snapshot_extraction_queue` → `batch-extract-snapshots` (platform `classiccars`, `no_ai`) → `ingest-observation` | One-off for the cars imported in 2026-03 without gearbox, odometer or colors; new listings already land with them. Dry run by default, `--apply` writes. No publisher fetch, no model call, no schedule. |
| Import Facebook Saved vehicles | MCP `import_facebook_saved` tool or `scripts/fb-saved-extractor.js` | Two-step: extract (returns browser JS) → submit (POSTs to ingest). Runs client-side in user's browser on facebook.com/saved. |
| Store a Facebook listing's photos by URL | `fb-photo-upload` (service key only), called by `scripts/photos/upload-listing-photos.mjs` | POST `{vehicle_id, image_urls}`. Fetches each URL and stores it under `<vehicle_id>/fb-marketplace/` in `vehicle-photos`; writes no row. A page cannot call it: save the URLs to a file and run the script under `dotenvx run` (`--shifted` reads URLs the collecting page moved up one code point). |
| Store Facebook Saved photos and add their image rows | `upload-fb-image` (service key only) | POST `{vehicle_id, encoded_urls \| images}`. Stores each photo, inserts its `vehicle_images` row (`source = fb-saved-chrome`) and sets the vehicle's first photo when it has none. A failed row or update is reported in the answer, not swallowed. |
| Extract Bonhams auction | `extract-bonhams` | |
| Fold eBay relistings into the vehicle that holds their VIN | `scripts/data/fold-ebay-relists.mjs read`, then `fold` | Works the `import_queue` rows `extract-ebay-motors` holds as `duplicate_key` / `relink`. `ebay_relist_verdict` admits a pair only on VIN, year, make, model and shared photos; Claude on the subscription CLI judges it; `record_ebay_relist_reading` files one new `merge_proposals` row; `fold_ebay_relists` merges approved rows through `merge_into_primary` (undo with `unmerge_vehicle`). Without `--apply` nothing is filed or merged. Scheduled for the default set only: launchd `ag.nuke.ebay-relist-read` on the Mac reads every 15 min (`scripts/data/ebay-relist-read-tick.sh`), pg_cron `fold-ebay-relists` merges every 5 min, `ebay-relist-read-watch` fails when a relisting waits a day unread. No metered model. |
| Fold a car's second page when its listing states a VIN another vehicle holds | `scripts/data/fold-ebay-relists.mjs read --held-vin`, then `fold --held-vin` | Works the pairs with `merge_proposals.detection_source = field_evidence_pending_vin`, any venue: 5,480 filed by one run on 2026-12-08, and since `20261223140000` one filed by trigger whenever `field_evidence` lands a 17-character VIN that another live vehicle holds (`file_held_vin_pairs(uuid[])` files it for evidence already stored). Since `20261223170000` a maker's serial of 11 to 16 characters files one too, as `field_evidence_pending_serial` at tier 2, when both cars are before 1981 with the same year and make. A writer that meets a held VIN passes it as `evidenceOnly`. `held_vin_verdict` admits a pair on VIN, year, make, model, visibility and no owner; Claude on the subscription CLI judges it; `record_held_vin_reading` files one new `merge_proposals` row, holder first; `fold_held_vin_pairs` merges approved rows through `merge_into_primary` (undo with `unmerge_vehicle`). |
| Ingest McCormick auction lots | `ingest` with a `classic-carauction.com/auction-cars?auctionid=` or historical `auction-results?auctionnbr=&auctionid=` URL | Deterministic `mccormick_html_v1`; separately retained archive result and matching public detail pages, attributed listing observations, VINs, separate specifications/condition ratings and photos. Explicitly unavailable current detail routes can retain the exact catalog row and matching featured excerpt/gallery through `mccormick_catalog_v1`; `catalog_only` is partial lot evidence, and shared catalog URLs never become vehicle identity keys. Unread archive fallbacks and failed/disagreeing captures stay explicit gaps. Decorative current-auction headers do not establish lot membership or availability. Sold/high-bid figures stay literal claims with unknown currency/fee basis; no inferred present availability, ownership or identity match. `scripts/data/mccormick-ingest.ts` follows advertised catalogs for bounded/resumable capture and ingestion; error receipts retain HTTP status/body excerpts. Existing results staging is retained; showroom inventory excluded. No paid calls or new schedule. Interior color, a pre-1981 chassis number no other live profile holds, and a mileage the seller's text repeats in miles land as one `specification` observation dated to the sale (`_shared/mccormickStated.ts`); stored lots: `scripts/data/backfill-mccormick-stated.ts`. |
| Ingest Vicari auction lots | `ingest` with a Vicari `auction-house?ahid=` URL | Deterministic `vicari_html_v1`; retained source pages, attributed listing observations and full-size photo URLs. High bids and archived listings are not sale results. `scripts/data/vicari-ingest.ts` discovers advertised catalog pagination and runs a bounded/resumable one-off import; no new schedule or paid analysis. |
| Extract RM Sotheby's | `extract-rmsothebys` | |
| Extract Mecum | `extract-mecum` | Service-only `action: source_result_preview` with one explicit `snapshot_id` reads/hash-verifies that retained capture and returns private unqualified result/run-day claims and gaps. No source fetching, intake, metadata/profile/queue writes or inference; `dry_run: false` and extraction options refuse. Scheduled run day is not sale/settlement time. Parent custody, currency and fee basis remain unestablished. |
| Extract Gooding & Co | `extract-gooding` | |
| Extract Barrett-Jackson | `extract-barrett-jackson` | |
| Extract Collecting Cars | `extract-collecting-cars-core` (**not deployed**; no source in the repository) | |
| Extract Broad Arrow | `extract-broad-arrow` | |
| Extract ClassicCars.com listing | `import-classiccars-listing` | |
| Extract Hagerty bidding platform | `extract-hagerty-listing` | |
| Route a URL to the right extractor | `extract-vehicle-data-ai` | Use AI extractor directly; `smart-extraction-router` was deleted |
| Queue a URL for background extraction | `continuous-queue-processor` → `import_queue` | Insert to `import_queue`, worker picks it up |

---

## VIN Operations

| Intent | Use This | Notes |
|--------|----------|-------|
| Decode a VIN and update vehicle record | `decode-vin-and-update` | Calls NHTSA VPIC API, writes make/model/year/etc. |
| Decode VIN only (no DB write) | `api-v1-vin-lookup` | Returns decoded data |
| Batch decode VINs | `batch-vin-decode` | Processes multiple vehicles |
| Extract VIN from an image | `extract-vin-from-vehicle` | AI-powered OCR from photo |
| Find VIN conflicts | `vin-data-conflicts` table | Query directly |

---

## Vehicle Enrichment

| Intent | Use This | Notes |
|--------|----------|-------|
| Enrich a vehicle profile with AI | `enrich-vehicle-profile-ai` | General AI enrichment |
| Enrich factory specs (OEM data) | `enrich-factory-specs` | Writes OEM spec fields |
| Enrich MSRP | `enrich-msrp` | Writes `vehicles.msrp` |
| Batch enrich pending vehicles | `enrich-bulk` | Calls `enrich-vehicle-profile-ai` in bulk |
| Propagate YMM to related records | `batch-ymm-propagate` | Fixes missing year/make/model |
| Fix vehicle profile issues | `auto-fix-vehicle-profile` | Automated repair |

---

## Scoring & Valuation

| Intent | Use This | Writes To |
|--------|----------|-----------|
| Compute Nuke estimate (AI valuation) | `compute-vehicle-valuation` | `vehicles.nuke_estimate`, `vehicles.nuke_estimate_confidence` |
| Calculate performance/social scores | `calculate-vehicle-scores` | `vehicles.perf_*_score`, `vehicles.social_positioning_score`, `vehicles.investment_quality_score` |
| Assess market signals (deal/heat score) | `analyze-market-signals` (**not deployed**; source removed 2026-03-09) | `vehicles.signal_score`, `vehicles.signal_reasons`, `vehicles.last_signal_assessed_at` |
| Calculate profile completeness | `calculate-profile-completeness` | `vehicles.completion_percentage`, `vehicles.data_quality_score` |
| Calculate quality scores | `calculate-vehicle-scores` or `calculate-profile-completeness` | `vehicles.quality_grade` |
| Get comps for a vehicle | `api-v1-comps` | Read-only — returns comparables |
| Get market trends | `api-v1-market-trends` | Read-only |
| Compute taste affinity for FB listings | `compute_taste_score()` (SQL trigger) | `marketplace_listings.taste_score`, `.enrichment_priority` |
| View taste model metrics | `SELECT * FROM taste_model_metrics` | Read-only — hit rate, match rate, misses |
| View taste Smart Folders | `SELECT * FROM taste_smart_folders` | Read-only — intent-matched inventory |
| View geographic taste coverage | `SELECT * FROM taste_geographic_coverage` | Read-only — metro-level gaps |
| Backfill bat_seller → organization links | `npm run backfill:bat-seller-to-org` (script) | `organization_vehicles`, `vehicle_events.source_organization_id`, `external_identities` |
| Backfill ownership classification | `npm run backfill:ownership-classification` (script) | `organization_vehicles.relationship_type` (owner/consigner/supplier_build) |
| Backfill analysis signals | `npm run ops:signals` (script) | `analysis_signals` — calls `analysis-engine-coordinator` per vehicle |
| Compute Auction Readiness Score | `compute_auction_readiness()` (SQL) | `auction_readiness.*` |
| Persist ARS + tier transitions | `persist_auction_readiness()` (SQL) | `auction_readiness`, `ars_tier_transitions` |
| Generate listing package | `generate-listing-package` | Read-only — returns submission bundle |
| MCP: Get ARS | `mcp-connector` → `get_auction_readiness` | Calls `persist_auction_readiness()` |
| MCP: Get coaching plan | `mcp-connector` → `get_coaching_plan` | Read-only from `auction_readiness` |
| MCP: Prepare listing | `mcp-connector` → `prepare_listing` | Read-only preview |
| MCP: Auction briefing | `mcp-connector` → `get_auction_briefing` | One-call composite: identity, auction data, valuation, seller profile, comps, market history, sentiment, condition. Accepts vehicle_id or listing_url. |
| MCP: Record what the signed-in person said about an organisation | `mcp-connector` → `record_owner_statement` | Stores the message whole, private, unsigned and uninterpreted through SQL writer `record_owner_statement` (or `record_owner_statement_link` for the agent's organisation link). Speaker = this request's OAuth login token, resolved in the database; no identity argument; API keys and the service key refused. Corrections and withdrawals supersede. |
| MCP: Read the signed-in person's stored statements | `mcp-connector` → `read_owner_statements` | Database read through `get_my_owner_statements` with `total_count`; optional organisation and said-date filters. Requires the OAuth login (401 challenge without it). Unsigned claims, not verified facts. |
| MCP: Let an agent look at its own person's photos | `mcp-connector` → `view_my_photos` | Read-only. 1–20 photo ids in, image blocks back: the 1080 px JPEG the phone stores beside an original when there is one, else the stored JPEG, PNG or WebP. Account = this request's credential, never an argument; sensitive and superseded photos, HEIC-only photos and files over 1 MB are left out with a reason; never a billed render. Answers only an active admin for now: it measures whether images reach the model before a photo queue is built on it. |
| MCP: Nuke Asset Advisor (read-only) | `mcp-connector` surface `/mcp/advisor` (also `?surface=advisor` / `x-nuke-surface: advisor`) | Five tools: `find_asset`, `get_asset` (history+coverage folded in), `get_comps`, `value_asset`, `evaluate_listing` (hero). Evidence envelope with citations. Confidence capped at 0.6 pending sale backtest. No write/admin/SQL/legacy catalog. Doc: `supabase/functions/mcp-connector/ADVISOR.md`. |
| HTTP: Auction briefing | `get-auction-briefing` (service key only) | Standalone edge function — same composite briefing as MCP tool but callable via HTTP POST. Body: `{vehicle_id}` or `{listing_url}`. Returns identity, auction metrics, seller analytics, comps, sentiment, condition. |
| Seller analytics (SQL) | `get_seller_analytics(p_seller_username)` | Returns seller profile from bat_listings: sell-through rate, pricing stats, engagement metrics, reserve behavior, recent sales, primary makes. ~60ms even for 1400-listing sellers. **Case-sensitive exact match on `seller_username`** — misses casing variants (see `get_seller_stats` note). |
| Seller hammer revenue (SQL) | `get_seller_stats(p_handle, p_since, p_until)` | Dealer-level total hammer revenue for a BaT seller handle. Matches **case-insensitively** on `seller_username` (the `seller_external_identity_id` FK is populated on only 4 of 157,088 `bat_listings` rows platform-wide — don't join on it alone). Dedupes bat_listings by normalized `bat_listing_url` (strips trailing slash / comment fragment) before summing — re-scraped duplicate rows are a platform-wide pattern (23,304 excess rows / 14.8% of the table as of 2026-07-05), not a one-off. Excludes self-purchases (buyer_username = seller_username). Added by the 2026-07-05 VLVA revenue reconciliation (migration `20260705000000_bat_seller_revenue_dedup.sql`). |
| HTTP: Seller hammer revenue | `api-v1-seller-stats` | Thin wrapper over `get_seller_stats()`. Body/query: `{handle, since?, until?}`. |
| MCP: Seller hammer revenue | `nuke-mcp-server` → `seller_stats` | Same, via the published MCP server (`mcp-server/src/index.ts`). |

---

## Image Processing

| Intent | Use This | Notes |
|--------|----------|-------|
| Process pending vehicle images (AI analysis) | `photo-pipeline-orchestrator` | Sets `ai_processing_status` |
| Batch process all pending images | `process-all-images-cron` | Cron-driven, calls pipeline orchestrator |
| Classify image angle/perspective | `yono-classify` | YONO local model, writes `vehicle_images.angle` |
| Batch YONO classification | `yono-batch-process` (**not deployed**; source removed 2026-03-13) | Bulk angle detection |
| Auto-sort photos into categories | `auto-sort-photos` | Uses `vehicle_images.organization_status` |
| Sync photos from iPhoto library | `scripts/iphoto-intake.mjs` | See MEMORY.md for usage |
| Sync photos from camera roll | `scripts/photo-sync.mjs` | Scans macOS Photos by date, filters vehicle photos via Apple ML labels, uploads and routes through image-intake |
| Upload image and trigger analysis | `image-intake` | Handles upload + queues processing |
| Backfill image angles | `backfill-image-angles` (**not deployed**; source removed 2026-04-06) | Retroactively adds angle data |
| Identify vehicle from image | `identify-vehicle-from-image` | AI-powered vehicle recognition |
| Get attribute checklist for a subject (laser-tag harness) | `mcp-connector` tool `get_attribute_checklist` | Returns L1–L5 attribute schedule a caller agent can answer for image / vehicle / person / cluster. Source = `_shared/cockpit/attribute-registry.ts`. Pairs with `submit_attribute_value` for caller-side BYOK extraction. |
| Submit caller-extracted attribute value (laser-tag write) | `mcp-connector` tool `submit_attribute_value` | Caller agent submits a single answer from the checklist. Auto-registers caller's model in `model_registry` (caller_kind='walkin', base_trust=0.30) on first call. Auto-registers prompt in `prompt_template_registry`. Validates value against expected_shape + enum_values. Writes signed envelope to `projection_event`. Result_kind enforced per registry. |
| Query atoms accumulated for a subject (laser-tag read) | `mcp-connector` tool `query_subject_atoms` | Read-side of the laser-tag loop. Returns ALL projection_event atoms for a subject (no top-K), grouped by attribute, each with caller_kind / base_trust / confidence. Composers (work_log, invoice, profile) call this to incorporate caller-extracted atoms before rendering. Multiple submissions per attribute = dialectic; consumer synthesizes. |
| Find subjects needing atoms (laser-tag discovery) | `mcp-connector` tool `find_subjects_needing_atoms` | Discovery for walk-in callers. Returns subjects (image / vehicle) with fewer than min_atoms in projection_event, recent-first. Activates the harness at scale: any third-party LLM can hit this, get a worklist, run the checklist, submit answers. Without this, callers don't know where to start; with it, the entire BYOK compute base can attack thin substrate spots in priority order. |
| Submit batch of attribute values (laser-tag write batch) | `mcp-connector` tool `submit_attribute_values` | Plural version of submit_attribute_value. One call submits N atoms for the same subject + caller. Cuts 17 round-trips to 1 when iterating a full checklist. Same auto-registration semantics. |
| Synthesize consensus value for an attribute (L4 dialectic) | `mcp-connector` tool `synthesize_attribute` | Computes ONE consensus value per (subject, attribute) from all non-retracted atoms, weighted by base_trust × confidence. Returns winner + weighted_confidence + contradiction_score + contributing_atoms. Use when consumers want a single answer instead of the raw atom stream from query_subject_atoms. Implements L4 of project_signal-substrate-five-layer.md. |
| Project invoice from work-order substrate (audit-grade) | `mcp-connector` tool `project_invoice` | Wraps `resolve_work_order_status(query)` RPC and writes the composed invoice to `projection_event` with audit envelope. audience = client (redacted) / irs (provenance-annotated) / internal (full). Re-call to re-project when substrate changes. First implementation of `vehicle.invoice_artifact` — the tax-meld MVP per `project_tax_filing_as_first_meld_mvp.md`. |
| Project shop work-log for a date (journal-shaped) | `mcp-connector` tool `project_work_log` | Composes photos + work_order_{labor,parts,payments} for one shop day, audience-tiered (public/owner/counterparty). Returns `vehicle.work_log_artifact` with provenance. Same engine as project_invoice, time-bounded subject. Audit row to `projection_event`. Powers nuke.ag/journal/[date] once the route is wired. |
| Project money-flow artifact for a window (AR + expenses + monthly) | `mcp-connector` tool `project_money_flow` | Composes (1) accounts receivable from work_orders less completed work_order_payments, (2) expenses out grouped by receipts.scope_type/scope_id, (3) monthly income vs expense over the trailing 6 months. Returns `money_flow_artifact` with audit envelope. Powers nuke.ag/me/money. audience = owner (default) / counterparty (scoped). |
| Validate image is a vehicle | `validate-vehicle-image` | Screening step (GPT-4o, quota exhausted) |
| Check image matches assigned vehicle | `check-image-vehicle-match` | Claude Haiku vision — classifies as confirmed/mismatch/ambiguous/unrelated |
| Reprocess stale images | `trickle-backfill-images` | Slow drip backfill |
| Ingest a video frame (GoPro/dashcam/etc.) | `ingest-video-frame` (service key only) | Inserts vehicle_images row (source='gopro_frame'/etc) + image_observations row (role='subject', vehicle_id=null, confidence_basis carries source_clip/frame_offset/wall_clock/youtube_url/inherited_lat-lon). Idempotent on content_sha256. Per chapter 12 image_observations foundation. |
| Universal artifact intake (photo / video_frame / receipt / bank_tx / card_tx / work_order / document) | `ingest-artifact` (service key only) | Single front door — discriminated union by `kind`. Validates source, dedups by content_sha256 via `artifact_dispatch_log`, routes to type-appropriate handler (photo→orchestrator, video_frame→ingest-video-frame, receipt/work_order/document→ingest-observation, bank_tx/card_tx→Phase-2 stub). ALWAYS emits observations through `ingest-observation` — never writes vehicle_observations directly. Contract: `docs/library/technical/engineering-manual/16-artifact-dispatcher.md`. |
| Map receipt → entity scope (NUKE / Viva / personal / household / vehicle) | `classify-receipt-scope` (service key only) | Deterministic-first (attribution block → card lookup → merchant regex → line-item category → gpt-4o-mini fallback). Returns `{scope_type, scope_id, method, confidence, reasons[]}`. Used by Jenny-receipt ingest and the 2,034-row backfill. |

---

## Comments & Sentiment Analysis

| Intent | Use This | Notes |
|--------|----------|-------|
| Extract auction comments from BaT | `extract-auction-comments` | Scrapes BaT page, writes to `auction_comments` |
| Discover/analyze comment data with AI | `discover-comment-data` (**not deployed**; source removed 2026-03-09) | Writes to `comment_discoveries` |
| Fast batch comment analysis | `analyze-comments-fast` | Batch version of discovery |
| Batch comment discovery | `batch-comment-discovery` | Parallel comment analysis |
| Update live sentiment | `update-live-sentiment` | Writes to `auction_sentiment_timeline` |

---

## Document Processing

| Intent | Use This | Notes |
|--------|----------|-------|
| A contributor (builder, previous owner, shop, appraiser) answers questions and sends documents from a link | `contributor-intake` | Public, token-only (no account). GET open, POST /answer, POST /file (multipart, sha256, `vehicle-photos/contributors/<invite_id>/<sha256>/<file>`, EXIF). Writes only through `contributor_intake_open` / `_answer` / `_file`; device attestation with ip_sha256 (daily salt `CONTRIBUTOR_IP_SALT`); one 404 for unknown, expired and revoked tokens. Owner creates links with `create_contributor_invite` and reads `get_contributor_intake`; page `/contribute/:token` |
| OCR a vehicle document | `document-ocr-worker` | Reads from `document_ocr_queue` |
| Land a photographed receipt or document from the capture stream | `receipt-photo-ocr` | The pipeline's receipt_document route: OCR worker → private copy → `capture_document_pages` → `land_document_pages` when the frame has a vehicle |
| Queue a document for OCR | Insert to `document_ocr_queue` | Worker picks up automatically |
| OCR pipeline status (queue counts, throughput, entities made, cost, top errors) | `document-pipeline-status` (service key only) | POST `{mode: "brief" \| "detailed" \| "errors" \| "cost"}`. Reads `document_ocr_queue` with about fifteen exact counts per call. Nothing schedules it. |
| Extract title/registration data | `extract-title-data` | Writes to `vehicle_title_documents` |
| Parse reference documentation | `parse-reference-document` | Service manuals, specs |
| Detect sensitive content in document | `detect-sensitive-document` | PII screening |

---

## Workspace agents

For development-session routing, commands and handoffs use
[Agent workspace](docs/AGENT_WORKFLOW.md) and the `nuke-work` skill. Its explicit
profiles preserve the selected account and base permissions; they do not automatically
dispatch jobs or establish model access. Use tools for routine checks, Sol for scoped
engineering and Astra for ambiguous intent and hard decisions; Luna suits small jobs.

## Application extraction agents (historical Haiku/Sonnet/Opus inventory)

This inventory describes application endpoints, not the workspace's session router.
Verify the affected endpoint's current implementation, live activity and authorization
before invoking it. A listed operation is not permission to run a paid pipeline.

| Intent | Use This | Notes |
|--------|----------|-------|
| Run full extraction pipeline (Haiku+Sonnet) | `agent-tier-router` with `{"action":"run_pipeline","pipeline_config":{"haiku_batch_size":10,"max_cycles":1}}` | Dispatches Haiku workers, Sonnet reviews |
| Route a task to the right tier | `agent-tier-router` with `{"action":"route_task","task_type":"...","task_data":{}}` | Auto-classifies complexity |
| Get agent system status | `agent-tier-router` with `{"action":"status"}` | Queue counts, tier health, cost estimates |
| Get cost report | `agent-tier-router` with `{"action":"cost_report"}` | Cost breakdown by tier, savings vs Sonnet-only |
| Run Opus strategy query | `agent-tier-router` with `{"action":"strategy","strategy_query":"..."}` | Source prioritization, market intel |
| Extract listing with Haiku | `haiku-extraction-worker` with `{"action":"extract_listing","url":"...","html":"..."}` | Verify the current model and cost before calling |
| Parse title with Haiku | `haiku-extraction-worker` with `{"action":"parse_title","title":"..."}` | Fast YMM extraction |
| Batch parse titles | `haiku-extraction-worker` with `{"action":"parse_titles","titles":["..."]}` | Single API call for many titles |
| Process queue batch with Haiku | `haiku-extraction-worker` with `{"action":"batch_extract","batch_size":10}` | Pulls from import_queue |
| Supervisor review batch | `sonnet-supervisor` with `{"action":"review_batch","batch_size":10}` | Reviews Haiku escalations |
| Supervisor dispatch + review | `sonnet-supervisor` with `{"action":"dispatch_haiku"}` | Full loop: dispatch Haiku then review |
| Resolve edge case | `sonnet-supervisor` with `{"action":"resolve_edge_case","content":"..."}` | Complex vehicles (replicas, restomods) |
| Quality report | `sonnet-supervisor` with `{"action":"quality_report"}` | Extraction quality metrics |

### Historical extraction roles
- **Haiku**: Routine extraction, title parsing, field extraction, simple classification
- **Sonnet**: Quality review, edge cases, multi-field validation, escalation decisions
- **Opus**: Source prioritization, market intelligence, pipeline optimization strategy

Provider prices and subscription limits are not established by this dated inventory.

---

## Analysis Engine

| Intent | Use This | Notes |
|--------|----------|-------|
| Get analysis status | `analysis-engine-coordinator` with `{"action": "status"}` | Widget counts, signal counts, queue health |
| Evaluate all widgets for a vehicle | `analysis-engine-coordinator` with `{"action": "evaluate_vehicle", "vehicle_id": "..."}` | Runs all configured widgets, upserts signals |
| Run cron sweep (stale/new vehicles) | `analysis-engine-coordinator` with `{"action": "sweep", "batch_size": 20}` | Finds stale signals, queues recomputation |
| Process analysis queue | `analysis-engine-coordinator` with `{"action": "compute", "batch_size": 20}` | Claims and processes queue items |
| Trigger from observation | `analysis-engine-coordinator` with `{"action": "observation_trigger", "vehicle_id": "...", "observation_kind": "..."}` | Queues relevant widgets |
| Get analysis dashboard | `analysis-engine-coordinator` with `{"action": "dashboard", "vehicle_id": "..."}` | All signals by severity |
| Acknowledge signal | `analysis-engine-coordinator` with `{"action": "acknowledge", "signal_id": "..."}` | Mark as seen |
| Dismiss/snooze signal | `analysis-engine-coordinator` with `{"action": "dismiss", "signal_id": "...", "dismiss_hours": 72}` | Hide for N hours |
| Sell-through cliff analysis | `widget-sell-through-cliff` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | DOM-based sell-through probability |
| Rerun decay analysis | `widget-rerun-decay` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Multi-listing price decay tracking |
| Deal health composite | `widget-time-kills-deals` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Master aggregator of 7 sub-signals |
| Completion discount | `widget-completion-discount` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Deficiency detection + buyer discount calc |
| Presentation ROI | `widget-presentation-roi` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Photo/description quality scoring |
| Broker exposure | `widget-broker-exposure` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Multi-platform exclusivity erosion |
| Buyer qualification | `widget-buyer-qualification` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Buyer readiness scoring via deal jacket |
| Commission optimizer | `widget-commission-optimizer` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Commission structure + margin analysis |
| Deal readiness | `widget-deal-readiness` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Checklist-based deal closing readiness |
| Geographic arbitrage | `widget-geographic-arbitrage` (**not deployed**; source removed 2026-04-06) with `{"vehicle_id": "..."}` | Regional price differential analysis |
| Map data (choropleth/points/histogram) | `map-vehicles` with `mode=state\|county\|points\|histogram\|zip_vehicles` | Supports bbox, zoom, time_start/end, make, year/price filters. Temporal county uses VLO county_fips index. |
| County detail (vehicles, makes, platforms) | `get_county_detail(p_fips)` RPC | Returns JSONB: top 20 vehicles, make distribution, platform breakdown |
| Make geographic density | `get_make_heatmap(p_make)` RPC | Returns county-level density for a specific make from mv_make_geographic_density |
| Nearby vehicles | `find_vehicles_near(p_lat, p_lng, p_radius_miles)` RPC | Spatial search on vehicles.gps_latitude/longitude |
| **SDK/API: Get all signals** | `api-v1-analysis` GET `?vehicle_id=<uuid>` | Auth required. Returns health + all signals |
| **SDK/API: Get single signal** | `api-v1-analysis` GET `?vehicle_id=<uuid>&widget=<slug>` | Single widget signal |
| **SDK/API: Refresh signals** | `api-v1-analysis` POST `{"action":"refresh","vehicle_id":"..."}` | Triggers recompute |
| **SDK/API: Signal history** | `api-v1-analysis/history` GET `?vehicle_id=<uuid>&widget=<slug>` | Change history |

### Analysis Engine Tables
- `analysis_widgets` — Widget registry (14 widgets, 6 categories)
- `analysis_signals` — Per-vehicle widget outputs (UNIQUE vehicle_id + widget_slug)
- `analysis_signal_history` — Audit trail of changes
- `analysis_queue` — Processing queue (same lock pattern as import_queue)

### Cron: Job 368 — `analysis-engine-sweep` every 15 minutes

---

### import_queue Status Flow
```
pending → [haiku-extraction-worker] → complete (auto-approved, quality >= 0.9)
                                    → pending_review (needs supervisor, quality 0.6-0.9)
                                    → pending_review (escalated, no content or low confidence)
pending_review → [sonnet-supervisor] → complete (approved or corrected)
                                     → pending_strategy (escalated to Opus)
                                     → failed (rejected)
```

---

## Queue Management

| Intent | Use This | Notes |
|--------|----------|-------|
| Check overall pipeline health | `ralph-wiggum-rlm-extraction-coordinator` with `{"action":"brief"}` | Returns queue stats, errors, recommendations |
| Check queue status | `queue-status` | `import_queue` breakdown |
| View pipeline dashboard | `pipeline-dashboard` | Full system overview |
| Check database stats | `db-stats` | Vehicle/image/queue counts |
| Release stale locked records | `SELECT release_stale_locks()` | SQL function — releases locks older than 30 min |
| Check system health | `system-health-monitor` | |
| Monitor extraction health | `extraction-watchdog` | Alerts on failures |
| **Data quality report (all sources)** | `data-quality-monitor` (**not deployed**; source removed 2026-03-09) with `{"action":"report"}` | Per-source YMM%, VIN%, price%, grade A-F |
| **Data quality alerts only** | `data-quality-monitor` (**not deployed**; source removed 2026-03-09) with `{"action":"alerts"}` | Only sources with issues |
| **Snapshot quality metrics to DB** | `data-quality-monitor` (**not deployed**; source removed 2026-03-09) with `{"action":"snapshot"}` | Wrote to source_quality_snapshots from a 2am UTC cron job. No scheduled job names it now (2026-11-13) |
| **Query live quality view** | `SELECT * FROM source_quality_current` | Live per-source stats (slow on full table) |
| Process queued imports | `continuous-queue-processor` | **Don't call directly** — runs on cron |

---

## BaT-Specific Operations

| Intent | Use This | Notes |
|--------|----------|-------|
| Queue BaT listings for extraction | `crawl-bat-active` (**not deployed**; source removed 2026-03-09) | Discovers active auctions |
| Process BaT extraction queue | `process-bat-extraction-queue` | Works `bat_extraction_queue` |
| Admit supported retained BaT sales automatically | `qualify-bat-archived-sales` cron → existing `batch-extract-snapshots` → canonical `ingest-observation` | Service-only protected-v1 route in existing `derivation_queue`;20 captures/5min, finite replay plus metadata arrival,0 model calls. Busy parent rows defer capture work for bounded retry without aborting intake or source pages. Inspect `assay_bat_sale_intake()` (including deferred work) and `read_bat_sale_intake(snapshot_uuid)`. Unknown/conflicting current sold facts remain explicit refusals; native/episode-v2 holds persist. Do not manually drain. |
| Monitor a BaT seller | `bat-seller-monitors` table | Insert record to start monitoring |
| Monitor a BaT buyer | `bat-buyer-monitors` table | Insert record to start monitoring |
| Parse BaT snapshot HTML | `bat-snapshot-parser` | Parses archived BaT pages |
| Extract a BaT listing (entry point) | `extract-bat-core` | Standalone entry point — call directly, then trigger `extract-auction-comments` yourself. (`complete-bat-import` is deleted/404s — see `_shared/approved-extractors.ts`.) |

---

## Organizations

| Intent | Use This | Notes |
|--------|----------|-------|
| Create org from URL | `create-org-from-url` | Scrapes site, creates `organizations` record |
| Update org from website | `update-org-from-website` | Refreshes org data |
| Classify organization type | `classify-organization-type` | Sets `organizations.type` |
| Get org due diligence | `generate-org-due-diligence` | AI analysis report |
| Merge duplicate orgs | `auto-merge-duplicate-orgs` | Deduplication |
| Adjudicate an organization's stored coordinate against Apple and Google | `geo-cross-check` (service key only) | POST `{mode: "conflicts" \| "nomatch", limit?, dry?}`. Each run spends Google lookups and, unless `dry` is true, writes `organizations` coordinates and `metadata.geocode` (the prior value is kept under `superseded`). Nothing schedules it. |
| Keep a shop's own catalogue in `concierge_products`: a partner's Shopify feed, or what an open store (Shopify or WooCommerce) publishes for anyone | `concierge-partner` (service key only), called by cron `concierge-partner-sync`, one shop a tick | POST `{action: "sync", connection_id}` reads one shop and lands it through `concierge_partner_land` (one transaction; a currency the shop's own page does not confirm lands nothing). `{action: "register", org_id, channel, endpoint, crawler_signature: {signature_input, signature}}` adds a shop, or the crawler signature its owner made (Shopify admin, Online Store > Preferences > Crawler access; one domain, 90 days at most) for a feed that answers 429 and asks for one. An open store (`open_store`: channel `woocommerce`, or `shopify` with `consent.granted_via` = `public_store_api`) did not sign up: it is read every three days, only where its robots.txt allows, its pieces are T2 and cannot be ordered, and one that says no (401, 403, 451, robots.txt, a request to sign) is left alone (status `revoked`). `{action: "status", org_id}` gives the last runs. Which feeds are late, and what the shop answered: `job_assay_readings`, job `concierge-partner-sync`; one shop that refuses: `job_health_failures`, `item:<its address>`. |
| Serve an org's products as a Meta Commerce Manager catalog | `catalog-feed` (public GET, read-only) | `GET ?org=<uuid>` returns catalog CSV (id,title,description,availability,condition,price,link,image_link,brand,additional_image_link,custom_label_0-4) from `v_feed_products`; `&format=rejects` returns JSON of every excluded row with its reason (`v_feed_product_candidates.reject_reason` plus format checks: availability_unknown, link_not_product_page, bad_price, no_title). Images are the stored merchant URLs (not mirrored yet). Spec: lofficiel-concierge `docs/FB_MARKETPLACE_PLACEMENT.md`. |

---

## Work Order Intelligence

| Intent | Use This | Notes |
|--------|----------|-------|
| "Update me on the [name] build" | `resolve_work_order_status(p_query)` RPC | One call, full answer. Returns vehicle, contact, all work orders with itemized parts/labor/payments/balance. Callable via `supabase.rpc()`, curl, or `npm run wo:resolve` |
| Get balance for a single work order | `work_order_balance(p_work_order_id)` RPC | Returns JSONB balance summary via `work_order_receipt_unified` view |
| View unified receipt for all work orders | `SELECT * FROM work_order_receipt_unified` | Bridges system 1 (timeline_events) and system 2 (work_orders) |
| Ingest Zelle payments from iMessage | `npm run wo:ingest-zelle -- --vehicle <id>` | Reads SMS short code 767666 from chat.db, dedupes, writes to `work_order_payments` |
| Seed parts from known receipts | `npm run wo:ingest-receipts -- --seed` | Pre-extracted Amazon/Summit receipts → `work_order_parts` |
| Ingest iMessage thread events | `npm run wo:ingest-thread -- "+1XXXXXXXXXX" --vehicle <id>` | Classifies messages into price_agreement, scope_change, status_update → `vehicle_observations` |
| Look up book hours for an operation | `estimate_labor_from_description(text, year)` | Searches `labor_operations` table (64 operations) |
| Resolve labor rate for a job | `resolve_labor_rate(org, user, vehicle, client)` | Cascade: contract → user → org → system_default ($125) |
| Send invoice email to customer | `send-invoice-email` | POST `{ to, subject, invoice_number, customer_name, vehicle_title, invoice_date, total, paid, balance, line_items }`. Builds HTML email, sends via Resend, updates `generated_invoices.sent_at`. Called from GenerateBill.tsx. |

---

## Platform Accounting & Financials

| Intent | Use This | Notes |
|--------|----------|-------|
| Get financial summary (public) | `platform-financials` action=`summary` | No auth required. Returns revenue, expenses, burn rate, health, recent income. |
| Income statement (monthly P&L) | `platform-financials` action=`income_statement` | Service key required. Revenue/COGS/expenses/net income by month. |
| Balance sheet | `platform-financials` action=`balance_sheet` | Service key required. Assets/liabilities/equity/revenue/expenses. |
| Platform burn rate | `platform-financials` action=`burn_rate` | Service key required. 30/60/90 day tech spend + monthly detail. |
| Accounting health check | `platform-financials` action=`health` | Service key required. Unposted counts, ledger balance, freshness. |
| Post unposted platform expenses | `SELECT post_unposted_expenses()` | Idempotent. Maps vendor→account via `vendor_account_mapping`. |
| Post unposted QB transactions | `SELECT post_unposted_qb_transactions()` | Idempotent. Posts Purchase-type QB entries. |
| Post vehicle sale revenue | `SELECT post_vehicle_sale_revenue(vehicle_id, price, date, acq_cost, buyer)` | Dr Cash / Cr Revenue + optional COGS. |
| Post unposted invoices | `SELECT post_unposted_invoices()` | Dr AR / Cr Labor Revenue for generated_invoices. |
| Reconcile expenses across sources | `SELECT reconcile_expenses()` | Matches platform_expenses↔qb_transactions by date+amount+vendor. |
| View trial balance | `SELECT * FROM trial_balance` | Shows all accounts with debit/credit totals. Must sum to 0. |
| Monthly expense ledger | `SELECT * FROM ledger_monthly` | Journal-backed. Replaces old platform_expenses-only view. |
| View all accounts | `SELECT * FROM balance_sheet` | Shows every account with natural balance. |

---

## Wiring System (Agentic Harness Design)

| Intent | Use This | Notes |
|--------|----------|-------|
| Compute wiring overlay (harness spec) | `compute-wiring-overlay` | POST `{ vehicle_id }`. Returns wire list, ECU/PDM/alternator sizing, bulkhead pin assignments, warnings. Upserts to `vehicle_wiring_overlays`. |
| Generate harness fabrication spec | `generate-harness-spec` | POST `{ vehicle_id, format? }`. Formats: "full" (JSON+text), "text" (plaintext spec), "csv" (wire schedule for Excel), "workstation" (live build progress + blockers), "wire_schedule" (tables only). The document you hand to a fabricator or Fiverr illustrator. |
| Render wiring visual (DB-driven) | `render-wiring-visual` (deployed; source not in this repository) | POST `{ vehicle_id, visual_type, target?, mode?, format? }`. visual_type: "connector_face" / "cutting_list" / "wire_schedule" / "formboard" / "list". mode: "blank" / "populated". target: "M130_Connector_A", "D38999_J61", "ENGINE", "DASH", etc. Returns SVG + completeness_pct + missing_data[] + warnings[]. Use "list" to discover all available targets. |
| Scan wiring enrichment gaps | `npm run wiring:gaps` | Scans all 131 devices, reports P0-P7 gaps (missing pin maps, datasheets, cavity layouts, current ratings, prices, wire lengths, crimp specs). Generates agent prompts for automated gap-filling. |
| Harness build workstation view | `SELECT * FROM harness_workstation` | Live builder spreadsheet — every device with zone, integration decision (KEEP/REPLACE/NEW/SPLICE), wire progress (not_started→wire_cut→terminated→installed→tested→verified), blockers, and notes. Pull this up every time you work on the harness. |
| Update wire build progress | `UPDATE vehicle_build_manifest SET wire_status = 'terminated' WHERE device_name = '...'` | Track physical build progress per device. |
| Generate vehicle-layout diagram (plan view SVG) | `generate-vehicle-diagram` | POST `{ vehicle_id, view?, show_bulkhead?, highlight_zone? }`. Returns `diagram_url` + summary. View: "plan" (top-down truck layout), "engine_bay", "dash", etc. Toggle bulkhead connector in/out — wire lengths auto-recalculate. |
| Generate connection diagram (WireViz) | `generate-wiring-diagram` | POST `{ vehicle_id, zone?, format? }`. Returns `diagram_url` + summary. Connection-level nodes-and-edges diagram via Kroki.io. Zone optional. Format: "svg" (default) or "png". |
| Generate wiring BOM | `generate-wiring-bom` | POST `{ vehicle_id }`. Parts list with pricing. |
| Generate cost quote | `generate-wiring-quote` | POST `{ vehicle_id }`. Itemized labor + parts quote. |
| Read/write build manifest | `execute_sql` MCP on `vehicle_build_manifest` | INSERT/UPDATE devices directly. |
| Search GM wiring specs | `search_service_manuals` MCP | Torque specs, wire gauges, procedures. |
| Resolve components | SQL on `component_library` | 95 entries, extensible via INSERT. |
| Tech-packet: wire list | `supabase.rpc('wiring_tech_wire_list', { p_vehicle_id })` | Unioned upgrade + custom circuits with gauge/color/length/fuse/category. `src` column = 'upgrade' or 'custom'. Mirrors `gen_wire_list()` in `wiring/scripts/generate_k5_tech_packet.py`. |
| Tech-packet: PDM channel map | `supabase.rpc('wiring_tech_pdm_channel_map', { p_vehicle_id })` | One row per real PDM output (PDM30 + PDM15). Columns: pdm, channel, device, wire_gauge_awg, wire_color, fuse_rating_amps, circuit_code. Input: `'e04bf9c5-b488-433b-be9a-3d307861d90b'::uuid` for K5. |
| Tech-packet: BOM wire rollup | `supabase.rpc('wiring_tech_bom_wire', { p_vehicle_id })` | Wire quantities by (gauge, color) with +30% margin + suggested spool size (25ft/100ft/500ft). |
| Tech-packet: BOM connectors | `supabase.rpc('wiring_tech_bom_connectors', { p_vehicle_id })` | Connectors rolled up by (device_model, connector_type, pin_count). Always includes MoTeC + peripheral fallback set. |
| Tech-packet: manifest summary | `supabase.rpc('wiring_tech_manifest_summary', { p_vehicle_id })` | One-row summary: devices_total, devices_purchased, devices_pending, spent_usd, pending_usd, total_spec_usd. |

### Agentic Loop
```
User: "Move the ECU under the dash"
Agent: → UPDATE location_zone = 'dash' in manifest
       → Bulkhead connector auto-inserts (engine↔interior boundary)
       → Wire lengths recalculate (engine devices route through bulkhead)
       → curl generate-vehicle-diagram { vehicle_id, view: "plan" }
       → Returns plan view SVG with ECU under dash, wires through milspec connector
```

**Retired:** `query-wiring-needs` (NL query handler) — the agent IS the NL interface now.

---

## Discovery & Lead Generation

| Intent | Use This | Notes |
|--------|----------|-------|
| Discover vehicles from a source URL | `discover-from-observations` | Source-agnostic |
| Discover squarebody Craigslist listings | `discover-cl-squarebodies` | Regional CL scanner |
| Discover barn finds | `barn-finds-discovery` (**not deployed**; source removed 2026-04-06) | Monitors barn find sources |
| Discover build threads | `discover-build-threads` (**not deployed**; source removed 2026-04-06) | Forum build thread finder |
| Recursive lead discovery | `discovery-snowball` (**not deployed**; source removed 2026-02-01) | Follows discovery chains |

---

## Search & Lookup

| Intent | Use This | Notes |
|--------|----------|-------|
| Search vehicles, orgs, users, tags | `universal-search` | Magic input handler with thumbnails |
| API vehicle search | `api-v1-search` | REST API endpoint |
| Get vehicle history | `api-v1-vehicle-history` | Historical data |
| **Get build dossier (Proof-of-Ownership + Build-History)** | `api-v1-vehicle-history/{vin\|uuid}?view=dossier` | Returns `nuke.dossier/v1`: identity, ownership signals, documented build summary (days/hours/est-labor/photos), valuation, dated timeline. Every number carries source+method. Builder: `_shared/dossier.ts`. CLI: `npm run dossier:build -- --vehicle-id <id>` (renders printable HTML). MCP tool: `dossier`. |
| Get auction data | `api-v1-vehicle-auction` | Auction-specific fields |
| Get observations for a vehicle | `api-v1-observations` | All source observations |
| **Decide whether an API caller may read one car, and with which client** | `_shared/vehicleReader.ts` → `vehicleReader(service, auth, vehicleId)` | Use in every endpoint that reads a car with the service key. Null = answer as not found; `tied` false = publishable-key client, so row policies and masked text apply. |

---

## Observation Ingestion

| Intent | Use This | Notes |
|--------|----------|-------|
| Read/admit private financial evidence (prepared; verify deployment) | `ingest-observation` mode `financial_evidence_v1` | Own-account authenticated read and source-verified attributed revisions into existing financial documents/extractions/review concerns. Original hashes and prior interpretations survive retries/corrections. Full OCR stays local. Evidence admission does not post expenses, allocate vehicles, grant delegation or resolve tax decisions. Existing reader: `/publishing/finance`. |
| Ingest a single observation | `ingest-observation` | Unified intake: dedup, vehicle resolution, confidence scoring. All extractors write through here. Deployed service-only `bat_live_collect_v1` hosts the 115s BaT collector with fresh validation per canonical batch; core makes one authenticated handoff. Only mode/dry_run accepted; dry-run/idle launch nothing. Ordered rollout #2457/#2458 removed the measured nested-call ceiling in a three-lot sample; overall QC remains failed. See `docs/ledger/BAT_CLOSING_STREAM_2026-10-04.md` for runtime scope and the separately prepared canonical-lot control correction. |
| Retain US historical AutoTrader asking evidence | `scripts/ingest-autotrader-history.mjs` → `ingest-observation` mode `historical_asking_v1` | Bounded private manifests; immutable JPEGs in private `masters`, SHA-256 and pixel citations, separate capture/reading/withdrawal observations under `autotrader_us_historical_v1`. Service-only; physical identity stays NULL. A new reading cites its predecessor instead of editing testimony. The private reader reconciles exact manifest IDs and folds revisions; incomplete/branched/withdrawn ancestry withholds prices. Issue dates, AI reading clocks and database ingest clocks remain separate. No OCR/model calls, public reader, seller outreach or complete-archive claim. See the historical asking-evidence contract in `docs/market/MARKET_MEASUREMENT_UI_CONTRACT.md`. |
| Ingest observations in bulk | `ingest-observation-batch` | Wraps `ingest-observation` for batch processing. Max 200 per request. Options: `gap_fill` (backfill vehicles table), `write_evidence` (field_evidence rows). |
| Write observation + gap-fill + evidence (from code) | `import { writeObservation } from "../_shared/observationWriter.ts"` | Shared module for edge functions. Wraps observation + Tetris gap-fill + field_evidence in one call. |
| Migrate legacy data to observations | `migrate-to-observations` | Ports existing auction_comments, vehicle_events, etc. to vehicle_observations |
| Mark an observation replaced by a corrected one | RPC `supersede_observation(original_id, successor_id)` | The supersession primitive. Owner-authorized on `auth.uid()`, idempotent, writes NO testimony — it only flips `is_superseded` / `superseded_by` / `superseded_at` and appends `lineage_chain`. Write the successor through `ingest-observation` first, then call this. Never `UPDATE` a testimony row to correct it. |

---

## Derivation Loop (evidence → cited claims)

Evidence lands → a trigger enqueues a work item in `derivation_queue` → cron `derivation-queue-drain` (every 10m) calls `derive-dispatch` → dispatch reads `observation_extractors` to learn which reader handles that evidence → the reader emits observations through `ingest-observation`. Adding a new evidence type is a row in `observation_sources` + `observation_extractors` and one edge function. **Never** a change to `derive-dispatch`.

| Intent | Use This | Notes |
|--------|----------|-------|
| Drain pending derivation work | `derive-dispatch` | service_role only. Claims via `claim_derivation_work` (FOR UPDATE SKIP LOCKED). Requeues on 429 (owner rate-limited) and 402 (no credential) rather than failing. |
| Read a title → cited ownership | `derive-title-ownership` | Runs on the OWNER's compute (`runWithChain`). Emits `kind=ownership` with `citation_secure_document_id`, `citation_excerpt`, `rank='preferred'` when the title names the uploader. Ungroundable claims become `needs_owner_confirmation`. |
| Recover a photo's capture time | `derive-image-exif` | **Pure function, no model, no credential.** Range-requests the first 256KB, parses the JPEG APP1/TIFF IFD, writes `taken_at` + `exif_data`. Never falls back to `created_at` — upload time is not capture time. |
| Store a photo file without the place it was taken | `derive-image-exif`, mode `place` | **No model.** Blanks the place's bytes where they stand in the stored file (JPEG, HEIC, WebP, TIFF/DNG; Exif, XMP, IPTC); length and picture stay, the row keeps the place, and `photo_file_place_cuts` keeps the way back for the photo's owner. Versions the store kept of a replaced file go to the private bucket `masters`. Job `photo-file-place`, switch `platform_config.photo_file_place`; a new upload goes in line by itself, stored photos by `photo_file_place_look_back` (a person's) or `photo_file_place_line_up_photos` (by id). Comparing a stored file with `file_hash`? Ask `photo_copy_matches`; with an eTag, `photo_first_etag`. |
| Turn an owner's sentence into work | `agent-chat` tool `request_derivation` | Enqueues the caller's own evidence with `requested_by='agent'` and the owner's words in `request_note`. |

## In-App Agent (`agent-chat`)

The conversational face of the same verbs the drill buttons use. Runs as the caller (their JWT → RLS); Anthropic tool-use loop. Mounted on the vehicle profile as the **Ask** panel (`nuke_frontend/src/components/agent/AgentChat.tsx`).

**Compute is the caller's.** `agent-chat` calls `runWithChain()` (`_shared/claudeSubscriptionAuth.ts`), which resolves per-user in funnel order: their Claude subscription (OAuth bearer + `anthropic-beta: oauth-2025-04-20`) → their own Anthropic API key (`x-api-key`) → the platform key, metered against their prepaid `ai_credit_ledger` balance. A rate-limited subscription is reported back to the user (HTTP 429 + `retry_after_seconds`), never silently upgraded onto a bill. The response carries `source` and `charged_cents` so the cost-bearer is always visible. Users connect a credential at **`/settings/ai`** (`pages/settings/AIAccessPage.tsx` → `AIProviderSettings`, which also renders the Connect-Claude card). Credential resolution + metering use a service-role client (`ai_credit_ledger` has no INSERT policy for `authenticated`); identity always comes from the verified JWT, never from that client.

| Intent | Use This | Notes |
|--------|----------|-------|
| List a vehicle's open owner questions | tool `list_pending_confirmations(vehicle_id)` | Reads `get_vehicle_build_ledger` (SECURITY DEFINER, owner-scoped). Skips drafts that already have a successor, so a partial write never re-asks. |
| Record the owner's ruling on a ledger entry | tool `answer_confirmation(observation_id, confirmed, owner_answer, amount_usd?)` | Sign-tier. Writes the successor through `ingest-observation` (`source_slug=owner-input`, `extraction_method=owner_confirmed_v1` \| `owner_rejected_v1`), then `supersede_observation`. `structured_data.owner_confirmed=true` adds a +0.30 confidence factor → `verified`. Self-heals a prior partial write instead of double-booking. |
| Move a photo to the right vehicle | tool `move_photo(image_id, vehicle_id)` | `relink_testimony` — forks, keeps lineage, logged. |
| Find the owner's photos | tool `find_photos(text?, vehicle_id?, date_from?, …)` | Text search only reaches analyzed frames. |
| Ground the agent in what exists | tool `list_garage()` | Never invent vehicle ids. |

Ledger read set: `get_vehicle_build_ledger` returns `extraction_method IN ('audit_draft_v0','owner_confirmed_v1')`. A rejected entry's `owner_rejected_v1` successor is deliberately excluded — the ruling persists as testimony, the row leaves the ledger.
Booked costs: `accounting_vehicle_costs(vehicle_id)` (SECURITY DEFINER) returns the current accounting-book expense uses assigned to the vehicle, for a caller who can read that book (owner or active accounting grant) AND has the vehicle access above. Its rows are keyed by the book cell id, never an observation id, so the confirmation tools cannot act on them; the Build ledger shows them as their own "In the accounts" group, never summed with the audit totals.
Working notes: `owner_working_notes(owner_id, vehicle_id?, organization_id?, from?, to?, rows?, limit?)` (SECURITY INVOKER, jsonb) returns the owner's spreadsheets from the time (Numbers workbooks and their CSV/PDF companions, admitted as `working_notes_*` cells by `scripts/books/numbers_working_notes.py` through `ingest_financial_evidence`) that name a vehicle, an organization or related party, or overlap a period: compact keyed rows `{r, d, t, a}` with the trust tier `owner_working_notes_contextual`. They carry no lines or accounting records, so no books reader counts them; the Build ledger shows them as "Working notes from then", outside every total. Bounded to 100 tables and 50 rows per table; owner and accounting delegates only.

---

## External Agent Write API (`/v1/events`)

Public agent-writable surface. External LLM agents (Claude, ChatGPT, etc.) submit structured vehicle events on behalf of authenticated users. See `docs/external-agent-write-api.md`, `docs/api/QUICKSTART.md`, and the OpenAPI spec at `docs/api/openapi.yaml` (v1.5.0+).

| Intent | Use This | Notes |
|--------|----------|-------|
| Submit a vehicle event (REST) | `POST nuke.ag/v1/events` → `api-v1-events` | Envelope spec at `docs/api/schemas/v1/envelope.json`. Maps `event_type=service` → `kind=work_record` source=`shop`; `event_type=note` → `kind=comment` source=`agent-submission`. VIN is canonical key (resolved internally). |
| Read events back (REST) | `GET nuke.ag/v1/events?vin={VIN}` → `api-v1-events` | Returns events written through `/v1/events` (filtered by source: shop, agent-submission). Params: `limit` (default 50, max 200), `include_superseded` (default false). |
| Submit a vehicle event (MCP) | MCP tool `submit_vehicle_event` (in `mcp-connector`) | Wraps `/v1/events` with VIN-keyed entry. Same envelope. |
| Get event JSON Schema (MCP) | MCP tool `get_event_schema` | Returns inline Draft 2020-12 schema for self-validation. |
| Verify VIN access (MCP) | MCP tool `verify_vehicle_access` | Returns whether caller's scopes can write to a VIN. |
| Issue a key for a specific VIN | `nuke.ag/settings/connected-agents` | Scope grammar: `events:write:vehicle:{vin}` (narrow) or `events:write:all` (broad). |
| Discover the public surface | `https://nuke.ag/v1/openapi.json` (programmatic) or `https://nuke.ag/api/docs` (Redoc UI) | OpenAPI 3.1 spec. |
| Bridge OCR'd receipts → observations | `ingest-receipts-as-observations` | WS-3 bridge. Reads `receipts` rows where `vehicle_id IS NOT NULL AND submitted_observation_id IS NULL`, classifies kind (parts/labor → `work_record`, insurance/registration → `specification`, else → `comment`), POSTs through `ingest-observation` with `source_slug='receipt-scan'`, marks receipt with returned `submitted_observation_id`. POST `{batch_size: 50, dry_run?: false, vehicle_id?, receipt_id?}`. Idempotent. Run via `npm run receipts:bridge`. |

**Auth contract:** `X-API-Key: nk_live_...` (preferred for external agents) OR `Authorization: Bearer <service-role>` (internal). Per-vehicle scope check via `_shared/apiKeyAuth.ts → requireVehicleScope()` and `_shared/scopeGrammar.ts`. Rate limits enforced atomically via `check_api_key_rate_limit(p_key_hash, p_endpoint)` RPC.

**Substrate:** Reuses `vehicle_observations` + `ingest-observation`. Append-only with supersession via `is_superseded`/`superseded_by` (correction_of in envelope).

---

## User Claude Auth (subscription + BYOK funnel)

Lets a Nuke user run analysis on **their own Claude plan**: subscription token as the low-friction floor, API key as the pressure-release. Per-job funnel: `subscription → 429 → slow-down OR upgrade-to-API (user key → platform key)`.

| Intent | Use This | Notes |
|--------|----------|-------|
| Link a user's Claude subscription ("Connect Claude" button) | `connect-claude` (POST `/start`, POST `/complete`, GET `/status`, POST `/disconnect`) | Nuke as OAuth *client* to Anthropic (inverse of `oauth-server`). Stores token bundle as JSON in `user_ai_providers.api_key_encrypted` under `provider='anthropic_subscription'` — no schema change. |
| Run a Claude call through the funnel | `_shared/claudeSubscriptionAuth.ts → runWithChain()` | `mode:"slow"` returns the 429 for the caller to back off; `mode:"upgrade"` re-runs on API. `maxWaitSeconds` forces upgrade if the rate-limit reset is too far out. |
| Resolve best Claude auth for a user | `_shared/claudeSubscriptionAuth.ts → resolveClaudeAuth()` | Order: subscription → user `anthropic` key → system `ANTHROPIC_API_KEY`. `allowSubscription:false` skips straight to API (the upgrade branch). |
| BYOK API key (any provider, system fallback) | `_shared/getUserApiKey.ts → getUserApiKey()` | Pre-existing. Returns user-key-or-system with a `source` tag. |
| Read/move AI credits (prepaid wallet) | `_shared/aiCredits.ts` (`availableCents`, `reserveCredits`, `holdCredits`, `settleHold`, `creditCents`) | Backed by `ai_credit_ledger`; balance derives from `ai_credit_available_cents()` / `my_ai_credit_balance()`. Service-only `reserve_ai_credit_hold` and `settle_ai_credit_hold` serialize debits per account and atomically close holds with settlement. Photo references reject duplicate paid attempts. Migration and runtime verification remain required before activation. |
| Fund the wallet (Stripe) | `create-api-access-checkout` (`subscription_type: wallet_10/25/50`) → `stripe-webhook` | Checkout sets `metadata.amount_cents`; the webhook credits the ledger idempotently on `checkout.session.completed`. Deploy webhook `--no-verify-jwt`; set `STRIPE_WEBHOOK_SECRET`. |
| Connect-Claude + balance UI | `nuke_frontend/.../settings/ClaudeSubscriptionSettings.tsx` (mounted in `AIProviderSettings.tsx`) | Settings card: connect subscription, show balance, top up. |
| Run user analysis on their own Claude (web + iOS) | `analyze-with-claude` | User-JWT entrypoint → `runWithChain`. POST `{ prompt, vehicle_id?, mode?: slow\|upgrade, model?, max_tokens? }`. Returns `{ source, text, chargedCents, needsFunding }`. 429→slow, 402→needs funding. Retires archived `imessage-router`. |

**⚠️ Unsanctioned client:** the subscription flow rides Anthropic's first-party Claude Code OAuth `client_id` (no published third-party client). Fragile + ToS-gray; built for the defensible BYOK case only. Verify `ANTHROPIC_OAUTH` constants against a live `claude setup-token` before prod. See the warning block in `_shared/claudeSubscriptionAuth.ts`.

---

## YONO (Local Vision Model)

| Intent | Use This | Notes |
|--------|----------|-------|
| Full image intelligence (make + condition + zone + damage) | `api-v1-vision/analyze` | POST `{image_url}` → make, condition_score, vehicle_zone, damage_flags, $0/image |
| Classify make from image | `api-v1-vision/classify` or `yono-classify` | Hierarchical: tier1 family, tier2 make. $0/image |
| Analyze condition/zone/damage | `yono-analyze` | Florence-2 vision analysis. Writes to vehicle_images if image_id provided |
| Batch classify images | `api-v1-vision/batch` or `yono-batch-process` (**not deployed**; source removed 2026-03-13) | Bulk version, max 100 images |
| Condition read of a listing's photos, on request | `api-v1-vision/listing` | POST `{vehicle_id, max_photos?}` (admins or the service key). Reads up to 16 photos with YONO, then the caller's own connected provider (BYOK), and writes one `kind=condition` observation (source `nuke-vision`, `analysis_kind=listing_photo_condition_v1`) through `ingest-observation`. At most `LISTING_ANALYSES_PER_DAY` (default 40) a day |
| Background vision processing | `yono-vision-worker` (**not deployed**; source removed 2026-03-13) | Was a cron worker that claimed batches and wrote to vehicle_images. No scheduled job names it now (2026-11-13) |
| Keep sidecar warm | `yono-keepalive` (**not deployed**; source removed 2026-03-13) | Pinged Modal every 5 min from cron job 249, which no longer exists (2026-11-13) |
| Export training data | `export-training-batch` (**not deployed**; source removed 2026-03-31) | Prepares training dataset |
| Sidecar URL | `YONO_SIDECAR_URL` env var | Default: `https://sss97133--yono-serve-fastapi-app.modal.run` |

### Modal GPU Jobs (yono/)

| Intent | Tool | Notes |
|--------|------|-------|
| Batch extract descriptions (235K backlog) | `modal run yono/modal_description_discovery.py` | Qwen2.5-7B 4-bit on T4, 4 containers, writes `description_discoveries` with `model_used='qwen2.5:7b-modal'` |
| GLiNER NER extraction | `modal run yono/modal_extract.py` | GLiNER medium-v2.1, writes `vehicle_observations` |
| LLM inference server | `modal deploy yono/modal_vllm_serve.py` | Qwen2.5-7B HTTP API, used by `--provider modal` |
| YONO vision batch | `modal run yono/modal_batch.py` | Florence-2 + classifiers, writes `vehicle_images` |
| YONO classification API | `modal deploy yono/modal_serve.py` | REST API for image classification |

---

## Account Lifecycle

| Intent | Use This | Notes |
|--------|----------|-------|
| In-app account deletion (App Store 5.1.1(v)) | RPC `request_account_deletion()` + `process-account-deletions` | RPC (authenticated) anonymizes the profiles row and enqueues `account_deletion_requests`; the edge function (service-role bearer required) drains pending rows via `auth.admin.updateUserById(..., { ban_duration: '876000h' })` and stamps `processed_at`. Testimony is never deleted — anonymize identity, retain substrate. |

---

## Notices on a Phone

| Intent | Use This | Notes |
|--------|----------|-------|
| Tell a person's phone that something happened (Nuke and L'Officiel St Barth apps) | Write the row that says so: a `user_notifications` row through `create_notification(...)`, or a `concierge_messages` row for a guest. Triggers queue `device_notices`, one per event and phone | Never call the sender or write the queue yourself. The lock screen gets the title and the subject, not the message. Quiet hours and `push_enabled` in `notification_preferences` are obeyed, and one phone gets at most 30 an hour. |
| Send what is queued through Apple's push service | `device-notices` (service key only), called by the database and by cron `device-notices` every five minutes | POST `{}` sends what is due; `{"check": true}` also shows whether the road and the key work. Without the secrets `APNS_KEY_P8` and `APNS_KEY_ID` it sends nothing and says so, and each phone collects its own notices in background refresh through `device_notice_fetch`. State: `v_job_health`, job `device-notices`. |
| Register, withdraw or read for one phone | RPCs `device_notice_register`, `device_notice_withdraw`, `device_notice_fetch` | Signed out or in, rate limited. The phone's own id is its key; no reader returns a push token. |

---

## DO NOT BUILD THESE — They Already Exist

These are the most common "agent reimplementation" antipatterns. If you find yourself writing any of these, stop and use the existing tool.

| What you're about to build | What to use instead |
|---------------------------|---------------------|
| A VIN decoder | `decode-vin-and-update` |
| A fetch wrapper that saves pages | `_shared/archiveFetch.ts` — use `archiveFetch()` |
| An image AI analyzer | `photo-pipeline-orchestrator` |
| A queue poller | `continuous-queue-processor` — insert to queue, don't poll |
| A "get vehicle data" endpoint | `api-v1-vehicles` |
| A duplicate detector | `duplicate-detection-jobs` table + `auto-merge-duplicate-orgs` |
| A vehicle valuation calculator | `compute-vehicle-valuation` |
| A comment sentiment analyzer | `discover-comment-data` (**not deployed**; source removed 2026-03-09) |
| A search endpoint | `universal-search` |
| A BaT scraper | `extract-bat-core` (+ `extract-auction-comments` for comments) |
| A Craigslist scraper | `extract-craigslist` or `discover-cl-squarebodies` |
| A Facebook scraper | `extract-facebook-marketplace` |
| A market trend calculator | `calculate-market-trends` |
| A push notification sender, or a table of device tokens | `device-notices` and `device_notice_phones` |

---

## Key Shared Utilities (`supabase/functions/_shared/`)

Always import from these rather than reimplementing:

| File | Purpose |
|------|---------|
| `archiveFetch.ts` | Fetch any URL + auto-archive to `listing_page_snapshots` |
| `cors.ts` | CORS headers |
| `supabaseClient.ts` | Supabase client factory |
| `hybridFetcher.ts` | **Deprecated** — use `archiveFetch.ts` instead |

---

## Pipeline Ownership Quick Reference

Query the `pipeline_registry` table for authoritative field ownership:

```sql
-- Who owns a field?
SELECT owned_by, description, do_not_write_directly
FROM pipeline_registry
WHERE table_name = 'vehicles' AND column_name = 'nuke_estimate';

-- What does a function write?
SELECT table_name, column_name, description
FROM pipeline_registry
WHERE owned_by = 'compute-vehicle-valuation';

-- All fields agents should not write directly
SELECT table_name, column_name, owned_by
FROM pipeline_registry
WHERE do_not_write_directly = true
ORDER BY table_name, column_name;
```

---

## Queue Insert Patterns

### Add a URL to the extraction queue
```sql
INSERT INTO import_queue (listing_url, listing_title, status, priority)
VALUES ('https://bringatrailer.com/listing/...', 'Optional Title', 'pending', 100);
```

### Add a document for OCR
```sql
INSERT INTO document_ocr_queue (storage_path, status, priority, document_type)
VALUES ('vehicle-docs/abc123.pdf', 'pending', 50, 'title');
```

### Check queue depth
```bash
cd ~/nuke && dotenvx run -- bash -c \
  'curl -s "$VITE_SUPABASE_URL/functions/v1/queue-status" \
  -H "Authorization: Bearer $SUPABASE_SERVICE_ROLE_KEY"' | jq
```

---

## Operational Notes

- **Never write `ai_processing_status`, `signal_score`, `nuke_estimate`, `deal_score`, or `heat_score` directly.** These are computed fields owned by specific pipeline functions.
- **Never change `locked_by` / `locked_at` on queue tables.** The lock mechanism is managed by queue workers; breaking it causes duplicate processing.
- **Check `ACTIVE_AGENTS.md`** before touching any edge function file — another agent may be mid-deployment.

---

## Archived (deployed but not invoked)

Per `slim-by-deactivate-not-delete`: storage is cheap, compute hurts. These functions remain deployed (zero idle cost) but are not called from frontend, MCP, or active crons as of 2026-04-25 audit. Treat as retired — do not invoke, do not extend. Recovery is one-line if a use case re-emerges.

Confidence ratings reflect how thoroughly the audit could rule out callers. Promote a function to a category above before re-using it; remove from this list with a dated note.

| Function | Confidence | Reason | Eval source |
|---|---|---|---|
| `extract-bh-auction` | MEDIUM | Only legacy `loadVehicleImages.ts` reference; no live invocation found | infra-stewardship-eval-2026-04-25 |
| `extract-premium-auction` | MEDIUM | Same as above | infra-stewardship-eval-2026-04-25 |
| `imessage-router` | HIGH | Superseded by local script `imessage-bridge.mjs` | infra-stewardship-eval-2026-04-25 |
| `gmail-alert-poller` | MEDIUM | No frontend reference; no cron schedule | infra-stewardship-eval-2026-04-25 |
| `review-agent-submissions` | MEDIUM | No frontend reference; no live caller | infra-stewardship-eval-2026-04-25 |

**Pending invocation-log review (~15-20 more):** the audit identified ~20-25 truly orphaned functions out of 195 deployed. The five above are the highest-confidence subset where callers were ruled out via grep. The rest need 30-day no-fire confirmation from `cron.job_run_details` and edge function logs before they can be marked archived. Until then, they remain in the active list as middling.

**Functions kept despite rare invocation:** `live-admin`, `nlq-sql`, `onboard-source` — admin-only or registry-growth paths. Low frequency is by design, not orphan status.
- **Always use `archiveFetch()`** for fetching external URLs — never raw `fetch()`.
