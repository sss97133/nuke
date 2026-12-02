# Weekly new-dealer discovery queue

Postgres-native AEO outbound: each week, Nuke's own auction data names the
dealers who appeared for the first time, attaches their public vehicle page,
and copies contact only when an exact organization match already exists.
Skylar sends. The database never writes a queue row and never sends mail.

## Objects

After the migration `20261201030000_aeo_new_dealers_weekly.sql` is applied:

- `public.aeo_new_dealers_weekly(p_week_start date)` — dealer queue for one
  UTC week (Monday 00:00 UTC through the next Monday). A non-Monday date
  truncates to that Monday; `NULL` uses the current UTC week.
- `public.aeo_new_seller_weekly_rates(p_from date, p_to date)` — new-seller
  counts by week and source, dealer vs private vs both vs untyped.
- `public.aeo_new_seller_weekly_rates` (view) — the same rates for the last
  12 UTC weeks, including the current partial week.

All three are `SECURITY INVOKER` and executable or selectable only by
`service_role` (and the database owner). They are not granted to `anon` or
`authenticated` because a matched row can include a business email or phone.

```sql
SELECT * FROM public.aeo_new_dealers_weekly('2026-11-30');
SELECT * FROM public.aeo_new_seller_weekly_rates;
SELECT * FROM public.aeo_new_seller_weekly_rates(DATE '2026-11-02', DATE '2026-11-30');
```

Give a long statement timeout for the 12-week view (`SET statement_timeout = '120s'`).
The one-week function is the one to schedule.

## What "new" means

First-seen uses `public.auction_events` only, from 2025-01-01 up to the week
start:

- **BaT** is deduped on `seller_external_identity_id`. A seller is also
  excluded if their handle already appears earlier as
  `auction_events.seller_name` on a BaT row whose external id is null.
  `auction_events.seller_name` is the filled identity field.
- **Cars & Bids** is deduped on `lower(btrim(seller_name))`.

`bat_listings.seller_username` is **not** used. That column stopped being
written around March 2026, so it cannot stand in for recent history.

`seller_type` (`dealer` / `private`) is populated from about the week of 19
Oct 2026. Weeks before that are mostly untyped, and the dealer queue is
empty then. The rate view still counts untyped sellers so the drop is
visible.

Cars & Bids has no `auction_events` after 19 Oct 2026 (those rows came from
a one-off manual backfill). The C&B branch stays in the function so it
starts returning rows when ingest resumes; until then it returns no rows.

The public vehicle URL is the canonical face, `https://nuke.ag/vehicle/:id`,
for the seller's newest public, not-deleted, not-merged vehicle.
Website, email and phone on the function output are copied only from an
exact `organizations.name` / `business_name` or `bat_seller_monitors.seller_username`
match. Otherwise those columns are null and `contact_status` is
`needs_enrichment`. Nothing is invented there.

A second, still-read-only step fills more of the queue from the dealer's
public BaT member page. See [Contact enrichment](#contact-enrichment).

## Weekly flow

1. **Query.** As `service_role` (or postgres), run
   `SELECT * FROM public.aeo_new_dealers_weekly(NULL);` on Monday after the
   UTC week rolls, or pass last Monday's date to close a completed week. The
   admin page at `/admin/dealer-queue` does this for you through the
   `aeo-dealer-queue` edge function.
2. **Queue.** Review the week on `/admin/dealer-queue`, or keep the result in
   a sheet or CSV. Do not insert it back into Postgres unless a later,
   separate decision adds a queue table.
3. **Enrich (BaT member pages).** Run `scripts/aeo/enrich_dealer_queue.py` on
   that CSV (see below). This only reads public BaT member pages and the exact
   org/monitor values already on the row. It never writes to the database and
   never sends mail.
4. **Enrich (public business listings).** For rows that are still not
   reachable, search public listings by handle/name plus the published BaT
   location and run `scripts/aeo/match_business_listings.py` (see
   [Business-listing enrichment](#business-listing-enrichment)). Same rules:
   no database writes, no mail, no invented contacts.
5. **Draft.** On `/admin/dealer-queue`, use **Copy draft note** for a row
   (the template below, filled with that dealer's handle and vehicle URL).
   Copy only. Send only when the row is `matched` with a published website,
   email, or phone. A location-only row is cited, not a send address.
   Candidates are not a send address until a reviewer accepts them.
6. **Send.** Skylar sends. No agent, cron job, function, or the admin page
   sends mail.


## Contact enrichment

`scripts/aeo/enrich_dealer_queue.py` takes the weekly function's CSV and
writes an enriched CSV with provenance on every filled field (`source_url`,
`fetched_at`, `match_method`, `confidence`).

Allowed sources, and only these:

- Exact `organizations` or `bat_seller_monitors` values already present on
  the input row (`match_method` `organizations_exact_name` or
  `bat_seller_monitors`).
- Labeled fields the dealer published on their public BaT member page,
  `https://bringatrailer.com/member/<handle>/` (`match_method`
  `bat_member_page_labeled_field`). The parser reads only the profile chrome
  (the `profile-container` block above listings and comments). It does not
  log in, does not follow redirects off `/member/`, and does not harvest
  emails, phones, or links from comments, listings, or page chrome.

It never invents or pattern-guesses an email or phone (no
`{handle}@…` construction). A `www.` host is accepted only when it appears
in a labeled Website field. Confidence is `high` for those exact matches
and is otherwise left empty.

A row is `reachable` only when a website, email, or phone is present.
Location alone sets `contact_status` to `location_only`. On the week of
30 Nov 2026 UTC, all 18 public member pages returned HTTP 200 and a
published location, and none published a website, email, or phone on that
page.

```bash
python3 scripts/aeo/enrich_dealer_queue.py \
  --input dealer-queue-2026-11-30.csv \
  --output dealer-queue-2026-11-30-enriched.csv

# Re-parse already-fetched pages (2.5s delay is the default between live fetches):
python3 scripts/aeo/enrich_dealer_queue.py \
  --input dealer-queue-2026-11-30.csv \
  --output dealer-queue-2026-11-30-enriched.csv \
  --html-dir ./bat-members --offline
```

The script is offline-testable (`python3 -m unittest discover -s scripts/aeo -p 'test_*.py'`).

## Business-listing enrichment

When public BaT member pages do not publish a website, email, or phone, a
second read-only pass looks for an exact public business listing. The search
itself (Places, web search, the dealer's own contact page) is done outside
the script. `scripts/aeo/match_business_listings.py` only applies the
acceptance rules to a JSON file of those hits and writes a v2 CSV with
evidence columns.

Accept a **match** only when all of these hold:

- The business name clearly corresponds to the BaT handle, or the official
  site's domain (minus `www` and the TLD) equals the compact handle.
- The city/state (or province/country) matches the published BaT location.
- The hit is not ambiguous (several similar businesses, or a state-only
  location with no official site).

Ambiguous or incomplete hits are **candidates**, not matches. Candidate
contacts stay in `listing_candidate_*` columns and do not make the row
`reachable`. A shared vehicle-brand token (for example McLaren Philadelphia
vs `MclarensForSale`) is not a correspondence. Emails and phones are taken
only as published on the dealer's own site or listing; nothing is guessed.

```bash
python3 scripts/aeo/match_business_listings.py \
  --input dealer-queue-2026-11-30-enriched.csv \
  --listings business-listings-2026-11-30.json \
  --output dealer-queue-2026-11-30-enriched-v2.csv
```

On the week of 30 Nov 2026 UTC, after this pass: website 2/18, phone 2/18,
email 0/18, reachable 2/18 (Bentley Washington D.C. in Ashburn, VA; Autobahn
South in Brentwood, TN). Five rows were candidates (Westminster Motors,
Del Toro Auto Sales, Rovera Andrea, Automotive Depot, Arizona Car and Truck
Store). Eleven personal or non-corresponding handles were no-match.
Location from the member page remained 18/18.

This method is worth running weekly as a **high-precision assist**, not as
unsupervised contact writes. Auto-promote only exact name-or-domain matches
with a matching location, an official site, and a published contact on that
site. Review candidates by hand. Personal-looking handles (digits, nickname
forms) had no yield this week and can be deprioritized. Still no outreach
and no production writes from the script.

The enrichment table is `public.aeo_dealer_contact_enrichment`, added by
`supabase/migrations/20261201183000_aeo_dealer_contact_enrichment.sql`.
It is additive (`CREATE TABLE` plus RLS and grants), seeded empty, and
readable only by `service_role`. The admin page left-joins it when rows
exist and otherwise shows the org/monitor contacts already returned by
`aeo_new_dealers_weekly`. Merging to `main` auto-applies the migration
via Supabase Deploy. Revert: `DROP TABLE public.aeo_dealer_contact_enrichment`.

The admin page is `/admin/dealer-queue`. It is behind `RequireAdmin` and
`AdminShell` (active `admin_users` row). The `aeo-dealer-queue` edge
function checks the same admin gate, then reads the weekly function and
rates view with `service_role`. The service key never ships to the
client. The page is `noindex`, is not in the sitemap, is disallowed in
`robots.txt` (`/admin/`), and is not on the prerender middleware matcher.
Copy draft note uses the template below. Nothing on the page sends mail.

## Draft outreach note

Subject: your [year] [make] [model] on Nuke

Hi [handle],

I run Nuke (nuke.ag), a cited ledger of sale evidence for collector cars.
Your [year] [make] [model] already has a public page here:

[vehicle_url]

If it is useful as a shareable record for buyers, I can also attach it to a
dealer page for [handle]. Happy to walk through it.

Skylar
nuke.ag

Do not send this automatically. Leave `[handle]`, the vehicle line, and the
URL as they came from the function. If `vehicle_url` is null, skip the row
until a public page exists. If `reachable` is not true, do not send;
location alone is not an address.

## Applying the migration

This migration is not applied to the live project by landing the file on a
branch. Do not run it by hand against production unless you intend to create
the objects there.

If this pull request is merged to `main`, the **Supabase Deploy** GitHub
Action (`.github/workflows/supabase-deploy.yml`) will apply new files under
`supabase/migrations/` to project `qkgaybvrernstplzjaam` automatically. That
is the usual apply path. To apply only this file without a merge, run the
SQL in `20261201030000_aeo_new_dealers_weekly.sql` as a superuser / postgres
on that project (it is additive: `CREATE OR REPLACE FUNCTION` / `VIEW` and
grants). To revert: drop the view, then the two functions, as named in the
migration header.

The objects do not need a frontend deploy.

## Scheduling

Do not add `pg_cron` until the migration has been applied and a week has
been reviewed by hand. After that, either:

- a Monday routine that runs `aeo_new_dealers_weekly(NULL)` as `service_role`
  and leaves a CSV or draft list for Skylar, or
- `pg_cron` (postgres role) calling the same function, writing output
  somewhere an agent can pick up — still no send.

Watch `aeo_new_seller_weekly_rates` for a stable dealer count (recent
complete weeks have been in the low thirties of new BaT dealers). A sudden
zero on BaT is an ingest problem, not an empty market. A continued zero on
Cars & Bids is the known ingest gap after 19 Oct 2026.
