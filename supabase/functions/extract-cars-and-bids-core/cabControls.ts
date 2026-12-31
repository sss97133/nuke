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
        !el.getClientRects().length || el.checkVisibility?.({ checkOpacity: true, checkVisibilityCSS: true }) === false ||
        !(new RegExp(${
    JSON.stringify(label)
  }, "i")).test((el.innerText ?? el.textContent).trim().replace(/\\s+/g," ")) ||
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
// Ended auctions also offer a read-only expansion outside the dropdown.
// The source omits type on this button. Require a standalone button with
// no form owner, action or submit attribute, inside the actual thread.
export const VIEW_ALL = optionalClick(
  ".cnb-details-comments > ul.thread > li.see-more > button.btn-block",
  "^View all comments$",
  'el.tagName === "BUTTON" && !el.form && !el.hasAttribute("form") && !el.hasAttribute("formaction") && (!el.hasAttribute("type") || el.type === "button")',
);
export const ALL_PHOTOS = optionalClick(
  ".gallery-preview .all",
  "^All Photos(?:\\s*\\([0-9,]+\\))?$",
  'el.tagName === "DIV" || (el.tagName === "BUTTON" && el.type === "button")',
);

// The discussion is not always mounted when the provider begins its actions.
// Do not click until the live toggle exists. Wait for the menu to actually
// open, even when the first click happened before its handler was attached.
export const READY_SORT = `(async () => {
    const selector = ".cnb-details-comments button.dropdown-toggle";
    let clicks = 0;
    let state = "no_listing";
    let scrolled = null;
    for (let tick = 0; tick < 21; tick++) {
      if (tick) await new Promise(done => setTimeout(done, 200));
      // Some pages mount the discussion only as the auction body scrolls
      // into view. Stay inside that listing. No generic page-level clicks.
      const thread = document.querySelector(".cnb-details-comments");
      const body = thread ?? document.querySelector(".auction-details .auction-content");
      if (body && body !== scrolled) {
        body.scrollIntoView({ block: thread ? "center" : "end", behavior: "instant" });
        scrolled = body;
      }
      const matches = document.querySelectorAll(selector);
      if (matches.length > 1) return "ambiguous";
      const toggle = matches[0];
      if (!toggle) {
        state = thread ? "no_toggle" : body ? "no_discussion" : "no_listing";
        continue;
      }
      const label = (toggle.innerText ?? toggle.textContent).trim().replace(/\\s+/g," ");
      if (label.toLowerCase() === "newest") return "selected";
      if (toggle.getAttribute("aria-expanded") === "true") return "open";
      if (!toggle.getClientRects().length && thread && !clicks && tick >= 5 &&
          /^Most Upvoted$/i.test(label) && !toggle.disabled &&
          !toggle.closest('a,form,[aria-disabled="true"],[aria-hidden="true"],[hidden],[inert]')) {
        if (${VIEW_ALL}) return "view_all_clicked";
        if (!thread.getClientRects().length) {
          state = "thread_hidden";
          continue;
        }
      }
      state = !toggle.getClientRects().length ? "hidden"
        : toggle.disabled ? "disabled"
        : toggle.closest('a,form,[aria-disabled="true"],[aria-hidden="true"],[hidden],[inert]') ? "blocked"
        : !/^(Most Upvoted|Seller Comments|Bid History)$/i.test(label) ? "label_changed"
        : toggle.getAttribute("aria-haspopup") !== "true" || toggle.getAttribute("aria-expanded") !== "false"
          ? "attributes_changed" : "unavailable";
      if (clicks < 2 && tick % 5 === 0 && tick < 20 && ${OPEN_SORT}) clicks++;
    }
    return clicks ? "closed" : state;
  })()`;

// Only fixed status names and booleans enter the scheduled batch receipt.
// Selecting a control does not establish coverage. The parser still checks
// the number of source entries against the rows actually landed.
export function discussionControlReceipt(raw: unknown) {
  const values = (raw as {
    data?: { actions?: { javascriptReturns?: { value?: unknown }[] } };
  } | null)
    ?.data?.actions?.javascriptReturns;
  if (!Array.isArray(values)) return "unreported";
  const sort = values[0]?.value;
  if (
    typeof sort !== "string" ||
    ![
      "open",
      "selected",
      "unavailable",
      "closed",
      "ambiguous",
      "no_toggle",
      "no_listing",
      "no_discussion",
      "hidden",
      "thread_hidden",
      "view_all_clicked",
      "disabled",
      "blocked",
      "label_changed",
      "attributes_changed",
    ].includes(sort)
  ) {
    return "unreported";
  }
  return values[1]?.value === true ? sort + "_clicked" : sort;
}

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
