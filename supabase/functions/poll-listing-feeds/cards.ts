/**
 * poll-listing-feeds/cards.ts — Craigslist asks from the search cards the poller already stored.
 *
 * Measured 2026-12-03: a poll run spends its ~50 Craigslist requests (one per 2 s, the owner's rule) on about 18 search
 * pages, 11 removal checks and 6 post pages, so the detail ingest lands about 1,050 posts a day while the 416 sites ×
 * 5 searches list far more. 40 stored tier-5 pages held 4,143 cards: 4,134 priced, 3,902 with a photo and a map point,
 * 774 already held. Each search page is already stored in listing_page_snapshots (about 4,700 a day), so a card costs no
 * Craigslist request at all.
 *
 * Each card the page shows (title, price, the hood text, the share URL and, from the page's JSON-LD, the photo, town,
 * state and map point) becomes one listing episode through ingest's identity gate: `ingest` with `craigslist_card`, no
 * share resolution, no detail fetch. The episode is keyed `card:<share token>` (the card carries no post id), so the
 * same card never lands twice. A card already held by a detail episode is left alone; a card held only by its card
 * episode is re-stamped when the page shows it again (metadata.last_checked_at), and the episode carries
 * `sighting_live_hours`, so classified_ask_live_until drops it that long after the last page that showed it. The detail
 * ingest stays the depth pass: ingest matches it to the same vehicle by the episode's share URL (Tier 2b).
 *
 * Bounded per run: pages, landings and stamps from platform_config 'craigslist_cards'; the IO gate decides whether a run
 * starts. Pages are read newest first: each run takes the newest pages past the last one it read (system_state
 * 'craigslist_cards', by (fetched_at, id)), so the board gets fresh cards, and pages the budget never reached age out
 * (the same searches are fetched again, so their live cards come back on a newer page).
 *
 * Guards (2026-12-03): the model stops where the title stops naming one (cardModel.ts, the catalogs canonical_models
 * and oem_trim_levels), and the vehicle says its model came from a card title (vehicles.model_source
 * 'title_only_card'). A card whose year, make, first model word, price and state match a held Craigslist ask in
 * classified_asks_live (or a card landed earlier in the run) is a likely cross-post: it goes to ingest with `twins` and
 * lands as an unresolved listing observation, never a new vehicle. Measured on the 244 card vehicles in the fold at
 * 22:45Z: 5 had such a twin held before them.
 */
import { decodeHtmlEntities } from "../_shared/normalizeVehicle.ts";
import { isCurrencyCode, statedCurrency, stripTags } from "../_shared/craigslistAttributes.ts";
import { vehicleEventWriterFor } from "../_shared/vehicleEventWrite.ts";
import { parseVehicleTitle } from "../ingest/vehicleTitle.ts";
import { buildMakeCatalogs, buildTrimWords, clipCardModel, type MakeCatalog } from "./cardModel.ts";

const writeVehicleEventByKey = vehicleEventWriterFor("poll-listing-feeds:craigslist-card");

export interface CraigslistCard {
  token: string;
  url: string;
  title: string;
  price: number | null;
  /** The ISO code the page's JSON-LD states for that price; null for a card no item was paired with. */
  currency: string | null;
  /** The card's own place text (Craigslist's "hood"), verbatim. */
  hood: string | null;
  /** From the page's JSON-LD item with the same title, when exactly one card and one item carry that title. */
  locality: string | null;
  region: string | null;
  latitude: number | null;
  longitude: number | null;
  image: string | null;
}

const SHARE = /^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/([A-Za-z0-9]{10,40})$/;

function text(fragment: string): string {
  return (decodeHtmlEntities(stripTags(fragment, " ")) ?? "").replace(/\s+/g, " ").trim();
}

function money(s: string | null | undefined): number | null {
  if (s == null) return null;
  const n = Number(String(s).replace(/[$,\s]/g, ""));
  return Number.isFinite(n) && n > 0 && n < 100_000_000 ? Math.round(n * 100) / 100 : null;
}

function coord(v: unknown, limit: number): number | null {
  const n = typeof v === "number" ? v : typeof v === "string" && v.trim() ? Number(v) : NaN;
  return Number.isFinite(n) && Math.abs(n) <= limit && n !== 0 ? n : null;
}

/** The cards on one stored Craigslist search page. A card whose link is not a share URL is dropped, never guessed. */
export function parseCraigslistCards(html: string): CraigslistCard[] {
  const cards: CraigslistCard[] = [];
  for (const m of html.matchAll(/<li\b[^>]*class="cl-static-search-result"[^>]*>([\s\S]*?)<\/li>/gi)) {
    const body = m[1];
    const href = /<a\b[^>]*href="([^"]+)"/i.exec(body)?.[1];
    const url = href ? decodeHtmlEntities(href) ?? "" : "";
    const token = SHARE.exec(url)?.[1];
    if (!token) continue;
    const title = text(/<div\b[^>]*class="title"[^>]*>([\s\S]*?)<\/div>/i.exec(body)?.[1] ?? "");
    if (!title) continue;
    const price = money(text(/<div\b[^>]*class="price"[^>]*>([\s\S]*?)<\/div>/i.exec(body)?.[1] ?? "") || null);
    const hood = text(/<div\b[^>]*class="location"[^>]*>([\s\S]*?)<\/div>/i.exec(body)?.[1] ?? "") || null;
    cards.push({ token, url, title, price, currency: null, hood, locality: null, region: null, latitude: null, longitude: null, image: null });
  }
  // JSON-LD carries the photo and the place but no URL. Pair by title only where the title is unique on both sides and
  // the prices agree; an unpaired card keeps its own fields and nothing else.
  const ld = /<script\b[^>]*id="ld_searchpage_results"[^>]*>([\s\S]*?)<\/script>/i.exec(html)?.[1];
  if (!ld) return cards;
  let items: any[] = [];
  try {
    const parsed = JSON.parse(ld);
    items = Array.isArray(parsed?.itemListElement) ? parsed.itemListElement.map((e: any) => e?.item).filter(Boolean) : [];
  } catch { return cards; }
  const key = (s: unknown) => (decodeHtmlEntities(String(s ?? "")) ?? "").replace(/\s+/g, " ").trim().toLowerCase();
  const byTitle = new Map<string, any[]>();
  for (const it of items) { const k = key(it.name); if (k) byTitle.set(k, [...(byTitle.get(k) ?? []), it]); }
  const cardCount = new Map<string, number>();
  for (const c of cards) cardCount.set(key(c.title), (cardCount.get(key(c.title)) ?? 0) + 1);
  for (const c of cards) {
    const k = key(c.title), hits = byTitle.get(k);
    if (!hits || hits.length !== 1 || cardCount.get(k) !== 1) continue;
    const it = hits[0], offer = it.offers ?? {};
    const ldPrice = money(offer.price);
    if ((ldPrice ?? null) !== (c.price ?? null)) continue;
    c.currency = c.price !== null && isCurrencyCode(offer.priceCurrency) ? offer.priceCurrency : null;
    const at = offer.availableAtOrFrom ?? {}, addr = at.address ?? {}, geo = at.geo ?? {};
    const img = Array.isArray(it.image) ? it.image[0] : typeof it.image === "string" ? it.image : null;
    c.image = typeof img === "string" && /^https:\/\/images\.craigslist\.org\/[\w./-]+\.jpg$/i.test(img) ? img : null;
    c.locality = typeof addr.addressLocality === "string" && addr.addressLocality.trim() ? addr.addressLocality.trim() : null;
    c.region = typeof addr.addressRegion === "string" && /^[A-Z]{2}$/.test(addr.addressRegion.trim()) ? addr.addressRegion.trim() : null;
    c.latitude = coord(geo.latitude, 90);
    c.longitude = coord(geo.longitude, 180);
    if (c.latitude === null || c.longitude === null) c.latitude = c.longitude = null;
  }
  return cards;
}

// ---- the run ------------------------------------------------------------------------------------------------------

export interface CardConfig {
  enabled: boolean;
  max_pages: number;
  max_land: number;
  max_stamps: number;
  /** Hours a card sighting keeps its ask live (classified_ask_live_until reads metadata.sighting_live_hours). */
  live_hours: number;
  /** A held card episode is re-stamped when a page shows it again, at most this often. */
  restamp_hours: number;
  /** Pages older than this are not walked: the cursor jumps forward (the same searches are re-read every 1-6 h). */
  lookback_hours: number;
  /** The run starts only when the database's IO wait count is at or under this (firecrawl_io_gate's measure). */
  max_io_waiters: number;
  budget_ms: number;
  concurrency: number;
}

export const CARD_DEFAULTS: CardConfig = {
  enabled: false, max_pages: 12, max_land: 30, max_stamps: 200, live_hours: 72, restamp_hours: 12,
  lookback_hours: 6, max_io_waiters: 3, budget_ms: 90_000, concurrency: 4,
};

export function cardConfig(raw: unknown): CardConfig {
  const r = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const int = (k: keyof CardConfig, lo: number, hi: number) => {
    const v = r[k];
    return typeof v === "number" && Number.isInteger(v) && v >= lo && v <= hi ? v : CARD_DEFAULTS[k] as number;
  };
  return {
    enabled: r.enabled === true,
    max_pages: int("max_pages", 0, 60), max_land: int("max_land", 0, 200), max_stamps: int("max_stamps", 0, 1000),
    live_hours: int("live_hours", 1, 745), restamp_hours: int("restamp_hours", 1, 72), lookback_hours: int("lookback_hours", 1, 72),
    max_io_waiters: int("max_io_waiters", 0, 50), budget_ms: int("budget_ms", 5_000, 110_000), concurrency: int("concurrency", 1, 8),
  };
}

export interface IngestReply { status: string; vehicle_id?: string | null; reason?: string; error?: string; card_landing?: { event: string; place: string } }

export interface CardDeps {
  supabase: any;
  ingest: (input: Record<string, unknown>) => Promise<IngestReply>;
  gate: () => Promise<{ open?: boolean; io_waiters?: number; lock_waiters?: number; slow_rest_queries?: number; [k: string]: unknown }>;
  now?: () => number;
  /** The episode writer (tests replace it); defaults to writeVehicleEventByKey bound to this writer's name. */
  writeEvent?: typeof writeVehicleEventByKey;
}

export interface CardReport {
  action: "cards";
  status: "ok" | "disabled" | "gated" | "error";
  gate?: unknown;
  pages: number;
  pages_unreadable: number;
  cards: number;
  held_detail: number;
  held_card: number;
  ledger_skipped: number;
  no_price_no_photo: number;
  /** The title states no year, make and model (ingest's own title reader): left for the detail ingest. */
  no_identity: number;
  /** The title's make is no name or alias in canonical_makes ("Fj40", "Yukon", "BLACK"): left for the detail ingest. */
  make_unknown: number;
  /** Refused by ingest on an earlier run (kept in state, newest 2,000): not sent again. */
  refused_before: number;
  /** Same year, make, model word, price and state as a held Craigslist ask: landed with no vehicle (cross-post). */
  twin_held: number;
  /** Same key as another card on this page (cards with no state are keyed by their search site): landed after the first as its twin. */
  twin_in_page: number;
  /** Models clipped at the first word that is no model or trim word. */
  model_clipped: number;
  stamped: number;
  landed: number;
  created: number;
  matched: number;
  rejected: number;
  errors: string[];
  cursor: { at: string | null; id: string | null; lag_minutes: number | null };
  ms: { pages: number; lookup: number; land: number; stamp: number; total: number };
}

const STATE_KEY = "craigslist_cards";

function must<T>(what: string, r: { data: T; error: any }): T {
  if (r.error) throw new Error(`${what}: ${r.error.message ?? r.error}`);
  return r.data;
}

async function pool<T>(items: T[], n: number, f: (t: T) => Promise<void>) {
  let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => { while (i < items.length) await f(items[i++]); }));
}

/** The place text ingest stores on vehicles.location: town and state from the page, else the card's hood. */
export function cardLocation(c: CraigslistCard): string | null {
  if (c.locality && c.region) return `${c.locality}, ${c.region}`;
  return c.hood;
}

export async function runCraigslistCards(deps: CardDeps, rawConfig: unknown, override: Partial<CardConfig> = {}): Promise<CardReport> {
  const now = deps.now ?? Date.now, t0 = now();
  const cfg = { ...cardConfig(rawConfig), ...override };
  const rep: CardReport = {
    action: "cards", status: "ok", pages: 0, pages_unreadable: 0, cards: 0, held_detail: 0, held_card: 0, ledger_skipped: 0,
    no_price_no_photo: 0, no_identity: 0, make_unknown: 0, refused_before: 0, twin_held: 0, twin_in_page: 0, model_clipped: 0, stamped: 0, landed: 0, created: 0, matched: 0, rejected: 0, errors: [],
    cursor: { at: null, id: null, lag_minutes: null }, ms: { pages: 0, lookup: 0, land: 0, stamp: 0, total: 0 },
  };
  const done = () => { rep.ms.total = now() - t0; return rep; };
  if (!cfg.enabled || cfg.max_pages === 0) { rep.status = "disabled"; return done(); }

  const g = await deps.gate();
  rep.gate = g;
  const io = typeof g.io_waiters === "number" ? g.io_waiters : Infinity;
  if (!(g.open === true || (io <= cfg.max_io_waiters && !(Number(g.lock_waiters) > 0) && !(Number(g.slow_rest_queries) > 0)))) {
    rep.status = "gated"; return done();
  }

  const sb = deps.supabase;
  const stateRow = must("state read", await sb.from("system_state").select("value").eq("key", STATE_KEY).maybeSingle()) as { value?: any } | null;
  const state = (stateRow?.value ?? {}) as Record<string, any>;
  // The newest page read so far; this run reads the newest pages past it, newest first.
  const floor = new Date(now() - cfg.lookback_hours * 3_600_000).toISOString();
  const lastAt: string = typeof state.cursor_at === "string" && state.cursor_at > floor ? state.cursor_at : floor;
  const lastId: string = typeof state.cursor_id === "string" && lastAt === state.cursor_at ? state.cursor_id : "00000000-0000-0000-0000-000000000000";
  let curAt = lastAt, curId = lastId;

  const tp = now();
  const pages = must("pages", await sb.from("listing_page_snapshots").select("id, listing_url, fetched_at")
    .eq("platform", "craigslist").eq("success", true).like("listing_url", "https://%.craigslist.org/search/%")
    .gte("fetched_at", lastAt).or(`fetched_at.gt.${lastAt},and(fetched_at.eq.${lastAt},id.gt.${lastId})`)
    .order("fetched_at", { ascending: false }).order("id", { ascending: false }).limit(cfg.max_pages)) as Array<{ id: string; listing_url: string; fetched_at: string }>;
  // The high-water mark is the newest page this run reads; the older ones between it and the last mark age out.
  if (pages.length) { curAt = pages[0].fetched_at; curId = pages[0].id; }
  rep.ms.pages += now() - tp;

  const restampBefore = now() - cfg.restamp_hours * 3_600_000;
  let landBudget = cfg.max_land, stampBudget = cfg.max_stamps;
  const refused: string[] = Array.isArray(state.refused) ? state.refused.filter((t: unknown) => typeof t === "string").slice(-2000) : [];
  const refusedSet = new Set(refused);
  // Makes a title may mint: every name, display name, short name and alias in canonical_makes (measured 2026-12-03 on
  // 3,450 identified cards: 3,259 named one; the other 191 parsed a model or a word as the make).
  const makeRows = must("canonical makes", await sb.from("canonical_makes").select("canonical_name, display_name, short_name, aliases")) as any[];
  const knownMakes = new Set<string>();
  for (const m of makeRows ?? []) for (const n of [m.canonical_name, m.display_name, m.short_name, ...(Array.isArray(m.aliases) ? m.aliases : [])]) {
    if (typeof n === "string" && n.trim()) knownMakes.add(n.trim().toLowerCase());
  }

  // Model catalogs, per make, loaded once per make per run; trim words once per run.
  const trims = pages.length ? buildTrimWords(must("trim names", await sb.from("oem_trim_levels").select("trim_name, trim_level")) as any[]) : new Set<string>();
  const catalogs = new Map<string, MakeCatalog | undefined>();
  const catalogFor = async (makes: string[]) => {
    const missing = [...new Set(makes.map((m) => m.toLowerCase()))].filter((m) => !catalogs.has(m) && /^[a-z0-9 .&'-]+$/.test(m));
    if (!missing.length) return;
    const rows = must("model catalog", await sb.from("canonical_models").select("make, canonical_model, canonical_series, aliases")
      .or(missing.map((m) => `make.ilike.${m.replace(/[,()]/g, "")}`).join(","))) as any[];
    const built = buildMakeCatalogs(rows);
    for (const m of missing) catalogs.set(m, built.get(m));
  };
  // Cross-post keys landed this run: key -> vehicle id.
  const landedKeys = new Map<string, string>();
  const keyOf = (region: string | null, price: number | null, year: number | null, make: string | null, model: string | null) =>
    region && price != null && year && make && model ? `${region}|${price}|${year}|${make.toLowerCase()}|${model.toLowerCase().split(/\s+/)[0]}` : null;

  for (const page of pages) {
    if (now() - t0 > cfg.budget_ms - 15_000) break;
    const th = now();
    const row = must("page html", await sb.from("listing_page_snapshots").select("html").eq("id", page.id).maybeSingle()) as { html?: string | null } | null;
    rep.ms.pages += now() - th;
    const cards = row?.html ? parseCraigslistCards(row.html) : [];
    if (!row?.html) rep.pages_unreadable++;
    const observedAt = new Date(page.fetched_at).toISOString();

    // What we hold for these share URLs: episodes by URL, and the detail intake's ledger (a post it skipped stays skipped).
    const tl = now();
    const byUrl = new Map<string, Array<{ id: string; vehicle_id: string | null; source_listing_id: string | null; current_price: number | null; checked: string | null; updated_at: string | null }>>();
    const ledgerSkipped = new Set<string>();
    const urls = [...new Set(cards.map((c) => c.url))];
    for (let i = 0; i < urls.length; i += 40) {
      const chunk = urls.slice(i, i + 40);
      const [ev, q] = await Promise.all([
        sb.from("vehicle_events").select("id, vehicle_id, source_listing_id, source_url, current_price, updated_at, checked:metadata->>last_checked_at")
          .eq("source_platform", "craigslist").in("source_url", chunk),
        sb.from("import_queue").select("listing_url, status").in("listing_url", chunk).in("status", ["skipped", "complete"]),
      ]);
      for (const e of must("held episodes", ev) as any[]) byUrl.set(e.source_url, [...(byUrl.get(e.source_url) ?? []), e]);
      for (const r of must("ledger", q) as any[]) ledgerSkipped.add(r.listing_url);  // read by the detail ingest already
    }
    rep.ms.lookup += now() - tl;

    const toLand: Array<{ c: CraigslistCard; year: number; make: string; model: string; key: string | null; twins: string[] }> = [], toStamp: Array<{ card: CraigslistCard; held: any }> = [];
    for (const c of cards) {
      rep.cards++;
      const held = byUrl.get(c.url) ?? [];
      const detail = held.find((h) => !String(h.source_listing_id ?? "").startsWith("card:"));
      const card = held.find((h) => h.source_listing_id === `card:${c.token}` && h.vehicle_id);
      if (detail) { rep.held_detail++; continue; }
      if (card) {
        rep.held_card++;
        const stale = !card.checked || Date.parse(card.checked) < restampBefore;
        const repriced = c.price != null && Number(card.current_price) !== c.price;
        if ((stale || repriced) && Date.parse(observedAt) > Date.parse(card.checked ?? "1970-01-01")) toStamp.push({ card: c, held: card });
        continue;
      }
      if (ledgerSkipped.has(c.url)) { rep.ledger_skipped++; continue; }
      if (c.price == null && !c.image) { rep.no_price_no_photo++; continue; }
      if (refusedSet.has(c.token)) { rep.refused_before++; continue; }
      const id = parseVehicleTitle(c.title);
      if (!id.year || !id.make || !id.model) { rep.no_identity++; continue; }
      if (!knownMakes.has(id.make.trim().toLowerCase())) { rep.make_unknown++; continue; }
      toLand.push({ c, year: id.year, make: id.make, model: id.model, key: null, twins: [] });
    }

    // Clip each model at the catalog, then look for a held twin: one fold read per page, by state and price.
    const tc = now();
    await catalogFor(toLand.map((t) => t.make));
    for (const t of toLand) {
      const clip = clipCardModel(t.model, catalogs.get(t.make.toLowerCase()), trims);
      if (clip.clipped) rep.model_clipped++;
      t.model = clip.model;
      // A card with no state (its JSON-LD was not paired, as for two cards with one title) is keyed by its search site.
      t.key = keyOf(t.c.region ?? `site:${new URL(page.listing_url).hostname}`, t.c.price, t.year, t.make, t.model);
    }
    const keyed = toLand.filter((t) => t.key && t.c.region);
    if (keyed.length) {
      const held = must("held asks", await sb.from("classified_asks_live").select("vehicle_id, region_code, current_price, year, mk:card->>make, md:card->>model")
        .eq("source_platform", "craigslist").in("region_code", [...new Set(keyed.map((t) => t.c.region!))])
        .in("current_price", [...new Set(keyed.map((t) => t.c.price!))])) as any[];
      const heldByKey = new Map<string, string[]>();
      for (const h of held ?? []) {
        const k = keyOf(h.region_code, Number(h.current_price), Number(h.year), h.mk, h.md);
        if (k) heldByKey.set(k, [...(heldByKey.get(k) ?? []), h.vehicle_id]);
      }
      for (const t of keyed) {
        t.twins = [...new Set([...(heldByKey.get(t.key!) ?? []), ...(landedKeys.has(t.key!) ? [landedKeys.get(t.key!)!] : [])])].slice(0, 10);
      }
    }
    // Two cards on one page with one key: the first lands; the rest land after it as its twins (no vehicle).
    const pageKeys = new Set<string>();
    const deferred: typeof toLand = [];
    const firsts = toLand.filter((t) => {
      if (!t.key || t.twins.length) return true;
      if (pageKeys.has(t.key)) { rep.twin_in_page++; deferred.push(t); return false; }
      pageKeys.add(t.key); return true;
    });
    toLand.length = 0; toLand.push(...firsts);
    rep.ms.lookup += now() - tc;

    const stamps = toStamp.slice(0, Math.max(0, stampBudget));
    stampBudget -= stamps.length;
    const ts = now();
    await pool(stamps, cfg.concurrency, async ({ card: c, held }) => {
      try {
        const repriced = c.price != null && Number(held.current_price) !== c.price;
        const r: any = await (deps.writeEvent ?? writeVehicleEventByKey)(sb, {
          vehicle_id: held.vehicle_id, source_platform: "craigslist", source_listing_id: `card:${c.token}`, source_url: c.url,
          event_type: "listing", ...(c.price != null ? { current_price: c.price } : {}),
          // The live board follows updated_at (classified_asks_live_refold_stage) and drops a card when its sighting's life is
          // over, so a card that is still up has to move it: at once for a new price, else once in half that life.
          ...(repriced || !(Date.parse(held.updated_at ?? "") > now() - cfg.live_hours * 1_800_000) ? { updated_at: new Date(now()).toISOString() } : {}),
          // The same amount keeps the unit an earlier page stated for it.
          ...(c.currency || repriced ? statedCurrency(c.currency, page.id) : {}),
          metadata: { last_checked_at: observedAt, last_checked_via: "craigslist_search_card", card_snapshot_id: page.id, sighting_live_hours: cfg.live_hours },
        } as any, { preserveEventStatus: true, sourceObservedAt: observedAt });
        if (r?.action === "error") rep.errors.push(`stamp ${c.token}: ${String(r.error).slice(0, 120)}`);
        else rep.stamped++;
      } catch (e) { rep.errors.push(`stamp ${c.token}: ${e instanceof Error ? e.message : String(e)}`.slice(0, 160)); }
    });
    rep.ms.stamp += now() - ts;

    const lands = toLand.slice(0, Math.max(0, landBudget));
    landBudget -= lands.length;
    const tland = now();
    let episodeFailed = false;
    const landOne = async ({ c, year, make, model, key, twins }: typeof toLand[number]) => {
      try {
        const r = await deps.ingest({
          url: c.url, text: c.title, enrich: false, year, make, model,
          ...(c.price != null ? { price: c.price } : {}),
          ...(c.image ? { image_urls: [c.image] } : {}),
          ...(cardLocation(c) ? { location: cardLocation(c) } : {}),
          craigslist_card: {
            token: c.token, snapshot_id: page.id, search_url: page.listing_url, observed_at: observedAt, title: c.title, hood: c.hood,
            place: c.region || c.latitude !== null ? { locality: c.locality, region: c.region, latitude: c.latitude, longitude: c.longitude } : null,
            sighting_live_hours: cfg.live_hours,
            ...(c.currency ? { currency: c.currency } : {}),
            ...(twins.length ? { twins } : {}),
          },
        });
        if ((r.status === "created" || r.status === "matched" || r.status === "duplicate") && r.vehicle_id && r.card_landing?.event === "error") {
          rep.errors.push(`card event ${c.token}: vehicle ${r.vehicle_id} without its episode`);
          // Never re-send it: a vehicle without its episode would be minted again on the next page that shows the card.
          refused.push(c.token); refusedSet.add(c.token); episodeFailed = true;
        } else if (r.status === "unresolved" && r.reason === "craigslist_card_twin") {
          // Landed with no vehicle; never sent again.
          rep.twin_held++; refused.push(c.token); refusedSet.add(c.token);
        } else if ((r.status === "created" || r.status === "matched" || r.status === "duplicate") && r.vehicle_id) {
          if (key && !landedKeys.has(key)) landedKeys.set(key, r.vehicle_id);
          rep.landed++;
          if (r.status === "created") rep.created++; else rep.matched++;
        } else {
          rep.rejected++;
          if (r.status === "rejected" || r.status === "unresolved") { refused.push(c.token); refusedSet.add(c.token); }
          if (r.status === "error") rep.errors.push(`ingest ${c.token}: ${String(r.error ?? r.reason ?? "").slice(0, 120)}`);
        }
      } catch (e) { rep.errors.push(`ingest ${c.token}: ${e instanceof Error ? e.message : String(e)}`.slice(0, 160)); }
    };
    await pool(lands, cfg.concurrency, landOne);
    // Same-page twins of a card that just landed: each lands with no vehicle, naming it.
    const twinsNow = episodeFailed ? [] : deferred.filter((t) => landedKeys.has(t.key!)).map((t) => ({ ...t, twins: [landedKeys.get(t.key!)!] }));
    await pool(twinsNow, cfg.concurrency, landOne);
    rep.ms.land += now() - tland;
    rep.pages++;
    if (episodeFailed) { landBudget = 0; rep.status = "error"; }

    // Cards past the landing budget are not held back: the same search shows them again on a newer page.
    if (landBudget <= 0 && stampBudget <= 0) break;
  }

  rep.cursor = { at: curAt, id: curId, lag_minutes: Math.round((now() - Date.parse(curAt)) / 60_000) };
  const runs = Number(state.runs ?? 0) + 1;
  const last = { at: new Date(now()).toISOString(), pages: rep.pages, cards: rep.cards, landed: rep.landed, created: rep.created,
    stamped: rep.stamped, rejected: rep.rejected, errors: rep.errors.length, ms: { ...rep.ms, total: now() - t0 } };
  must("state write", await sb.from("system_state").upsert({ key: STATE_KEY,
    value: { cursor_at: curAt, cursor_id: curId, runs, refused: refused.slice(-2000), landed_total: Number(state.landed_total ?? 0) + rep.landed,
      stamped_total: Number(state.stamped_total ?? 0) + rep.stamped, last },
    updated_at: new Date(now()).toISOString() }, { onConflict: "key" }));
  if (rep.errors.length && rep.landed === 0 && rep.stamped === 0) rep.status = "error";
  return done();
}
