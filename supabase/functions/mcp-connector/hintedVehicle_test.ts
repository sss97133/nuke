import { assertEquals } from "jsr:@std/assert@1";
import { hintedVehicle } from "./hintedVehicle.ts";

type Row = { id: string; year?: number; make?: string; model?: string; vin?: string; deleted_at?: string | null; merged_into_vehicle_id?: string | null; status?: string };
const literal = (c: string) => c.replace(/[\\.*+?^${}()|[\]]/g, "\\$&");
// Postgres LIKE as a pattern: a backslash makes the next character literal, % is anything, the rest is itself.
const like = (p: string) => new RegExp("^" + p.replace(/\\([^])|([^])/g, (_, esc, ch) => esc ? literal(esc) : ch === "%" ? ".*" : literal(ch)) + "$", "i");
function db(rows: Row[], error: { message: string } | null = null) {
  return {
    from: () => {
      let out = rows;
      // deno-lint-ignore no-explicit-any
      const q: any = {
        select: () => q,
        // deno-lint-ignore no-explicit-any
        eq: (c: string, v: unknown) => (out = out.filter((r: any) => r[c] === v), q),
        // deno-lint-ignore no-explicit-any
        in: (c: string, v: unknown[]) => (out = out.filter((r: any) => v.includes(r[c])), q),
        // deno-lint-ignore no-explicit-any
        is: (c: string, v: unknown) => (out = out.filter((r: any) => (r[c] ?? null) === v), q),
        // deno-lint-ignore no-explicit-any
        ilike: (c: string, v: string) => (out = out.filter((r: any) => like(v).test(r[c] ?? "")), q),
        limit: (n: number) => Promise.resolve({ data: error ? null : out.slice(0, n), error }),
      };
      return q;
    },
    rpc: () => Promise.resolve({ data: null, error: null }),
  };
}
const VIN = "WP0ZZZ91ZFS100001";
const car = (id: string, extra: Partial<Row> = {}): Row => ({ id, year: 1985, make: "Porsche", model: "911 Carrera", deleted_at: null, ...extra });

Deno.test("a VIN is answered by its live holder only", async () => {
  assertEquals((await hintedVehicle(db([car("live", { vin: VIN })]), { vin: VIN.toLowerCase() })).id, "live");
  const deleted = await hintedVehicle(db([car("gone", { vin: VIN, deleted_at: "2026-03-10" }), car("other")]), { vin: VIN, year: 1985, make: "Porsche", model: "911" });
  assertEquals(deleted, { id: null, reason: "no live car holds that VIN" });
});

Deno.test("year, make and model must name exactly one live car", async () => {
  const hint = { year: 1985, make: "porsche", model: "911" };
  assertEquals((await hintedVehicle(db([car("a"), car("gone", { deleted_at: "2026-03-10" }), car("dup", { merged_into_vehicle_id: "a" })]), hint)).id, "a");
  assertEquals((await hintedVehicle(db([car("a"), car("b")]), hint)).reason, "several cars match that year, make and model");
  assertEquals((await hintedVehicle(db([]), hint)).id, null);
});

Deno.test("no model, a wildcard, or a failed read never picks a car", async () => {
  assertEquals((await hintedVehicle(db([car("a")]), { year: 1985, make: "Porsche" })).id, null);
  assertEquals((await hintedVehicle(db([car("a")]), { year: 1985, make: "%", model: "%" })).id, null);
  assertEquals((await hintedVehicle(db([car("a")], { message: "timeout" }), { year: 1985, make: "Porsche", model: "911" })).id, null);
  assertEquals((await hintedVehicle(db([car("a")], { message: "timeout" }), { vin: VIN })).reason, "the VIN could not be looked up");
});
