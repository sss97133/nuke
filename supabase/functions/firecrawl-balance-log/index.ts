/**
 * firecrawl-balance-log
 *
 * Hourly: reads the Firecrawl team's remaining credits (GET /v2/team/credit-usage, a free call, no credits spent) and appends
 * (read_at, remaining_credits) to firecrawl_balance_log. v_firecrawl_balance_check compares each step with firecrawl_spend_log, so a
 * drop the ledger does not explain shows up with its time range. Never calls a scrape endpoint.
 */
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { readTeamUsage } from './usage.ts';

Deno.serve(async (req) => {
  const denied = await requireWriteAuth(req); if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  // writeGuard passes OPTIONS through unjudged; answer the preflight here so it never runs the write.
  if (req.method === 'OPTIONS') return new Response(null, { status: 204 });
  const key = Deno.env.get('FIRECRAWL_API_KEY');
  if (!key) return new Response(JSON.stringify({ ok: false, error: 'no key' }), { status: 500 });
  const usage = await readTeamUsage(key);
  if (!usage.ok) return new Response(JSON.stringify(usage), { status: 502 });
  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { error } = await supabase.from('firecrawl_balance_log').insert(usage.row);
  if (error) return new Response(JSON.stringify({ ok: false, error: error.message }), { status: 500 });
  return new Response(JSON.stringify({ ok: true, remaining_credits: usage.row.remaining_credits }), { headers: { 'Content-Type': 'application/json' } });
});
