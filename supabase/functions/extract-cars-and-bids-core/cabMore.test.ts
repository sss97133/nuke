import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { LOAD_MORE_COMMENTS } from "./targets.ts";

// Exercise the exact program passed to the source browser against a fake clock and DOM.
const run = new Function(
  "document",
  "setTimeout",
  "Date",
  "return " + LOAD_MORE_COMMENTS,
);

async function visit(options: {
  pages?: number;
  ticks?: number;
  label?: string;
  disabled?: boolean;
  inForm?: boolean;
  invisible?: boolean;
  hidden?: boolean;
  noThread?: boolean;
} = {}) {
  let now = 0, rows = 80, clicks = 0, ticks = 0;
  const button = {
    textContent: options.label ?? " Load More Comments ",
    disabled: options.disabled,
    form: options.inForm ? {} : null,
    closest: () => null,
    checkVisibility: () => !options.invisible,
    getClientRects: () => options.hidden ? [] : [1],
    click() {
      clicks++;
      ticks = options.ticks ?? 2;
    },
  };
  const thread = {
    querySelector(selector: string) {
      assertEquals(selector, "li.load-more > button");
      return clicks < (options.pages ?? 3) ? button : null;
    },
    querySelectorAll(selector: string) {
      assertEquals(selector, "li[data-id]");
      return { length: rows };
    },
  };
  const document = {
    querySelector(selector: string) {
      assertEquals(selector, ".cnb-details-comments");
      return options.noThread ? null : thread;
    },
  };
  function wait(done: () => void, ms: number) {
    now += ms;
    if (--ticks === 0) rows += 40;
    done();
  }
  assertEquals(await run(document, wait, { now: () => now }), clicks);
  return clicks;
}

Deno.test("C&B expands successive discussion pages before the gallery", async () => {
  assertEquals(await visit(), 3);
  assertEquals(await visit({ pages: 0 }), 0);
  assertEquals(await visit({ noThread: true }), 0);
});

Deno.test("C&B ignores other, hidden or disabled controls", async () => {
  assertEquals(await visit({ label: "Submit bid" }), 0);
  assertEquals(await visit({ hidden: true }), 0);
  assertEquals(await visit({ disabled: true }), 0);
  assertEquals(await visit({ inForm: true }), 0);
  assertEquals(await visit({ invisible: true }), 0);
});

Deno.test("C&B stops on stalled pages, time budget or page cap", async () => {
  assertEquals(await visit({ ticks: 50 }), 1);
  assertEquals(await visit({ ticks: 10, pages: 20 }), 5);
  assertEquals(await visit({ pages: 20 }), 12);
});
