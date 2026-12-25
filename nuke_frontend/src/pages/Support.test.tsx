// @vitest-environment jsdom
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { MemoryRouter } from 'react-router-dom';
import Support from './Support';

describe('Support', () => {
  let root: Root, container: HTMLDivElement;
  beforeEach(async () => {
    (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
    container = document.createElement('div');
    document.body.appendChild(container);
    root = createRoot(container);
    await act(async () => { root.render(<MemoryRouter initialEntries={['/support']}><Support /></MemoryRouter>); });
  });
  afterEach(async () => { await act(async () => root.unmount()); container.remove(); });
  const text = () => container.textContent || '';

  it('covers both apps: who to write to, how to get back in, how to delete an account', () => {
    expect(container.querySelector('h1')?.textContent).toBe('Support');
    expect([...container.querySelectorAll('h2')].map(h => h.textContent)).toEqual(['Get back into your account', 'Delete your account']);
    expect(container.querySelector('a[href="mailto:support@nuke.ag"]')).not.toBeNull();
    expect(container.querySelector('a[href="/login"]')).not.toBeNull();
    expect(text()).toContain('In Nuke: open Profile');
    expect(text()).toContain("In L'Officiel St Barth: open Plans");
    expect(document.title).toBe('Support | Nuke');
  });

  it('says what deleting does today and does not promise erasure', () => {
    expect(text()).toContain('closed within about 15 minutes');
    expect(text()).toContain('What you already sent stays');
    expect(text()).toContain('We also keep the email address you signed up with.');
    expect(text()).not.toMatch(/eras|permanently/i);
  });

  it('is routed outside the sign-in gate', () => {
    const routes = readFileSync(resolve(__dirname, '../routes/DomainRoutes.tsx'), 'utf8');
    const support = routes.indexOf('<Route path="/support" element={<Support />} />');
    expect(support).toBeGreaterThan(-1);
    expect(support).toBeLessThan(routes.indexOf('<Route element={<ProtectedRoute />}>'));
  });

  it('sets type through the kit, never inline', () => {
    expect(container.querySelector('[style]')).toBeNull();
  });
});
