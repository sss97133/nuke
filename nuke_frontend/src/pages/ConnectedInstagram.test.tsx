// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, expect, it } from 'vitest';
import ConnectedInstagram from './ConnectedInstagram';

let container: HTMLDivElement, root: Root;
beforeEach(() => {
  (globalThis as unknown as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
  container = document.createElement('div'); document.body.append(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); });

const render = (entry: string) => act(async () => root.render(
  <MemoryRouter initialEntries={[entry]}>
    <Routes>
      <Route path="/connected/instagram" element={<ConnectedInstagram />} />
      <Route path="/settings" element={<p>settings page</p>} />
    </Routes>
  </MemoryRouter>,
));

it('says the handle, the landed count and returns to settings on OK', async () => {
  await render('/connected/instagram?instagram=connected&handle=s137799&posts=12');
  expect(container.querySelector('h1')?.textContent).toBe('@s137799 connected');
  expect(container.textContent).toContain('Your posts come into Nuke on their own.');
  expect(container.textContent).toContain('12 posts landed');
  const ok = [...container.querySelectorAll('button')];
  expect(ok).toHaveLength(1);
  await act(async () => ok[0].click());
  expect(container.textContent).toBe('settings page');
});

it('omits the count when the callback did not pass one, and names a refusal', async () => {
  await render('/connected/instagram?instagram=connected&handle=x');
  expect(container.textContent).not.toContain('landed');
  await act(async () => root.unmount());
  root = createRoot(container);
  await render('/connected/instagram?instagram=denied');
  expect(container.querySelector('h1')?.textContent).toBe('Instagram not connected');
});
