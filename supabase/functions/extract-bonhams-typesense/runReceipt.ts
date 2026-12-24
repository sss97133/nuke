// One extraction_runs row per background run: opened before the 202, closed when the mode has answered. After the 202
// nobody reads that answer, so this row is where a failed run shows. A row still 'running' long after started_at is a
// run whose worker was killed, or whose closing write failed.
import { answerFailure } from "../_shared/replyFirst.ts";

const SOURCE = "extract-bonhams-typesense";
type Row = Record<string, unknown>;

/** Totals over a list of reports: every numeric key added up. */
function totals(reports: Row[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const report of reports) {
    for (const [key, value] of Object.entries(report ?? {})) {
      if (typeof value === "number" && key !== "elapsed_ms") out[key] = (out[key] ?? 0) + value;
    }
  }
  return out;
}

/**
 * How the row closes for a mode's answer. Some modes answer success although a landing call, the cursor or the census
 * was refused; the caller's answer stays as it is, but the row says failed.
 */
export async function outcomeOf(answer: Response) {
  const refused = await answerFailure(answer.clone());
  const said = (await answer.clone().json().catch(() => null) ?? {}) as Row;
  const lander = said.lander === undefined ? null : [said.lander].flat() as Row[];
  const unlanded = (lander ?? []).filter((r) => r?.success !== true);
  const errors = [
    refused,
    unlanded.length ? `${unlanded.length} of ${lander!.length} landing calls failed: ${JSON.stringify(unlanded[0])}` : null,
    ...[said.cursor, said.cursor_write].map((c) => typeof c === "string" && c.startsWith("failed") ? `cursor write ${c}` : null),
    said.census_written === false && Number(said.sales) > 0 ? "census not written" : null,
  ].filter((e) => e !== null);

  const landed = lander && totals(lander);
  const result: Row = {};
  for (const [key, value] of Object.entries(said)) {
    if (["number", "boolean"].includes(typeof value)) result[key] = value;
  }
  if (landed) result.landed = landed;
  if (Array.isArray(said.sales)) {
    const sales = said.sales as Row[];
    result.sales = { reports: sales.length, refused: sales.filter((s) => s.refused).length, ...totals(sales.map(({ sale: _id, ...counts }) => counts)) };
  }
  return {
    status: errors.length ? "failed" : "completed",
    error_message: errors.length ? errors.join("; ").slice(0, 1000) : null,
    // Unknown stays null: only the landing modes count vehicles.
    vehicles_created: landed ? landed.created ?? 0 : null,
    vehicles_updated: landed ? landed.updated ?? 0 : null,
    result,
  };
}

/** Opens the row, or throws. One row must come back, or the write is not trusted. */
// deno-lint-ignore no-explicit-any
export async function openRunReceipt(supabase: any, mode: string) {
  const id = crypto.randomUUID(), metadata = { contract: "background_run_v1", mode };
  const acknowledged = ({ data, error }: { data: { id: string }[] | null; error: { message: string } | null }, step: string) => {
    if (error || data?.length !== 1 || data[0].id !== id) throw new Error(`run receipt not ${step}: ${error?.message ?? "no row came back"}`);
  };
  acknowledged(await supabase.from("extraction_runs").insert({
    id, source: SOURCE, started_at: new Date().toISOString(), status: "running", vehicles_created: null, vehicles_updated: null, metadata,
  }).select("id"), "opened");
  return {
    id,
    async close(answer: Response) {
      const { result, ...row } = await outcomeOf(answer);
      acknowledged(await supabase.from("extraction_runs").update({
        ...row, completed_at: new Date().toISOString(), metadata: { ...metadata, http_status: answer.status, result },
      }).eq("id", id).eq("source", SOURCE).select("id"), `closed (${id}, ${row.status})`);
    },
  };
}
