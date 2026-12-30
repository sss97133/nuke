export type VehicleIdentitySource = {
  year?: number | string | null;
  make?: string | null;
  model?: string | null;
  normalized_model?: string | null;
  series?: string | null;
  trim?: string | null;
  transmission?: string | null;
  transmission_model?: string | null;
  mileage?: number | null;
  /** The record says the car is built as a tribute (vehicles.is_replica): its trim is a style, not a factory trim. */
  is_replica?: boolean | null;
};

export type VehicleIdentityOptions = {
  /**
   * Max differentiators to show inline after Y/M/M.
   * Keep this low to prevent "title creep" as data becomes richer.
   */
  maxDifferentiators?: number;
  /**
   * Transmission is not universally useful. Default is contextual:
   * - include when it’s high-signal for the niche (e.g., Porsche) AND it’s a strong signal (manual/PDK).
   */
  transmissionStrategy?: 'never' | 'contextual' | 'manual_only' | 'always';
};

export type VehicleIdentityTokenKind = 'year' | 'make' | 'model' | 'series' | 'trim' | 'transmission';

export type VehicleIdentityToken = {
  kind: VehicleIdentityTokenKind;
  value: string;
};

const escapeRegExp = (input: string) => input.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/**
 * A tribute's trim, the way an auction title says it: "Trans Am-Style". An all-capitals trim is title-cased word by
 * word (a word with a digit or a sign, such as WS6 or RS/SS, keeps its spelling; a single short word such as SS too).
 */
export function tributeTrimLabel(trim: string): string {
  const t = trim.trim();
  if (!t) return t;
  const words = t.split(/\s+/);
  const allCaps = t === t.toUpperCase();
  const cased = !allCaps || (words.length === 1 && t.length <= 2)
    ? words
    : words.map(w => (/[^A-Z]/.test(w) ? w : w.charAt(0) + w.slice(1).toLowerCase()));
  return `${cased.join(' ')}-Style`;
}

/**
 * DISPLAY-ONLY cleanup: strips common listing boilerplate from a field when the DB is contaminated.
 * This does NOT assert truth—it's a rendering hygiene layer until data is backfilled.
 */
export function sanitizeIdentityToken(raw: unknown, ctx?: { year?: number | null; make?: string | null }): string {
  let s = String(raw ?? '').trim();
  if (!s) return '';

  // Drop trailing site name / SEO tails.
  s = s.split('|')[0].trim();

  // Remove common BaT boilerplate and auction-result tails.
  s = s.replace(/\bfor sale on BaT Auctions?\b/gi, '').trim();
  s = s.replace(/\bon\s+BaT\s+Auctions\b/gi, '').trim();
  s = s.replace(/\bBaT\s+Auctions\b/gi, '').trim();
  s = s.replace(/\bBring\s+a\s+Trailer\b/gi, '').trim();
  s = s.replace(/\bAuction\s+Result\b/gi, '').trim();
  s = s.replace(/\bsold for \$[\d,]+ on [A-Z][a-z]+ \d{1,2}, \d{4}\b/gi, '').trim();
  s = s.replace(/\bending\b[\s\S]*$/i, '').trim();

  // Remove lot number parenthetical.
  s = s.replace(/\(\s*Lot\s*#.*?\)\s*/gi, ' ').trim();
  
  // Remove "| Bring a Trailer" pattern
  s = s.replace(/\s*\|\s*Bring a Trailer\s*/gi, ' ').trim();

  // Remove leading mileage words like "42k-mile".
  s = s.replace(/^\s*\d{1,3}(?:,\d{3})?\s*[kK]\s*[-\s]*mile\s+/i, '').trim();
  s = s.replace(/^\s*\d{1,3}(?:,\d{3})+\s*[-\s]*mile\s+/i, '').trim();

  // Remove leading year/make if present (avoid "2001 Porsche Porsche ...").
  const year = ctx?.year ?? null;
  const make = (ctx?.make ?? '').trim();
  if (typeof year === 'number') {
    const yr = escapeRegExp(String(year));
    s = s.replace(new RegExp(`^\\s*${yr}\\s+`, 'i'), '').trim();
  } else {
    s = s.replace(/^\s*(19|20)\d{2}\s+/, '').trim();
  }
  if (make) {
    s = s.replace(new RegExp(`^\\s*${escapeRegExp(make)}\\s+`, 'i'), '').trim();
  }

  // Remove common listing contamination patterns:
  // "Model - COLOR - $Price (Location)" -> "Model"
  // "Model - $Price" -> "Model"
  if (s.includes(' - $') || (s.includes(' - ') && s.match(/\$[\d,]+/))) {
    // Split on " - $" or " - " followed by price pattern
    const parts = s.split(/\s*-\s*(?=\$|\([A-Z])/);
    if (parts.length > 0) {
      s = parts[0].trim();
    }
  }
  
  // Remove color patterns that might still be present
  s = s.replace(/\s*-\s*(BLACK|WHITE|RED|BLUE|GREEN|SILVER|GRAY|GREY|YELLOW|ORANGE|PURPLE|BROWN|BEIGE|TAN)\s*$/i, '').trim();
  
  // Remove location patterns like "(Torrance)", "(Los Angeles)"
  s = s.replace(/\s*\([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?\)\s*$/g, '').trim();
  
  // Collapse whitespace + trim dangling separators.
  s = s.replace(/\s+/g, ' ').trim();
  s = s.replace(/[-–—]\s*$/g, '').trim();

  // Guardrails: if it's still a paragraph or contains listing keywords, treat as unusable.
  if (s.length > 80) return '';
  // If it still contains listing contamination keywords, return empty
  if (s.toLowerCase().includes('for sale') && s.toLowerCase().includes('sold for')) return '';
  if (s.toLowerCase().includes('for sale') && s.match(/\$\d+/)) return ''; // "for sale" + price = contaminated
  if (s.toLowerCase().includes('auction') && (s.includes('$') || s.match(/Lot\s*#/i))) return '';
  // Remove "Euro" prefix that's often part of BaT contamination
  s = s.replace(/^\s*Euro\s+/i, '').trim();
  return s;
}

/**
 * The model a car is called by: its own recorded name. The family it is filed under (`normalized_model`) groups cars
 * and can be another car's name: a 1967 Mustang GT500 is filed under Cobra, a 1959 pickup under Corvette. The family
 * speaks only when nothing (or a bare noun) is recorded, or when it says the recorded name in full ("Blazer" is filed
 * as "K5 Blazer"); where the recorded name starts with it, its spelling is used ("corvette" reads "Corvette").
 * The iPhone app's rule is the same: VehicleIdentity.modelName.
 */
export function vehicleModelName(
  recorded: unknown,
  family: unknown,
  ctx?: { year?: number | null; make?: string | null },
): string {
  const own = sanitizeIdentityToken(recorded, ctx);
  const group = sanitizeIdentityToken(family, ctx);
  if (!group) return own;
  if (!own || ['truck', 'car', 'vehicle'].includes(own.toLowerCase())) return group;
  const ownKey = own.toLowerCase();
  const groupKey = group.toLowerCase();
  if (ownKey === groupKey) return group;
  if (ownKey.startsWith(`${groupKey} `)) return group + own.slice(group.length);
  return ` ${groupKey} `.includes(` ${ownKey} `) ? group : own;
}

function isManualTransmission(transmissionRaw: string): boolean {
  const t = String(transmissionRaw || '').trim().toLowerCase();
  if (!t) return false;
  return /\b(manual|m\/t|mt|stick|three[-\s]?pedal|3[-\s]?pedal)\b/i.test(t);
}

export function getTransmissionDisplay(v: VehicleIdentitySource): string {
  const raw = String(v.transmission_model || v.transmission || '').trim();
  if (!raw) return '';

  const lower = raw.toLowerCase();
  const speed = (() => {
    const m = raw.match(/\b(\d{1,2})\s*[-\s]*speed\b/i);
    const n = m?.[1] ? Number(m[1]) : NaN;
    return Number.isFinite(n) ? String(n) : '';
  })();

  if (isManualTransmission(raw)) {
    return speed ? `${speed}-speed manual` : 'Manual';
  }

  // Collector-relevant non-manual signals (DB field only; no title inference)
  if (lower.includes('pdk')) return 'PDK';
  return '';
}

function shouldIncludeTransmissionByNiche(v: VehicleIdentitySource): boolean {
  const make = String(v.make || '').trim().toLowerCase();
  const model = vehicleModelName(v.model, v.normalized_model).toLowerCase();

  // Start tight: only include transmission as a differentiator for niches where it’s consistently high-signal.
  if (make === 'porsche') return true;
  if (make === 'bmw' && /\bm\b|\b(m2|m3|m4|m5|m6)\b/.test(model)) return true;
  return false;
}

export function getVehicleIdentityParts(
  v: VehicleIdentitySource,
  opts: VehicleIdentityOptions = {}
): {
  primary: string[];        // year/make/model (always first)
  differentiators: string[]; // series/trim/transmission signals
} {
  const tokens = getVehicleIdentityTokens(v, opts);
  return {
    primary: tokens.primary.map(t => t.value),
    differentiators: tokens.differentiators.map(t => t.value),
  };
}

export function getVehicleIdentityTokens(
  v: VehicleIdentitySource,
  opts: VehicleIdentityOptions = {}
): {
  primary: VehicleIdentityToken[];
  differentiators: VehicleIdentityToken[];
  meta: Required<Pick<VehicleIdentityOptions, 'maxDifferentiators' | 'transmissionStrategy'>>;
} {
  const {
    maxDifferentiators = 3,
    transmissionStrategy = 'contextual',
  } = opts;

  const yearNum =
    typeof v.year === 'number'
      ? v.year
      : (typeof v.year === 'string' ? Number.parseInt(v.year, 10) : null);
  const year = Number.isFinite(yearNum as number) ? String(yearNum) : '';
  const make = String(v.make || '').trim();
  const ctx = { year: yearNum && Number.isFinite(yearNum) ? yearNum : null, make: make || null };

  const model = vehicleModelName(v.model, v.normalized_model, ctx);
  const series = sanitizeIdentityToken(v.series, ctx);
  const trimRecorded = sanitizeIdentityToken(v.trim, ctx);
  const trim = trimRecorded && v.is_replica ? tributeTrimLabel(trimRecorded) : trimRecorded;
  const transmissionDisplay = getTransmissionDisplay(v);
  const rawTransmission = String(v.transmission_model || v.transmission || '').trim();
  const isManual = rawTransmission ? isManualTransmission(rawTransmission) : false;

  const includeTransmission = (() => {
    if (!transmissionDisplay) return false;
    if (transmissionStrategy === 'never') return false;
    if (transmissionStrategy === 'always') return true;
    if (transmissionStrategy === 'manual_only') return isManual;
    // contextual (default)
    // Only include if this niche cares AND the signal is strong (manual/PDK).
    return shouldIncludeTransmissionByNiche(v) && (isManual || transmissionDisplay === 'PDK');
  })();

  const primary: VehicleIdentityToken[] = [
    year ? { kind: 'year', value: year } : null,
    make ? { kind: 'make', value: make } : null,
    model ? { kind: 'model', value: model } : null,
  ].filter(Boolean) as VehicleIdentityToken[];

  // Skip series/trim if already contained in model (avoids "K2500 Sierra Classic Sierra Classic")
  const seriesIsRedundant = series && model && model.toLowerCase().includes(series.toLowerCase());
  const trimIsRedundant = trim && model && model.toLowerCase().includes(trim.toLowerCase());

  const differentiatorsAll: VehicleIdentityToken[] = [
    series && !seriesIsRedundant ? { kind: 'series', value: series } : null,
    trim && !trimIsRedundant ? { kind: 'trim', value: trim } : null,
    includeTransmission && transmissionDisplay ? { kind: 'transmission', value: transmissionDisplay } : null,
  ].filter(Boolean) as VehicleIdentityToken[];

  return {
    primary,
    differentiators: differentiatorsAll.slice(0, Math.max(0, maxDifferentiators)),
    meta: { maxDifferentiators, transmissionStrategy },
  };
}


