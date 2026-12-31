import { assertEquals } from "jsr:@std/assert@1";
import { newestOrder, wordsBeyondFilters } from "./newestSearch.ts";

Deno.test("a word the filters state is not searched twice", () => {
  assertEquals(wordsBeyondFilters("Ferrari", "ferrari", undefined), []);
  assertEquals(wordsBeyondFilters("1967 Ford Mustang", "Ford", "mustang"), ["1967"]);
  assertEquals(wordsBeyondFilters("ford", undefined, undefined), ["ford"]);
  assertEquals(wordsBeyondFilters("F-150 raptor", "Ford", "F-150"), ["raptor"]);
  assertEquals(wordsBeyondFilters(undefined, "Ford", undefined), []);
});

const walked = { ascending: false } as const, sorted = { ascending: false, nullsFirst: false } as const;
Deno.test("a common search walks the index, a rare or unknown one is sorted", () => {
  assertEquals(newestOrder(235_199), walked); // Ford
  assertEquals(newestOrder(300), sorted);
  assertEquals(newestOrder(null), sorted);
});

Deno.test("few cars where the planner expects many are sorted, not looked for in the whole table", () => {
  assertEquals(newestOrder(7_144), sorted); // Pontiac from 2012: 2 cars
  assertEquals(newestOrder(17_204), sorted); // Toyota up to 1970: 1,302 cars
  assertEquals(newestOrder(8_833), sorted); // a word the statistics do not know
});
