/**
 * catalog-feed — Meta Commerce Manager catalog CSV for one organization's products (read-only).
 *
 *   GET ?org=<uuid>                   catalog CSV from v_feed_products, for a Commerce Manager scheduled pull
 *   GET ?org=<uuid>&format=rejects    JSON: every row of the org left out of the CSV, with the reason
 *
 * Eligibility lives in SQL (v_feed_product_candidates.reject_reason, migration 20261203204700). This function adds
 * only the checks Meta's catalog format needs on top of it, as reasons of its own:
 *   availability_unknown   the row does not say whether it is in stock (never assumed)
 *   link_not_product_page  provenance url is a site root, not a product page
 *   bad_price              price <= 0 or currency not a 3-letter ISO-4217 code
 *   no_title               empty name
 *
 * Images are the stored public URLs (merchant CDNs). Mirroring into our bucket (plan: never hotlink) is not done yet.
 * Spec: lofficiel-concierge docs/FB_MARKETPLACE_PLACEMENT.md, components 1-2 and "Feed spec". No writes.
 */

import 'jsr:@supabase/functions-js/edge-runtime.d.ts';
import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { htmlToText } from '../_shared/htmlToText.ts';
import { projectSecretKey } from '../_shared/supabaseKeys.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL') ?? '';
const PAGE = 1000; // PostgREST row cap per request
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Meta catalog CSV columns. Required for commerce: id,title,description,availability,condition,price,link,image_link,
// brand. custom_label_0..4 carry the plan's product-set slicing keys.
const COLUMNS = [
  'id', 'title', 'description', 'availability', 'condition', 'price', 'link', 'image_link', 'brand',
  'additional_image_link', 'custom_label_0', 'custom_label_1', 'custom_label_2', 'custom_label_3', 'custom_label_4',
] as const;

type FeedRow = {
  id: string; org_id: string; title: string | null; description: string | null; price: number | string | null;
  currency: string | null; link: string | null; images: string[] | null; brand: string | null;
  availability: string | null; condition: string | null; authorization_level: string | null; trust: string | null;
  method: string | null; territory: string | null;
};

const db = () =>
  createClient(SUPABASE_URL, projectSecretKey() ?? '', {
    auth: { persistSession: false },
    global: { headers: { 'X-Nuke-Reader': 'catalog-feed' } },
  });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'GET' && req.method !== 'HEAD') return json({ error: 'GET only' }, 405);

  const url = new URL(req.url);
  const org = url.searchParams.get('org') ?? '';
  const format = url.searchParams.get('format') ?? 'csv';
  if (!UUID.test(org)) return json({ error: 'org=<uuid> required' }, 400);
  if (format !== 'csv' && format !== 'rejects') return json({ error: 'format must be csv or rejects' }, 400);

  try {
    const sb = db();
    const { data: orgRow, error: orgErr } = await sb.from('organizations').select('id').eq('id', org).maybeSingle();
    if (orgErr) throw new Error(`organizations: ${orgErr.message}`);
    if (!orgRow) return json({ error: 'org not found' }, 404);

    const feed = await readAll<FeedRow>(sb, 'v_feed_products',
      'id,org_id,title,description,price,currency,link,images,brand,availability,condition,authorization_level,trust,method,territory',
      (q) => q.eq('org_id', org));
    const emit: FeedRow[] = [];
    const formatRejects: { id: string; title: string | null; link: string | null; reason: string }[] = [];
    for (const r of feed) {
      const reason = formatReject(r);
      if (reason) formatRejects.push({ id: r.id, title: r.title, link: r.link, reason });
      else emit.push(r);
    }

    if (format === 'rejects') {
      const viewRejects = await readAll<{ id: string; title: string | null; link: string | null; reject_reason: string }>(
        sb, 'v_feed_product_candidates', 'id,title,link,reject_reason',
        (q) => q.eq('org_id', org).not('reject_reason', 'is', null));
      const rows = [
        ...viewRejects.map((r) => ({ id: r.id, title: r.title, link: r.link, reason: r.reject_reason })),
        ...formatRejects,
      ];
      const byReason: Record<string, number> = {};
      for (const r of rows) byReason[r.reason] = (byReason[r.reason] ?? 0) + 1;
      return json({
        org_id: org,
        generated_at: new Date().toISOString(),
        population: viewRejects.length + feed.length,
        feed_rows: emit.length,
        rejected: rows.length,
        by_reason: byReason,
        rows,
      }, 200, { 'Cache-Control': 'public, max-age=300' });
    }

    const lines = [COLUMNS.join(',')];
    for (const r of emit) lines.push(COLUMNS.map((c) => csvCell(cell(r, c))).join(','));
    const body = lines.join('\r\n') + '\r\n';
    return new Response(req.method === 'HEAD' ? null : body, {
      status: 200,
      headers: {
        ...corsHeaders,
        'Content-Type': 'text/csv; charset=utf-8',
        'Content-Disposition': `inline; filename="catalog-${org}.csv"`,
        // Commerce Manager pulls on a daily schedule; an hour keeps repeat fetches cheap and the feed same-day fresh.
        'Cache-Control': 'public, max-age=3600, stale-while-revalidate=600',
        'Last-Modified': new Date().toUTCString(),
        'X-Feed-Rows': String(emit.length),
        'X-Feed-Rejected-Format': String(formatRejects.length),
      },
    });
  } catch (e) {
    console.error('catalog-feed', e);
    return json({ error: String(e) }, 500);
  }
});

// deno-lint-ignore no-explicit-any
async function readAll<T>(sb: ReturnType<typeof db>, view: string, cols: string, filter: (q: any) => any): Promise<T[]> {
  const out: T[] = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await filter(sb.from(view).select(cols)).order('id').range(from, from + PAGE - 1);
    if (error) throw new Error(`${view}: ${error.message}`);
    out.push(...((data ?? []) as T[]));
    if (!data || data.length < PAGE) return out;
  }
}

function formatReject(r: FeedRow): string | null {
  if (!r.title?.trim()) return 'no_title';
  const price = Number(r.price);
  if (!(price > 0) || !/^[A-Z]{3}$/.test(r.currency ?? '')) return 'bad_price';
  if (r.availability !== 'in stock' && r.availability !== 'out of stock') return 'availability_unknown';
  try {
    const u = new URL(r.link ?? '');
    if (!/^https?:$/.test(u.protocol) || u.pathname.replace(/\/+$/, '') === '') return 'link_not_product_page';
  } catch {
    return 'link_not_product_page';
  }
  return null;
}

function cell(r: FeedRow, c: (typeof COLUMNS)[number]): string {
  const images = (r.images ?? []).filter((u) => typeof u === 'string' && u);
  switch (c) {
    case 'id': return r.id;
    case 'title': return clip(oneLine(r.title ?? ''), 200);
    case 'description': {
      const text = oneLine(htmlToText(r.description ?? '')) || oneLine(r.title ?? '');
      return clip(text, 9999);
    }
    case 'availability': return r.availability ?? '';
    case 'condition': return r.condition ?? 'new';
    case 'price': return `${Number(r.price).toFixed(2)} ${r.currency}`;
    case 'link': return r.link ?? '';
    case 'image_link': return images[0] ?? '';
    case 'brand': return clip(oneLine(r.brand ?? 'N/A'), 100);
    case 'additional_image_link': return images.slice(1, 21).join(',');
    case 'custom_label_0': return r.org_id;
    case 'custom_label_1': return clip(r.authorization_level ?? '', 100);
    case 'custom_label_2': return clip(r.trust ?? '', 100);
    case 'custom_label_3': return clip(r.method ?? '', 100);
    case 'custom_label_4': return clip(r.territory ?? '', 100);
  }
}

const oneLine = (s: string) => s.replace(/\s+/g, ' ').trim();
const clip = (s: string, n: number) => ([...s].length > n ? [...s].slice(0, n).join('') : s);

/** RFC 4180: quote every cell that holds a comma, quote, CR or LF; double inner quotes. */
function csvCell(v: string): string {
  return /[",\r\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v;
}

function json(obj: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json', ...extra },
  });
}
