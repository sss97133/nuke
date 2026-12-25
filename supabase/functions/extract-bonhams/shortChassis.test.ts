// A short chassis number another live vehicle of the make holds: the same car takes the lot, a different one does not, and
// neither is posted again on the next pass. The pairs are real lots of 2026-12-24 and the vehicles that held their numbers.
import { assert, assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { type ExtractionResult, saveVehicle } from './index.ts';
import { chassisCutShort, shortChassisClash, shortChassisConflict } from '../_shared/shortChassis.ts';

const HOLDER = '11111111-1111-4111-8111-111111111111', OTHER = '22222222-2222-4222-8222-222222222222';
const URL_ = 'https://www.bonhams.com/auction/28307/lot/560/1974-aston-martin-v8-convertible-chassis-no-v811254rca';
const lot = (more: Partial<ExtractionResult> = {}) => ({
  url: URL_, title: '1974 Aston Martin V8 Convertible Chassis no. V8/11254/RCA', year: 1974, make: 'Aston Martin', model: 'V8 Convertible', vin: null,
  chassis_number: 'V8/11254/RCA', mileage: null, engine: null, transmission: null, exterior_color: null, interior_color: null, body_style: null,
  description: 'An Aston Martin offered from a private collection.', sale_price: null, price_currency: 'GBP', auction_status: 'unsold', lot_number: '560',
  sale_id: '28307', sale_name: null, sale_date: null, sale_location: null, estimate_low: null, estimate_high: null, estimate_currency: null,
  image_urls: [], fetch_source: 'test', cost_cents: 0, event_key: '28307-560', ...more,
} as ExtractionResult);
const holder = (more = {}) => ({ id: HOLDER, year: 1974, make: 'Aston Martin', model: 'v8 convertible', vin: 'V811254RCA', status: 'active', deleted_at: null,
  discovery_url: 'https://bonhams.com/auction/27996/lot/54/1974-aston-martin-v8-convertible-chassis-no-v811254rca', ...more });
const save = (db: ReturnType<typeof fakeVehicleDb>, l = lot()) => saveVehicle(db.client, l, undefined, { fast: true, method: 'test' });
type Db = ReturnType<typeof fakeVehicleDb>;
/** Vehicle inserts tried, landed or refused: each is one POST. */
const posts = (db: Db) => [...db.writes, ...db.refused].filter((w) => w.table === 'vehicles' && w.op === 'insert').length;
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, sanitizeOps: false, sanitizeResources: false, fn });

test('the same car takes the lot without a post, and the second walk finds it by its episode', async () => {
  const events: any[] = [];
  const db = fakeVehicleDb([holder()], { events });
  const r = await save(db);
  assertEquals([r.vehicleId, r.action, posts(db)], [HOLDER, 'linked_by_vin', 0]);
  const episode = db.writes.find((w) => w.table === 'vehicle_events' && w.op === 'insert')!;
  assertEquals([episode.values.vehicle_id, episode.values.source_url], [HOLDER, URL_]);
  events.push({ id: 'episode', ...episode.values });
  const again = await save(db);
  assertEquals([again.vehicleId, again.action, posts(db), db.refused.length], [HOLDER, 'updated', 0, 0]);
  assertEquals([db.vehicles.length, db.revisions().length], [1, 0]);
  assertEquals([db.vehicles[0].vin, db.vehicles[0].model], ['V811254RCA', 'v8 convertible']);
});

for (const [name, car] of [['year', { year: 1971 }], ['model', { model: 'DBS Vantage' }], ['only the body in common', { model: 'DB6 Convertible' }],
  ['year not stated', { year: null }], ['model not stated', { model: null }]] as const) {
  test(`a different or unclear car does not take the lot (${name}): filed, no post on either walk`, async () => {
    const db = fakeVehicleDb([holder(car)]);
    for (let walk = 1; walk <= 2; walk++) {
      const r = await save(db);
      assertEquals([r.vehicleId, r.action, posts(db)], [null, 'refused', 0]);
    }
    assertEquals([db.writes, db.refused], [[], []]);
    const [filed] = db.revisions();
    assertEquals([filed.p_vehicle_id, filed.p_reason, filed.p_next_action], [null, 'bad_data', 'relink']);
    assertEquals([filed.p_detail.reason, filed.p_detail.vin, filed.p_detail.vin_held_by_vehicle_id], ['different_car', 'V811254RCA', HOLDER]);
  });
}

const FULL = 'SCFCV81V5KTR15713', EPISODE = { id: 'e', source_url: URL_, source_platform: 'bonhams', source_listing_id: '28307-560', event_type: 'auction', event_status: 'unsold', metadata: null };
const full = lot({ vin: FULL, chassis_number: FULL });
const ownCar = (more = {}) => ({ id: OTHER, year: 1974, make: 'Aston Martin', model: 'V8 Convertible', vin: null, status: 'active', deleted_at: null, discovery_url: URL_, ...more });
const filedAs = (db: Db) => db.revisions().map((x) => [x.p_vehicle_id, x.p_detail.reason, x.p_detail.vin ?? null, x.p_detail.vin_held_by_vehicle_id ?? null]);

for (const [name, vin] of [['found by the lookup', FULL], ['named only by the refused insert', ` ${FULL}`]]) {
  test(`a full VIN on a different car (${name}): the queue row gets no vehicle, the detail names the holder`, async () => {
    const db = fakeVehicleDb([holder({ vin, year: 1989, model: 'Vantage Volante' })]);
    const r = await save(db, full);
    assertEquals([r.vehicleId, r.action, db.writes], [null, 'refused', []]);
    assertEquals(filedAs(db), [[null, 'different_car', FULL, HOLDER]]);
  });
}

test("a full VIN a different car holds, on a lot with its own car: the queue row keeps the lot's car, the detail names the holder", async () => {
  const db = fakeVehicleDb([ownCar(), holder({ vin: FULL, year: 1989, model: 'Vantage Volante' })], { events: [{ ...EPISODE, vehicle_id: OTHER }] });
  const r = await save(db, full);
  assertEquals([r.vehicleId, r.action, db.writes], [null, 'refused', []]);
  assertEquals(filedAs(db), [[OTHER, 'different_car', FULL, HOLDER]]);
});

test('a lot already linked to a car it contradicts: the queue row keeps that car, which is the link to correct', async () => {
  const linked = ownCar({ year: 1989, model: 'Vantage Volante', discovery_url: 'https://bonhams.com/auction/1/lot/1/x' });
  const db = fakeVehicleDb([linked], { events: [{ ...EPISODE, vehicle_id: OTHER }] });
  const r = await save(db);
  assertEquals([r.vehicleId, r.action, db.writes], [null, 'refused', []]);
  assertEquals(filedAs(db), [[OTHER, 'different_car', null, null]]);
});

test('a lot whose own car is deleted, its VIN on a different live car: the queue row gets neither', async () => {
  const db = fakeVehicleDb([ownCar({ deleted_at: '2026-03-10T00:00:00Z' }), holder({ vin: FULL, year: 1989, model: 'Vantage Volante' })]);
  const r = await saveVehicle(db.client, full, OTHER, { fast: true, method: 'test' });
  assertEquals([r.action, db.writes], ['refused', []]);
  assertEquals(filedAs(db), [[null, 'different_car', FULL, HOLDER]]);
});

test('a number the title carries on after a space is a type prefix: not linked though year, make and model agree', async () => {
  const alfa = lot({ title: '1956 Alfa Romeo 1900C Super Sprint Coupe Chassis no. AR1900C 01713', year: 1956, make: 'Alfa Romeo', model: '1900C Super Sprint Coupe', chassis_number: 'AR1900C' });
  const db = fakeVehicleDb([holder({ year: 1957, make: 'Alfa Romeo', model: '1900C Super Sprint by Touring', vin: 'AR1900C' })]);
  const r = await save(db, alfa);
  assertEquals([r.action, posts(db)], ['refused', 0]);
});

test('another make with the same number is not a holder: the lot gets its own vehicle and keeps the number', async () => {
  const db = fakeVehicleDb([holder({ make: 'Lagonda' })]);
  const r = await save(db);
  assertEquals([r.action, posts(db)], ['created', 1]);
  assertEquals(db.vehicles.find((v) => v.id === r.vehicleId)?.vin, 'V811254RCA');
});

test("a part sold under a car's number lands as its own row without the number, once", async () => {
  const events: any[] = [];
  const db = fakeVehicleDb([holder()], { events });
  const part = lot({ non_vehicle_item: true } as Partial<ExtractionResult>);
  const r = await save(db, part);
  assertEquals([r.action, posts(db), db.refused.length], ['created', 2, 1]);
  const own = db.vehicles.find((v) => v.id === r.vehicleId)!;
  assertEquals([own.vin, own.listing_kind], [null, 'non_vehicle_item']);
  events.push({ id: 'episode', ...db.writes.find((w) => w.table === 'vehicle_events' && w.op === 'insert')!.values });
  const again = await save(db, part);
  assertEquals([again.vehicleId, again.action, posts(db)], [own.id, 'updated', 2]);
});

test('two makes hold the number: the lot joins its own make', async () => {
  const db = fakeVehicleDb([holder({ id: OTHER, make: 'Lagonda' }), holder()]);
  assertEquals((await save(db)).vehicleId, HOLDER);
});

test('the index refuses what the lookup could not see (the database stored another make): one post, then the holder it names', async () => {
  const same = () => fakeVehicleDb([holder({ make: 'Aston-Martin Lagonda' })]);
  const withTrigger = (db: Db) => {
    const from = db.client.from;
    db.client.from = (t: string) => {
      const b = from(t);
      return t !== 'vehicles' ? b : new Proxy(b, { get: (x, k) => k === 'insert' ? (v: any) => x.insert({ ...v, make: 'Aston-Martin Lagonda' }) : x[k] });
    };
    return db;
  };
  const db = withTrigger(same());
  const r = await save(db);
  assertEquals([r.vehicleId, r.action, posts(db)], [HOLDER, 'linked_by_vin', 1]);
  const other = withTrigger(fakeVehicleDb([holder({ make: 'Aston-Martin Lagonda', year: 1985 })]));
  assertEquals([(await save(other)).action, posts(other), other.revisions().length], ['refused', 1, 1]);
  assertEquals(filedAs(other), [[null, 'different_car', 'V811254RCA', HOLDER]]);
  // Known cost: the lookup by the lot's own spelling misses again, so this rare lot is posted once per walk.
  assertEquals([(await save(other)).action, posts(other)], ['refused', 2]);
});

test('an unrelated 23505 still fails', async () => {
  const db = fakeVehicleDb([holder({ vin: null, discovery_url: 'https://bonhams.com/auction/1/lot/1/x' })]);
  const from = db.client.from;
  db.client.from = (t: string) => {
    const b = from(t);
    const refuse = { select: () => ({ maybeSingle: () => Promise.resolve({ data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint "vehicles_discovery_url_unique"' } }) }) };
    return t !== 'vehicles' ? b : new Proxy(b, { get: (x, k) => k === 'insert' ? () => refuse : x[k] });
  };
  await assertRejects(() => save(db), Error, 'vehicles_discovery_url_unique');
  assertEquals(db.writes, []);
});

test('a failed lookup fails the lot instead of posting it', async () => {
  const db = fakeVehicleDb([holder()], { failRead: 'canceling statement due to statement timeout' });
  await assertRejects(() => save(db), Error, 'lookup failed');
  assertEquals(posts(db), 0);
});

test('an index refusal whose holder cannot be found still fails', async () => {
  const db = fakeVehicleDb([]);
  const from = db.client.from;
  const refuse = { select: () => ({ maybeSingle: () => Promise.resolve({ data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint "vehicles_vin_unique_short_v2"', details: 'Key (vin, make)=(V811254RCA, Aston Martin) already exists.' } }) }) };
  db.client.from = (t: string) => t !== 'vehicles' ? from(t) : new Proxy(from(t), { get: (x, k) => k === 'insert' ? () => refuse : x[k] });
  await assertRejects(() => save(db), Error, 'vehicles_vin_unique_short_v2');
});

test("a lot's own vehicle is updated without a number another car of the make holds", async () => {
  const own = { id: OTHER, year: 1974, make: 'Aston Martin', model: 'V8 Convertible', vin: null, status: 'active', deleted_at: null, discovery_url: URL_ };
  const db = fakeVehicleDb([holder(), own], { events: [{ id: 'e', vehicle_id: OTHER, source_url: URL_, source_platform: 'bonhams', source_listing_id: '28307-560', event_type: 'auction', event_status: 'unsold', metadata: null }] });
  const r = await save(db);
  await new Promise((ok) => setTimeout(ok, 250));
  assertEquals([r.vehicleId, r.action, db.refused.length], [OTHER, 'updated', 0]);
  assertEquals(db.vehicles.find((v) => v.id === OTHER)?.vin, null);
});

// 2026-12-25T03:39:10Z: lot 22722/143, stored as "Mga", reads "MG", and another row holds (YD12456, MG) from lot 21902/357.
const MG_URL = 'https://www.bonhams.com/auction/22722/lot/143/1959-mga-twin-cam-roadster-chassis-no-yd12456';
const mgLot = lot({ url: MG_URL, title: '1959 MGA Twin Cam Roadster Chassis no. YD12456', year: 1959, make: 'MG', model: 'A Twin Cam Roadster', chassis_number: 'YD12456', sale_id: '22722', lot_number: '143', event_key: '22722-143',
  description: 'The page text as read today.' });
const mgOwn = (more = {}) => ({ id: OTHER, year: 1959, make: 'Mga', model: 'twin cam roadster', vin: 'YD12456', description: null, status: 'active', deleted_at: null, discovery_url: MG_URL, ...more });
const mgHolder = { id: HOLDER, year: 1959, make: 'MG', model: 'a twin cam roadster', vin: 'YD12456', status: 'active', deleted_at: null, discovery_url: 'https://www.bonhams.com/auction/21902/lot/357/1959-mga-twin-cam-roadster-chassis-no-yd12456' };
const mgEvents = () => [{ ...EPISODE, vehicle_id: OTHER, source_url: MG_URL, source_listing_id: '22722-143' }];

test("an update the index refuses over the make's spelling lands without make and vin, and the pair is filed once", async () => {
  const db = fakeVehicleDb([mgOwn(), { ...mgHolder }], { events: mgEvents() });
  const r = await save(db, mgLot);
  assertEquals([r.vehicleId, r.action, posts(db), db.refused.length], [OTHER, 'updated', 0, 1]);
  const row = db.vehicles.find((v) => v.id === OTHER)!;
  assertEquals([row.make, row.vin, row.description], ['Mga', 'YD12456', 'The page text as read today.']);
  assertEquals(db.vehicles.find((v) => v.id === HOLDER), mgHolder);
  assertEquals(db.touching(HOLDER), []);
  const filed = db.revisions();
  assertEquals(filed.length, 1);
  assertEquals([filed[0].p_vehicle_id, filed[0].p_reason, filed[0].p_next_action], [OTHER, 'duplicate_key', 'relink']);
  assertEquals([filed[0].p_detail.vin, filed[0].p_detail.vehicle_id, filed[0].p_detail.vin_held_by_vehicle_id, filed[0].p_detail.make_on_file, filed[0].p_detail.make_read],
    ['YD12456', OTHER, HOLDER, 'Mga', 'MG']);
});

test('the same spelling on file is written as before, and nothing is filed', async () => {
  const db = fakeVehicleDb([mgOwn({ make: 'MG' })], { events: mgEvents() });
  assertEquals((await save(db, mgLot)).action, 'updated');
  assertEquals([db.refused.length, db.revisions().length, db.writes.find((w) => w.id === OTHER)?.values.make], [0, 0, 'MG']);
});

test('an update refused by another index still fails, with nothing filed', async () => {
  const db = fakeVehicleDb([mgOwn()], { events: mgEvents() });
  const from = db.client.from;
  const refuse = { eq: () => Promise.resolve({ data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint "vehicles_discovery_url_unique"' } }) };
  db.client.from = (t: string) => t !== 'vehicles' ? from(t) : new Proxy(from(t), { get: (x, k) => k === 'update' ? () => refuse : x[k] });
  await assertRejects(() => save(db, mgLot), Error, 'vehicles_discovery_url_unique');
  assertEquals(db.revisions(), []);
});

Deno.test('agreement', () => {
  const car = (year: number | null, make: string | null, model: string | null) => ({ year, make, model });
  const same = (a: [number | null, string | null, string | null], b: [number | null, string | null, string | null]) => shortChassisConflict(car(...a), car(...b)) === null;
  assert(same([1935, 'Lagonda', 'm35r tourer'], [1934, 'Lagonda', 'm35r 3.5-litre t9 tourer']));
  assert(same([1922, 'Hudson', 'super six tourer'], [1922, 'Hudson', 'super six saloon']));
  assert(same([1926, 'Ford', 'Model T Touring'], [1926, 'Ford', 'Model T Roadster']));
  assert(!same([1928, 'Ford', 'Model T Touring'], [1928, 'Ford', 'Model A Touring']));
  assert(!same([1965, 'Porsche', '356 Coupe'], [1965, 'Porsche', '911 Coupe']));
  assert(!same([1957, 'Alfa Romeo', '1900C Super Sprint'], [1954, 'Alfa Romeo', '1900C Super Sprint']));
  assert(!same([1965, 'Porsche', '911'], [1965, 'BMW', '911']));
});

Deno.test('a chassis number cut short', () => {
  assert(chassisCutShort('1954 Alfa Romeo 1900C Chassis no. AR1900C <I>*01713*</I>', 'AR1900C'));
  assert(!chassisCutShort('1964 Citroën 2CV Chassis no. 1100111 Engine no. 05300052', '1100111'));
  assert(!chassisCutShort('1966 LOLA T70 Chassis no. SL71/28 (see text)', 'SL71/28'));
  assert(!chassisCutShort(null, 'X'));
});

Deno.test('only the short index is read as a short chassis clash', () => {
  assertEquals(shortChassisClash({ message: 'duplicate key value violates unique constraint "vehicles_vin_unique_short_v2"', details: 'Key (vin, make)=(885567, Jaguar) already exists.' }), { make: 'Jaguar' });
  assertEquals(shortChassisClash({ message: 'duplicate key value violates unique constraint "vehicles_discovery_url_unique"', details: 'Key (discovery_url)=(x) already exists.' }), null);
  assertEquals(shortChassisClash(null), null);
});
