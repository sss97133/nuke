import {
  ALL_PHOTOS,
  captureFailure,
  discussionControlReceipt,
  NEWEST,
  OPEN_SORT,
  READY_SORT,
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

Deno.test("the sort menu opens after the discussion mounts and handlers are connected", async () => {
  const selector = ".cnb-details-comments button.dropdown-toggle";
  const run = new Function("document", "setTimeout", "return " + READY_SORT);
  async function simulate(
    mount: number,
    ready: number,
    label = "Most Upvoted",
    copies = 1,
  ) {
    let ticks = 0, clicks = 0, expanded = false;
    const toggle = {
      textContent: label,
      type: "button",
      closest: () => null,
      getClientRects: () => [1],
      getAttribute: (name: string) =>
        name === "aria-haspopup" ? "true" : String(expanded),
      click: () => {
        clicks++;
        if (ticks >= ready) expanded = true;
      },
    };
    const doc = {
      querySelectorAll: (s: string) => {
        eq(s, selector);
        return ticks >= mount ? Array(copies).fill(toggle) : [];
      },
    };
    const result = await run(doc, (done: () => void, ms: number) => {
      eq(ms, 200);
      ticks++;
      done();
    });
    if (ticks > 20) throw Error("sort wait exceeded four seconds");
    return [result, clicks].join(":");
  }
  eq(await simulate(3, 3), "open:1");
  eq(await simulate(0, 4), "open:2");
  eq(await simulate(0, 100), "closed:2");
  eq(await simulate(100, 100), "unavailable:0");
  eq(await simulate(0, 0, "Most Upvoted", 2), "ambiguous:0");
  eq(await simulate(0, 0, "Newest"), "selected:0");
  eq(await simulate(0, 0, "Place Bid"), "unavailable:0");
});

Deno.test("only known sort states enter the batch receipt", () => {
  const receipt = (...values: unknown[]) =>
    discussionControlReceipt(
      {
        data: {
          actions: { javascriptReturns: values.map((value) => ({ value })) },
        },
      },
    );
  eq(receipt("open", true), "open_clicked");
  eq(receipt("open", false), "open");
  eq(receipt("open", "true"), "open");
  eq(receipt("selected"), "selected");
  eq(receipt("closed", null), "closed");
  eq(receipt("source content", true), "unreported");
  eq(receipt({}), "unreported");
  eq(discussionControlReceipt(null), "unreported");
  eq(
    discussionControlReceipt({
      data: { actions: { javascriptReturns: "untrusted" } },
    }),
    "unreported",
  );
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
