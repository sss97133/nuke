// Public browsing + a private synthetic account. Every external request is intercepted by mockSupabase.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { createRequire } from 'node:module';
import { startDevServer } from './devServer.mjs';
import { MOCK_HOST, mockSupabase, persona } from './mockSupabase.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const owner = persona('00000000-0000-4000-8000-000000000035', 'collector');
const car = {
  id: '00000000-0000-4000-8000-000000000042',
  year: 1975,
  make: 'Chevrolet',
  model: 'Silverado',
  city: 'Colorado Springs',
  state: 'CO',
  primary_image_url: null,
};
const where = '/map?view=listings&state=CO&make=GM&body=truck&year_min=1975&year_max=1976';
let server, browser;
before(async () => {
  server = await startDevServer(Number(process.env.E2E_PORT ?? 5453));
  browser = await chromium.launch({ headless: true });
});
after(async () => {
  await browser?.close();
  server?.stop();
});

async function open(who) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const requests = [];
  await mockSupabase(ctx, {
    who,
    readers: {
      map_listing_cohort: (q) => {
        requests.push(q);
        const matched = !q.p_zip;
        return {
          total: matched ? 1 : 0,
          areas: [],
          vehicles: matched
            ? [{ ...car, place_precision: 'city', source: 'classified', listing_url: null }]
            : [],
          coarse_count: matched ? 1 : 0,
          coverage_ready: true,
          next_offset: null,
          area_level: q.p_zip ? null : q.p_state ? 'county' : 'state',
        };
      },
    },
  });
  return { ctx, page: await ctx.newPage(), requests };
}

test('the map controls and cohort read start before the interactive canvas module', async () => {
  const { ctx, page } = await open(null);
  try {
    await page.addInitScript(() => {
      const observer = new MutationObserver(() => {
        if (document.querySelector('.lm-find')) {
          observer.disconnect();
          requestAnimationFrame(() => {
            window.mapControlsAt = performance.now();
          });
        }
      });
      observer.observe(document, { childList: true, subtree: true });
    });
    await page.goto(server.base + '/map');
    const timings = await page.waitForFunction(() => {
      const resources = performance.getEntriesByType('resource');
      const canvas = resources.find((r) =>
        /\/ListingCanvas(?:-[^/]+\.js|\.tsx)$/.test(new URL(r.name).pathname)
      );
      const read = resources.find((r) => r.name.includes('/rpc/map_listing_cohort'));
      if (window.mapControlsAt && canvas && read) {
        return { controls: window.mapControlsAt, read: read.startTime, canvas: canvas.startTime };
      }
    });
    const { controls, read, canvas } = await timings.jsonValue();
    assert.ok(controls <= canvas, 'Controls should have a render frame before loading graphics');
    assert.ok(read <= canvas, 'The listing read should run independently of the graphics download');
  } finally {
    await ctx.close();
  }
});

test('a ZIP stays at zero as suggested vehicles appear, and a visitor can expand the search explicitly', async () => {
  const { ctx, page, requests } = await open(null);
  try {
    await page.goto(server.base + where + '&county=08041');
    await page.getByRole('searchbox', { name: 'Search map' }).fill('90210');
    await page.getByRole('button', { name: 'Search', exact: true }).click();
    await page.getByText('No recorded listings match these filters.').waitFor();
    const prompt = page.getByRole('button', { name: 'Search nationwide' });
    await prompt.waitFor();
    const exact = requests.find((q) => q.p_zip === '90210');
    assert.ok(exact);
    assert.equal(exact.p_state, undefined);
    assert.equal(exact.p_county, undefined);
    const suggestions = page.getByRole('region', { name: 'Suggested vehicles' });
    const suggestedSave = suggestions.getByRole('link', { name: 'Sign in to save 1975 Chevrolet Silverado' });
    await suggestedSave.waitFor();
    await suggestions.getByText('Across the United States · Same vehicle and date filters').waitFor();
    assert.equal(await page.getByRole('heading', { name: '0 vehicles', exact: true }).count(), 1);
    assert.equal(await page.locator('.lm-grid[aria-label="Matching listings"]').count(), 0);
    assert.equal(new URL(page.url()).searchParams.get('zip'), '90210');
    assert.equal(
      new URL(await suggestedSave.getAttribute('href'), server.base).searchParams.get('returnUrl'),
      new URL(page.url()).pathname + new URL(page.url()).search,
    );
    const related = requests.filter((q) => q.p_limit === 6);
    assert.equal(related.length, 1);
    for (const k of ['p_make', 'p_body', 'p_year_min', 'p_year_max']) assert.equal(related[0][k], exact[k]);
    await prompt.click();
    const save = page.locator('.lm-grid[aria-label="Matching listings"]').getByRole('link', {
      name: 'Sign in to save 1975 Chevrolet Silverado',
    });
    await save.waitFor();
    const scope = new URL(page.url());
    assert.equal(scope.searchParams.get('make'), 'GM');
    assert.equal(scope.searchParams.get('zip'), null);
    const target = new URL(await save.getAttribute('href'), server.base);
    assert.equal(target.pathname, '/login');
    assert.equal(target.searchParams.get('returnUrl'), scope.pathname + scope.search);
  } finally {
    await ctx.close();
  }
});

test('save, edit a plan, retain an imported discovery and remove only the explicit favorite', async () => {
  const { ctx, page } = await open(owner);
  const writes = [];
  let isFavorite = false, refuseOnce = true, notes = null, collection = null;
  let version = '2026-11-29T19:00:00Z';
  const rowId = '00000000-0000-4000-8000-000000000043';
  const reply = (route, data, total) =>
    route.fulfill({
      json: data,
      headers: total == null
        ? {}
        : { 'access-control-expose-headers': 'Content-Range', 'content-range': '0-0/' + total },
    });
  await ctx.route(
    (url) => url.origin === MOCK_HOST && url.pathname.endsWith('/user_vehicle_preferences'),
    async (route) => {
      const req = route.request(), q = new URL(req.url()).searchParams, method = req.method();
      const body = method === 'GET' ? null : req.postDataJSON();
      if (method === 'POST') {
        assert.equal(body[0].user_id, owner.id);
        assert.equal(body[0].vehicle_id, car.id);
        assert.deepEqual(Object.keys(body[0]).sort(), ['is_favorite', 'user_id', 'vehicle_id']);
        if (refuseOnce) {
          refuseOnce = false;
          return route.fulfill({ status: 503, json: { message: 'test refusal' } });
        }
        isFavorite = body[0].is_favorite;
        writes.push('save');
        return reply(route, [{ vehicle_id: car.id }]);
      }
      assert.equal(q.get('user_id'), 'eq.' + owner.id);
      if (method === 'PATCH') {
        if ('is_favorite' in body) {
          assert.equal(q.get('vehicle_id'), 'in.(' + car.id + ')');
          isFavorite = body.is_favorite;
          writes.push('remove');
          return reply(route, [{ vehicle_id: car.id }]);
        }
        assert.equal(q.get('vehicle_id'), 'eq.' + car.id);
        assert.equal(q.get('is_favorite'), 'eq.true');
        assert.equal(q.has('notes'), false);
        assert.equal(q.has('collection_name'), false);
        if (q.get('updated_at') !== 'eq.' + version) return reply(route, null);
        ({ notes, collection_name: collection } = body);
        writes.push('details');
        return reply(route, { vehicle_id: car.id });
      }
      if (q.get('select') === 'vehicle_id') return reply(route, isFavorite ? [{ vehicle_id: car.id }] : []);
      assert.equal(q.get('is_favorite'), 'eq.true');
      assert.equal(q.get('vehicles.is_public'), 'eq.true');
      return reply(
        route,
        isFavorite
          ? [{
            id: rowId,
            vehicle_id: car.id,
            vehicles: car,
            notes,
            collection_name: collection,
            updated_at: version,
          }]
          : [],
        isFavorite ? 1 : 0,
      );
    },
  );
  await ctx.route(
    (url) => url.origin === MOCK_HOST && url.pathname.endsWith('/user_vehicle_discoveries'),
    async (route) => {
      const req = route.request(), q = new URL(req.url()).searchParams;
      assert.equal(req.method(), 'GET');
      assert.equal(q.get('user_id'), 'eq.' + owner.id);
      assert.equal(q.get('interaction_status'), 'eq.saved');
      assert.doesNotMatch(q.get('select'), /notes|seller_name/);
      return reply(route, [{
        id: rowId,
        vehicle_id: car.id,
        vehicles: car,
        source_platform: 'facebook_marketplace',
        discovered_at: '2026-11-28T13:00:00Z',
      }], 1);
    },
  );
  try {
    await page.goto(server.base + where);
    const name = '1975 Chevrolet Silverado';
    const button = page.getByRole('button', { name: 'Save ' + name, exact: true });
    await button.click();
    await page.getByRole('alert').filter({ hasText: 'Couldn’t update this save' }).waitFor();
    await button.click();
    await page.getByRole('button', { name: 'Unsave ' + name }).waitFor();
    await page.getByRole('link', { name: 'Favorites', exact: true }).click();
    await page.getByRole('heading', { name: '1 favorite', exact: true }).waitFor();
    await page.getByRole('button', { name: 'Edit details' }).click();
    await page.getByLabel('Notes and plans').fill('Earlier draft');
    // A separate session saved a new plan while the editor was open.
    notes = 'Check the frame';
    version = '2026-11-29T20:00:00Z';
    await page.getByRole('button', { name: 'Save details' }).click();
    await page.getByRole('alert').filter({ hasText: 'This save changed' }).waitFor();
    await page.getByRole('button', { name: 'Close', exact: true }).click();
    await page.getByText('Check the frame', { exact: true }).waitFor();
    await page.getByRole('button', { name: 'Edit details' }).click();
    assert.equal(await page.getByLabel('Notes and plans').inputValue(), notes);
    await page.getByLabel('Notes and plans').fill('Keep the original finish. Inspect the frame first.');
    await page.getByLabel('Collection', { exact: true }).fill('Acquisition candidates');
    await page.getByRole('button', { name: 'Save details' }).click();
    await page.getByText('Acquisition candidates', { exact: true }).waitFor();
    await page.getByRole('button', { name: 'Unsave ' + name }).click();
    await page.getByRole('heading', { name: '0 favorites', exact: true }).waitFor();
    await page.getByRole('link', { name: 'Saved discoveries' }).click();
    await page.getByRole('heading', { name: '1 saved discovery', exact: true }).waitFor();
    await page.getByRole('button', { name: 'Save ' + name, exact: true }).click();
    await page.getByRole('button', { name: 'Unsave ' + name }).waitFor();
    await page.getByRole('link', { name: 'Favorites', exact: true }).click();
    await page.getByText('Keep the original finish. Inspect the frame first.').waitFor();
    assert.deepEqual(writes, ['save', 'details', 'remove', 'save']);
    const back = page.getByRole('link', { name: '← Listing map' });
    assert.equal(await back.getAttribute('href'), where);
    await page.goto(server.base + where + '&zip=90210');
    const suggested = page.getByRole('region', { name: 'Suggested vehicles' });
    await suggested.getByRole('button', { name: 'Unsave ' + name }).click();
    await suggested.getByRole('button', { name: 'Save ' + name, exact: true }).click();
    await suggested.getByRole('button', { name: 'Unsave ' + name }).waitFor();
    assert.equal(await page.getByRole('heading', { name: '0 vehicles', exact: true }).count(), 1);
    assert.equal(new URL(page.url()).searchParams.get('zip'), '90210');
    assert.deepEqual(writes.slice(-2), ['remove', 'save']);
  } finally {
    await ctx.close();
  }
});

test('fifty imported saves page once each across tied and missing dates without creating favorites', async () => {
  const { ctx, page } = await open(owner);
  const sameDay = '2026-11-28T13:00:00+00:00';
  const rows = Array.from({ length: 50 }, (_, i) => {
    const id = '00000000-0000-4000-8000-' + String(i + 100).padStart(12, '0');
    return {
      id,
      vehicle_id: id,
      discovered_at: i < 30 ? sameDay : null,
      vehicles: { ...car, id, model: 'Truck ' + (i + 1) },
    };
  });
  const cursors = [];
  await ctx.route(
    (url) => url.origin === MOCK_HOST && url.pathname.endsWith('/user_vehicle_discoveries'),
    async (route) => {
      const req = route.request(), q = new URL(req.url()).searchParams;
      assert.equal(req.method(), 'GET');
      assert.equal(q.get('user_id'), 'eq.' + owner.id);
      assert.equal(q.get('interaction_status'), 'eq.saved');
      assert.equal(q.get('order'), 'discovered_at.desc.nullslast,id.asc');
      const cursor = q.get('or') ?? q.get('id');
      cursors.push(cursor);
      const start = cursor ? rows.findIndex((r) => cursor.includes(r.id)) + 1 : 0;
      if (start === 24) {
        assert.equal(
          cursor,
          '(discovered_at.lt.' + sameDay + ',and(discovered_at.eq.' + sameDay + ',id.gt.' + rows[23].id +
            '),discovered_at.is.null)',
        );
      }
      if (start === 48) assert.equal(q.get('discovered_at'), 'is.null');
      return route.fulfill({
        json: rows.slice(start, start + Number(q.get('limit'))),
        headers: { 'access-control-expose-headers': 'Content-Range', 'content-range': '0-24/50' },
      });
    },
  );
  await ctx.route(
    (url) => url.origin === MOCK_HOST && url.pathname.endsWith('/user_vehicle_preferences'),
    async (route) => {
      assert.equal(route.request().method(), 'GET');
      const q = new URL(route.request().url()).searchParams;
      assert.equal(q.get('user_id'), 'eq.' + owner.id);
      assert.ok(q.get('vehicle_id').split(',').length <= 24);
      return route.fulfill({ json: [] });
    },
  );
  try {
    await page.goto(server.base + '/map?view=favorites&pool=discoveries');
    await page.getByRole('heading', { name: '50 saved discoveries' }).waitFor();
    const more = page.getByRole('button', { name: 'Load more' });
    await more.click();
    await page.getByRole('link', { name: 'Open 1975 Chevrolet Truck 48', exact: true }).waitFor();
    await more.click();
    await page.getByRole('link', { name: 'Open 1975 Chevrolet Truck 50', exact: true }).waitFor();
    assert.equal(await more.count(), 0);
    const vehicles = await page.locator('.lm-photo').evaluateAll((links) =>
      links.map((a) => a.getAttribute('href'))
    );
    assert.deepEqual(vehicles, rows.map((r) => '/vehicle/' + r.vehicle_id));
    assert.equal(cursors.length, 3);
  } finally {
    await ctx.close();
  }
});
