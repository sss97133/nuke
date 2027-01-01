// /privacy, /terms, /eula, /data-deletion and /support must read in full without script.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { LEGAL_DOCS, legalFace, legalHtml } from './lib/legalFaces';
import { ADVISOR_TOOLS, ADVISOR_VERSION, mcpAdvisorFace, productFace, supportFace } from './lib/productFaces';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const read = (p: string) => readFileSync(path.join(root, p), 'utf8');
const words = (s: string) => s.replace(/<[^>]+>/g, ' ').replace(/&#?\w+;/g, ' ').replace(/[^A-Za-z0-9]+/g, ' ').trim();

describe('legal pages as served HTML', () => {
  it.each(Object.entries(LEGAL_DOCS))('%s carries every word of its document', (route, doc) => {
    const markdown = read(`nuke_frontend/public${doc.file}`);
    const page = legalFace(`${route}/`, markdown);
    expect(page?.path).toBe(route);
    const served = words(page!.body);
    for (const line of markdown.split('\n').filter((l) => !/\]\(/.test(l) && !/^[|\s:-]+$/.test(l))) {
      const want = words(line.replace(/^\s*\d+\.\s+/, '').replace(/[&<>"']/g, ' '));
      if (want) expect(served).toContain(want);
    }
    expect(page!.body).not.toMatch(/\*\*|<p>#/);
  });

  it('escapes markup and links only to web, mail and site addresses', () => {
    expect(legalHtml('<script>x</script>')).toBe('<p>&lt;script&gt;x&lt;/script&gt;</p>');
    expect(legalHtml('[x](javascript:alert)')).not.toContain('<a');
    expect(legalHtml('1. a\n2. b')).toBe('<ol>\n<li>a</li>\n<li>b</li>\n</ol>');
    expect(legalFace('/market', '# x')).toBeNull();
  });

  it('the middleware runs on each page and the app has a route for it', () => {
    const middleware = read('nuke_frontend/middleware.ts');
    const routes = read('nuke_frontend/src/routes/DomainRoutes.tsx');
    for (const route of [...Object.keys(LEGAL_DOCS), '/support']) {
      expect(middleware).toContain(`'${route}'`);
      expect(routes).toContain(`path="${route}"`);
    }
  });
});

describe('what the connector directory reads', () => {
  it('the page, the server and the card give one version and one tool list', () => {
    const tools = read('supabase/functions/mcp-connector/advisor/tools.ts');
    const card = JSON.parse(read('nuke_frontend/public/.well-known/mcp.json'));
    expect(tools).toContain(`version: "${ADVISOR_VERSION}"`);
    expect(card.version).toBe(ADVISOR_VERSION);
    expect(card.tools).toEqual(ADVISOR_TOOLS.map((t) => t.name));
  });

  it('the how-to has three examples, troubleshooting, data handling and a way to reach support', () => {
    const { body } = mcpAdvisorFace();
    expect(body.match(/<li><q>/g)).toHaveLength(3);
    for (const h of ['Three things to ask', 'What the advisor keeps about you', 'If something goes wrong']) expect(body).toContain(`<h2>${h}</h2>`);
    expect(body).toContain('https://nuke.ag/privacy');
    expect(body).not.toContain('supabase/functions/');
    expect(productFace('/support')).toEqual(supportFace());
    expect(supportFace().body).toContain('mailto:support@nuke.ag');
  });
});
