// The readable public face: what a reader without JavaScript gets from /, /market, /journal and /llms.txt.
// The Gemini audit of 2026-10-15 found these routes returned a 3 KB shell with no body text, so a reader invented the rest.
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import staticAdvisorCard from '../public/.well-known/mcp.json';

const SHELL = '<!doctype html><html><head><title>Nuke</title>' +
  '<meta name="description" content="x" />' +
  '<meta property="og:title" content="x" /><meta property="og:description" content="x" /><meta property="og:url" content="x" />' +
  '<meta name="twitter:title" content="x" /><meta name="twitter:description" content="x" />' +
  '<link rel="canonical" href="https://nuke.ag" /></head><body><div id="root"></div></body></html>';

const BOARD = {
  as_of: '2026-10-16T04:47:00Z', day: '2026-10-16',
  columns: ['source', 'name', 'category', 'held_lots', 'held_at', 'population', 'population_method', 'population_confidence', 'population_at'],
  rows: [
    ['mecum', 'Mecum Auctions', 'auction', 213935, '2026-10-16T00:30:07Z', 268979, 'enumerated', 0.85, '2026-10-15T01:00:00Z'],
    ['bat', 'Bring a Trailer', 'auction', 254485, '2026-10-16T00:30:07Z', null, null, null, null],
  ],
};

const words = (html: string) => html.replace(/<(script|style)[\s\S]*?<\/\1>/g, '').replace(/<[^>]+>/g, ' ').split(/\s+/).filter(Boolean).length;

describe('public face', () => {
  beforeEach(() => {
    vi.stubEnv('SUPABASE_URL', 'https://example.supabase.co');
    vi.stubEnv('SUPABASE_ANON_KEY', 'anon');
    vi.resetModules();
  });
  afterEach(() => { vi.unstubAllEnvs(); vi.unstubAllGlobals(); });

  async function call(path: string, board: unknown = BOARD) {
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const u = String(input);
      if (u.includes('market_sources_read')) return board ? new Response(JSON.stringify(board)) : new Response('{}', { status: 500 });
      return new Response(SHELL);
    }));
    const mod = await import('../middleware');
    const res = await mod.default(new Request(`https://nuke.ag${path}`));
    return res ? { res, body: await res.text() } : null;
  }

  it.each(['/', '/market'])('%s has real text with dated, ranked source lines', async (path) => {
    const out = await call(path);
    expect(out).not.toBeNull();
    expect(words(out!.body)).toBeGreaterThan(80);
    // ranked by lots held, each count carries its day and the source total carries method, confidence and day
    expect(out!.body.indexOf('Bring a Trailer')).toBeLessThan(out!.body.indexOf('Mecum Auctions'));
    expect(out!.body).toContain('213,935 lots held (counted 2026-10-16)');
    expect(out!.body).toContain('source total 268,979 (enumerated, confidence 0.85, 2026-10-15)');
    // an unknown total is said, never filled
    expect(out!.body).toContain('Bring a Trailer: 254,485 lots held (counted 2026-10-16); source total unknown.');
    expect(out!.body).toContain('<div id="root"><main>');
  });

  it.each(['/', '/market'])('%s gives the social card the same title and description as the page', async (path) => {
    const out = await call(path);
    const tag = (attr: string, key: string) => new RegExp(`<meta ${attr}="${key}" content="([^"]*)"`).exec(out!.body)?.[1];
    expect(tag('name', 'twitter:title')).toBe(tag('property', 'og:title'));
    expect(tag('name', 'twitter:description')).toBe(tag('property', 'og:description'));
    expect(tag('name', 'twitter:title')).not.toBe('x');
    expect(tag('name', 'twitter:description')).not.toBe('x');
  });

  // 2026-11-13: index.html and the middleware had named /og-image.png since February with no such file in public/.
  // Vercel answered the request with the app shell (200 text/html), so no shared link showed a card.
  it('names only link-preview images that are in public/', () => {
    const at = (p: string) => fileURLToPath(new URL(p, import.meta.url));
    const named = ['../index.html', '../middleware.ts'].flatMap(f =>
      [...readFileSync(at(f), 'utf8').matchAll(/https:\/\/nuke\.ag\/([\w./-]+\.(?:png|jpe?g|webp|svg))/g)].map(m => m[1]));
    expect(named).toContain('og-image.png');
    expect([...new Set(named)].filter(file => !existsSync(at(`../public/${file}`)))).toEqual([]);
  });

  it('shows no number when the read fails', async () => {
    const out = await call('/market', null);
    expect(out!.body).toContain('could not be read');
    expect(out!.body).not.toMatch(/\d{3},\d{3}/);
  });

  const navigate = (path = '/') => new Request('https://nuke.ag' + path, { headers: { 'Sec-Fetch-Mode': 'navigate' } });

  it('keeps an unfamiliar shell intact and renders other public pages in full', async () => {
    const render = (await import('../middleware')).default;
    const custom = '<!doctype html><body><main>Site update</main></body>';
    let shell = custom;
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) =>
      new Response(String(input).includes('market_sources_read') ? JSON.stringify(BOARD) : shell)));
    const response = await render(navigate());
    expect(await response?.text()).toBe(custom);
    shell = SHELL;
    const market = await render(navigate('/market'));
    expect(market?.headers.get('x-nuke-board')).toBe('ok');
    expect(await market?.text()).toContain('213,935 lots held');
    const journal = await render(navigate('/journal'));
    expect(journal?.headers.get('x-nuke-board')).toBe('not-needed');
    expect(await journal?.text()).not.toContain('lots held');
  });

  it('starts discovery before a cold board finishes and delivers the same dated, public-only page', async () => {
    const render = (await import('../middleware')).default;
    const shell = SHELL.replace('</head>', '<script id="discovery-opening"></script></head>');
    let finish!: (response: Response) => void;
    const pending = new Promise<Response>(resolve => { finish = resolve; });
    let attempts = 0;
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      if (!String(input).includes('market_sources_read')) return new Response(shell);
      attempts++;
      return pending;
    }));
    const first = await render(navigate('/?tab=projects'));
    expect(first?.headers.get('x-nuke-board')).toBe('streaming');
    expect(first?.headers.get('Cache-Control')).toBe('no-store');
    const reader = first!.body!.getReader();
    const decoder = new TextDecoder();
    const head = decoder.decode((await reader.read()).value);
    expect(head).toContain('discovery-opening');
    expect(head).toContain('Nuke — a data machine for physical assets');
    expect(head).not.toContain('id="root"');

    // Closing a second navigation must not cancel the shared read.
    const other = (await render(navigate()))!.body!.getReader();
    await other.read();
    await other.cancel();
    finish(new Response(JSON.stringify({
      ...BOARD,
      rows: [...BOARD.rows, ['owner-input', 'Owner Input', 'owner', 696, '2026-10-16']],
    })));
    const rest = decoder.decode((await reader.read()).value);
    expect((await reader.read()).done).toBe(true);
    expect(rest).toContain('213,935 lots held (counted 2026-10-16)');
    expect(rest).not.toContain('Owner Input');
    const warm = await render(navigate());
    expect(warm?.headers.get('x-nuke-board')).toBe('ok');
    expect(warm?.headers.get('Cache-Control')).toContain('s-maxage=10800');
    expect(head + rest).toEqual(await warm?.text());
    expect(attempts).toBe(1);
  });

  it('finishes the navigation with the honest fallback on timeout and shares the cooldown', async () => {
    const render = (await import('../middleware')).default;
    const fetcher = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (!String(input).includes('market_sources_read')) return new Response(SHELL);
      return new Promise<Response>((_, reject) => {
        init?.signal?.addEventListener('abort', () => reject(new DOMException('timeout', 'AbortError')));
      });
    });
    vi.stubGlobal('fetch', fetcher);
    vi.useFakeTimers();
    try {
      const response = await render(navigate());
      const reader = response!.body!.getReader();
      const decoder = new TextDecoder();
      const head = decoder.decode((await reader.read()).value);
      expect(head).toContain('</head>');
      const body = reader.read();
      await vi.advanceTimersByTimeAsync(800);
      const rest = decoder.decode((await body).value);
      expect(rest).toContain('could not be read');
      expect(rest).toContain('https://nuke.ag/market');
      expect(rest).toMatch(/<\/body><\/html>$/);
      expect(rest).not.toMatch(/\d{3},\d{3}/);
      const next = await render(navigate());
      expect(next?.headers.get('x-nuke-board')).toBe('timeout');
      expect(next?.headers.get('Cache-Control')).toBe('no-store');
      expect(head + rest).toEqual(await next?.text());
      expect(fetcher).toHaveBeenCalledTimes(3);
    } finally { vi.useRealTimers(); }
  });

  it('does not hold up the homepage for coverage counts, including a stalled response body', async () => {
    const render = (await import('../middleware')).default;
    let attempts = 0;
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (!String(input).includes('market_sources_read')) return new Response(SHELL);
      if (++attempts > 1) return new Response(JSON.stringify(BOARD));
      return { ok: true, json: () => new Promise((_, reject) => {
        init?.signal?.addEventListener('abort', () => reject(new DOMException('timeout', 'AbortError')));
      }) };
    }));
    const home = () => render(new Request('https://nuke.ag/'));
    vi.useFakeTimers();
    try {
      const request = home();
      await vi.advanceTimersByTimeAsync(850);
      const delayed = await request;
      expect(delayed?.headers.get('x-nuke-board')).toBe('timeout');
      expect(delayed?.headers.get('Cache-Control')).toBe('no-store');
      expect(await delayed?.text()).toContain('could not be read');
      expect((await home())?.headers.get('x-nuke-board')).toBe('timeout');
      expect(attempts).toBe(1);
      const market = await render(new Request('https://nuke.ag/market'));
      expect(market?.headers.get('x-nuke-board')).toBe('ok');
      await vi.advanceTimersByTimeAsync(15_000);
      expect((await home())?.headers.get('x-nuke-board')).toBe('ok');
      expect(await (await home())?.text()).toContain('213,935 lots held (counted 2026-10-16)');
      expect(attempts).toBe(3);
      await vi.advanceTimersByTimeAsync(300_000);
      await home();
      expect(attempts).toBe(4);
    } finally { vi.useRealTimers(); }
  });

  it.each(['/', '/market'])('%s leaves private capture channels out of the source list', async (path) => {
    const board = {
      as_of: '2026-10-16T04:47:00Z', day: '2026-10-16',
      columns: ['source', 'name', 'category', 'held_lots', 'held_at', 'species'],
      rows: [
        ['bat', 'Bring a Trailer', 'auction', 254485, '2026-10-16T00:30:07Z', 'timed_auction'],
        ['imessage', 'iMessage', 'owner', 2, '2026-10-16T00:30:07Z', 'owner_private'],
        ['iphoto', 'Apple Photos / Photo', 'owner', 15, '2026-10-16T00:30:07Z', 'owner_private'],
        ['claude-extension', 'Claude Extension', 'owner', 14, '2026-10-16T00:30:07Z', 'owner_private'],
        ['k5-owner-email', 'K5 Owner Email Provenance', 'owner', 1, '2026-10-16T00:30:07Z', 'owner_private'],
        ['owner-input', 'Owner Input', 'owner', 696, '2026-10-16T00:30:07Z', 'owner_private'],
      ],
    };
    const out = await call(path, board);
    expect(out!.body).toContain('Bring a Trailer');
    expect(out!.body).toContain('1 sources are on the board');
    for (const name of ['iMessage', 'Apple Photos', 'Claude Extension', 'K5 Owner Email Provenance', 'Owner Input', "Owner's Private Data"]) {
      expect(out!.body).not.toContain(name);
    }
  });

  it('/journal lists no figures from the record', async () => {
    const out = await call('/journal');
    expect(words(out!.body)).toBeGreaterThan(30);
    expect(out!.body).not.toMatch(/\$\d/);
  });

  it('/llms.txt is plain text with links and dated counts', async () => {
    const out = await call('/llms.txt');
    expect(out!.res.headers.get('content-type')).toContain('text/plain');
    expect(out!.body).toContain('github.com/sss97133/nuke');
    expect(out!.body).toContain('counted 2026-10-16');
    expect(out!.body).toContain('nuke.ag/mcp/advisor');
    expect(out!.body).toContain('Nuke Asset Advisor');
  });

  it.each(['/', '/market', '/journal'])('%s exposes account connection and Facebook sign-in without JavaScript or a live board', async (path) => {
    const out = await call(path, null);
    expect(out!.body).toContain('href="https://nuke.ag/mcp"');
    expect(out!.body).toContain('continue with Facebook');
    expect(out!.body).toContain('approve the requested access');
    expect(out!.body).toContain('https://nuke.ag/.well-known/oauth-authorization-server');
    expect(out!.body).toContain('https://nuke.ag/mcp/advisor');
  });

  it('/llms.txt leads account tasks to the authenticated connector without treating discovery as consent', async () => {
    const out = await call('/llms.txt', null);
    expect(out!.body.indexOf('## Connect a user')).toBeLessThan(out!.body.indexOf('## Nuke Asset Advisor'));
    expect(out!.body).toContain('https://nuke.ag/.well-known/oauth-protected-resource/mcp');
    expect(out!.body).toContain('S256 PKCE');
    expect(out!.body).toContain('approve the requested access');
    expect(out!.body).toContain('client must support remote MCP and OAuth');
  });

  it('every app shell advertises the same connector card and connection guide', () => {
    const shell = readFileSync(fileURLToPath(new URL('../index.html', import.meta.url)), 'utf8');
    expect(shell).toContain('rel="service-desc" type="application/json" href="https://nuke.ag/.well-known/mcp.json"');
    expect(shell).toContain('rel="service-doc" type="text/plain" href="https://nuke.ag/llms.txt"');
  });

  it('/.well-known/mcp.json is the Asset Advisor server card', async () => {
    const out = await call('/.well-known/mcp.json');
    expect(out!.res.status).toBe(200);
    expect(out!.res.headers.get('content-type')).toContain('application/json');
    const card = JSON.parse(out!.body);
    expect(card.url).toBe('https://nuke.ag/mcp/advisor');
    expect(card.tools).toEqual(['find_asset', 'get_asset', 'get_comps', 'value_asset', 'evaluate_listing', 'budget_options']);
    expect(staticAdvisorCard.tools).toEqual(card.tools);
    expect(staticAdvisorCard.version).toEqual(card.version);
    expect(card).toEqual(staticAdvisorCard);
    expect(card.account_connector.url).toBe('https://nuke.ag/mcp');
    expect(card.account_connector.authentication).toMatchObject({
      required: true,
      type: 'oauth2',
      protected_resource_metadata: 'https://nuke.ag/.well-known/oauth-protected-resource/mcp',
      authorization_server_metadata: 'https://nuke.ag/.well-known/oauth-authorization-server',
      code_challenge_method: 'S256',
    });
    expect(card.account_connector.sign_in_providers).toContain('facebook');
  });

  it('/docs and bare /api return real 404 JSON, not the SPA shell', async () => {
    for (const path of ['/docs', '/api']) {
      const out = await call(path);
      expect(out!.res.status).toBe(404);
      expect(out!.res.headers.get('content-type')).toContain('application/json');
      expect(out!.body).toContain('not_found');
      expect(out!.body).not.toContain('<div id="root"');
    }
  });

  it('sends a publishable key in apikey only, never as a Bearer token', async () => {
    vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'sb_publishable_abc');
    vi.resetModules();
    const f = vi.fn<typeof fetch>(async input => String(input).includes('market_sources_read')
      ? new Response(JSON.stringify(BOARD)) : new Response(SHELL));
    vi.stubGlobal('fetch', f);
    const mod = await import('../middleware');
    await mod.default(new Request('https://nuke.ag/market'));
    const rpc = f.mock.calls.find((c) => String(c[0]).includes('market_sources_read'))!;
    const h = (rpc[1]?.headers ?? {}) as Record<string, string>;
    expect(h.apikey).toBe('sb_publishable_abc');
    expect(h.Authorization).toBeUndefined();
  });

  it('the internal base-HTML fetch is not rendered again', async () => {
    vi.stubGlobal('fetch', vi.fn());
    const mod = await import('../middleware');
    const res = await mod.default(new Request('https://nuke.ag/', { headers: { 'x-nuke-internal': '1' } }));
    expect(res).toBeUndefined();
  });
});
