// Run: deno test -q --no-check --node-modules-dir=none --allow-read --allow-env supabase/functions/_shared/vinHolder.test.ts
import { assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from './fakeVehicleDb.ts';
import { deletedVinHolder, findVinHolder, liveTarget, lotTarget, reportHeldVin, vehicleState, vinClashHolder, writeWithoutHeldVin } from './vinHolder.ts';

const VIN = '1G1YY26E085100001';
const LIVE = '11111111-1111-4111-8111-111111111111', DEAD = '22222222-2222-4222-8222-222222222222';
const MERGED = '33333333-3333-4333-8333-333333333333', OTHER = '44444444-4444-4444-8444-444444444444';
const live = { id: LIVE, vin: VIN, status: 'active', deleted_at: null };
const dead = { id: DEAD, vin: VIN, status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' };
const merged = { id: MERGED, vin: VIN, status: 'merged', deleted_at: '2026-05-01T00:00:00Z', merged_into_vehicle_id: LIVE };

Deno.test('a live row wins, whatever order the rows come in', async () => {
  assertEquals(await findVinHolder(fakeVehicleDb([dead, merged, live]).client, VIN), { kind: 'live', id: LIVE });
});
Deno.test('a live row whose status is NULL is found (.neq would drop it)', async () => {
  assertEquals(await findVinHolder(fakeVehicleDb([{ ...live, status: null }]).client, VIN), { kind: 'live', id: LIVE });
});
Deno.test('lower case and padding still find it', async () => {
  assertEquals(await findVinHolder(fakeVehicleDb([live]).client, ` ${VIN.toLowerCase()} `), { kind: 'live', id: LIVE });
});
Deno.test('a merged row leads to its keeper; a dead chain is not the car', async () => {
  assertEquals(await findVinHolder(fakeVehicleDb([merged], { terminals: { [MERGED]: LIVE } }).client, VIN), { kind: 'live', id: LIVE });
  assertEquals(await findVinHolder(fakeVehicleDb([merged], { terminals: { [MERGED]: null } }).client, VIN), { kind: 'deleted', id: MERGED });
});
Deno.test('a pointer without the merged status is still a merge', async () => {
  const row = { ...dead, merged_into_vehicle_id: LIVE };
  assertEquals(await vehicleState(fakeVehicleDb([row], { terminals: { [DEAD]: LIVE } }).client, DEAD), { kind: 'live', id: LIVE });
});
Deno.test('a deleted, unmerged row is reported as such and never as the car', async () => {
  assertEquals(await findVinHolder(fakeVehicleDb([dead]).client, VIN), { kind: 'deleted', id: DEAD });
});
Deno.test('two live cars on one short chassis number are ambiguous', async () => {
  const db = fakeVehicleDb([{ ...live, vin: '1025' }, { id: OTHER, vin: '1025', status: 'active' }]);
  assertEquals(await findVinHolder(db.client, '1025'), { kind: 'ambiguous', ids: [LIVE, OTHER] });
});
Deno.test('no VIN and no holder are none; a failed read is an error', async () => {
  assertEquals(await findVinHolder(fakeVehicleDb([]).client, null), { kind: 'none' });
  assertEquals(await findVinHolder(fakeVehicleDb([]).client, VIN), { kind: 'none' });
  assertEquals(await findVinHolder(fakeVehicleDb([live], { failRead: 'timeout' }).client, VIN), { kind: 'error', message: 'timeout' });
});
Deno.test('liveTarget: a deleted listing vehicle gives way to the live VIN holder, else is refused; a failed read throws', async () => {
  const gone = { id: OTHER, status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' };
  assertEquals(await liveTarget(fakeVehicleDb([gone, live]).client, OTHER, VIN), { id: LIVE, deleted: null });
  assertEquals(await liveTarget(fakeVehicleDb([gone, dead]).client, OTHER, VIN), { id: null, deleted: OTHER });
  assertEquals(await liveTarget(fakeVehicleDb([dead]).client, null, VIN), { id: null, deleted: null });
  await assertRejects(() => liveTarget(fakeVehicleDb([live], { failRead: 'timeout' }).client, null, VIN));
});
Deno.test('a failed write names a deleted holder, by trigger message or by index', async () => {
  const msg = `VIN or chassis identifier ${VIN} already exists on vehicle ${DEAD}`;
  assertEquals(vinClashHolder(msg), DEAD);
  assertEquals(await deletedVinHolder(fakeVehicleDb([dead]).client, { message: msg }), DEAD);
  assertEquals(await deletedVinHolder(fakeVehicleDb([{ ...dead, deleted_at: null }]).client, { message: msg }), null);
  const index = { message: 'duplicate key value violates unique constraint "vehicles_vin_unique_17char_v2"' };
  assertEquals(await deletedVinHolder(fakeVehicleDb([dead]).client, index, VIN), DEAD);
  assertEquals(await deletedVinHolder(fakeVehicleDb([dead]).client, { message: 'lock timeout' }, VIN), null);
});
Deno.test('the revision item pairs the live car with the deleted holder', async () => {
  const db = fakeVehicleDb([]);
  await reportHeldVin(db.client, { url: 'https://example.com/lot/1', raised_by: 'test', vin: VIN, heldBy: DEAD, vehicle_id: LIVE });
  const [r] = db.revisions();
  assertEquals([r.p_reason, r.p_next_action, r.p_vehicle_id], ['duplicate_key', 'relink', LIVE]);
  assertEquals(r.p_detail, { reason: 'vin_held_by_deleted_vehicle', vin: VIN, vin_held_by_vehicle_id: DEAD });
});
Deno.test('lotTarget: a URL is unique across deleted rows, so its deleted holder is named unless a live car has the lot or the VIN', async () => {
  const url = 'https://example.com/lot/1', gone = { ...dead, vin: null, discovery_url: url };
  const at = (rows: Record<string, unknown>[], lot: { found?: (string | null)[]; vin?: string } = {}, opts = {}) =>
    lotTarget(fakeVehicleDb(rows, opts).client, { found: lot.found ?? [], urls: [url], vin: lot.vin });
  assertEquals(await at([gone]), { id: null, deleted: DEAD });
  assertEquals(await at([gone, live], { vin: VIN }), { id: LIVE, deleted: null });
  assertEquals(await at([gone, { ...live, discovery_url: url }], { found: [DEAD] }), { id: LIVE, deleted: null });
  assertEquals(await at([{ ...gone, status: 'merged', merged_into_vehicle_id: LIVE }, live], {}, { terminals: { [DEAD]: LIVE } }), { id: LIVE, deleted: null });
  assertEquals(await at([dead], { vin: VIN }), { id: null, deleted: null });
  await assertRejects(() => at([gone], {}, { failRead: 'timeout' }));
});
Deno.test('writeWithoutHeldVin retries only for a deleted holder, once, without the number', async () => {
  const insert = async (rows: Record<string, unknown>[], row: Record<string, unknown>) => {
    const db = fakeVehicleDb(rows);
    const { result, heldBy } = await writeWithoutHeldVin(db.client, row, (r) => db.client.from('vehicles').insert(r).select('id').maybeSingle());
    return [!!result.error, heldBy, db.writes.map((w) => w.values)];
  };
  assertEquals(await insert([dead], { vin: VIN, year: 1993 }), [false, DEAD, [{ year: 1993 }]]);
  assertEquals(await insert([live], { vin: VIN, year: 1993 }), [true, null, []]);
  assertEquals(await insert([], { vin: VIN, year: 1993 }), [false, null, [{ vin: VIN, year: 1993 }]]);
});

Deno.test('vinBlocker counts what the trigger counts: deleted rows and rows without a status, never a merged one or the vehicle itself', async () => {
  const { vinBlocker } = await import('./vinHolder.ts');
  const V = '1FAFP42X62F212138', gone = { deleted_at: '2026-03-10T00:00:00Z' };
  const ask = async (rows: Record<string, unknown>[], failRead?: string) => await vinBlocker(fakeVehicleDb(rows as any, { failRead }).client, 'me', V);
  assertEquals(await ask([{ id: 'me', vin: V }]), null);
  assertEquals(await ask([{ id: 'm', vin: V, status: 'merged', ...gone }]), null);
  assertEquals(await ask([{ id: 'd', vin: V, ...gone }]), { id: 'd', deleted: true });
  assertEquals(await ask([{ id: 'd', vin: V, ...gone }, { id: 'l', vin: V }]), { id: 'l', deleted: false });
  let threw = false;
  try { await ask([], 'timeout'); } catch { threw = true; }
  assertEquals(threw, true);
});

Deno.test('vinBlocker with a make: under 11 characters only the same make blocks, from 11 on any make does, as the database refuses them', async () => {
  const { vinBlocker } = await import('./vinHolder.ts');
  const ask = async (vin: string, theirs: string | null, ours: string | null) =>
    (await vinBlocker(fakeVehicleDb([{ id: 'x', vin, make: theirs }] as any).client, 'me', vin, ours))?.id ?? null;
  assertEquals(await ask('213891', 'Porsche', 'Porsche'), 'x');
  assertEquals(await ask('213891', 'Bentley', 'Porsche'), null);
  assertEquals(await ask('213891', null, null), null);
  assertEquals(await ask('9F02R482090', 'Shelby', 'Ford'), 'x');
});
