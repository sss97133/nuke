# St Barth — Human Capital Flow Model

*A first-order simulation of the human throughput the concierge sits inside.
Business counts are REAL (our `organizations` mirror, 2026-07-03). Flow
coefficients are grounded in St Barth macro facts and MARKED by confidence —
this is a model to reason with, not a measured census. Every number is a
knob; refine as real observations land.*

## The two populations

The island runs on two human flows that meet at every transaction:

- **THE SERVED** — visitors arriving to consume the island.
- **THE SERVING** — the labor that produces it (staff, crew, technicians).

The concierge sits at the **joint** between them. That joint is the product.

## The businesses (REAL — our mirror)

| Category | Orgs | Concierge-facing? |
|---|---|---|
| construction | 198 | indirect (villa upkeep) |
| maison (home services) | 196 | yes — villa staff, pools, gardens |
| tourisme (villas, hotels, charter) | 183 | **core** |
| boutiques | 182 | **core** |
| santé | 156 | wellness slice |
| administrations | 140 | no |
| restaurants-soirée | 118 | **core** |
| véhicules | 49 | yes — transport |
| communication | 41 | partial |
| alimentation-boissons | 39 | yes — provisioning |
| écoles | 36 | no |
| urgences | 13 | no |
| (uncategorised) | 370 | mixed |
| **Total catalogued** | **1,721** | ~800 concierge-facing |

## Macro anchors (St Barth, confidence-flagged)

| Anchor | Value | Conf |
|---|---|---|
| Resident population | ~10,000 (25 km²) | HIGH |
| Rental villas (active) | ~450–600 | MED |
| Hotel rooms (island-wide) | ~600 | MED |
| Real restaurants | ~70–90 | HIGH |
| High season | ~Dec–Apr (~150 peak days) | HIGH |
| New Year apex — yachts anchored | ~600–800 | MED |
| Booking events / season | **~30k** (Skylar's own figure) | HIGH |

## THE SERVED — visitor throughput

Overnight bed capacity at peak:
- Villas: ~500 × ~4 br × ~2 = **~4,000 beds**
- Hotels: ~600 rooms × ~2 = **~1,200 beds**
- **Peak overnight visitor population ≈ 5,000–6,000** (≈ half the resident count, arriving in ~6-person parties)

Season throughput:
- Villa-weeks: ~500 villas × ~16 high-season weeks ≈ **~8,000 villa-weeks**
- Hotel bookings: ~600 rooms × ~150 nights ÷ ~4-night stay ≈ **~22,000 room-stays**
- Sum ≈ **~30,000 booking events** ✓ (matches Skylar's anchor — the model is calibrated)
- At ~6 guests/villa party + ~2/hotel room → **~70,000–100,000 overnight guest-stays / season**

Per-business consumption flow (peak season, order-of-magnitude):
- **Dining:** ~80 restaurants × ~150 covers/day × ~150 days ≈ **~1.8M covers / season**
- **Retail:** ~182 boutiques × ~50 walk-ins/day × ~150 days ≈ **~1.4M shopper-visits / season**
- Plus day-trippers from St-Martin: **~1,000–3,000/day** in peak (not overnight; pure dining/retail load)

## THE SERVING — the labor pyramid

Workforce implied by the real org counts × typical staffing:

| Segment | Orgs × staff | Workers |
|---|---|---|
| Restaurants | 118 × ~15 | ~1,770 |
| Villa staff (chef/house/pool/garden) | ~500 villas × ~3 | ~1,500 |
| Construction | 198 × ~8 | ~1,600 |
| Home services | 196 × ~4 | ~780 |
| Boutiques | 182 × ~3 | ~550 |
| Transport / charter crew | ~49 × ~4 + boats | ~600 |
| Health / wellness | 156 × ~3 | ~470 |
| **Yacht crew (transient, NYE peak)** | ~700 × ~5 | **~3,500** |
| **Serving population (peak)** | | **~10,000–12,000** |

## The insight — the sheer numbers

1. **The serving population ≈ the resident population.** In peak season the
   island roughly **doubles** — ~10k residents + ~10k seasonal labor + ~5–6k
   overnight guests + day flow. ~25 km² holds ~25,000+ humans at New Year.

2. **Every UHNW party sits atop a labor pyramid of dozens.** A 6-guest villa
   week touches: villa staff (~3) + chef + 2–3 restaurants (~15 each) +
   boutique staff + driver + charter crew + provisioning. **One party ≈ 30–50
   individual workers touched in a week.** Multiply by ~8,000 villa-weeks.

3. **Millions of discrete service touchpoints per season** (~1.8M covers +
   ~1.4M retail visits + rides + deliveries) flow through ~800 concierge-facing
   businesses — and today they are coordinated by **phone calls and WhatsApp**.
   No clearing layer exists. That absence is the entire opportunity.

4. **~30,000 booking events** is the transaction spine — small enough that the
   whole island's booking graph is a modest table, large enough that no single
   provider (WIMCO's staff "would cave") can hold it. The concierge is the
   coordination layer over a market whose serving side equals its population.

## What this reframes for the build

- **Scale is small in rows, vast in touchpoints.** ~1,700 businesses, ~30k
  bookings, ~10k workers — all fit in the mainframe trivially. The value isn't
  volume; it's sitting at the joint no one else occupies.
- **The labor pyramid IS the graph.** Every worker touched is an entity;
  witnessed labor (trip events) is how the concierge's own value — and its
  commission — becomes auditable. The serving side is not overhead; it's the
  substrate of trust.
- **Next model refinement (when observations land):** replace coefficients
  with measured throughput per org (covers from partner feeds, villa turns
  from the booking spine, walk-ins from capture). This doc is the v0 prior;
  the system's job is to make each knob a measurement.
