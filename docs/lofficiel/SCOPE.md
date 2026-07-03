# L'Officiel Concierge — Scope

*The engine is Nuke's entity→delivery spine wearing a tux. Vehicles were the
proving ground; the island is the market. Testimony in (captures, whispers,
feeds) → builds out (trips, purchases) → every joint drillable → the house's
labor is itself testimony, which makes the money auditable and the moat
compounding. This file is the map; SCHEMA_LAW §10 governs how we fork the
grammar without polluting vehicle land.*

## The eight workstreams

| # | Name | What it is | State |
|---|------|-----------|-------|
| 1 | **The Mirror** | island as entity graph w/ provenance (orgs, products, prices, stories, imagery) | strong skeleton; deep on ~46 orgs, 10.8k live products |
| 2 | **The Ask** | intent capture: map → loupe → dossier → selection; the on-device composer | good |
| 3 | **The Darkroom** | grounding engine: need tree, claims w/ DNA, bind gate, quotes | built, attack-tested |
| 4 | **The Thread** | client request lifecycle, re-enterable, live status | heartbeat live; return stroke now real |
| 5 | **The House** | operator side: board, propose, whisper, witnessed labor | **live** (concierge-house + HouseView) |
| 6 | **The Port** | partner ladder scrape→consent→push→AI→gated; invitations, sync, Vault | live, 4 connections |
| 7 | **Voice & Pulse** | composed copy (no hardcoded statements); the whisper organ | live; pulse fed via console |
| 8 | **Discretion** | on-device comprehension, anon whale, gated tiers, reveal-by-consent | half-real |

## The organs (SCHEMA_LAW §10 — grammar copied, vehicle land untouched)

- `concierge_products` — item-level profiles, DNA, access_tier (public/member/gated)
- `concierge_partner_connections` / `_sync_runs` / `_invitations` — the Port
- `concierge_quotes` (+ bind gate) — the Darkroom's output; payable-gated
- `concierge_trip_events` — timeline grammar: story + witnessed labor + money + evidence
- `concierge_fulfillment_milestones` — transfer grammar: evidenced state machine per quote
- `concierge_pulse` — the whisper: dated, sourced, windowed, caliber-fit
- `concierge_price_observations` + `concierge_product_bindable()` — price integrity

Commons shared (by identity, not shape): `organizations`, auth/users, `vault`,
`agent_registry`/`agent_tasks`, `publications`/`publication_pages`,
`user_observations`, `geocoding_cache`. Fork-ready: concierge tables FK only
into the commons; the slice lifts out with a schema-filtered dump.

## The loop (now closed, end to end)

1. Client speaks → composer → brief → **Darkroom** grounds → **quote** lands.
2. Client sees it in **The Thread** (tray), live status.
3. House opens **HouseView** (key in Keychain) → **board** shows the request.
4. House calls the venue → **Confirm & Propose** (spoken price, minutes worked).
5. Organ writes a **trip event** (witnessed labor = commission evidence),
   stands up the **milestone ladder**, flips quote → `proposed`.
6. Client's thread shows "proposal ready." (Binding stays the gate's law —
   `proposed` moves no money; deposit/settle are later rungs.)

## Next builds (highest leverage first)

1. **The Thread as one conversation** — collapse quotes/requests/agent into a
   single surface of grounded cards the client can talk into (the WhatsApp-to-
   Philippe interface, with an engine under it).
2. **Deposit + settle rungs** — the money path: Stripe on the `deposit` and
   `settle` milestones, gated by `concierge_product_bindable` / the quote gate.
3. **Anticipation pushed** — APNs; a standing query over brief + comprehension
   + pulse that reaches the client before they ask.
4. **The Statement** — end-of-trip artifact, every line drillable to its
   receipt + confirmation; the honest invoice for the house's commission.
5. **The capture metabolism** — the capture fork pointed at the island:
   menu boards, receipts, posters cascade into products/prices/pulses.

## His hands (levers only Skylar/Philippe can pull)

- ASC app record + API key → TestFlight (ends cable installs)
- First sell-mandate signature (Goldfinger: 2,095 pieces staged)
- Real whispers into the console ("Select tonight, world cup, packed")
- Meta app registration → Instagram connection rung
- The house key handed to Philippe's device
