import {
  ALL_PHOTOS,
  captureFailure,
  NEWEST,
  OPEN_SORT,
} from "./cabControls.ts";

function eq(actual: unknown, want: unknown) {
  if (actual !== want) throw Error(`expected ${want}, got ${actual}`);
}

function exercise(
  program: string,
  selector: string,
  textContent: string,
  changes: Record<string, unknown> = {},
  matches = 1,
) {
  let clicks = 0;
  const control = {
    textContent,
    type: "button",
    tagName: "BUTTON",
    getClientRects: () => [1],
    getAttribute: (key: string) => key === "aria-haspopup" ? "true" : "false",
    classList: { contains: () => false },
    closest: () => null,
    click: () => clicks++,
    ...changes,
  };
  const doc = {
    querySelectorAll: (s: string) => {
      eq(s, selector);
      return Array(matches).fill(control);
    },
  };
  const clicked = new Function("document", "return " + program)(doc);
  eq(clicked, clicks === 1);
  return clicks;
}

Deno.test("only activate a visible, unambiguous discussion or gallery control", () => {
  const cases = [
    [
      OPEN_SORT,
      ".cnb-details-comments button.dropdown-toggle",
      " Most Upvoted ",
    ],
    [NEWEST, ".cnb-details-comments button[data-ga=newest]", "Newest"],
    [ALL_PHOTOS, ".gallery-preview .all", "All Photos (279)"],
  ] as const;
  for (const [program, selector, label] of cases) {
    eq(exercise(program, selector, label), 1);
    eq(exercise(program, selector, label, {}, 0), 0);
    eq(exercise(program, selector, label, {}, 2), 0);
    eq(exercise(program, selector, "Place Bid"), 0);
    eq(exercise(program, selector, label, { type: "submit" }), 0);
    eq(exercise(program, selector, label, { closest: () => ({}) }), 0);
    eq(exercise(program, selector, label, { disabled: true }), 0);
    eq(exercise(program, selector, label, { getClientRects: () => [] }), 0);
  }
  eq(exercise(OPEN_SORT, cases[0][1], "Newest"), 0);
  eq(
    exercise(OPEN_SORT, cases[0][1], "Bid History", {
      getAttribute: () => "true",
    }),
    0,
  );
  eq(
    exercise(NEWEST, cases[1][1], "Newest", {
      classList: { contains: () => true },
    }),
    0,
  );
  eq(
    exercise(ALL_PHOTOS, cases[2][1], "All Photos (1,204)", { tagName: "DIV" }),
    1,
  );
  eq(exercise(ALL_PHOTOS, cases[2][1], "All Photos", { tagName: "A" }), 0);
});

function response(html: string, statusCode = 200) {
  return {
    httpStatus: 200,
    data: { html, metadata: { statusCode }, markdown: null, extract: null },
    error: null,
    blocked: false,
  };
}

Deno.test("missing controls can still land, short HTML and shells cannot enter the extractor", () => {
  const lot = '<div class="cnb-details-quick-facts">'.padEnd(1001, " ");
  eq(captureFailure(response(lot)), null);
  eq(captureFailure(response(lot.slice(1, 1000)))?.next, "refetch");
  eq(captureFailure(response(lot.slice(0, 1000)))?.next, "refetch");
  eq(
    captureFailure(response("not an auction".repeat(200)))?.reason,
    "parser_gap",
  );
  eq(
    captureFailure(response("<title>Just a moment...</title>" + lot))?.next,
    "wait",
  );
  eq(captureFailure({ ...response(lot), blocked: true })?.reason, "blocked");
  eq(captureFailure(response(lot, 503))?.next, "retry");
});

Deno.test("an action failed to find an element, not a listing", () => {
  const error =
    "Firecrawl HTTP 500: Action(s) failed to complete. ActionError: Error in action 1: Element not found";
  const issue = captureFailure({
    ...response("", 500),
    error,
    httpStatus: 500,
  });
  eq(issue?.reason, "parser_gap");
  eq(issue?.next, "refetch");
  eq(issue?.error, error);
  eq(issue?.status, undefined);
  for (const status of [404, 410]) {
    eq(captureFailure(response("", status))?.status, status);
    eq(captureFailure(response("", status))?.next, "none");
    const retired = captureFailure({ ...response(""), httpStatus: status });
    eq(retired?.next, "wait");
    eq(retired?.status, undefined);
  }
  for (const status of [402, 403, 429]) {
    eq(captureFailure(response("", status))?.next, "wait");
  }
  eq(
    captureFailure({ ...response(""), error: "firecrawl_allowance_exhausted" })
      ?.next,
    "wait",
  );
});
