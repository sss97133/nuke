
---

## BUILD STATUS (2026-07-19, done autonomously)

- **`demand_signal` table LIVE** — the demand axis substrate (entity, source, metric, value, geo, period, method, observed_at, trust). Carries source DNA per the platform law; empty until a source flows.
- **`demand-search-console` edge fn DEPLOYED but INERT** — pulls GSC Search Analytics (query × week, 16-mo window), matches queries to org entities by name, lands `demand_signal` rows at trust='verified'. Returns `{configured:false}` and writes nothing until the refresh token exists — no fabricated data.

### YOUR one-time steps to turn it on
1. The L'Officiel Google account that owns the **verified** Search Console property for `lofficielstbarth.com` grants OAuth once (scope `webmasters.readonly`, using the existing GOOGLE_CLIENT_ID/SECRET) → yields a refresh token.
2. `supabase secrets set GSC_REFRESH_TOKEN=<token>` (project qkgaybvrernstplzjaam).
3. Confirm `GSC_PROPERTY` matches the exact property string.
Then I add the weekly pg_cron and the first real demand data flows.

### After that, next increments (mine)
- Trends API alpha application (you apply; free) → `demand-trends` fn on the same shape.
- DataForSEO bridge (optional, $50 key) → ~150-brand source-market watchlist at geo='US'/'FR' (trust='proxy', never labeled island).
- The **Demand×Embedding matrix**: join `demand_signal` × `v_org_authentication` → the ranked pitch list on the production floor + the advertiser one-pager.
