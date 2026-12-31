// Test double: an in-memory `vehicles` table that refuses a held VIN with enforce_vin_uniqueness's own words (deleted rows
// count, merged ones do not), refuses a short number its make already holds (vehicles_vin_unique_short_v2), refuses a discovery_url any other row has (vehicles_discovery_url_unique
// counts every row) and records every write, landed or refused. Every other table answers empty and accepts writes.
// deno-lint-ignore-file no-explicit-any
export interface Write { table: string; op: string; values: any; id?: string }

export function fakeVehicleDb(vehicles: Record<string, any>[], opts: { events?: any[]; rows?: Record<string, any[]>; failRead?: string; terminals?: Record<string, string | null> } = {}) {
  const writes: Write[] = [], refused: Write[] = [];
  const rpcs: { fn: string; args: any }[] = [];
  const clash = (vin: unknown, self?: string) => {
    const key = String(vin ?? '').trim().toUpperCase();
    if (key.length < 11) return null;
    const holder = vehicles.find((v) => v.id !== self && v.status !== 'merged' && String(v.vin ?? '').trim().toUpperCase() === key);
    return holder ? { code: '23505', message: `VIN or chassis identifier ${key} already exists on vehicle ${holder.id}` } : null;
  };
  // vehicles_vin_unique_short_v2: one unmerged row per (vin, make) under 17 characters. The words name no vehicle.
  const shortClash = (vin: unknown, make: unknown, self?: string) => {
    if (!vin || !make || String(vin).length >= 17) return null;
    return vehicles.some((v) => v.id !== self && v.status !== 'merged' && v.vin === vin && v.make === make)
      ? { code: '23505', message: 'duplicate key value violates unique constraint "vehicles_vin_unique_short_v2"', details: `Key (vin, make)=(${vin}, ${make}) already exists.` } : null;
  };
  const urlClash = (url: unknown, self?: string) => url && vehicles.some((v) => v.id !== self && v.discovery_url === url)
    ? { code: '23505', message: 'duplicate key value violates unique constraint "vehicles_discovery_url_unique"' } : null;
  // idx_vehicles_listing_url_unique counts undeleted rows only.
  const listingClash = (url: unknown) => url && vehicles.some((v) => v.listing_url === url && !v.deleted_at)
    ? { code: '23505', message: 'duplicate key value violates unique constraint "idx_vehicles_listing_url_unique"' } : null;
  const rowsOf = (table: string): any[] => table === 'vehicles' ? vehicles : table === 'vehicle_events' ? opts.events ?? [] : opts.rows?.[table] ?? [];
  const from = (table: string) => {
    let op = 'select', values: any = null;
    const tests: ((r: any) => boolean)[] = [];
    const run = () => {
      if (op === 'select') {
        if (opts.failRead && table === 'vehicles') return { data: null, error: { code: '57014', message: opts.failRead } };
        if (table === 'observation_sources') return { data: [{ id: 'source', supported_observations: ['listing', 'sale_result'] }], error: null };
        const rows = rowsOf(table).filter((r) => tests.every((t) => t(r)));
        // A real read answers null, not undefined, for the lifecycle columns.
        return { data: table === 'vehicles' ? rows.map((r) => ({ status: null, deleted_at: null, merged_into_vehicle_id: null, ...r })) : rows, error: null };
      }
      if (op === 'update') {
        const hit = rowsOf(table).filter((r) => tests.every((t) => t(r)));
        for (const r of hit) {
          const next = { ...r, ...values };
          const error = table !== 'vehicles' ? null : ('vin' in values ? clash(values.vin, r.id) : null) ?? shortClash(next.vin, next.make, r.id)
            ?? ('discovery_url' in values ? urlClash(values.discovery_url, r.id) : null);
          if (error) { refused.push({ table, op, values: { ...values }, id: r.id }); return { data: null, error }; }
          writes.push({ table, op, values: { ...values }, id: r.id });
          Object.assign(r, values);
        }
        return { data: hit, error: null };
      }
      const row = Array.isArray(values) ? values[0] : values;
      const error = table === 'vehicles' ? clash(row?.vin) ?? shortClash(row?.vin, row?.make) ?? urlClash(row?.discovery_url) ?? listingClash(row?.listing_url) : null;
      if (error) { refused.push({ table, op, values: { ...row } }); return { data: null, error }; }
      const made = { id: crypto.randomUUID(), ...row };
      writes.push({ table, op, values: Array.isArray(values) ? values : { ...row }, id: made.id });
      if (table === 'vehicles') vehicles.push(made);
      return { data: [made], error: null };
    };
    const one = () => {
      const r = run();
      if (r.data && r.data.length > 1) return { data: null, error: { code: 'PGRST116', message: 'multiple rows' } };
      return { data: r.data?.[0] ?? null, error: r.error };
    };
    const b: any = new Proxy({}, {
      get(_t, name: string) {
        if (name === 'then') return (ok: any, no: any) => Promise.resolve(run()).then(ok, no);
        if (name === 'maybeSingle' || name === 'single') return () => Promise.resolve(one());
        return (...a: any[]) => {
          if (['insert', 'update', 'upsert'].includes(name)) { op = name; values = a[0]; }
          else if (name === 'eq') tests.push((r) => r[a[0]] === a[1]);
          else if (name === 'in') tests.push((r) => a[1].includes(r[a[0]]));
          else if (name === 'is') tests.push((r) => (r[a[0]] ?? null) === a[1]);
          // SQL's three-valued logic: a NULL column is neither equal nor unequal.
          else if (name === 'neq') tests.push((r) => r[a[0]] != null && r[a[0]] !== a[1]);
          else if (name === 'not' && a[1] === 'is' && a[2] === null) tests.push((r) => r[a[0]] != null);
          else if (name === 'ilike') tests.push(() => false);
          return b;
        };
      },
    });
    return b;
  };
  const rpc = (fn: string, args: any) => {
    rpcs.push({ fn, args });
    if (fn === 'vehicle_merge_terminal') return Promise.resolve({ data: opts.terminals?.[args.p_vehicle_id] ?? null, error: null });
    return Promise.resolve({ data: crypto.randomUUID(), error: null });
  };
  return {
    client: { from, rpc } as any, vehicles, writes, refused, rpcs,
    /** Everything written with this vehicle's id on it, by row id, vehicle_id or rpc argument (the revision item excepted). */
    touching: (id: string) => [...writes.filter((w) => w.id === id || JSON.stringify(w.values ?? null).includes(`"vehicle_id":"${id}"`)),
      ...rpcs.filter((r) => !['record_revision_item', 'vehicle_merge_terminal'].includes(r.fn) && JSON.stringify(r.args ?? null).includes(id))],
    revisions: () => rpcs.filter((r) => r.fn === 'record_revision_item').map((r) => r.args),
  };
}
