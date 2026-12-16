// view_my_photos: hands the signed-in person's own stored photos to their agent as images, so the agent can look.
// Read-only, and closed to everyone but an active admin by the connector's default gate: it exists to measure whether
// an image block reaches the model, how many fit and how small a photo may be, before any photo queue is built on it.
// It serves stored files only: the small JPEG the phone stores beside an original when there is one, else the original.
// A photo held only as HEIC is named and left out, never rendered (renders are billed).
// The account comes from the credential, never from an argument, and nothing here says what a photo shows.

import { callerUserId, isServiceCaller } from "./callerRelay.ts";
import type { CallerContext } from "./ownerStatements.ts";

export const VIEW_MY_PHOTOS = "view_my_photos";
export const MAX_PHOTOS = 20;
export const MAX_PHOTO_BYTES = 1_000_000;
export const MAX_TOTAL_BYTES = 3_000_000;

export const OWN_PHOTO_TOOLS = [{
  name: VIEW_MY_PHOTOS,
  annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false, title: "View My Photos" },
  description:
    "Look at the signed-in person's own photos. Pass up to 20 photo ids; each photo comes back as an image after a " +
    "line with its id. Answer only from what the image shows. Photos that cannot be sent are listed with the reason.",
  inputSchema: {
    type: "object",
    additionalProperties: false,
    required: ["image_ids"],
    properties: {
      image_ids: { type: "array", minItems: 1, maxItems: MAX_PHOTOS, items: { type: "string", format: "uuid" } },
    },
  },
}];

export type ImageContent = { type: "image"; data: string; mimeType: string };
export type PhotoResult = { content: Array<{ type: "text"; text: string } | ImageContent>; isError?: boolean };
export type PhotoRow = { id: string; image_url: string | null; file_size: number | null; file_hash: string | null };
export interface PhotoStore {
  /** The person's own rows among these ids: user_id = owner, not sensitive, not superseded. */
  rows(owner: string, ids: string[]): Promise<PhotoRow[]>;
  download(bucket: string, path: string): Promise<Uint8Array | null>;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** What the bytes are, not what the name says. Only formats a model accepts. */
export function imageType(b: Uint8Array): string | null {
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
  if (b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return "image/png";
  const at = (i: number) => String.fromCharCode(...b.subarray(i, i + 4));
  return at(0) === "RIFF" && at(8) === "WEBP" ? "image/webp" : null;
}

/**
 * The small JPEG the phone stores beside an original (PhotoCopy.swift writes this path), from the row's owner and hash.
 * Uploads never overwrite, so a different size or quality is a different name in both places.
 */
export function copyObject(owner: string, fileHash: string | null): { bucket: string; path: string } | null {
  if (!UUID.test(owner) || !/^[0-9a-f]{64}$/.test(fileHash ?? "")) return null;
  return { bucket: "vehicle-photos", path: `users/${owner.toLowerCase()}/capture-relay/${fileHash}/nuke-copy-1080-q70.jpg` };
}

/** Bucket and path of a file in this project's storage, or null for any other address. */
export function storedObject(url: string | null, supabaseUrl: string): { bucket: string; path: string } | null {
  const prefix = `${supabaseUrl}/storage/v1/object/public/`;
  if (!url?.startsWith(prefix)) return null;
  const [bucket, ...rest] = url.slice(prefix.length).split("?")[0].split("/");
  try {
    const path = decodeURIComponent(rest.join("/"));
    return bucket && path && !path.split("/").includes("..") ? { bucket, path } : null;
  } catch {
    return null;
  }
}

function base64(bytes: Uint8Array): string {
  let s = "";
  for (let i = 0; i < bytes.length; i += 8192) s += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(s);
}

const fail = (message: string): PhotoResult => ({ content: [{ type: "text", text: JSON.stringify({ error: message }) }], isError: true });

export async function viewMyPhotos(
  args: Record<string, unknown>, caller: CallerContext | undefined, store: PhotoStore, supabaseUrl: string,
): Promise<PhotoResult> {
  const owner = isServiceCaller(caller) ? null : callerUserId(caller);
  if (!owner) return fail("Sign in as a person: this credential has no photos of its own.");
  const asked = args.image_ids;
  if (!Array.isArray(asked) || !asked.length || asked.length > MAX_PHOTOS || !asked.every((i) => typeof i === "string" && UUID.test(i))) {
    return fail(`image_ids must be 1 to ${MAX_PHOTOS} photo ids.`);
  }
  const ids = [...new Set(asked.map((i: string) => i.toLowerCase()))];
  const rows = new Map((await store.rows(owner, ids)).map((r) => [r.id, r]));
  const content: PhotoResult["content"] = [];
  const notSent: Array<{ image_id: string; reason: string }> = [];
  let total = 0;
  for (const id of ids) {
    const skip = (reason: string) => { notSent.push({ image_id: id, reason }); };
    const row = rows.get(id);
    // One answer for missing, someone else's and withheld, so an id tells the caller nothing.
    if (!row) { skip("not one of your photos"); continue; }
    const copy = copyObject(owner, row.file_hash);
    let bytes = copy && await store.download(copy.bucket, copy.path);
    let mimeType = bytes && bytes.length <= MAX_PHOTO_BYTES ? imageType(bytes) : null;
    if (!bytes || !mimeType) {
      const object = storedObject(row.image_url, supabaseUrl);
      if (!object) { skip("no stored file"); continue; }
      if ((row.file_size ?? 0) > MAX_PHOTO_BYTES) { skip("file too large"); continue; }
      bytes = await store.download(object.bucket, object.path);
      if (!bytes) { skip("file could not be read"); continue; }
      if (bytes.length > MAX_PHOTO_BYTES) { skip("file too large"); continue; }
      mimeType = imageType(bytes);
      if (!mimeType) { skip("not a JPEG, PNG or WebP"); continue; }
    }
    if (total + bytes.length > MAX_TOTAL_BYTES) { skip("reply is full; ask again for this one"); continue; }
    total += bytes.length;
    content.push({ type: "text", text: JSON.stringify({ image_id: id, bytes: bytes.length }) }, { type: "image", data: base64(bytes), mimeType });
  }
  content.push({ type: "text", text: JSON.stringify({ sent: content.length / 2, total_bytes: total, not_sent: notSent }) });
  return { content };
}
