// @vitest-environment jsdom
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { recoverMissingStyles } from './missingPageFiles';
import { trackError } from './track';

vi.mock('./track', () => ({ trackError: vi.fn() }));

let STYLE = '';
let file = 0;
const css = () => new Response('.a{}', { headers: { 'content-type': 'text/css; charset=utf-8' } });
/** What nuke.ag answers for a file name an older deploy had. */
const page = () => new Response('<!doctype html>', { headers: { 'content-type': 'text/html; charset=utf-8' } });
const botCheck = () => new Response('', { status: 403, headers: { 'content-type': 'text/html' } });

/** Vite's own event and message: node_modules/vite/dist/node, `preload`. */
function preloadFails(message: string) {
  const event = Object.assign(new Event('vite:preloadError', { cancelable: true }), { payload: new Error(message) });
  window.dispatchEvent(event);
  return event.defaultPrevented;
}

describe('a page file that does not arrive', () => {
  const answers = vi.fn<() => Promise<Response>>();
  const attached = () => document.head.querySelectorAll(`link[rel="stylesheet"][href="${STYLE}"]`).length;
  const reloads = () => vi.mocked(setTimeout).mock.calls.filter(([, delay]) => delay === 50).length;

  beforeAll(() => recoverMissingStyles());
  beforeEach(() => {
    STYLE = `/assets/MarketPulse-${file++}.css`; // A page asks for each file once.
    vi.useFakeTimers();
    vi.spyOn(globalThis, 'setTimeout');
    vi.stubGlobal('fetch', answers);
    sessionStorage.clear();
  });
  afterEach(() => {
    vi.clearAllTimers();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
    vi.useRealTimers();
    answers.mockReset();
    vi.mocked(trackError).mockReset();
    document.head.innerHTML = '';
  });

  it('goes on without a style the bot check holds back, and puts it in when it is let through', async () => {
    answers.mockResolvedValueOnce(botCheck()).mockResolvedValueOnce(botCheck()).mockResolvedValue(css());
    expect(preloadFails(`Unable to preload CSS for ${STYLE}`)).toBe(true);
    await vi.advanceTimersByTimeAsync(30_000);
    expect(attached()).toBe(0);
    await vi.advanceTimersByTimeAsync(10_000);
    expect(attached()).toBe(1);
    expect(reloads()).toBe(0);
    expect(trackError).toHaveBeenCalledExactlyOnceWith({ kind: 'style_missing', message: STYLE, state: 'held' });
  });

  it('puts a style back at once after a dropped connection', async () => {
    answers.mockResolvedValue(css());
    preloadFails(`Unable to preload CSS for ${STYLE}`);
    await vi.advanceTimersByTimeAsync(0);
    expect(attached()).toBe(1);
  });

  it('stops asking for a style that never comes', async () => {
    answers.mockRejectedValue(new TypeError('Failed to fetch'));
    preloadFails(`Unable to preload CSS for ${STYLE}`);
    await vi.advanceTimersByTimeAsync(600_000);
    expect(answers).toHaveBeenCalledTimes(4);
    expect(attached()).toBe(0);
    expect(reloads()).toBe(0);
  });

  it('reloads once when a deploy has replaced the style', async () => {
    answers.mockImplementation(async () => page());
    preloadFails(`Unable to preload CSS for ${STYLE}`);
    preloadFails(`Unable to preload CSS for ${STYLE.replace('MarketPulse', 'HomePage')}`);
    await vi.advanceTimersByTimeAsync(0);
    expect(reloads()).toBe(1);
    expect(attached()).toBe(0);
  });

  it('reloads when Chrome took the page for a style with no rules', async () => {
    answers.mockImplementation(async () => page());
    const link = document.createElement('link');
    link.rel = 'stylesheet';
    link.href = STYLE;
    Object.defineProperty(link, 'sheet', { value: { cssRules: [] } });
    document.head.append(link);
    link.dispatchEvent(new Event('load'));
    await vi.advanceTimersByTimeAsync(0);
    expect(reloads()).toBe(1);
  });

  it('leaves a missing script to the error boundary', async () => {
    expect(preloadFails('Failed to fetch dynamically imported module: https://nuke.ag/assets/HomePage-old.js')).toBe(false);
    expect(answers).not.toHaveBeenCalled();
  });
});
