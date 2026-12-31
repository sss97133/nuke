import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { indexBatGallery } from "./galleryHashes.ts";

const link = "https://bringatrailer.com/wp-content/uploads/2026/12/car.jpg";
const hash = "ab".repeat(32);
const photo = { id: 1, image_url: link, source_url: link, source: "bat_import", is_external: true, file_hash: hash };
const key = (row: { source_url: string }) => row.source_url.toLowerCase();

Deno.test("stored BaT imports hold URLs without triggering binary downloads across a new gallery", () => {
  const rows = Array.from({ length: 72 }, (_, i) => ({
    ...photo,
    id: i,
    source: i < 8 ? "external_import" : "organization_import",
    is_external: false,
    storage_path: "stored/" + i,
    image_url: "https://storage.example/stored/" + i,
    source_url: link + i,
    file_hash: i < 60 ? i.toString(16).padStart(64, "0") : null,
  }));
  const { byKey, existingFileHashes } = indexBatGallery(rows, key);
  assertEquals(byKey.size, 72);
  assertEquals(byKey.get(link + 12), rows[12]);
  assertEquals(existingFileHashes.size, 0);
});

Deno.test("a genuine BaT link keeps its comparison hash even alongside an uploaded photo", () => {
  const other = { ...photo, id: 2, is_external: false, source_url: link + "2", file_hash: "3".repeat(64) };
  const { byKey, existingFileHashes } = indexBatGallery([other, photo], key);
  assertEquals(byKey.size, 2);
  assertEquals([...existingFileHashes], [hash]);
});

Deno.test("a source URL alone cannot establish which bytes were hashed", () => {
  for (const change of [
    { source: "external_import" }, { source: null }, { is_external: false }, { is_external: null },
    { storage_path: "uploaded/photo.jpg" }, { image_url: "https://images.example/?source=" + link },
    { image_url: "https://otherbringatrailer.com/wp-content/uploads/x.jpg" },
    { image_url: "https://bringatrailer.com/listing/vehicle/" }, { file_hash: "" }, { file_hash: "unknown" },
  ]) {
    const { byKey, existingFileHashes } = indexBatGallery([{ ...photo, ...change }], key);
    assertEquals(byKey.size, 1);
    assertEquals(existingFileHashes.size, 0);
  }
});

Deno.test("a marked copy remains held and the live row wins in either order", () => {
  const copy = { ...photo, id: 2, is_duplicate: true };
  assertEquals(indexBatGallery([copy], key).byKey.get(link), copy);
  for (const rows of [[copy, photo], [photo, copy]]) {
    const { byKey, existingFileHashes } = indexBatGallery(rows, key);
    assertEquals(byKey.get(link), photo);
    assertEquals([...existingFileHashes], [hash]);
  }
});
