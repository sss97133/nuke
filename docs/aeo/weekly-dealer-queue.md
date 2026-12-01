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
Website, email and phone are copied only from an exact
`organizations.name` / `business_name` or `bat_seller_monitors.seller_username`
match. Otherwise `contact_status` is `needs_enrichment` and those columns
are null. Nothing is invented.

## Weekly flow

1. **Query.** As `service_role` (or postgres), run
   `SELECT * FROM public.aeo_new_dealers_weekly(NULL);` on Monday after the
   UTC week rolls, or pass last Monday's date to close a completed week.
2. **Queue.** Keep the result in a sheet or CSV. Do not insert it back into
   Postgres unless a later, separate decision adds a queue table.
3. **Draft.** For each row, fill the note below. If
   `contact_status = 'needs_enrichment'`, find a real website or email first;
   do not send a note with no address.
4. **Send.** Skylar sends. No agent, cron job, or function sends mail.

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
until a public page exists.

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
