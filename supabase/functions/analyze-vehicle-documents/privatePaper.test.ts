import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type CallerStore, privatePaper } from "./privatePaper.ts";

const base = "https://store.example/storage/v1/object";
const store = (asked: string[], answer: { data: Blob | null; error: unknown }): CallerStore => ({
  storage: { from: (bucket) => ({ download: (path) => { asked.push(`${bucket} ${path}`); return Promise.resolve(answer); } }) },
});

Deno.test("a paper in a private bucket is asked for with the caller's rights, whatever form its address has", async () => {
  const asked: string[] = [], file = new Blob(["page"], { type: "image/png" });
  for (const address of [`${base}/authenticated/user-documents/u/papers/1/a%20b.png`, `${base}/public/deal-documents/x.pdf`, `${base}/sign/user-documents/u/c.jpg?token=t`]) {
    assertEquals(await privatePaper(address, store(asked, { data: file, error: null })), file);
  }
  assertEquals(asked, ["user-documents u/papers/1/a b.png", "deal-documents x.pdf", "user-documents u/c.jpg"]);
});

Deno.test("a refusal is null, and an address elsewhere is not asked for", async () => {
  const asked: string[] = [], refuse = store(asked, { data: null, error: { message: "not found" } });
  assertEquals(await privatePaper(`${base}/authenticated/user-documents/someone/a.jpg`, refuse), null);
  assertEquals(await privatePaper(`${base}/public/open-files/a.jpg`, refuse), undefined);
  assertEquals(await privatePaper("https://shop.example/user-documents/a.pdf", refuse), undefined);
  assertEquals(asked.length, 1);
});
