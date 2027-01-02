import { describe, expect, it } from 'vitest';
import { PUBLIC_DISCOVERY_LINKS } from '../lib/publicNav';
import { destinationActive, toolActive, toolById, toolsFor } from './registry';

describe('tool registry', () => {
  it('keeps the desktop header on the same tools, in the same order', () => {
    const header = toolsFor('header').filter((tool) => !tool.session);
    expect(header.map((tool) => [tool.label, tool.to])).toEqual([
      ['Market', '/?tab=market'],
      ['Sources', '/sources'],
      ['Feed', '/?tab=feed'],
      ['Search', '/search'],
      ['Garage', '/?tab=garage'],
      ['Journal', '/journal'],
      ['Stacks', '/stacks'],
    ]);
    expect(toolsFor('header').filter((tool) => tool.session).map((tool) => tool.to)).toEqual(['/work', '/messages']);
  });

  it('keeps the phone bar on the same tools, in the same order', () => {
    expect(toolsFor('mobile').map((tool) => [tool.label, tool.to])).toEqual([
      ['Home', '/'],
      ['Stacks', '/stacks'],
      ['Capture', '/capture'],
      ['Photos', '/capture/ledger'],
      ['Profile', '/profile'],
    ]);
  });

  it('puts the book, the visualizers, and the agent on the door', () => {
    const door = toolsFor('door').map((tool) => tool.to).filter((to): to is string => !!to);
    for (const link of PUBLIC_DISCOVERY_LINKS) expect(door).toContain(link.to);
    expect(door).toEqual(expect.arrayContaining(['/map', '/explore', '/api', '/developers', '/mcp-advisor']));
    expect(toolById('command').action).toBe('focus-command');
  });

  it('treats the front as the market visualizers', () => {
    expect(toolActive(toolById('market'), '/', '')).toBe(true);
    expect(toolActive(toolById('market'), '/', '?tab=market')).toBe(true);
    expect(toolActive(toolById('home'), '/', '')).toBe(true);
    expect(toolActive(toolById('home'), '/', '?tab=feed')).toBe(false);
    expect(toolActive(toolById('capture'), '/capture/ledger', '')).toBe(false);
    expect(toolActive(toolById('photos'), '/capture/ledger', '')).toBe(true);
    expect(toolActive(toolById('journal'), '/journal/2026-01-01', '')).toBe(true);
    expect(destinationActive('/?tab=feed', '/', '?tab=feed')).toBe(true);
    expect(destinationActive('/?tab=market', '/', '')).toBe(true);
  });
});
