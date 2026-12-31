// The order of one file, and every point where a run can stop. A pretend store and database; invented files only.
import { createHash } from "node:crypto";
import { find, readPlace } from "./place.ts";
import { giveBack, type PlaceDeps, placeRun, sha256, type StoredFile } from "./placeRun.ts";
import { app1, gps, jpeg, PICTURE, tiff } from "./place_fixtures.ts";

function ok(cond: unknown, msg: string) { if (!cond) throw new Error(msg); }
const md5 = (b: Uint8Array) => createHash("md5").update(b).digest("hex");
const PLACE = () => jpeg(app1(tiff(true, [gps()])));

/** One file in a pretend store. `stop` makes one step fail; `parts` stores the new file without a plain fingerprint. */
function pretend(bytes: Uint8Array, opt: { stop?: string; parts?: boolean; rowPlace?: boolean; size?: number | null; loseWrite?: boolean } = {}) {
  let stored = bytes.slice(), etag = `"${md5(bytes)}"`;
  const steps: string[] = [], settled: Record<string, unknown>[] = [];
  // deno-lint-ignore no-explicit-any
  let kept: any = null;
  const file: StoredFile = { bucket_id: "b", object_name: "o.jpg", byte_size: opt.size === undefined ? bytes.length : opt.size, content_type: "image/jpeg",
    cache_control: "3600", etag, row_has_place: opt.rowPlace ?? true };
  const deps: PlaceDeps = {
    // deno-lint-ignore require-await
    async rpc(name, args) {
      const step = name.replace("photo_file_place_", "");
      if (step === "next") return [file];
      steps.push(step === "settle" ? `settle ${args.p_state}` : step);
      if (opt.stop === step) throw new Error("stopped");
      if (step === "keep") kept = structuredClone(args.p_read);
      if (step === "settle") {
        if (args.p_state === "clean" && !(kept && (etag === `"${kept.clean_md5}"` || kept.clean_sha256 === args.p_sha256))) return false;
        settled.push(args);
        return true;
      }
    },
    // deno-lint-ignore require-await
    async get(_f, head) { steps.push(head ? "get head" : "get"); return stored.slice(0, head); },
    // deno-lint-ignore require-await
    async put(_f, b) {
      steps.push("put");
      if (opt.stop === "put") throw new Error("the store answered 500 to the replacement");
      if (!opt.loseWrite) { stored = b.slice(); etag = opt.parts ? '"x-2"' : `"${md5(b)}"`; }
    },
  };
  return { deps, file, steps, settled, stored: () => stored, kept: () => kept };
}

Deno.test("read, keep, replace, confirm: in that order", async () => {
  const original = PLACE(), p = pretend(original);
  ok(JSON.stringify(await placeRun(p.deps, 10)) === '{"clean":1}', "clean");
  ok(p.steps.join() === "get,keep,put,settle clean", p.steps.join());
  const k = p.kept();
  ok(k.original_sha256 === await sha256(original) && k.clean_sha256 === await sha256(p.stored()) && k.clean_md5 === md5(p.stored()), "hashes");
  ok(k.latitude === 12.5 && k.original_etag === p.file.etag && k.byte_size === original.length, "record");
  ok(!readPlace(p.stored()).cuts.length && find(p.stored(), PICTURE) === find(original, PICTURE), "the stored file");
});

Deno.test("no record, no replacement; a refused replacement is tried again later", async () => {
  const a = pretend(PLACE(), { stop: "keep" });
  ok(JSON.stringify(await placeRun(a.deps, 1)) === '{"failed":1}' && !a.steps.includes("put"), a.steps.join());
  ok(a.settled[0].p_state === "waiting" && a.settled[0].p_reason === "stopped", "it stays in line, with the reason");
  const b = pretend(PLACE(), { stop: "put" });
  ok(JSON.stringify(await placeRun(b.deps, 1)) === '{"failed":1}' && b.settled[0].p_state === "waiting", b.steps.join());
});

Deno.test("a file stored in parts is read back; one the store did not take is not called clean", async () => {
  const p = pretend(PLACE(), { parts: true });
  ok(JSON.stringify(await placeRun(p.deps, 1)) === '{"clean":1}', "clean after reading back");
  ok(p.steps.join() === "get,keep,put,settle clean,get,settle clean", p.steps.join());
  const q = pretend(PLACE(), { loseWrite: true });
  ok(JSON.stringify(await placeRun(q.deps, 1)) === '{"failed":1}' && q.settled.at(-1)!.p_state === "waiting", q.steps.join());
});

Deno.test("nothing to take out: the head settles a large file, a row with a place is read whole", async () => {
  const none = jpeg(app1(tiff(true, [[0x010f, 2, "Invented"]])));
  const large = new Uint8Array(300_000); large.set(none);
  const p = pretend(large, { rowPlace: false });
  ok(JSON.stringify(await placeRun(p.deps, 1)) === '{"no_place":1}' && p.steps.join() === "get head,settle no_place", p.steps.join());
  ok(p.settled[0].p_bytes === 262144, "only the head is counted");
  const q = pretend(large, { rowPlace: true });
  await placeRun(q.deps, 1);
  ok(q.steps.join() === "get,settle no_place", q.steps.join());
  // the head of this one holds a place: read whole and taken out
  const place = new Uint8Array(300_000); place.set(PLACE());
  const r = pretend(place, { rowPlace: false });
  ok(JSON.stringify(await placeRun(r.deps, 1)) === '{"clean":1}' && r.steps[0] === "get head" && r.steps[1] === "get", r.steps.join());
});

Deno.test("a missing file, a short or old read and a layout that is refused are never written to", async () => {
  const gone = pretend(PLACE(), { size: null });
  await placeRun(gone.deps, 1);
  ok(gone.steps.join() === "settle waiting" && gone.settled[0].p_reason === "no stored file", gone.steps.join());
  const short = pretend(PLACE(), { size: 99_999 });
  ok(JSON.stringify(await placeRun(short.deps, 1)) === '{"failed":1}' && !short.steps.includes("keep"), short.steps.join());
  const stale = pretend(PLACE());   // the same length, other bytes: an old copy from a cache
  stale.file.etag = `"${"0".repeat(32)}"`;
  ok(JSON.stringify(await placeRun(stale.deps, 1)) === '{"failed":1}' && !stale.steps.includes("keep"), stale.steps.join());
  const odd = pretend(new Uint8Array([...PLACE(), ...Uint8Array.from("\xa9xyz", (c) => c.charCodeAt(0))]));
  ok(JSON.stringify(await placeRun(odd.deps, 1)) === '{"left_alone":1}' && odd.settled[0].p_reason === "video inside" && !odd.steps.includes("put"), odd.steps.join());
});

Deno.test("the way back: proven without writing, written only when asked, never from another file", async () => {
  const original = PLACE(), p = pretend(original);
  await placeRun(p.deps, 1);
  const dry = await giveBack(p.deps, p.file, p.kept(), false);
  ok(dry.original_again && !dry.written && await sha256(p.stored()) === p.kept().clean_sha256, "proven, nothing written");
  const wet = await giveBack(p.deps, p.file, p.kept(), true);
  ok(wet.written && await sha256(p.stored()) === await sha256(original) && p.settled.at(-1)!.p_state === "put_back", "the original is back");
  const twice = await giveBack(p.deps, p.file, p.kept(), true);
  ok(!twice.stored_file_is_the_clean_one && !twice.written, "not from a file that is not the clean one");
});
