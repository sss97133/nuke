// Run: deno test supabase/functions/extract-vehicle-data-ai/llmJson.test.ts
import { askForJson, firstJsonObject, parseModelJson } from "./llmJson.ts";

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}
async function rejects(fn: () => Promise<unknown>, pattern: RegExp) {
  try { await fn() } catch (e) { if (pattern.test(String(e instanceof Error ? e.message : e))) return; throw e }
  throw new Error("expected a rejection");
}

Deno.test("plain, fenced and prose-wrapped replies all parse", () => {
  equal(parseModelJson('{"a":1}'), { a: 1 });
  equal(parseModelJson('```json\n{"a":1}\n```'), { a: 1 });
  equal(parseModelJson('Here you go: {"a":{"b":"}"}} thanks'), { a: { b: "}" } });
});

Deno.test("a reply cut off mid-string does not parse", () => {
  equal(firstJsonObject('{"description":"A very long'), null);
  try { parseModelJson('{"description":"A very long'); throw new Error("parsed") } catch (e) { equal(/parse/i.test(String(e)), true) }
});

Deno.test("a parse failure is asked again once, with a reminder, and the second answer is used", async () => {
  const asked: (string | null)[] = [];
  const out = await askForJson((reminder) => { asked.push(reminder); return Promise.resolve(asked.length === 1 ? '{"description":"cut' : '{"year":1967}') }, () => {});
  equal(out, { year: 1967 });
  equal(asked.length, 2);
  equal(asked[0], null);
  equal(typeof asked[1], "string");
});

Deno.test("two unreadable replies fail after exactly two asks", async () => {
  let n = 0;
  await rejects(() => askForJson(() => { n++; return Promise.resolve("not json") }, () => {}), /parse/i);
  equal(n, 2);
});

Deno.test("a provider error is not retried here", async () => {
  let n = 0;
  await rejects(() => askForJson(() => { n++; return Promise.reject(new Error("All LLM providers failed: 429")) }, () => {}), /providers failed/);
  equal(n, 1);
});
