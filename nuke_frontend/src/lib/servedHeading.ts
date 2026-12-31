let served: { path: string; text: string } | null = null;

/** The web server sends a page's own heading before the app has read anything, and the app's first render wipes it. Called once
 *  before that render, so the page can stand on the name it already showed while it reads. */
export function rememberServedHeading(page: ParentNode = document, path: string = window.location.pathname): void {
  const text = page.querySelector('#root h1')?.textContent?.trim();
  served = text ? { path, text } : null;
}

/** The heading the server sent for this address; null for every other one. */
export function servedHeading(path: string): string | null {
  return served?.path === path ? served.text : null;
}
