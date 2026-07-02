# The Partner API — shapes and sizes

*L'Officiel Concierge · the inventory port · 2026-07-02*

The API is not one integration. It is a **ladder of ports** matched to two axes:
the merchant's technical sophistication, and their position on the scarcity
spectrum. Every rung lands in the same organ (`concierge_products`) with source
DNA; **confidence determines how far a product travels the pipeline**:

```
T3 hearsay        → may inform, never shown priced
T2 merchant_site  → DISPLAYED with provenance + date; never bindable
T1 partner_feed   → displayed fresh; bindable IFF mandate = sell + fresh window
```

A product may be SHOWN while stale but never SOLD while stale — the item-level
twin of the quote bind gate, enforced by `concierge_product_bindable()`
(fresh ≤ 7d, T1, live, priced, connection status=connected, mandate=sell).

## The rungs

**0 — Zero-touch (we already did it).** The agent scrapes their public
surface; T2, display-only. This is the cold-start state of the whole island:
the store is already in the mirror before anyone talks to them. The pitch is
not "integrate with us" — it's "you're already here; claim it."

**1 — One-tap consent.** They sign the mandate (display → quote → sell). No
technical work: their existing feed (Shopify `products.json`, Admin API token
with `read_products` — 5 minutes in their back office) becomes a T1
connection. A sell mandate flips their catalog to *orderable* in the app.
This is the Shopify-back-office connect the operator described.

**2 — Push API.** Their systems push line sheets, price updates, allocations
to `concierge-partner` in real time. For sophisticated ops: hotel boutiques,
galleries with inventory systems, brands with ERPs.

**3 — AI input agent.** For the long tail with NO digital back office (most
of Gustavia's independents): photograph the rack, the line sheets, the
invoices — the vision agent builds the inventory FOR them. The AI is the
employee that would otherwise spend a season keying a catalog into Shopify.
This is the rung that makes Shopify look outdated: their catalog is *born
inside the house* and they never do data entry. (Pipeline exists: the same
capture→cascade discipline as the mainframe's photo organ.)

**4 — Gated port (the Chrome Hearts shape).** `access_tier = gated`,
password-locked, never on public surfaces, allocation-managed. For the
oversubscribed head of the market the API is NOT demand generation — they are
drowning in demand. It is **allocation, continuity, and discretion**: client
continuity across sales people, house-vouched introductions, caliber-matched
ephemeral offers. Structural respect for scarcity only elevates them.

## The scarcity spectrum (Jenny's signal, decoded)

"They'd never allow it — their sales people can't keep anything on the
shelves" is not a rejection; it is the requirements document. For a saturated
brand the system's value inverts: not *more* requests, but coherence across
the request chaos they already have. The build answer is the **empty gated
room**: the port exists, shaped like them, holding nothing of theirs until
they ask. No CH data is ingested anywhere. When the relationship converges
(restaurant launch this season, magazine participation, the services history)
the room is already there.

**Blind signal:** a client whose on-device pattern shows multi-store Gustavia
walks needs no CH data to be understood. The comprehension is built from what
Apple gives us on-device, stays house-side, and is never exposed to any
provider. The CH-shaped hole in a client's profile fills from the *client's*
side. Utility stays in place; nobody is erased; nothing is scraped.

## Rhizome over tree

Traditional inventory is arborial: category trees, SKU hierarchies, one store
one catalog. The organ is rhizomatic: each product is a node carrying its own
DNA (source, method, observed_at, trust, provenance) that connects laterally —
to client caliber, to demand briefs, to activations, to cross-store baskets,
to walking patterns. On top of that mesh the house runs an exchange: order
filling (client wants X → bindable X exists), order MAKING (demand briefs =
the bell; partner activations = the answering offers), and the curated
salesperson-client relation.

Every product accrues its own record — loupe opens, briefs matched, quotes,
orders. The merchant's `status` mirror returns metrics they have never had:
what the island actually wants. *What does a store even need to be? The data
will tell.*

## What exists now (shipped 2026-07-02)

- `concierge_partner_connections` + `concierge_partner_sync_runs` (RLS-dark,
  service-role organ), Vault-held credentials, mandate + access-tier on the
  connection, consent as DNA.
- `concierge-partner` edge function: `register` / `sync` / `status`.
  Shopify driver (Admin API + public feed), supersede-never-overwrite,
  delist→retire, partial-pull guard, batch landing.
- `concierge_product_bindable()` — the sell gate.
- Live: 4 connections (Calypso, Lolita Jaca, Poupette, MC2 St Barth),
  9,773 live products across 33 orgs; T1 6,607 / T2 3,166.

## Queued

- Push-API rung (scoped partner tokens, not the house door).
- AI-input-agent rung productized (capture → catalog).
- Bind-gate extension: product orders as structured quote lines.
- Merchant-facing mirror page (the `status` action rendered).
- Metrics accrual columns (loupe opens, matches, orders) on products.
