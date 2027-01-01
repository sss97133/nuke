# Nuke Asset Advisor (MCP)

Read-only, citation-first MCP surface for physical assets (vehicles first). Any MCP client can install it in one step and get answers that carry sources, event dates, and confidence.

**Endpoint:** `https://nuke.ag/mcp/advisor`  
**Also:** `https://nuke.ag/api/mcp?surface=advisor` or header `x-nuke-surface: advisor`  
**Account connector:** `https://nuke.ag/mcp`, served by `nuke-mcp`: these six tools and four for a signed-in person's own cars

## One-line install

Remote Streamable HTTP. No credential is needed. A visitor (no credential, or one that is not an active admin's) gets the six tools in the public scope (`advisor/public.ts`, gate in `index.ts`: `ADVISOR_PUBLIC_TOOLS` and `isPrivilegedCaller`): vehicles reads see `is_public` rows only, private observations are dropped, nothing is written, no photo analysis runs, `evaluate_listing` reads Bring a Trailer listing pages only, and internal flags are mapped to plain language. The service key or an active admin gets the full answer:

### Claude Code

`.mcp.json` or Claude Code MCP settings:

```json
{
  "mcpServers": {
    "nuke-asset-advisor": {
      "url": "https://nuke.ag/mcp/advisor"
    }
  }
}
```

### Cursor

`.cursor/mcp.json`:

```json
{
  "mcpServers": {
    "nuke-asset-advisor": {
      "url": "https://nuke.ag/mcp/advisor"
    }
  }
}
```

### Claude Desktop

`~/Library/Application Support/Claude/claude_desktop_config.json` (HTTP MCP when supported by your Desktop build):

```json
{
  "mcpServers": {
    "nuke-asset-advisor": {
      "url": "https://nuke.ag/mcp/advisor"
    }
  }
}
```

If your client only supports stdio, use a Streamable HTTP bridge, for example:

```json
{
  "mcpServers": {
    "nuke-asset-advisor": {
      "command": "npx",
      "args": ["-y", "mcp-remote", "https://nuke.ag/mcp/advisor"]
    }
  }
}
```

ChatGPT / Grok Bot / other agents: add a custom MCP connector pointing at `https://nuke.ag/mcp/advisor`.

## Tools (6)

| Tool | Job |
|---|---|
| `find_asset` | Find by VIN, listing URL, or year/make/model text |
| `get_asset` | Identity, price facts, coverage, and sale/relist history |
| `get_comps` | Variant-matched confirmed sales with source URLs and dates |
| `value_asset` | Value range from recent same-asset sale and comps (confidence capped at 0.6) |
| `evaluate_listing` | **Hero tool** — listing URL → verdict, value range, prior sales/relists, top comps, red flags |

History, coverage, and field provenance are folded into `get_asset` / response metadata. No `find_listings`, write, admin, shop, SQL, or legacy catalog tools on this surface. The handlers read through the service client; a visitor's call runs through the public scope (`advisor/public.ts`), which narrows every `vehicles` read to `is_public = true`, drops private observations, refuses writes and edge calls, and maps internal flags to plain language. Cars & Bids and Mecum listing URLs are refused for every caller with a "Bring a Trailer only for now" message. Requests without a credential get a best-effort per-IP rate limit.

## Evidence envelope

Every tool returns MCP `content` (JSON text) and `structuredContent` matching `outputSchema`:

- `claims[]` — each has `field`, `value` (or `"not recorded"`), `confidence`, `confidence_basis`, `citations[]`
- `citations[]` — `source_name`, `source_url`, `observation_id`, `event_time`, `ingested_at`, `is_superseded`
- `confidence_basis` — `claim_score` \| `consensus` \| `source_trust` \| `estimate_model` \| `none`  
  When the stored observation score equals source trust, basis is `source_trust` (honest about the current data).

## Sample (Karmann Ghia BaT sale)

Request:

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "tools/call",
  "params": {
    "name": "get_history",
    "arguments": {
      "asset_id": "14123fbf-7eb6-4dd6-b0ca-bbc83db06a28",
      "asset_type": "vehicle"
    }
  }
}
```

Response shape (abridged — full sample in `supabase/functions/mcp-connector/fixtures/advisor-sample-response.json`):

```json
{
  "asset_type": "vehicle",
  "asset_id": "14123fbf-7eb6-4dd6-b0ca-bbc83db06a28",
  "tool": "get_history",
  "claims": [
    {
      "field": "event.… .final_price",
      "value": 21000,
      "confidence": 0.9,
      "confidence_basis": "claim_score",
      "citations": [
        {
          "source_name": "Bring a Trailer",
          "source_url": "https://bringatrailer.com/listing/1974-volkswagen-karmann-ghia-coupe-5",
          "observation_id": null,
          "event_time": "2024-07-07T20:31:26.000Z",
          "ingested_at": null,
          "is_superseded": false
        }
      ]
    }
  ]
}
```

Note: a listing observation for the same car can have `observed_at` / `ingested_at` in 2026 (scrape) while `structured_data.sold_at` / event `sold_at` is `2024-07-07`. The advisor never promotes scrape time to `event_time`.

## Deploy

This surface lives inside `supabase/functions/mcp-connector` (same CAPABILITY_MAP owner as `/mcp`). After merge, the usual `supabase-deploy` workflow publishes the function. Vercel already rewrites `/mcp/:path*` to the connector, so `/mcp/advisor` needs no new rewrite.

Sample request/response (Karmann Ghia BaT sale): `fixtures/advisor-sample-response.json`.

## budget_options

`budget_options { budget_usd, limit? }` ranks make x era segments whose typical all-in cost (hammer + 5% buyer fee capped $7,500 + $1,800 enclosed transport + $600 paperwork) is 45-100% of the budget. Data: `market_segment_stats` (latest run). Market temperature comes from `market_signal` as a heating/cooling/flat label only (the timing model failed its backtest gate). Options, not financial advice.

## Comps: hard variants

A comp must carry the same hard-variant tags as the subject (`hardVariantTags` in `advisor/variants.ts`, read from title / model / URL only): RS, GT2, Turbo S, Weissach, Clubsport, Speedster, Cup, **RUF** (RUF-built or RUF-modified), and **engine_swap** (`<engine>-Powered`, `-Swapped`, `engine swap` in the title). A swapped car with no swapped comps gets no value range ("not recorded") rather than a stock-car band.

## Regression harness

`advisor/regression/run_bat_regression.ts` scores 20 fixed BaT URLs against goldens, read-only (see the file header). `--public` scores the answer a visitor gets (public scope + public answer); `--remote https://nuke.ag/mcp/advisor` scores the deployed function (it sends no credential, so it exercises the public path once deployed).
