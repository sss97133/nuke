/**
 * poll-listing-feeds/cardModel.ts — where a search card's model stops.
 *
 * A card carries only its title, and ingest's title reader takes every word after the make as the model
 * ("2014 Kia SORENTO IN PERFECT" reads model "SORENTO IN PERFECT", which the model normalizer then matched to
 * "Stinger"). Measured 2026-12-03 on the first 168 card vehicles: 128 models were no name or alias in
 * canonical_models for their make.
 *
 * The stop uses the catalogs the database already holds: canonical_models (names, series and aliases, per make)
 * and oem_trim_levels (trim names). The first word is the title's model and is always kept; each later word is kept
 * while the words so far are a catalog name, the word is a catalog or trim word for that make, or it is a short
 * code with a digit (1500, 4x4, 6.7L). The model stops at the first other word ("IN", "111k", "(75,000").
 * Simulated on the 258 card vehicles landed by 2026-12-03 22:33Z: the first 168 go from 128 to 74 models outside
 * the catalog; 144 of 168 start with a catalog name.
 */

export interface MakeCatalog {
  /** Lowercased canonical_model, canonical_series and aliases of the make. */
  names: Set<string>;
  /** Every single word in those names. */
  words: Set<string>;
}

const clean = (t: string) => t.toLowerCase().replace(/[.,;:!]+$/, "");
const CODE = /^(?=.*\d)[a-z0-9][a-z0-9\-/.+]{0,5}$/;
const MILEAGE = /^\d+(\.\d+)?k$/;

export function buildMakeCatalogs(rows: Array<{ make?: string | null; canonical_model?: string | null; canonical_series?: string | null; aliases?: unknown }>): Map<string, MakeCatalog> {
  const out = new Map<string, MakeCatalog>();
  for (const r of rows ?? []) {
    if (typeof r.make !== "string" || !r.make.trim()) continue;
    const k = r.make.trim().toLowerCase();
    const cat = out.get(k) ?? { names: new Set<string>(), words: new Set<string>() };
    for (const n of [r.canonical_model, r.canonical_series, ...(Array.isArray(r.aliases) ? r.aliases : [])]) {
      if (typeof n !== "string" || !n.trim()) continue;
      const name = n.trim().toLowerCase();
      cat.names.add(name);
      for (const w of name.split(/\s+/)) if (w) cat.words.add(w);
    }
    out.set(k, cat);
  }
  return out;
}

/** Single-word trim names from oem_trim_levels ("xlt", "sv", "z28"). */
export function buildTrimWords(rows: Array<{ trim_name?: string | null; trim_level?: string | null }>): Set<string> {
  const out = new Set<string>();
  for (const r of rows ?? []) for (const n of [r.trim_name, r.trim_level]) {
    if (typeof n === "string" && n.trim() && !/\s/.test(n.trim()) && n.trim().length <= 10) out.add(n.trim().toLowerCase());
  }
  return out;
}

export interface ClippedModel {
  model: string;
  /** The clipped model is a canonical_models name or alias of the make. */
  exact: boolean;
  /** Its first word(s) start a catalog name of the make. */
  known: boolean;
  clipped: boolean;
}

export function clipCardModel(model: string, cat: MakeCatalog | undefined, trims: Set<string>): ClippedModel {
  const raw = model.trim().split(/\s+/).filter(Boolean);
  if (!raw.length) return { model: model.trim(), exact: false, known: false, clipped: false };
  const kept: string[] = [raw[0].replace(/[.,;:!]+$/, "")];
  for (let i = 1; i < raw.length; i++) {
    const t = clean(raw[i]);
    if (!/^[a-z0-9][a-z0-9\-/.+]*$/.test(t) || MILEAGE.test(t)) break;
    const prefix = [...kept.map(clean), t].join(" ");
    // A make with no catalog rows keeps the title's words; only junk and mileage stop it.
    const isCatalog = !cat || cat.names.has(prefix) || cat.words.has(t);
    if (isCatalog || trims.has(t) || CODE.test(t)) kept.push(raw[i].replace(/[.,;:!]+$/, ""));
    else break;
  }
  const out = kept.join(" ");
  const lower = kept.map(clean);
  let known = false;
  for (let n = lower.length; n >= 1 && !known; n--) known = !!cat?.names.has(lower.slice(0, n).join(" "));
  return { model: out, exact: !!cat?.names.has(lower.join(" ")), known, clipped: kept.length < raw.length };
}
