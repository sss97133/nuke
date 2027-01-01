// Which source a caller's fact is filed under (2027-01-01). A source carries its trust: iphoto and imessage are 1.00, a shop
// 0.85. Until now any signed-up person's key could name any of them in the public API and the connector. Only the service
// key and an active administrator name one. Anyone else's fact is agent-submission (0.55) or an agent's own registered
// source, and what they named is kept on the row as claimed_source: a claim, not where it came from.

/** Takes every kind a person states, at a modest trust. */
export const ASSISTANT_SOURCE = "agent-submission";

// deno-lint-ignore no-explicit-any
type Client = any;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Fails closed: when admin_users cannot be read, only the service key may. */
export async function mayNameSource(client: Client, userId: string | null | undefined): Promise<boolean> {
  if (userId === "service-role") return true;
  if (!userId || !UUID.test(userId)) return false;
  const { data, error } = await client.from("admin_users").select("user_id").eq("user_id", userId).eq("is_active", true).limit(1);
  return !error && Array.isArray(data) && data[0]?.user_id === userId;
}

/** For the API routes, which take a source by id: what to file each one under, and what was claimed when that differs. */
export async function filedSources(client: Client, userId: string | null | undefined, ids: string[]):
  Promise<(id: string) => { id: string; claimed?: string }> {
  if (await mayNameSource(client, userId)) return (id) => ({ id });
  const asked = [...new Set(ids.filter((id) => UUID.test(id)))];
  const [named, ours] = await Promise.all([
    client.from("observation_sources").select("id, slug, category").in("id", asked),
    client.from("observation_sources").select("id").eq("slug", ASSISTANT_SOURCE).maybeSingle(),
  ]);
  if (named.error || ours.error || !ours.data?.id) throw new Error("observation sources could not be read");
  const known = new Map<string, { slug: string; category: string }>((named.data ?? []).map((s: { id: string; slug: string; category: string }) => [s.id, s]));
  return (id) => known.get(id)?.category === "agent" ? { id } : { id: ours.data.id, claimed: known.get(id)?.slug ?? String(id) };
}
