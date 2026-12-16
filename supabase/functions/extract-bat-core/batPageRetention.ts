/**
 * BaT full-page retention in Supabase Storage (GB-31, 2026-12-16).
 *
 * Since 9f50c59c6 (2026-09-27) extract-bat-core wrote a fetch receipt only (html NULL, metadata.rows_only=true),
 * so a field the extractor missed could not be re-extracted ("fetch once, extract forever").
 *
 * The body must not go back into a Postgres text column (that is what grew listing_page_snapshots to 17 GB).
 * Each fetched page is uploaded as an object in the private bucket listing-snapshots, the same pointer pattern
 * extract-bonhams uses: the row keeps html NULL and carries html_storage_path, html_sha256 and content_length.
 * Objects are gzip (.html.gz, content type application/gzip, metadata.storage_encoding = gzip); every storage-body
 * reader decodes them through _shared/snapshotStorageBody.ts. html_sha256 stays the hash of the raw page.
 *
 * DB cost per fetch stays one INSERT into listing_page_snapshots (plus one storage.objects metadata row);
 * only when that INSERT hits the (platform, listing_url, html_sha256) unique key, and the existing row is a
 * bodyless receipt, is the pointer attached to it with one UPDATE of html_storage_path (not a trigger column).
 * Retention never throws: a storage failure falls back to the receipt exactly as written before.
 */
import { stripNul } from "../_shared/archiveFetch.ts";
import { gzipBytes } from "../_shared/snapshotStorageBody.ts";

export const BAT_SNAPSHOT_BUCKET = "listing-snapshots";

export function batPageStoragePath(sha256: string): string {
  return "bat/lot-pages/" + sha256 + ".html.gz";
}

export type RetentionOutcome =
  | { status: "retained"; path: string }
  | { status: "existing_body" }
  | { status: "attached"; path: string }
  | { status: "receipt_only"; reason: string };

export interface BatSnapshotArgs {
  supabase: any;
  listingUrl: string;
  httpStatus: number | null;
  success: boolean;
  errorMessage: string | null;
  html: string | null;
  fetchedAt?: string | null;
  metadata?: Record<string, unknown>;
  extractorVersion: string;
  sha256Hex: (s: string) => Promise<string>;
}

function receiptPayload(a: BatSnapshotArgs, htmlSha: string | null, contentLength: number, retentionError?: string) {
  return {
    platform: "bat",
    listing_url: a.listingUrl,
    fetch_method: "direct",
    http_status: a.httpStatus,
    success: a.success,
    fetched_at: a.fetchedAt ?? new Date().toISOString(),
    error_message: a.errorMessage,
    html: null,
    html_sha256: htmlSha,
    content_length: contentLength,
    metadata: {
      ...(a.metadata || {}),
      rows_only: true,
      extractor_version: a.extractorVersion,
      ...(retentionError ? { retention_error: retentionError } : {}),
    },
  };
}

async function insertReceipt(a: BatSnapshotArgs, htmlSha: string | null, len: number, retentionError?: string) {
  const { error } = await a.supabase.from("listing_page_snapshots").insert(receiptPayload(a, htmlSha, len, retentionError));
  if (error && String((error as any).code || "") !== "23505") {
    console.warn("listing_page_snapshots insert failed (non-fatal):", error?.message || error);
  }
}

export async function saveBatPageSnapshot(a: BatSnapshotArgs): Promise<RetentionOutcome> {
  try {
    const raw = a.html ?? null;
    const htmlText = stripNul(raw);
    const htmlSha = raw ? await a.sha256Hex(raw) : null;
    const contentLength = raw ? raw.length : 0;

    // Failed fetches and empty bodies stay receipts, as before.
    if (!a.success || !htmlText || !raw) {
      await insertReceipt(a, htmlSha, contentLength);
      return { status: "receipt_only", reason: "no_body" };
    }

    // A page containing NUL cannot be represented as Postgres text, and dropping it would make the stored
    // bytes disagree with html_sha256, so it stays a receipt.
    if (htmlText !== raw) {
      await insertReceipt(a, htmlSha, contentLength, "nul_in_body");
      return { status: "receipt_only", reason: "nul_in_body" };
    }

    const path = batPageStoragePath(htmlSha!);
    const bytes = await gzipBytes(new TextEncoder().encode(htmlText));
    const up = await a.supabase.storage.from(BAT_SNAPSHOT_BUCKET)
      .upload(path, bytes, { contentType: "application/gzip", upsert: true });
    if (up?.error) {
      const reason = "upload_failed: " + String(up.error.message || up.error).slice(0, 120);
      console.warn("extract-bat-core page retention: " + reason);
      await insertReceipt(a, htmlSha, contentLength, reason);
      return { status: "receipt_only", reason };
    }

    const { error } = await a.supabase.from("listing_page_snapshots").insert({
      platform: "bat",
      listing_url: a.listingUrl,
      fetch_method: "direct",
      http_status: a.httpStatus,
      success: a.success,
      fetched_at: a.fetchedAt ?? new Date().toISOString(),
      error_message: a.errorMessage,
      html: null,
      html_storage_path: path,
      html_sha256: htmlSha,
      content_length: contentLength,
      metadata: {
        ...(a.metadata || {}),
        rows_only: false,
        body_store: "storage",
        stored_representation: "utf8_text",
        storage_encoding: "gzip",
        extractor_version: a.extractorVersion,
      },
    });
    if (!error) return { status: "retained", path };
    if (String((error as any).code || "") !== "23505") {
      console.warn("listing_page_snapshots insert failed (non-fatal):", error?.message || error);
      return { status: "receipt_only", reason: "insert_failed" };
    }

    // Same page already recorded for this URL. If that row is a bodyless receipt, give it the pointer.
    const upd = await a.supabase.from("listing_page_snapshots")
      .update({ html_storage_path: path })
      .eq("platform", "bat")
      .eq("listing_url", a.listingUrl)
      .eq("html_sha256", htmlSha)
      .is("html", null)
      .is("html_storage_path", null)
      .select("id");
    if (upd?.error) {
      console.warn("listing_page_snapshots pointer attach failed (non-fatal):", upd.error?.message || upd.error);
      return { status: "receipt_only", reason: "attach_failed" };
    }
    return Array.isArray(upd?.data) && upd.data.length > 0 ? { status: "attached", path } : { status: "existing_body" };
  } catch (e: any) {
    console.warn("listing_page_snapshots save failed (non-fatal):", e?.message || String(e));
    return { status: "receipt_only", reason: "exception" };
  }
}
