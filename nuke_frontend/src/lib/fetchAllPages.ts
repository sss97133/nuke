// The API answers one question with at most 1,000 rows (supabase/config.toml, max_rows), whatever .limit() asks for, and does not say
// that there were more. A list that can grow past that is read in pages. Order it by a unique key, or the pages overlap.
const PAGE = 1000;

export async function fetchAllPages<T>(build: (from: number, to: number) => PromiseLike<{ data: unknown; error: unknown }>): Promise<T[]> {
  const out: T[] = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await build(from, from + PAGE - 1);
    if (error) throw error;
    const rows = (data ?? []) as T[];
    out.push(...rows);
    if (rows.length < PAGE) break;
  }
  return out;
}
