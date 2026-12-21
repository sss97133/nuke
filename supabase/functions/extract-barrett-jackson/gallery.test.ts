import { assert, assertEquals } from "jsr:@std/assert@1";
import { saveGallery } from "./gallery.ts";

const photo = (n: number) => `https://img.example/${n}/front.jpg`;
const many = Array.from({ length: 40 }, (_, n) => photo(n));

Deno.test("a held docket gallery shares its URL read, including the .jpeg spelling", async () => {
  const calls: number[] = [];
  const held = many.map(u => u.replace(".jpg", ".jpeg"));
  await saveGallery(many, false, (urls, limit) => {
    calls.push(limit);
    return Promise.resolve({ data: held.filter(u => urls.includes(u)).map(image_url => ({ image_url })), error: null });
  }, () => Promise.reject(new Error("unexpected insert")), e => { throw e; });
  assertEquals(calls, [160]);
});

Deno.test("a truncated answer skips only confirmed hits and rechecks every miss before writing", async () => {
  const reads: string[][] = [], added: [string, number][] = [];
  await saveGallery([photo(0), photo(1), photo(2), photo(2).replace(".jpg", ".jpeg")], false, (urls, limit) => {
    reads.push(urls);
    const data = limit > 1 ? [{ image_url: photo(0) }] : urls.includes(photo(1)) ? [{ image_url: photo(1) }] : [];
    return Promise.resolve({ data, error: null });
  }, (u, n) => { added.push([u,n]); return Promise.resolve(); }, e => { throw e; });
  assertEquals(reads.length, 3);
  assertEquals(reads.slice(1).map(x => x[0]), [photo(1), photo(2)]);
  assertEquals(added, [[photo(2), 2]]);
});

Deno.test("failed reads, malformed responses and individual insert errors cannot create a duplicate or abandon the rest", async () => {
  const added: number[] = [], warnings: unknown[] = [];
  await saveGallery(many.slice(0, 5), false, (urls, limit) => {
    if (limit > 1 || urls.includes(photo(0))) return Promise.reject(new Error("unavailable"));
    if (urls.includes(photo(1))) return Promise.resolve({ data: [], error: new Error("failed") });
    if (urls.includes(photo(2))) return Promise.resolve({ data: null, error: null });
    return Promise.resolve({ data: [], error: null });
  }, (_u, n) => {
    if (n === 3) return Promise.reject(new Error("insert failed"));
    added.push(n);
    return Promise.resolve();
  }, e => warnings.push(e));
  assertEquals(added, [4]);
  assertEquals(warnings.length, 4);
});

Deno.test("large filters are bounded, unmatched long paths are checked and a new vehicle skips prefetch", async () => {
  const long = "https://img.example/" + "x".repeat(6000) + ".png";
  const urls = Array.from({ length: 85 }, (_, i) => i === 1 ? long : photo(i).replace("front", "fr ont,(1)".repeat(16)));
  for (const isNew of [true,false]) {
    const groups: number[] = [], added: number[] = [];
    await saveGallery(urls, isNew, (u, limit) => {
      if (limit > 1) groups.push(new URLSearchParams({image_url: "in.(" + u.map(x => '"' + x + '"').join(",") + ")"}).toString().length);
      return Promise.resolve({ data: [], error: null });
    }, (_u, n) => { added.push(n); return Promise.resolve(); }, e => { throw e; });
    assert(isNew ? !groups.length : groups.length > 1 && groups.every(n => n < 6000));
    assertEquals(added, Array.from({ length: 80 }, (_, i) => i));
  }
});
