import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { decodeSnapshotStorageText, gzipBytes, snapshotBodyIsGzip } from "./snapshotStorageBody.ts";

const page = "<!doctype html>\n<html><body>" + "Bring a Trailer lot ".repeat(500) + "</body></html>";
const plain = new TextEncoder().encode(page);

Deno.test("an uncompressed stored body reads back unchanged", async () => {
  assertEquals(await decodeSnapshotStorageText(plain, "bat/2026/02/01/abc.html"), page);
  assertEquals(await decodeSnapshotStorageText(new Blob([plain as BlobPart]), "bonhams/lot-pages/x.html", {}), page);
});

Deno.test("a gzip body is gunzipped when the path ends in .gz", async () => {
  const gz = await gzipBytes(plain);
  assertEquals(gz[0], 0x1f);
  assertEquals(await decodeSnapshotStorageText(gz, "bat/lot-pages/x.html.gz"), page);
});

Deno.test("a gzip body is gunzipped when metadata.storage_encoding is gzip", async () => {
  const gz = await gzipBytes(plain);
  assertEquals(snapshotBodyIsGzip("ebay_motors/browse_search/p.json", { storage_encoding: "gzip" }), true);
  assertEquals(await decodeSnapshotStorageText(gz, "ebay_motors/browse_search/p.json", { storage_encoding: "gzip" }), page);
});

Deno.test("gzip magic bytes are decoded even without a suffix or metadata", async () => {
  const gz = await gzipBytes(plain);
  assertEquals(await decodeSnapshotStorageText(gz, "legacy/path.html"), page);
});
