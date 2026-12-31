import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { batPageStoragePath, saveBatPageSnapshot } from "./batPageRetention.ts";
import { decodeSnapshotStorageText } from "../_shared/snapshotStorageBody.ts";

type Row = Record<string, unknown>;

function fakeSupabase(opts: { uploadError?: string; insertError?: string; existingBodyless?: boolean } = {}) {
  const uploads: { bucket: string; path: string; text: string; contentType?: string }[] = [];
  const inserts: Row[] = [];
  const updates: { patch: Row; filters: Record<string, unknown> }[] = [];
  const client = {
    storage: {
      from(bucket: string) {
        return {
          async upload(path: string, bytes: Uint8Array, o: { contentType?: string }) {
            if (opts.uploadError) return { error: { message: opts.uploadError } };
            uploads.push({ bucket, path, bytes, text: new TextDecoder().decode(bytes), contentType: o?.contentType } as any);
            return { error: null };
          },
        };
      },
    },
    from(table: string) {
      if (table !== "listing_page_snapshots") throw new Error("unexpected table " + table);
      return {
        insert(row: Row) {
          inserts.push(row);
          return Promise.resolve({ error: opts.insertError ? { code: opts.insertError } : null });
        },
        update(patch: Row) {
          const filters: Record<string, unknown> = {};
          const q: any = {
            eq(k: string, v: unknown) { filters[k] = v; return q; },
            is(k: string, v: unknown) { filters[k] = v; return q; },
            select() {
              updates.push({ patch, filters });
              return Promise.resolve({ data: opts.existingBodyless ? [{ id: "old" }] : [], error: null });
            },
          };
          return q;
        },
      };
    },
  };
  return { client, uploads, inserts, updates };
}

async function sha(s: string) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return Array.from(new Uint8Array(d)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

const page = "<html><body>" + "BaT lot page ".repeat(200) + "</body></html>";
const base = {
  listingUrl: "https://bringatrailer.com/listing/1969-chevrolet-camaro/",
  httpStatus: 200,
  success: true,
  errorMessage: null,
  fetchedAt: "2026-12-16T17:00:00.000Z",
  metadata: { extractor: "extract-bat-core", mode: "free" },
  extractorVersion: "extract-bat-core:4.6.0",
  sha256Hex: sha,
};

Deno.test("a fetched BaT page is kept as a storage object; the row carries only the pointer", async () => {
  const f = fakeSupabase();
  const out = await saveBatPageSnapshot({ ...base, supabase: f.client, html: page });
  const h = await sha(page);
  assertEquals(out, { status: "retained", path: batPageStoragePath(h) });
  assertEquals(f.uploads.length, 1);
  assertEquals(f.uploads[0].bucket, "listing-snapshots");
  assertEquals(f.uploads[0].path, "bat/lot-pages/" + h + ".html.gz");
  assertEquals(f.uploads[0].contentType, "application/gzip");
  const up: any = f.uploads[0];
  assertEquals(up.bytes[0], 0x1f);
  assertEquals(up.bytes[1], 0x8b);
  assertEquals(await decodeSnapshotStorageText(up.bytes, up.path), page);
  assertEquals(up.bytes.length < page.length, true);
  assertEquals(f.inserts.length, 1);
  const row = f.inserts[0];
  assertEquals(row.html, null);
  assertEquals(row.html_storage_path, "bat/lot-pages/" + h + ".html.gz");
  assertEquals((row.metadata as any).storage_encoding, "gzip");
  assertEquals(row.html_sha256, h);
  assertEquals(row.content_length, page.length);
  assertEquals((row.metadata as any).rows_only, false);
  assertEquals((row.metadata as any).body_store, "storage");
  assertEquals((row.metadata as any).extractor, "extract-bat-core");
  assertEquals(f.updates.length, 0);
});

Deno.test("a failed fetch stays a receipt and uploads nothing", async () => {
  const f = fakeSupabase();
  const out = await saveBatPageSnapshot({ ...base, supabase: f.client, success: false, httpStatus: null, html: null, errorMessage: "HTTP 503" });
  assertEquals(out.status, "receipt_only");
  assertEquals(f.uploads.length, 0);
  assertEquals(f.inserts.length, 1);
  assertEquals(f.inserts[0].html, null);
  assertEquals(f.inserts[0].html_storage_path, undefined);
  assertEquals((f.inserts[0].metadata as any).rows_only, true);
});

Deno.test("a storage failure falls back to the receipt and records why", async () => {
  const f = fakeSupabase({ uploadError: "boom" });
  const out = await saveBatPageSnapshot({ ...base, supabase: f.client, html: page });
  assertEquals(out.status, "receipt_only");
  assertEquals(f.inserts.length, 1);
  assertEquals(f.inserts[0].html_storage_path, undefined);
  assertEquals((f.inserts[0].metadata as any).rows_only, true);
  assertEquals(String((f.inserts[0].metadata as any).retention_error).startsWith("upload_failed"), true);
});

Deno.test("a duplicate of an earlier bodyless receipt gets the storage pointer attached", async () => {
  const f = fakeSupabase({ insertError: "23505", existingBodyless: true });
  const out = await saveBatPageSnapshot({ ...base, supabase: f.client, html: page });
  const h = await sha(page);
  assertEquals(out, { status: "attached", path: batPageStoragePath(h) });
  assertEquals(f.updates.length, 1);
  assertEquals(f.updates[0].patch, { html_storage_path: batPageStoragePath(h) });
  assertEquals(f.updates[0].filters, { platform: "bat", listing_url: base.listingUrl, html_sha256: h, html: null, html_storage_path: null });
});

Deno.test("a duplicate of a row that already has a body changes nothing", async () => {
  const f = fakeSupabase({ insertError: "23505", existingBodyless: false });
  const out = await saveBatPageSnapshot({ ...base, supabase: f.client, html: page });
  assertEquals(out, { status: "existing_body" });
});

Deno.test("extract-bat-core saves snapshots through the storage retention helper", async () => {
  const src = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  assertEquals(src.includes("saveBatPageSnapshot({ ...args, extractorVersion: EXTRACTOR_VERSION, sha256Hex })"), true);
  assertEquals(src.includes("rows_only: true"), false);
});
