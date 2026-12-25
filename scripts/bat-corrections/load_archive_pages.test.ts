import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { gunzip, readPage, sha256Hex } from "./load_archive_pages.ts";
import { gzipBytes } from "../../supabase/functions/_shared/snapshotStorageBody.ts";
const enc = (s: string) => new TextEncoder().encode(s);
const page = (slug: string) => `<html><link rel="canonical" href="https://bringatrailer.com/listing/${slug}/" />é</html>\n`;
Deno.test("a whole page for its own lot survives the round trip", async () => {
  const r = readPage("a-1", await gunzip(await gzipBytes(enc(page("a-1")))));
  assertEquals(r, { html: page("a-1") });
  assertEquals((await sha256Hex(page("a-1"))).length, 64);
});
Deno.test("a page that is cut, foreign, unnamed, NUL-bearing or not UTF-8 is refused", () => {
  assertEquals(readPage("a-1", enc(page("a-1").slice(0, -9))), { refused: "cut_short" });
  assertEquals(readPage("a-2", enc(page("a-1"))), { refused: "names_another_lot" });
  assertEquals(readPage("a-1", enc("<html></html>")), { refused: "no_canonical" });
  assertEquals(readPage("a-1", enc(page("a-1").replace("é", "\u0000"))), { refused: "nul_in_body" });
  assertEquals(readPage("a-1", new Uint8Array([0xff, 0xfe, 0x00])), { refused: "not_utf8" });
});
Deno.test("a percent-encoded name matches however it is written", () => {
  for (const c of ["x%E2%80%B3", "x%e2%80%b3", "x\u2033"]) assertEquals("html" in readPage("x%e2%80%b3", enc(page(c))), true);
});
Deno.test("a canonical that drops the non-ASCII characters still names its lot, another lot's does not", () => {
  assertEquals("html" in readPage("15x7%e2%80%b3-wheels", enc(page("15x7-wheels"))), true);
  assertEquals(readPage("15x7%e2%80%b3-wheels", enc(page("15x8-wheels"))), { refused: "names_another_lot" });
  assertEquals(readPage("15x7-wheels", enc(page("15x7%e2%80%b3-wheels"))), { refused: "names_another_lot" });
});
