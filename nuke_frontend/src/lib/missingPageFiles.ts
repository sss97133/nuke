/**
 * What the page does when one of its own files does not arrive. Asking for the file again tells the two causes apart:
 * - gone: a deploy replaced it. nuke.ag answers an old file name with the page's HTML and a 200, so only a reload helps.
 *   Production deployed 167 times on 2026-12-30: any tab older than the last deploy is in this state.
 * - held: a dropped connection, or Vercel's bot check (403, `retry-after: 30`). The same file arrives a little later.
 *
 * Without a script there is nothing to show: its import fails and the error boundary reloads the page.
 * Without a style there is: the page goes on and the file is fetched again. Until 2026-12-31 one late style file left
 * the front page on "Something went wrong" for as long as the visitor stayed.
 */
import { trackError } from './track';

const SCRIPT_ERROR_RE =
  /(Failed to fetch dynamically imported module|Importing a module script failed|Loading chunk .* failed)/i;
const STYLE_ERROR_RE = /Unable to preload CSS for (\S+)/;

const RELOAD_KEY = '__nuke_chunk_reload__';
const RELOAD_EVERY_MS = 60_000;
/** The second wait outlasts the bot check's 30 seconds. */
const STYLE_WAITS_MS = [3_000, 35_000, 60_000];

/** One reload a minute per tab: enough for every deploy a tab lives through, never a loop on a file that stays broken. */
function reloadOnce() {
  try {
    if (Date.now() - Number(sessionStorage.getItem(RELOAD_KEY) || 0) < RELOAD_EVERY_MS) return;
    sessionStorage.setItem(RELOAD_KEY, String(Date.now()));
  } catch {
    return; // Without storage nothing would remember the reload.
  }
  // Give the browser a tick to flush logs/network before reloading.
  setTimeout(() => window.location.reload(), 50);
}

export function reloadForMissingScript(error: unknown) {
  const message = typeof error === 'string' ? error : (error as Error | undefined)?.message ?? String(error);
  if (SCRIPT_ERROR_RE.test(message)) reloadOnce();
}

async function styleState(href: string): Promise<'there' | 'gone' | 'held'> {
  try {
    const answer = await fetch(href);
    if (answer.status === 404) return 'gone';
    if (!answer.ok) return 'held';
    return (answer.headers.get('content-type') ?? '').includes('text/css') ? 'there' : 'gone';
  } catch {
    return 'held';
  }
}

const asked = new Set<string>();

async function fetchStyleAgain(href: string) {
  if (asked.has(href)) return;
  asked.add(href);
  let state = await styleState(href);
  trackError({ kind: 'style_missing', message: href, state });
  for (const wait of STYLE_WAITS_MS) {
    if (state !== 'held') break;
    await new Promise((done) => setTimeout(done, wait));
    state = await styleState(href);
  }
  if (state === 'gone') reloadOnce();
  if (state !== 'there') return;
  const link = document.createElement('link');
  link.rel = 'stylesheet';
  link.crossOrigin = '';
  link.href = href;
  document.head.appendChild(link);
}

export function recoverMissingStyles() {
  // Vite says so on `window` before it fails an import; preventing it makes Vite import the page without the style.
  window.addEventListener('vite:preloadError', (event) => {
    const href = STYLE_ERROR_RE.exec(event.payload?.message ?? '')?.[1];
    if (!href) return;
    event.preventDefault();
    void fetchStyleAgain(href);
  });
  // Chrome calls a style it refused (the page's HTML under an old file name) loaded, with no rules in it.
  document.addEventListener('load', ({ target }) => {
    if (target instanceof HTMLLinkElement && target.href.startsWith(`${window.location.origin}/assets/`)
      && target.sheet?.cssRules.length === 0) void fetchStyleAgain(target.href);
  }, true);
}
