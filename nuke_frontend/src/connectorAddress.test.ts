import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

// Vercel takes the first rewrite that matches, and `/mcp/:path*` matches `/mcp` too: `*` is zero or more segments.
const matches = (source: string, path: string) => {
  const re = source.replace(/\/:[A-Za-z]+\*/g, '(?:/.*)?').replace(/:[A-Za-z]+/g, '[^/]+');
  return new RegExp(`^${re}$`).test(path);
};

describe.each(['vercel.json', '../vercel.json'])('connector addresses in %s', (file) => {
  const { rewrites } = JSON.parse(readFileSync(file, 'utf8')) as { rewrites: { source: string; destination: string }[] };
  const goesTo = (path: string) => rewrites.find((r) => matches(r.source, path))?.destination.split('/functions/v1/')[1];

  it('sends each address to its own function', () => {
    expect(goesTo('/mcp')).toBe('nuke-mcp');
    expect(goesTo('/mcp/advisor')).toBe('mcp-connector/:path*');
    expect(goesTo('/api/mcp')).toBe('mcp-connector');
  });
});
