// Unit tests have no network. A test that forgot to stub a read used to call production: on 2026-12-24 nine of them
// timed out in two pull requests because the database was down. Here that read fails at once, the same way every run.
// A test's own stub (vi.stubGlobal('fetch', …) or createClient's global.fetch) replaces or bypasses this.
globalThis.fetch = async (input: RequestInfo | URL) => {
  const url = input instanceof Request ? input.url : String(input);
  throw new TypeError(`unit tests have no network: ${url.split('?')[0]}`);
};
