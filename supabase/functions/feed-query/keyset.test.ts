import { cursorAt, fromPlace, placeAfter, placeOf } from "./keyset.ts";

type Row = { vehicle_id: string; heat_score: number | null };

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(JSON.stringify({ actual, expected }));
}

/** The few PostgREST calls a page makes, over rows in memory, with Postgres's order: NULL first when descending. */
function table(rows: Row[]) {
  const orders: [keyof Row, boolean][] = [];
  const q = {
    is: (c: keyof Row, _: null) => { rows = rows.filter((r) => r[c] === null); return q; },
    not: (c: keyof Row, _op: string, _: null) => { rows = rows.filter((r) => r[c] !== null); return q; },
    gt: (c: keyof Row, v: string) => { rows = rows.filter((r) => String(r[c]) > v); return q; },
    or: (f: string) => {
      const m = /^heat_score\.(gt|lt)\.([^,]+),and\(heat_score\.eq\.([^,]+),vehicle_id\.gt\.([^)]+)\)$/.exec(f)!;
      rows = rows.filter((r) => (m[1] === "gt" ? r.heat_score! > +m[2] : r.heat_score! < +m[2]) || (r.heat_score === +m[3] && r.vehicle_id > m[4]));
      return q;
    },
    order: (c: keyof Row, o: { ascending: boolean }) => { orders.push([c, o.ascending]); return q; },
    limit: (n: number) => [...rows].sort((a, b) => {
      for (const [c, up] of orders) {
        const [x, y] = [a[c] ?? Infinity, b[c] ?? Infinity];
        if (x !== y) return (x < y ? -1 : 1) * (up ? 1 : -1);
      }
      return 0;
    }).slice(0, n),
  };
  return q;
}

/** The whole list, page by page, each page started from the cursor of the one before. */
function readAll(rows: Row[], ascending: boolean, limit: number): string[][] {
  const pages: string[][] = [];
  let cursor: string | undefined;
  do {
    const kept: Row[] = [];
    let place: ReturnType<typeof placeAfter> = placeOf(cursor);
    while (place && kept.length <= limit) {
      const want = limit + 1 - kept.length;
      const got: Row[] = fromPlace(table(rows), "heat_score", ascending, place).limit(want);
      kept.push(...got);
      place = placeAfter(place, got.at(-1), "heat_score", got.length === want);
    }
    const page = kept.slice(0, limit);
    pages.push(page.map((r) => r.vehicle_id));
    cursor = kept.length > limit ? cursorAt(page.at(-1)!.heat_score, page.at(-1)!.vehicle_id, "heat_score") : undefined;
  } while (cursor && pages.length < 20);
  return pages;
}

const rows: Row[] = [
  { vehicle_id: "a", heat_score: null }, { vehicle_id: "b", heat_score: 10 }, { vehicle_id: "c", heat_score: 90 },
  { vehicle_id: "d", heat_score: null }, { vehicle_id: "e", heat_score: 90 }, { vehicle_id: "f", heat_score: 0 }, { vehicle_id: "g", heat_score: null },
];

Deno.test("cars without a value come last in both directions, and no page repeats or loses one", () => {
  for (const limit of [1, 2, 3, 4, 7, 50]) {
    equal(readAll(rows, false, limit).flat(), ["c", "e", "b", "f", "a", "d", "g"]);
    equal(readAll(rows, true, limit).flat(), ["f", "b", "c", "e", "a", "d", "g"]);
  }
});

Deno.test("a list with no value at all, and one with a value on every row, are both read to the end", () => {
  equal(readAll(rows.filter((r) => r.heat_score === null), false, 2), [["a", "d"], ["g"]]);
  equal(readAll(rows.filter((r) => r.heat_score !== null), false, 2), [["c", "e"], ["b", "f"]]);
});

Deno.test("cursors given out before this change are still read", () => {
  equal(placeOf("90::e"), { tail: false, after: ["90", "e"] });
  equal(placeOf(undefined), { tail: false, after: null });
  equal(placeOf("null::d"), { tail: true, after: ["null", "d"] });
});

Deno.test("Deals and the other sorts keep their order and still end at a row without a value", () => {
  const calls: string[] = [];
  const q = { not: () => { calls.push("not"); return q; }, order: (c: string) => { calls.push(c); return q; } };
  fromPlace(q, "deal_score", false, placeOf(undefined));
  equal(calls, ["deal_score", "vehicle_id"]);
  equal(placeAfter({ tail: false, after: null }, { vehicle_id: "a", deal_score: null }, "deal_score", true), null);
  equal(placeAfter({ tail: false, after: null }, { vehicle_id: "a", deal_score: 3 }, "deal_score", false), null);
  equal(placeAfter({ tail: false, after: null }, { vehicle_id: "a", deal_score: 3 }, "deal_score", true), { tail: false, after: ["3", "a"] });
});
