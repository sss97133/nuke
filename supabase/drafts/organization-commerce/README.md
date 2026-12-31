# Organization inventory and editorial releases

This local prototype lets a shop count a unit, link an authorized Shopify location and work with the holder of a private asset. A separate publisher can draft a caption from a released brief. One holder can follow the same unit across organizations. A stock change does not establish a sale, title, custody or market value.

## Run the contract

From this directory, use PostgreSQL 17 tools, a PostgREST executable, Python 3 and Node with the repository's installed `jose`. Tested with PostgREST 16.8 and Node 25.4.

```sh
TEST_POSTGREST=/path/to/postgrest ./run.sh
./run.sh --sql <<'SQL'
select * from commerce.my_organizations();
SQL
```

The second command uses an unsigned session and returns no organizations. The full run signs short-lived local identities, starts PostgREST on loopback and exercises HTTP requests against a disposable cluster. It also runs the adapter tests with recorded shapes and synthetic responses. No cloud account is needed. The cluster is removed on exit. `TEST_JOSE` and `TEST_LIBPQ` override the local module path and macOS library directory. Set `COMMERCE_TEST_OUTPUT` to an existing private directory to save the route inventory and example holder timeline as JSON.

`00_fixture.sql` reuses Nuke's asset role fixture and holder migration. Other upstream tables are minimal stand-ins. Everything here runs outside the deployment paths. Never apply the fixture to a shared database.

## What a client can do

PostgREST exposes only `commerce`. PostgreSQL grants determine accessible objects and columns. Row policies and checked functions evaluate current membership and releases on each request. Use `GET /rpc/my_organizations` to decide which actions to show. The OpenAPI document can list verbs that actual requests cannot use. The role assignment below is a proposal for the exercise.

| Identity | Available actions |
| --- | --- |
| Active business owner or verified owner, co-founder or manager | Count, link an unlisted position, map a partner variant and reconcile a count. Can edit released briefs. |
| Verified employee | See the shop's inventory, enter a count and read its history. |
| Verified photographer or moderator | Read the organization's released briefs and submit caption versions. |
| Qualified holder | Grant or withdraw permission per unit and purpose, approve a caption revision and read a private event history. |
| Service worker | Ingest verified levels, lease and finish updates, attach observed publication receipts. |
| Anonymous, expired, pending or self-claimed member | No organization access through that relationship. |

A verified contributor needs an active human assignment, dates in range, a distinct verifier and an owner approval or document check. Permissions in one organization confer no rights in another.

### Record a count

1. Read `/rpc/stock_catalog?p_organization_id=<org>` or start with an unlisted unit. Send `Prefer: return=representation` on writes.
2. `POST /inventory` with a unique shop stock key, a physical location and an explicit form. Use the actual organization ID returned by the directory.

```json
{
  "organization_id": "20000000-0000-4000-8000-000000000001",
  "stock_key": "bin-4",
  "product_name": "Sealed packs",
  "form": "sealed_pack",
  "basis": "shop_stock",
  "location": "Front counter",
  "quantity": 5,
  "reason": "Opening count"
}
```

3. `PATCH /inventory?id=eq.<id>` with `{"quantity":4,"revision":2,"reason":"Physical count"}`. Always check that exactly one row changed. A stale revision yields HTTP 409. An inaccessible row can yield an empty result.
4. Read `/inventory_events?inventory_id=eq.<id>&order=revision`. Bind a product in a separate manager update with `product_id` and the next revision. A known `stock_form` must match. Titles never determine the form.

Serialized assets have at most one positive position. A slab always needs an asset ID. A personal or consigned unit needs an inventory release with that exact basis. The signer of a personal release must also be an active proprietor. `/rpc/inventory_permissions` returns eligible units to stock staff. When a later authorized shop takes a new count, an inaccessible prior allocation can be archived without changing its last count.

### Connect inventory

The trusted connector supplies `inventorySync` with one configured shop, a connection ID, a signing secret and two transports. The adapter takes no credentials from a client. `catalogPage(locationId, after)` reads one [Admin variant page](https://shopify.dev/docs/api/admin-graphql/latest/queries/productVariants) and reports the next cursor. It distinguishes missing, untracked and zero quantities. Pass variant observations to the existing partner writer. The adapter never inserts products on its own.

A manager selects an eligible product from `/rpc/shopify_variants` and creates a `/shopify_links` row for the inventory position, connection, variant, item, location and authority. Treat provider IDs as decimal strings. The fixture proposes `inventory_read` and `inventory_write` consent flags and `shopify_variant_id`, `inventory_item_id` and optional `stock_form` in product provenance. A public catalog entry cannot authorize a link.

- `shopify` authority applies a verified level to the position and prevents staff from overwriting the count.
- `local` authority requires a sell mandate and explicit write consent. A matched baseline permits an atomic local count and queued operation. `sendNext()` uses an expiring lease, the same operation key on retry and [inventorySetQuantities](https://shopify.dev/docs/api/admin-graphql/latest/mutations/inventorySetQuantities) with the previously observed count. The worker checks the adjustment receipt separately from later observations.
- `receive(rawBody, headers)` validates the [webhook](https://shopify.dev/docs/apps/build/webhooks/subscribe/https) before calling the service RPC. `refresh` reads the specific variant and location. A fresh read can confirm an unchanged provider timestamp after an unsuccessful attempt.
- Review `/rpc/shopify_state` and `/shopify_operations`. A manager can submit the current inventory ID, revision and delivery ID to `/rpc/reconcile_shopify_level` to adopt a fresh count. Prior worker results survive. Reconciliation never sends the count back to the provider.

### Release one caption

The holder calls `/rpc/grant_access` with an asset, recipient organization, terms, expiry, `p_purpose="caption"` and a brief. The editor reads `/permissions` and inserts immutable `/content_versions`. Only the signer can insert `/content_approvals` for the latest version. A separate `social_posts` observation must match that version, connection, channel and time before the worker records a publication. The worker never posts content. `/rpc/revoke_access` ends access. `/rpc/my_asset_events` preserves the signer's history while they remain the qualified holder.

## Deployment boundaries

No client, hosted schema, identity, connection, subscription, posting service or stock has been changed. A live implementation still needs reviewed role and consent mappings, authorized catalog ingestion, location and variant mappings, a credentialed worker with provider tests and a reviewed migration. Resolve disconnected or replaced links before resuming stock synchronization. Payment, order fulfillment, opening a sealed unit and transfer of ownership are separate events outside this exercise.
