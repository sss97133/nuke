import type { FirecrawlScrapeResult } from "../_shared/firecrawl.ts";
import { classifyFailure } from "../_shared/revisionWorker.ts";

// A missing selector in a Firecrawl click action aborts the entire capture.
// Limit each optional action to one known, visible, non-submitting control.
function optionalClick(selector: string, label: string, guard: string) {
  return `(() => {
    const matches = document.querySelectorAll(${JSON.stringify(selector)});
    if (matches.length !== 1) return false;
    const el = matches[0];
    if (el.disabled || el.closest('a,form,[aria-disabled="true"],[aria-hidden="true"],[hidden],[inert]') ||
        !el.getClientRects().length || !(new RegExp(${
    JSON.stringify(label)
  }, "i")).test(el.textContent.trim()) ||
        !(${guard})) return false;
    el.click();
    return true;
  })()`;
}

export const OPEN_SORT = optionalClick(
  ".cnb-details-comments button.dropdown-toggle",
  "^(Most Upvoted|Seller Comments|Bid History)$",
  'el.type === "button" && el.getAttribute("aria-haspopup") === "true" && el.getAttribute("aria-expanded") === "false"',
);
export const NEWEST = optionalClick(
  ".cnb-details-comments button[data-ga=newest]",
  "^Newest$",
  'el.type === "button" && !el.classList.contains("selected")',
);
export const ALL_PHOTOS = optionalClick(
  ".gallery-preview .all",
  "^All Photos(?:\\s*\\([0-9,]+\\))?$",
  'el.tagName === "DIV" || (el.tagName === "BUTTON" && el.type === "button")',
);

type Capture = Pick<
  FirecrawlScrapeResult,
  "httpStatus" | "error" | "data" | "blocked"
>;

// No accepted capture exists for a failed source action or a missing auction DOM.
// A reparse would have nothing to read. A shell alone cannot prove the lot is gone.
export function captureFailure(fc: Capture) {
  const html = fc.data.html ?? "";
  const status = Number(fc.data.metadata?.statusCode ?? fc.httpStatus);
  // The provider can retire its own API with a 410. Only a response for
  // the source URL establishes that an individual listing is gone.
  if (fc.httpStatus === 404 || fc.httpStatus === 410) {
    return {
      error: fc.error || `Firecrawl HTTP ${fc.httpStatus}`,
      reason: "other",
      next: "wait",
    };
  }
  if (fc.httpStatus === 200 && (status === 404 || status === 410)) {
    return {
      error: "PAGE_NOT_FOUND",
      reason: "not_found",
      next: "none",
      status,
    };
  }
  if (fc.error === "firecrawl_allowance_exhausted") {
    return { error: fc.error, reason: "billing", next: "wait" };
  }
  if ([402, 403, 429].includes(status)) {
    const error = `C&B HTTP ${status}`;
    return { error, ...classifyFailure(error) };
  }
  if (fc.error && /ActionError.*Element not found/i.test(fc.error)) {
    return { error: fc.error, reason: "parser_gap", next: "refetch" };
  }
  if (fc.error || status >= 400) {
    const error = fc.error || `C&B HTTP ${status}`;
    return { error, ...classifyFailure(error) };
  }
  if (
    fc.blocked || /<title[^>]*>\s*(just a moment|access denied)/i.test(html)
  ) {
    return { error: "C&B blocked response", reason: "blocked", next: "wait" };
  }
  if (
    html.length <= 1000 ||
    !/class=["'][^"']*\b(cnb-details|bid-stats)\b/.test(html)
  ) {
    return {
      error: `Incomplete C&B auction DOM (${html.length}) status ${status}`,
      reason: "parser_gap",
      next: "refetch",
    };
  }
  return null;
}
