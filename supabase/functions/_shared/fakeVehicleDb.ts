// Test double: an in-memory `vehicles` table that refuses a held VIN with enforce_vin_uniqueness's own words (deleted rows
// count, merged ones do not) and records every write, landed or refused. Every other table answers empty and accepts writes.
// deno-lint-ignore-file no-explicit-any
export interface Write { table: string; op: string; values: any; id?: string }

export function fakeVehicleDb(vehicles: Record<string, any>[], opts: { events?: any[]; failRead?: string; terminals?: Record<string, string | null> } = {}) {
  const writes: Write[] = [], refused: Write[] = [];
  const rpcs: { fn: string; args: any }[] = [];
  const clash = (vin: unknown, self?: string) => {
    const key = String(vin ?? '').trim().toUpperCase();
    if (key.length < 11) return null;
    const holder = vehicles.find((v) => v.id !== self && v.status !== 'merged' && String(v.vin ?? '').trim().toUpperCase() === key);
    return holder ? { code: '23505', message: `VIN or chassis identifier ${key} already exists on vehicle ${holder.id}` } : null;
  };
  const rowsOf = (table: string): any[] => table === 'vehicles' ? vehicles : table === 'vehicle_events' ? opts.events ?? [] : [];
  const from = (table: string) => {
    let op = 'select', values: any = null;
    const tests: ((r: any) => boolean)[] = [];
    const run = () => {
      if (op === 'select') {
        if (opts.failRead && table === 'vehicles') return { data: null, error: { code: '57014', message: opts.failRead } };
        if (table === 'observation_sources') return { data: [{ id: 'source', supported_observations: ['listing', 'sale_result'] }], error: null };
        return { data: rowsOf(table).filter((r) => tests.every((t) => t(r))), error: null };
      }
      if (op === 'update') {
        const hit = rowsOf(table).filter((r) => tests.every((t) => t(r)));
        for (const r of hit) {
          const error = table === 'vehicles' && 'vin' in values ? clash(values.vin, r.id) : null;
          if (error) { refused.push({ table, op, values: { ...values }, id: r.id }); return { data: null, error }; }
          writes.push({ table, op, values: { ...values }, id: r.id });
          Object.assign(r, values);
        }
        return { data: hit, error: null };
      }
      const row = Array.isArray(values) ? values[0] : values;
      const error = table === 'vehicles' ? clash(row?.vin) : null;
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
