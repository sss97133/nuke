// Run: deno test --allow-read supabase/functions/mcp-connector/ownPhotos_test.ts
// Every id, address and byte here is invented.
import { copyObject, imageType, MAX_PHOTO_BYTES, MAX_PHOTOS, OWN_PHOTO_TOOLS, type PhotoRow, storedObject, viewMyPhotos } from "./ownPhotos.ts";

const URL_BASE = "https://example.supabase.co";
const ME = "11111111-1111-4111-8111-111111111111", OTHER = "22222222-2222-4222-8222-222222222222";
const id = (n: number) => `aaaaaaaa-aaaa-4aaa-8aaa-${String(n).padStart(12, "0")}`;
const at = (path: string) => `${URL_BASE}/storage/v1/object/public/photos/${path}`;
const jpeg = (size = 64) => { const b = new Uint8Array(size).fill(7); b.set([0xff, 0xd8, 0xff]); return b; };
const eq = (a: unknown, b: unknown, what: string) => {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: ${JSON.stringify(a)} is not ${JSON.stringify(b)}`);
};

function store(photos: Array<Omit<PhotoRow, "file_hash"> & { owner: string; file_hash?: string }>, files: Record<string, Uint8Array>) {
  const asked: string[] = [], opened: string[] = [];
  return {
    asked, opened,
    rows: async (owner: string, ids: string[]) => { asked.push(owner); return photos.filter((p) => p.owner === owner && ids.includes(p.id)).map((p) => ({ file_hash: null, ...p })); },
    download: async (_bucket: string, path: string) => { opened.push(path); return files[path] ?? null; },
  };
}
const last = (r: { content: unknown[] }) => JSON.parse((r.content.at(-1) as { text: string }).text);

Deno.test("a person's photo comes back as an image block holding the stored bytes, after a line with its id only", async () => {
  const bytes = jpeg(20_000);
  const s = store([{ id: id(1), owner: ME, image_url: at("a%20b.jpg?x=1"), file_size: 20_000 }], { "a b.jpg": bytes });
  const r = await viewMyPhotos({ image_ids: [id(1), id(1).toUpperCase()] }, { userId: ME }, s, URL_BASE);
  eq(r.content.map((c) => c.type), ["text", "image", "text"], "blocks");
  eq(JSON.parse((r.content[0] as { text: string }).text), { image_id: id(1), bytes: 20_000 }, "label");
  const image = r.content[1] as { data: string; mimeType: string };
  eq(image.mimeType, "image/jpeg", "type");
  eq([...Uint8Array.from(atob(image.data), (c) => c.charCodeAt(0))], [...bytes], "bytes");
  eq(last(r), { sent: 1, total_bytes: 20_000, not_sent: [] }, "summary");
});

Deno.test("another account's photo is never opened, and reads the same as one that does not exist", async () => {
  const s = store([{ id: id(1), owner: OTHER, image_url: at("a.jpg"), file_size: 9 }], { "a.jpg": jpeg() });
  const r = await viewMyPhotos({ image_ids: [id(1), id(2)], user_id: OTHER }, { userId: ME }, s, URL_BASE);
  eq(s.asked, [ME], "account");
  eq(s.opened, [], "opened");
  eq(last(r).not_sent.map((n: { reason: string }) => n.reason), ["not one of your photos", "not one of your photos"], "reasons");
});

Deno.test("the service key and an agent key with no person have no photos", async () => {
  for (const caller of [undefined, { userId: "service-role" }, { userId: "agent:anon" }]) {
    const s = store([], {});
    const r = await viewMyPhotos({ image_ids: [id(1)] }, caller, s, URL_BASE);
    eq([r.isError, s.asked.length], [true, 0], `caller ${caller?.userId}`);
  }
});

Deno.test("a HEIC, a large file, an outside address and a missing file are named and not sent", async () => {
  const heic = new TextEncoder().encode("\0\0\0\x18ftypheic");
  const urls = [at("h.jpg"), at("big.jpg"), "https://elsewhere.test/x.jpg", at("gone.jpg"), at("lies.jpg")];
  const s = store(urls.map((image_url, i) => ({ id: id(i), owner: ME, image_url, file_size: i === 1 ? MAX_PHOTO_BYTES + 1 : null })),
    { "h.jpg": heic, "big.jpg": jpeg(), "lies.jpg": jpeg(MAX_PHOTO_BYTES + 1) });
  const r = await viewMyPhotos({ image_ids: urls.map((_, i) => id(i)) }, { userId: ME }, s, URL_BASE);
  eq(last(r).not_sent.map((n: { reason: string }) => n.reason),
    ["not a JPEG, PNG or WebP", "file too large", "no stored file", "file could not be read", "file too large"], "reasons");
  eq(r.content.length, 1, "nothing sent");
  eq(s.opened.includes("big.jpg"), false, "a file known to be too large was downloaded");
});

Deno.test("the small copy beside an original is sent in its place, and the original when there is none or it is bad", async () => {
  const hash = "a".repeat(64), copy = `users/${ME}/capture-relay/${hash}/nuke-copy-1080-q70.jpg`;
  const heic = new TextEncoder().encode("\0\0\0\x18ftypheic");
  const photo = { id: id(1), owner: ME, image_url: at("h.heic"), file_size: 4_000_000, file_hash: hash };
  const s = store([photo], { "h.heic": heic, [copy]: jpeg(200_000) });
  eq(last(await viewMyPhotos({ image_ids: [id(1)] }, { userId: ME }, s, URL_BASE)).total_bytes, 200_000, "copy sent");
  eq(s.opened, [copy], "the original was opened too");
  for (const bad of [undefined, heic, jpeg(MAX_PHOTO_BYTES + 1)]) {
    const t = store([{ ...photo, image_url: at("o.jpg"), file_size: 900 }], { "o.jpg": jpeg(900), ...(bad && { [copy]: bad }) });
    eq(last(await viewMyPhotos({ image_ids: [id(1)] }, { userId: ME }, t, URL_BASE)).total_bytes, 900, "original sent");
  }
});

// The phone writes the same path: apps/nuke-capture-ios/UnitTests/PhotoCopyTests.swift.
Deno.test("a copy's path comes only from a person's id and a real hash", () => {
  const hash = "a".repeat(64);
  eq(copyObject(ME.toUpperCase(), hash), { bucket: "vehicle-photos", path: `users/${ME}/capture-relay/${hash}/nuke-copy-1080-q70.jpg` }, "path");
  for (const h of [null, "", "../" + hash, hash.slice(1), hash.toUpperCase()]) eq(copyObject(ME, h), null, `hash ${h}`);
  eq(copyObject("service-role", hash), null, "no person");
});

Deno.test("a full reply says which photos to ask for again", async () => {
  const s = store([1, 2, 3, 4].map((n) => ({ id: id(n), owner: ME, image_url: at(`${n}.jpg`), file_size: 900_000 })),
    Object.fromEntries([1, 2, 3, 4].map((n) => [`${n}.jpg`, jpeg(900_000)])));
  const r = last(await viewMyPhotos({ image_ids: [1, 2, 3, 4].map(id) }, { userId: ME }, s, URL_BASE));
  eq([r.sent, r.not_sent[0].image_id], [3, id(4)], "the fourth");
});

Deno.test("bad id lists are refused before any read", async () => {
  for (const image_ids of [undefined, [], "x", ["not-an-id"], [1], Array.from({ length: MAX_PHOTOS + 1 }, (_, i) => id(i))]) {
    const s = store([], {});
    eq([(await viewMyPhotos({ image_ids }, { userId: ME }, s, URL_BASE)).isError, s.asked.length], [true, 0], "refused");
  }
});

Deno.test("addresses and bytes are judged by what they are", () => {
  eq(storedObject(at("a/../b.jpg"), URL_BASE), null, "a climbing path");
  eq(storedObject(at("%2e%2e/b.jpg"), URL_BASE), null, "an encoded climbing path");
  eq(storedObject(at("%zz.jpg"), URL_BASE), null, "a broken address");
  eq(storedObject(`${URL_BASE}/storage/v1/render/image/public/photos/a.jpg`, URL_BASE), null, "a billed render");
  eq(imageType(new TextEncoder().encode("RIFF1234WEBP")), "image/webp", "webp");
  eq(imageType(new Uint8Array()), null, "empty");
});

Deno.test("index.ts reads only the caller's own photos and leaves the tool closed to everyone but an admin", async () => {
  const src = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  const body = src.slice(src.indexOf("function handleViewMyPhotos("), src.indexOf("\n}\n", src.indexOf("function handleViewMyPhotos(")));
  for (const filter of ['.eq("user_id", owner)', '.not("is_sensitive", "is", true)', '.not("is_superseded", "is", true)']) {
    eq(body.includes(filter), true, filter);
  }
  for (const open of ["PUBLIC_TOOLS = new Set([", "SIGN_IN_READ_TOOLS = new Set([", "WRITE_TIERS: Record<string, WriteTier> = {"]) {
    const start = src.indexOf(open);
    eq(start > 0 && !src.slice(start, src.indexOf(";", start)).includes("view_my_photos"), true, `listed in ${open}`);
  }
  eq(OWN_PHOTO_TOOLS[0].annotations.readOnlyHint, true, "read-only");
});
