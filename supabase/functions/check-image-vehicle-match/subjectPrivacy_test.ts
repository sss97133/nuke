import { attachSubjectPrivacy, hydrateSubjectPrivacy, privateSubjectPrivacyQualified, validDevicePrivacyReceipt, subjectSourceFamily,
  subjectPrivacyLookupComplete, subjectSourceAvailable, subjectSourceCanEstablishPrivacy } from "./subjectPrivacy.ts";
import { projectSourceIdentities, attachSourceIdentityRecords } from "./sourceIdentity.ts";
import { qualifySubjectSource } from "./subjectReader.ts";
import { captureTrustedJPEGInputs, captureVisionInputs, visionInputSHA256 } from "./inputCustody.ts";
import { resolveSubjectBatch, retainDeviceSourceReading, type SubjectStore } from "./subjectService.ts";
import { assessSubjectAdmission } from "./subjectReplay.ts";
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const user = id(9000), at = "2026-10-18T00:00:00Z", origin = "https://qkgaybvrernstplzjaam.supabase.co";
const clone = <T>(v: T): T => JSON.parse(JSON.stringify(v));
function equal(a: unknown, b: unknown) { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${JSON.stringify(a)} != ${JSON.stringify(b)}`); }
async function fixture(count = 2) {
  const bytes = Array.from({ length: count }, (_, n) => new Uint8Array([255, 216, 255, n + 1]));
  const sources: any[] = [];
  for (let n = 0; n < count; n++) {
    const hash = await visionInputSHA256(bytes[n]), path = `users/${user}/capture-relay/${hash}/synthetic-${n}.JPG`;
    sources.push({ id: id(n + 1), user_id: user, source: "capture_relay_ios", file_hash: hash, storage_path: path,
      image_url: `${origin}/storage/v1/object/public/vehicle-photos/${path}`, created_at: "2026-10-17T00:00:00.000001Z", taken_at: null,
      vision_gate_status: "pending", ai_processing_status: "pending", is_sensitive: false, is_document: false, is_duplicate: false, is_superseded: false });
  }
  const native = (s: any) => ({ method: "device_privacy_v1", purpose: "own_private_visual_subjects", policy_version: 1, owner_user_id: user,
    source_sha256: s.file_hash, source_byte_length: 4, observed_at: "2026-10-17T00:00:00Z", classifier_revision: 2, face_revision: 3,
    os_major: 26, classifier_completed: true, face_completed: true, pixels_eligible: true, clutter: false, personal: false,
    prominent_face: false, is_vehicle: true, max_core_confidence: 0.8, total_vehicle_confidence: 0.8, face_threshold: 0.045,
    labels: [{ identifier: "car", confidence: 0.8 }], decode: { contract: "imageio_thumbnail_512_v1", max_pixel: 512,
      orientation_applied: true, input_sha256: "b".repeat(64), width: 1, height: 1, byte_length: 4 } });
  let fetches = 0, modelCalls = 0;
  const capture = async (rows: any[], url: string) => await captureTrustedJPEGInputs(rows, url, { now: () => new Date(at), fetch: async (url: any) => {
    fetches++; const index = sources.findIndex(s => String(url).includes(s.storage_path));
    return new Response(bytes[index], { headers: { "Content-Type": "image/jpeg" } });
  } });
  const heads: any[] = [], retained: any[] = [];
  const store: SubjectStore = {
    sources: async (_u, ids) => attachSubjectPrivacy(sources.filter(s => ids.includes(s.id)), heads, true),
    readings: async () => [], candidates: async () => ({ kind: "account_associated_terminal_vehicles", vehicle_ids: [], retrieved: 0,
      exhausted: true, truncated: false, reference_photos_assessed: 0, unavailable_references: [], global_novelty_asserted: false }),
    retainPrivacy: async (image_id, envelope) => { heads.push({ id: id(100 + heads.length), image_id, observed_by: "device_privacy_v1", is_active: true,
      superseded_by: null, confidence_basis: { device_privacy_v1: { state: "active", envelope } } }); return id(100 + heads.length); },
    retainReading: async (_i, e) => { retained.push(e); return id(200); },
    admission: async e => assessSubjectAdmission(e, user, { sources: await store.sources(user, e.inputs.map(i => i.image_id)), readings: [], readings_complete: true }),
    ingest: async () => ({ id: id(300), cluster_id: id(400) }),
  };
  const vision = async (options: any) => {
    modelCalls++;
    const submitted = options.parts.filter((p: any) => p.imageUrl).map((p: any) => p.imageUrl);
    equal(submitted, bytes.map(b => `data:image/jpeg;base64,${btoa(String.fromCharCode(...b))}`));
    return { provider: "synthetic", model: "synthetic", data: { frames: sources.map(s => ({ image_id: s.id, medium: "photograph", view: "exterior", primary_subject: "vehicle", bbox: [0, 0, 1, 1] })),
      correspondences: [{ left_image_id: sources[0].id, right_image_id: sources[1].id, features: ["body_geometry", "fixed_wear"].map(kind =>
        ({ kind, left_witness: "specific seam and fixed notch", right_witness: "corresponding seam and fixed notch" })) }] } };
  };
  return { bytes, sources, native, capture, heads, retained, store, vision, counts: () => ({ fetches, modelCalls }), request: () => ({ user_id: user,
    image_ids: sources.map(s => s.id), expected_source_hashes: Object.fromEntries(sources.map(s => [s.id, s.file_hash])),
    device_privacy_receipts: Object.fromEntries(sources.map(s => [s.id, native(s)])) }) };
}

Deno.test("one existing source capture qualifies native privacy with zero extra providers and exact one subject request", async () => {
  const f = await fixture(), before = clone(f.sources);
  const result = await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
  equal(result.status, "resolved"); equal(f.counts(), { fetches: 4, modelCalls: 1 }); equal(f.heads.length, 2);
  equal(f.sources, before); // Global gate, processing state, visibility flags and canonical attachments are untouched.
  const own = await f.store.sources(user, [f.sources[0].id]);
  equal(privateSubjectPrivacyQualified(own[0], user, at), true);
  equal(qualifySubjectSource(f.retained[0].inputs[0], own[0], user, at), true);
});
Deno.test("free privacy qualification admits two then one originals independently of a paid reading", async () => {
  const f = await fixture(3), originals = clone(f.sources);
  const capturePrivacy = (sources: any[]) => captureVisionInputs(sources, { now: () => new Date(at), fetch: async url => {
    const i = f.sources.findIndex(source => String(url).includes(source.storage_path));
    return new Response(f.bytes[i], { headers: { "Content-Type": "image/jpeg" } });
  } });
  for (const ids of [f.sources.slice(0, 2).map(s => s.id), [f.sources[2].id]]) {
    const request = f.request();
    const result = await resolveSubjectBatch(f.store, { ...request, image_ids: ids,
      expected_source_hashes: Object.fromEntries(ids.map(id => [id, request.expected_source_hashes[id]])),
      device_privacy_receipts: Object.fromEntries(ids.map(id => [id, request.device_privacy_receipts[id]])), privacy_only: true }, origin,
      { capturePrivacy, vision: async () => { throw new Error("free qualification must not call a provider"); }, now: () => new Date(at) });
    equal(result.status, "privacy_qualified"); equal(result.persisted_image_ids, []);
    equal("inference_started" in result && result.inference_started, false);
  }
  equal(f.heads.length, 3); equal(f.retained, []); equal(f.sources, originals); equal(f.counts().modelCalls, 0);
  const request = f.request(); delete (request as any).device_privacy_receipts;
  equal((await resolveSubjectBatch(f.store, request, origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) })).status, "resolved");
  equal(f.counts().modelCalls, 1);
});
Deno.test("free qualification preserves source byte and allowed-scope holds without provider calls", async () => {
  for (const mode of ["changed", "outside", "withdrawn"]) {
    const f = await fixture(), request = { ...f.request(), privacy_only: true };
    if (mode === "changed") request.device_privacy_receipts[f.sources[0].id].source_sha256 = "a".repeat(64);
    if (mode === "outside") Object.assign(request, { allowed_source_hashes: { [f.sources[0].id]: f.sources[0].file_hash } });
    if (mode === "withdrawn") f.heads.push({ image_id: f.sources[0].id, observed_by: "device_privacy_v1", confidence_basis: { device_privacy_v1: { state: "withdrawn" } } });
    const result = await resolveSubjectBatch(f.store, request, origin, { vision: async () => { throw new Error("provider forbidden"); }, now: () => new Date(at) });
    equal(result.status, "refused"); equal(f.retained.length, 0); equal(f.counts().modelCalls, 0);
  }
});

Deno.test("pending native proof cannot capture an outside or changed automatic context", async () => {
  for (const drift of [false, true]) {
    const f = await fixture(), [fresh, context] = f.sources;
    context.vision_gate_status = "approved";
    f.store.context = async () => ({ sources: await f.store.sources(user, [context.id]), coverage: {} });
    const req = f.request();
    const result = await resolveSubjectBatch(f.store, { ...req, image_ids: [fresh.id],
      expected_source_hashes: { [fresh.id]: fresh.file_hash },
      device_privacy_receipts: { [fresh.id]: req.device_privacy_receipts[fresh.id] },
      allowed_source_hashes: { [fresh.id]: fresh.file_hash, ...(drift ? { [context.id]: "f".repeat(64) } : {}) } }, origin,
      { capture: f.capture, vision: f.vision, now: () => new Date(at) });
    equal("refusal" in result && result.refusal, drift ? "source_changed" : "source_outside_allowed_scope");
    equal(f.counts(), { fetches: 0, modelCalls: 0 }); equal(f.heads.length, 0); equal(f.retained.length, 0);
  }
});

Deno.test("an explicit complete scope still admits its own pending privacy proofs before one subject read", async () => {
  const f = await fixture(), req = f.request();
  const result = await resolveSubjectBatch(f.store, { ...req, allowed_source_hashes: req.expected_source_hashes }, origin,
    { capture: f.capture, vision: f.vision, now: () => new Date(at) });
  equal(result.status, "resolved"); equal(f.counts(), { fetches: 4, modelCalls: 1 }); equal(f.heads.length, 2);
});

Deno.test("unsupported native revisions, unavailable detectors, junk and clocks refuse before any fetch or provider", async () => {
  for (const change of [{ classifier_revision: 99 }, { face_revision: 99 }, { policy_version: 2 }, { os_major: 27 },
    { face_completed: false }, { classifier_completed: false }, { source_sha256: "f".repeat(64) }, { source_byte_length: 0 },
    { observed_at: "2026-10-18T00:06:00Z" }, { observed_at: "infinity" }, { pixels_eligible: false },
    { labels: [{ identifier: "document", confidence: 0.9 }] }, { prominent_face: true, is_vehicle: false },
    { decode: { contract: "thumbnail_from_album", input_sha256: "b".repeat(64) } }]) {
    const f = await fixture(), req = f.request(); Object.assign(req.device_privacy_receipts[f.sources[0].id], change);
    equal((await resolveSubjectBatch(f.store, req, origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) })).status, "refused");
    equal(f.counts(), { fetches: 0, modelCalls: 0 });
  }
});

Deno.test("actual original length mismatch and failed protected intake cannot reach a paid callback", async () => {
  for (const storageFailure of [false, true]) {
    const f = await fixture(), req = f.request();
    if (storageFailure) f.store.retainPrivacy = async () => { throw new Error("synthetic unavailable storage"); };
    else req.device_privacy_receipts[f.sources[0].id].source_byte_length = 3;
    const r = await resolveSubjectBatch(f.store, req, origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
    equal(r.status, "refused"); equal(f.counts().modelCalls, 0);
  }
});

Deno.test("exact-source purpose qualification fails after byte, locator, microsecond clock, gate or privacy changes", async () => {
  const f = await fixture(); await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
  const source: any = (await f.store.sources(user, [f.sources[0].id]))[0];
  for (const change of [{ user_id: id(9999) }, { file_hash: "f".repeat(64) }, { created_at: "2026-10-17T00:00:00.000002Z" },
    { taken_at: "2026-10-17T01:00:00Z" }, { image_url: "https://private.invalid/other.jpg" }, { storage_path: "other" },
    { vision_gate_status: null }, { vision_gate_status: "review_needed" }, { vision_gate_status: "rejected_personal" },
    { is_sensitive: true }, { is_document: true }, { is_duplicate: true }, { is_superseded: true }, { private_subject_privacy_complete: false }]) {
    const current = { ...source, ...change };
    equal(qualifySubjectSource(f.retained[0].inputs[0], current, user, at), false);
  }
});

Deno.test("a privacy withdrawal remains blocking after supersession and global approval", async () => {
  const f = await fixture(); await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
  const withdrawn = clone(f.heads[0]); withdrawn.is_active = false; withdrawn.superseded_by = id(999);
  withdrawn.confidence_basis.device_privacy_v1.state = "withdrawn"; f.heads.push(withdrawn);
  f.sources[0].vision_gate_status = "approved";
  const current = await f.store.sources(user, [f.sources[0].id]);
  equal(qualifySubjectSource(f.retained[0].inputs[0], current[0], user, at), false);
  const calls = f.counts();
  equal((await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) })).status, "refused");
  equal(f.counts(), calls);
});

Deno.test("legacy labels, album names and source IDs cannot replace exact native receipt evidence", async () => {
  const f = await fixture(), source = f.sources[0];
  equal(validDevicePrivacyReceipt({ labels: ["car"], source_id: source.id, album: "year make model" }, source, at), false);
  equal(privateSubjectPrivacyQualified({ ...source, apple_ml_labels: ["car"], private_subject_privacy: [] }, user, at), false);
});

Deno.test("current purpose permission is separate from immutable old model custody and preserves native Float thresholds", async () => {
  const f = await fixture(), native = f.native(f.sources[0]);
  Object.assign(native, { is_vehicle: false, max_core_confidence: Math.fround(0.1), total_vehicle_confidence: Math.fround(0.3) });
  equal(validDevicePrivacyReceipt(native, f.sources[0], at), true);
  await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
  const current = (await f.store.sources(user, [f.sources[0].id]))[0];
  const oldInput: any = { ...f.retained[0].inputs[0], representation: "source", input_sha256: f.sources[0].file_hash,
    source_bytes_qualified: true, derivation_qualified: false, derivation: undefined,
    input_url: f.sources[0].image_url, captured_at: "2026-10-17T00:00:01Z" };
  equal(qualifySubjectSource(oldInput, current, user, "2026-10-17T00:00:02Z", at), true);
  equal(qualifySubjectSource(oldInput, current, user, "2026-10-17T00:00:02Z", "2026-10-17T00:00:03Z"), false);
});

Deno.test("a typed audited leaf needs its own family-bound permission and reuses old reading/anchor with no model call", async () => {
  const f = await fixture();
  for (const source of f.sources) Object.assign(source, { vehicle_id: null, taken_at: "2026-10-16T00:00:00Z", superseded_by: null,
    superseded_at: null, duplicate_of: null, exif_data: { uuid: `synthetic-${source.id}`, camera_make: "Apple", camera_model: "synthetic" } });
  await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
  const modelEnvelope = f.retained[0], root = f.sources[0], peer = f.sources[1];
  root.vehicle_id = id(7000);
  const leaf = { ...clone(root), id: id(10), vehicle_id: null, is_duplicate: true, duplicate_of: root.id };
  Object.assign(root, { is_superseded: true, superseded_by: leaf.id, superseded_at: "2026-10-18T00:00:01Z" });
  const audits = [{ id: id(8000), observation_type: "image", old_observation_id: root.id, new_observation_id: leaf.id,
    old_vehicle_id: id(7000), new_vehicle_id: null, created_at: root.superseded_at }];
  const lookup = (ids: string[]) => {
    const projected = projectSourceIdentities(user, ids, [root, leaf, peer], audits, true);
    return attachSourceIdentityRecords(projected.sources, attachSubjectPrivacy([root, leaf, peer], f.heads, true)) as any;
  };
  const input = modelEnvelope.inputs.find((i: any) => i.image_id === root.id);
  equal(qualifySubjectSource(input, lookup([root.id])[0], user, modelEnvelope.read_at, "2026-10-18T00:00:03Z"), false);
  // A fresh independently captured leaf privacy receipt, never the ancestor's permission.
  const family = subjectSourceFamily(lookup([root.id])[0]);
  const privacyEnvelope = clone(f.heads[0].confidence_basis.device_privacy_v1.envelope);
  privacyEnvelope.read_at = "2026-10-18T00:00:02Z"; privacyEnvelope.source_family = family;
  Object.assign(privacyEnvelope.inputs[0], { image_id: leaf.id, key: leaf.id, captured_at: privacyEnvelope.read_at });
  f.heads.push({ id: id(8800), image_id: leaf.id, observed_by: "device_privacy_v1", is_active: true, superseded_by: null,
    confidence_basis: { device_privacy_v1: { state: "active", envelope: privacyEnvelope } } });
  const current = lookup([root.id])[0];
  equal(current.id, root.id); equal(current.is_superseded, true); equal(current.source_identity.result.lineage.current_source.is_duplicate, true);
  equal(qualifySubjectSource(input, current, user, modelEnvelope.read_at, "2026-10-18T00:00:03Z"), true);
  f.store.sources = async (_user, ids) => lookup(ids);
  f.store.readings = async () => [{ id: id(9900), image_id: root.id, cluster_id: null, is_active: true,
    confidence_basis: { visual_subject_reading_v1: { envelope: modelEnvelope } } }];
  const before = f.counts();
  const reused = await resolveSubjectBatch(f.store, { ...f.request(), reuse_only: true }, origin,
    { capture: f.capture, vision: f.vision, now: () => new Date("2026-10-18T00:00:03Z") });
  equal(reused.status, "cached");
  if (!("subjects" in reused) || !("input_image_ids" in reused)) throw new Error("cached response omitted its retained scope");
  equal(reused.subjects[0].anchor_image_id, root.id); equal(f.counts(), before);
  equal(reused.input_image_ids, modelEnvelope.inputs.map((i: any) => i.image_id));
  // Family drift and any alias withdrawal are negative evidence even if the leaf later has global approval.
  privacyEnvelope.source_family.audit_ids = [];
  equal(qualifySubjectSource(input, lookup([root.id])[0], user, modelEnvelope.read_at, "2026-10-18T00:00:03Z"), false);
  privacyEnvelope.source_family = family;
  const withdrawal = clone(f.heads[0]); withdrawal.is_active = false; withdrawal.superseded_by = id(9999);
  withdrawal.confidence_basis.device_privacy_v1.state = "withdrawn"; f.heads.push(withdrawal); leaf.vision_gate_status = "approved";
  equal(qualifySubjectSource(input, lookup([root.id])[0], user, modelEnvelope.read_at, "2026-10-18T00:00:03Z"), false);
});

Deno.test("native testimony cannot fetch a held, refused, incomplete or privacy-negative audited family", async () => {
  for (const change of ["sensitive", "document", "rejected", "unrelated_duplicate", "withdrawn", "incomplete", "refused", "privacy_incomplete"]) {
    const f = await fixture(), root = f.sources[0], peer = f.sources[1];
    Object.assign(root, { vehicle_id: id(7000), taken_at: "2026-10-16T00:00:00Z", superseded_by: null, superseded_at: null,
      duplicate_of: null, exif_data: { uuid: "same-camera-source" } });
    const leaf = { ...clone(root), id: id(10), vehicle_id: null, is_duplicate: true, duplicate_of: root.id };
    Object.assign(root, { is_superseded: true, superseded_by: leaf.id, superseded_at: "2026-10-17T00:00:01Z" });
    const audits = [{ id: id(8000), observation_type: "image", old_observation_id: root.id, new_observation_id: leaf.id,
      old_vehicle_id: id(7000), new_vehicle_id: null, created_at: root.superseded_at }];
    if (change === "sensitive") root.is_sensitive = true;
    if (change === "document") root.is_document = true;
    if (change === "rejected") root.vision_gate_status = "rejected_personal";
    if (change === "unrelated_duplicate") Object.assign(root, { is_duplicate: true, duplicate_of: id(9999) });
    const rows = projectSourceIdentities(user, [root.id, peer.id], [root, leaf, peer], audits, change !== "incomplete").sources;
    const privacyHeads = change === "withdrawn" ? [{ image_id: root.id, observed_by: "device_privacy_v1", is_active: false,
      superseded_by: id(9999), confidence_basis: { device_privacy_v1: { state: "withdrawn" } } }] : [];
    const bound: any[] = attachSourceIdentityRecords(rows, attachSubjectPrivacy([root, leaf, peer], privacyHeads, change !== "privacy_incomplete"));
    if (change === "refused") bound[0].source_identity.result = { status: "refused", reason: "missing_audit" };
    equal(subjectSourceCanEstablishPrivacy(bound[0], user), false);
    f.store.sources = async () => bound;
    const result = await resolveSubjectBatch(f.store, f.request(), origin, { capture: f.capture, vision: f.vision, now: () => new Date(at) });
    equal(result.status, "refused"); equal(f.counts(), { fetches: 0, modelCalls: 0 }); equal(f.heads.length, 0);
  }
});

Deno.test("privacy hydration exposes alias/history cap exhaustion and holds approved sources without spending", async () => {
  const f = await fixture(), source = { ...f.sources[0], vision_gate_status: "approved" };
  equal(subjectPrivacyLookupComplete([source]), false); equal(subjectSourceAvailable(source, user, at), false);
  equal(subjectSourceCanEstablishPrivacy({ ...source, vision_gate_status: "pending" }, user), false);
  let reads = 0, limit = 0;
  const head = { image_id: source.id, observed_by: "device_privacy_v1", superseded_by: null, is_active: true,
    confidence_basis: { device_privacy_v1: { state: "active" } } };
  const history = { ...clone(head), superseded_by: id(9999), is_active: false, confidence_basis: { device_privacy_v1: { state: "withdrawn" } } };
  const client = { from: () => { reads++; const query: any = { select: () => query, eq: () => query, or: () => query, in: () => query,
    limit: (value: number) => { limit = value; return Promise.resolve({ data: [head, history, clone(history)], error: null }); } }; return query; } };
  const overflow = await hydrateSubjectPrivacy(client, user, [source]);
  equal(reads, 1); equal(limit, 3); equal(subjectPrivacyLookupComplete(overflow), false);
  equal(subjectSourceAvailable(overflow[0], user, at), false); equal(subjectSourceCanEstablishPrivacy(overflow[0], user), false);
  equal(overflow[0].private_subject_privacy, []); // No fabricated complete absence: false completeness accompanies the opaque result.
  const tooManyAliases = Array.from({ length: 257 }, (_, n) => ({ ...source, id: id(1000 + n) }));
  const aliasOverflow = await hydrateSubjectPrivacy(client, user, tooManyAliases);
  equal(reads, 1); equal(subjectPrivacyLookupComplete(aliasOverflow), false);
  equal(aliasOverflow.every(row => !subjectSourceAvailable(row, user, at)), true);
  const complete = attachSubjectPrivacy([source], [head, history], true);
  equal(subjectPrivacyLookupComplete(complete), true); equal(subjectSourceAvailable(complete[0], user, at), false);
  equal(f.counts(), { fetches: 0, modelCalls: 0 });
});

/** The device path with the live writer's clock rule: a capture may not postdate the read that cites it. */
async function deviceReading(count: number, change: (f: Awaited<ReturnType<typeof fixture>>, request: any) => void = () => {}) {
  const f = await fixture(count), request: any = { ...f.request(), identity_run_id: "30000000-0000-4000-8000-000000000001",
    identity_method_version: "vehicle-identity-context-fold-v3:vision-1",
    observations: f.sources.map(s => ({ image_id: s.id, read_at: at, is_vehicle: true, is_document: false, labels: ["car"], vin_candidates: [] })) };
  change(f, request);
  const write = f.store.retainPrivacy!;
  f.store.retainPrivacy = async (image, envelope: any) => {
    if (envelope.inputs.some((i: any) => Date.parse(i.captured_at) > Date.parse(envelope.read_at))) throw new Error("subject_privacy_storage_failed");
    return await write(image, envelope);
  };
  const original = globalThis.fetch;
  let fetches = 0;
  globalThis.fetch = (async (url: any) => {
    fetches++; await new Promise(done => setTimeout(done, 15));
    return new Response(f.bytes[f.sources.findIndex(s => String(url).includes(s.storage_path))], { headers: { "Content-Type": "image/jpeg" } });
  }) as typeof fetch;
  try { return { ...f, fetches: () => fetches, result: await retainDeviceSourceReading(f.store, request) as any }; }
  finally { globalThis.fetch = original; }
}
Deno.test("a pending photo's reading is stamped after its original is captured, so the writer keeps it", async () => {
  const f = await deviceReading(1);
  equal(f.result.status, "reading_retained"); equal(f.result.persisted_image_ids, [f.sources[0].id]);
  equal(f.heads.length, 1); equal(f.retained.length, 1);
  const privacy = f.heads[0].confidence_basis.device_privacy_v1.envelope;
  equal(Date.parse(privacy.inputs[0].captured_at) <= Date.parse(privacy.read_at), true);
});
Deno.test("the phone's group of three photos may carry three privacy receipts", async () => {
  const pending = await deviceReading(3);
  equal(pending.result.status, "reading_retained"); equal(pending.heads.length, 3); equal(pending.result.persisted_image_ids.length, 3);
  const approved = await deviceReading(3, f => f.sources.forEach(s => s.vision_gate_status = "approved"));
  equal(approved.result.status, "reading_retained"); equal(approved.heads.length, 0); equal(approved.fetches(), 0);
});
Deno.test("a held photo is named so its group-mates can be sent without it; nothing in the refused call is written", async () => {
  // The server takes only macOS/iOS 26 privacy reads. Why it stops at 26 is not recorded; this test shows what it does today.
  const f = await deviceReading(3, (g, request) => { request.device_privacy_receipts[g.sources[1].id].os_major = 27; });
  equal(f.result.status, "refused"); equal(f.result.refusal, "source_changed_or_unqualified");
  equal(f.result.refused_image_ids, [f.sources[1].id]);
  equal(f.result.persisted_image_ids, []); equal(f.fetches(), 0); equal(f.heads.length, 0); equal(f.retained.length, 0);
});
Deno.test("a failed privacy write says which step refused it", async () => {
  const f = await deviceReading(1, (_g, request) => { Object.values(request.device_privacy_receipts as Record<string, any>)[0].source_byte_length = 3; });
  equal(f.result.status, "refused"); equal(f.result.refusal, "source_not_ready");
  equal(f.result.refusal_detail, "subject_privacy_bytes_invalid"); equal(f.retained.length, 0);
});
