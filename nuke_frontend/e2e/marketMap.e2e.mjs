// The market map draws its makes wherever a link lands on it. On 2026-12-31 every read of /explore answered and the page said the map could
// not be read: its box was 0 px high. No unit test sees a box, so this one looks. Every external request is answered by mockSupabase.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { createRequire } from 'node:module';
import { startDevServer } from './devServer.mjs';
import { mockSupabase } from './mockSupabase.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const family = (brand, name, usd) => ({
  brand, brand_usd: usd, brand_rank: 1, family_key: `${brand}-${name}`, family: name, families: 1, usd, usd_12m: usd, usd_prior_12m: usd,
  sold: 40, sold_any: 40, offered: 50, dated: 40, sold_12m: 40, sold_prior_12m: 38,
});
const rows = [family('Porsche', '911', 9e6), family('Ferrari', '308', 5e6), family('Ford', 'Mustang', 4e6), family('Chevrolet', 'Corvette', 3e6)];
const readers = {
  treemap_brand_family_map: rows,
  treemap_brand_families: ({ p_brand }) => rows.filter((r) => r.brand === p_brand),
  treemap_brand_market: rows.map((r) => ({ name: r.brand, count: r.sold, value: r.usd, usd: r.usd, usd_12m: r.usd_12m, sold_12m: r.sold_12m, sold_prior_12m: r.sold_prior_12m })),
};
let server, browser;
before(async () => {
  server = await startDevServer(Number(process.env.E2E_PORT ?? 5454));
  browser = await chromium.launch({ headless: true });
});
after(async () => {
  await browser?.close();
  server?.stop();
});

// a low window stands in for the chart and the movers around the map, which are empty here
for (const [where, width, height] of [['/explore', 1280, 420], ['/explore', 390, 420], ['/', 1280, 420], ['/', 390, 420]]) {
  test(`the market map draws its makes at ${where}, ${width} px wide`, async () => {
    const ctx = await browser.newContext({ viewport: { width, height } });
    try {
      await mockSupabase(ctx, { readers });
      const page = await ctx.newPage();
      await page.goto(server.base + where);
      const map = page.locator('.brand-family-map');
      await map.waitFor({ timeout: 30_000 });
      assert.equal(await map.locator('.brand-family-map__brand').count(), 4);
      const box = await map.boundingBox();
      assert.ok(box.height >= 320 && box.width >= width - 40, JSON.stringify(box));
      assert.equal(await page.getByText('could not be read').count(), 0);
    } finally {
      await ctx.close();
    }
  });
}
