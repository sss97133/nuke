// The house a copied comment belongs to: the comment's own `platform`, named by resolve_platform_slug and looked up in
// observation_sources. Never a constant: until 2026-12-31 every comment was copied as Bring a Trailer's.

export interface House { id: string; slug: string; trust: number }

type Answer = PromiseLike<{ data: unknown; error: { message: string } | null }>;
export interface HouseDb {
  rpc(fn: string, args: Record<string, unknown>): Answer;
  from(table: string): { select(cols: string): { in(col: string, values: string[]): Answer } };
}

/** The source row of each platform. A platform without one is absent; a failed read throws. */
export async function sourcesByPlatform(db: HouseDb, platforms: (string | null)[]): Promise<Map<string, House>> {
  const slugs = new Map<string, string>();
  for (const p of new Set(platforms)) {
    if (!p) continue;
    const { data, error } = await db.rpc("resolve_platform_slug", { raw: p });
    if (error) throw new Error(`resolve_platform_slug: ${error.message}`);
    if (typeof data === "string" && data) slugs.set(p, data);
  }
  const out = new Map<string, House>();
  if (!slugs.size) return out;
  const { data, error } = await db.from("observation_sources").select("id, slug, base_trust_score").in("slug", [...new Set(slugs.values())]);
  if (error) throw new Error(`observation_sources: ${error.message}`);
  const rows = (data ?? []) as { id: string; slug: string; base_trust_score: number | string }[];
  for (const [platform, slug] of slugs) {
    const row = rows.find((r) => r.slug === slug);
    if (row) out.set(platform, { id: row.id, slug, trust: Number(row.base_trust_score) });
  }
  return out;
}
