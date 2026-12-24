// Test double: fakeVehicleDb behind PostgREST's HTTP, for a handler that builds its own supabase client. Set it as
// globalThis.fetch (or call it from one) before importing the handler. `other` answers every request that is not /rest/v1.
// deno-lint-ignore-file no-explicit-any
import type { fakeVehicleDb } from './fakeVehicleDb.ts';

const literal = (v: string): any => v === 'null' ? null : v === 'true' ? true : v === 'false' ? false : v;
const list = (v: string) => [...v.slice(1, -1).matchAll(/"((?:[^"\\]|\\.)*)"|([^,]+)/g)].map((m) => m[1] !== undefined ? m[1].replace(/\\(.)/g, '$1') : m[2]);

export function vehicleRest(db: () => ReturnType<typeof fakeVehicleDb>, other: (req: Request) => Response | Promise<Response>) {
  return async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
    const req = new Request(input, init), url = new URL(req.url);
    if (!url.pathname.startsWith('/rest/v1/')) return await other(req);
    const path = url.pathname.slice('/rest/v1/'.length);
    const body = ['GET', 'HEAD'].includes(req.method) ? null : JSON.parse(await req.text() || 'null');
    const answer = ({ data, error }: any, one: boolean) => {
      if (error) return Response.json(error, { status: error.code === '23505' ? 409 : 500 });
      if (!one) return Response.json(data, { headers: { 'content-range': `*/${Array.isArray(data) ? data.length : 0}` } });
      return data?.length === 1 ? Response.json(data[0])
        : Response.json({ code: 'PGRST116', message: 'not one row', details: `The result contains ${data?.length ?? 0} rows` }, { status: 406 });
    };
    if (path.startsWith('rpc/')) return answer(await db().client.rpc(path.slice(4), body), false);
    const query = db().client.from(path);
    if (req.method === 'POST') query.insert(body);
    if (req.method === 'PATCH') query.update(body);
    for (const [column, raw] of url.searchParams) {
      if (['select', 'order', 'limit', 'offset', 'on_conflict', 'columns', 'or'].includes(column)) continue;
      const [, op, value] = raw.match(/^(not\.is|eq|neq|in|is|ilike)\.(.*)$/s) ?? [];
      // A filter this double does not know would silently match every row.
      if (!op) throw new Error(`vehicleRest: unsupported filter ${path} ${column}=${raw}`);
      if (op === 'in') query.in(column, list(value));
      else if (op === 'not.is') query.not(column, 'is', literal(value));
      else if (op === 'is') query.is(column, literal(value));
      else query[op](column, value);
    }
    return answer(await query, !!req.headers.get('accept')?.includes('vnd.pgrst.object'));
  };
}
