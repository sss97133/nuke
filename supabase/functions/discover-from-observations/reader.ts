/**
 * Whose eyes this analysis reads with. The result, quotes included, is stored in observation_discoveries, where everyone who may open the
 * car reads it. So a car a visitor can open is read as a visitor, whoever asks. Any other car is read as the signed-in person who asks,
 * and the service key, which stands for nobody, gets what a visitor gets. Row security answers each of them.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { projectPublishableKey } from "../_shared/supabaseKeys.ts";

// deno-lint-ignore no-explicit-any
type Db = any;

function database(headers: Record<string, string>): Db {
  const key = projectPublishableKey();
  if (!key) throw new Error("publishable key is not configured");
  return createClient(Deno.env.get("SUPABASE_URL")!, key, { auth: { persistSession: false, autoRefreshToken: false }, global: { headers } });
}

export async function observationReader(vehicleId: string, authorization: string | null, isService: boolean): Promise<Db> {
  const visitor = database({});
  const { data, error } = await visitor.from("vehicles").select("id").eq("id", vehicleId).maybeSingle();
  if (error) throw new Error(`vehicle access check failed: ${error.message}`);
  return data || isService || !authorization ? visitor : database({ Authorization: authorization });
}
