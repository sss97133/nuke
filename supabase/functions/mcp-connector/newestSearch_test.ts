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
Deno.test("a common make or model walks the index, a rare one is sorted", () => {
  assertEquals(newestOrder(235_199, false), walked); // Ford
  assertEquals(newestOrder(7_810, false), walked); // Ford, model Mustang
  assertEquals(newestOrder(300, false), sorted);
  assertEquals(newestOrder(null, false), sorted);
});

Deno.test("a free word the statistics do not know is sorted", () => {
  assertEquals(newestOrder(8_833, true), sorted);
  assertEquals(newestOrder(262_056, true), walked);
});
