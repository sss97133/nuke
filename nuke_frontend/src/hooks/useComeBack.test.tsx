// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { useComeBack } from './useComeBack';

let root: Root, state: DocumentVisibilityState;
const Page = ({ read, on = true }: { read: () => void; on?: boolean }) => { useComeBack(read, on); return null; };
const show = (read: () => void, on?: boolean) => act(async () => root.render(<Page read={read} on={on} />));
const turn = (to: DocumentVisibilityState, ms = 0) => { state = to; document.dispatchEvent(new Event('visibilitychange')); vi.advanceTimersByTime(ms); };

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers(); state = 'visible';
  vi.spyOn(document, 'visibilityState', 'get').mockImplementation(() => state);
  root = createRoot(document.createElement('div'));
});
afterEach(async () => { await act(async () => root.unmount()); vi.useRealTimers(); vi.restoreAllMocks(); });

it('reads again after a minute away, and not after a glance elsewhere', async () => {
  const read = vi.fn(); await show(read);
  turn('hidden', 59_000); turn('visible'); expect(read).not.toHaveBeenCalled();
  turn('hidden', 60_000); turn('visible'); expect(read).toHaveBeenCalledTimes(1);
  turn('visible'); expect(read).toHaveBeenCalledTimes(1);
});
it('calls the newest reader, and none once it is off or the page is gone', async () => {
  const first = vi.fn(), second = vi.fn(); await show(first); await show(second);
  turn('hidden', 60_000); turn('visible'); expect([first, second].map(f => f.mock.calls.length)).toEqual([0, 1]);
  await show(second, false); turn('hidden', 60_000); turn('visible'); expect(second).toHaveBeenCalledTimes(1);
  await show(second); await act(async () => root.render(null)); turn('hidden', 60_000); turn('visible'); expect(second).toHaveBeenCalledTimes(1);
});
