/**
 * Mecum's index prints one comma-separated "highlights" line per lot ("427/390 HP, 4-Speed, 18,060 Miles").
 * It is a list of selling points, not an engine. This reads only phrases whose whole wording is a known form;
 * any other phrase stays unread in the lot's description. Pure: no request, no write.
 *
 * Measured on the 108,351 live Mecum cars that carry the line (2026-12-22).
 */

export interface LotHighlights {
  /** The engine as stated, with its unit: "350 CI V-8", "5.0L", "427 CI". */
  engine: string | null;
  /** The displacement alone, in the column's style: "350ci", "5.0L", "883cc". */
  displacement: string | null;
  horsepower: number | null;
  /** As stated: "4-Speed", "Automatic". A bare speed count is not called manual. */
  transmission: string | null;
  /** An odometer reading in miles. Never miles since a rebuild, a bound, or kilometres. */
  mileage: number | null;
}

const LAYOUT = String.raw`(?:V-?(?:4|6|8|10|12|16)|(?:Inline|Straight|Flat)[- ](?:3|4|5|6|8|12)|W-?(?:8|12|16)|V-Twin|Parallel[- ]Twin|Twin|Single|Triple)`;
const PREFIX = String.raw`(?:(?:Supercharged|Turbocharged|Twin[- ]Turbo(?:charged)?|Turbo|Tri-Power|Dual[- ]Quad|Fuel[- ]Injected|Cross[- ]Ram|[A-Z]-Code|Small Block|Big Block|Vortec|Coyote|Cummins|Hemi|Flathead) )`;
const SUFFIX = String.raw`(?: (?:Supercharged|Turbocharged|Turbo Diesel|Turbo|Diesel|Hemi|Flathead|Vortec|Power Stroke|Cobra Jet|Super Cobra Jet))`;
const num = String.raw`(\d{1,2}\.\d{1,2}|\d{2,4}|\d,\d{3})`;

const WITH_UNIT = new RegExp(`^${PREFIX}?${num} ?(CI|L|cc)${SUFFIX}?(?: ${LAYOUT})?${SUFFIX}?$`, "i");
const WITH_HP = new RegExp(`^${PREFIX}?${num} ?(CI|L|cc)?/(\\d{1,4}) HP(?:${SUFFIX}?(?: ${LAYOUT})?${SUFFIX}?)$`, "i");
const CODE_HP = /^(?:L\d{2}|LS\d?|LT\d?)(?: \d{3})?\/(\d{2,4}) HP$/i;
const HP_ONLY = /^(\d{2,4}) HP$/i;
const LAYOUT_ONLY = new RegExp(`^${PREFIX}?${LAYOUT}$`, "i");
const GEARBOX = /^(?:(?:[2-9]|10)-Speed(?: (?:Manual|Automatic|Semi-Automatic))?|Single-Speed|(?:CVT |Powerglide |Allison |F1 |Push-Button |Overdrive )?Automatic|Semi-Automatic|Manual|Manual Transmission|Automatic Transmission)$/i;
const MILES_WORDS = String.raw`(?:(?:Actual|Original|Documented|Actual Documented|Documented Actual|Documented Original) )?Miles(?: Since New)?`;
const MILES = new RegExp(String.raw`^(?:(?:(?:Unrestored|One[- ]Owner|(?:[2-9]|10)-Speed|Automatic) (?:with|and) )|(?:The )?Odometer (?:Shows|Reads) |Shows )?(\d{1,3}(?:,\d{3})+|\d{1,6}) ${MILES_WORDS}$`, "i");

/** Splits the line on commas, keeping the comma inside a number ("18,060 Miles"). */
export function highlightPhrases(line: string | null | undefined): string[] {
  return String(line ?? "").split(/,(?!\d{3}\b)/).map((s) => s.replace(/\s+/g, " ").trim()).filter(Boolean);
}

/** The highlights line inside a description built by `indexLot`, or null. */
export function highlightsFromDescription(description: string | null | undefined): string | null {
  return String(description ?? "").match(/ Highlights: (.*?)\.(?= Offered at Mecum | Collection: |$)/s)?.[1] ?? null;
}

/** A displacement with its unit, or null when the number cannot be that unit's. */
function displacement(n: string, unit: string | undefined): { stated: string; column: string } | null {
  const v = Number(n.replace(",", ""));
  const decimal = n.includes(".");
  const u = unit ? unit.toLowerCase() : decimal ? "l" : "ci";
  if (u === "l" && v >= 0.3 && v <= 15) return { stated: `${n}L`, column: `${n}L` };
  if (u === "cc" && !decimal && v >= 49 && v <= 9999) return { stated: `${v}cc`, column: `${v}cc` };
  // A bare number before "/HP" is cubic inches only in the range where it cannot be a small car's cc or a bike's.
  if (u === "ci" && !decimal && (unit ? v >= 20 && v <= 1000 : v >= 100 && v <= 600)) return { stated: `${v} CI`, column: `${v}ci` };
  return null;
}

/** One value when every phrase that states it agrees; two different values are a conflict and give none. */
function only<T>(values: T[]): T | null {
  return new Set(values).size === 1 ? values[0] : null;
}

export function parseLotHighlights(line: string | null | undefined): LotHighlights {
  const engines: { stated: string; column: string }[] = [];
  const layouts: string[] = [], power: number[] = [], gear: string[] = [], miles: number[] = [];
  const hp = (s: string) => { const n = Number(s); if (n >= 1 && n <= 2500) power.push(n); };
  const layoutOf = (s: string) => s.match(new RegExp(`(?:^| )(${LAYOUT})(?: |$)`, "i"))?.[1];
  for (const p of highlightPhrases(line)) {
    let m: RegExpMatchArray | null;
    if ((m = p.match(WITH_HP))) {
      const d = displacement(m[1], m[2]);
      // A number that cannot be a displacement makes the whole phrase unsure, its power included.
      if (d) { engines.push(d); hp(m[3]); const l = layoutOf(p); if (l) layouts.push(l); }
    } else if ((m = p.match(WITH_UNIT))) {
      const d = displacement(m[1], m[2]);
      if (d) { engines.push(d); const l = layoutOf(p); if (l) layouts.push(l); }
    } else if ((m = p.match(CODE_HP)) || (m = p.match(HP_ONLY))) hp(m[1]);
    else if (LAYOUT_ONLY.test(p)) layouts.push(layoutOf(p)!);
    else if (GEARBOX.test(p)) gear.push(p.replace(/ Transmission$/i, ""));
    else if ((m = p.match(MILES))) {
      const n = Number(m[1].replace(/,/g, ""));
      if (n >= 1 && n < 1_000_000) miles.push(n);
      const g = p.match(/^((?:[2-9]|10)-Speed|Automatic) with /i)?.[1];
      if (g) gear.push(g);
    }
  }
  const column = only(engines.map((e) => e.column));
  const layout = only(layouts);
  const stated = column ? engines[0].stated : null;
  return {
    engine: engines.length && !column ? null : [stated, layout].filter(Boolean).join(" ") || null,
    displacement: column,
    horsepower: only(power),
    transmission: only(gear),
    mileage: only(miles),
  };
}

/** The highlights read together with the two fields Mecum states on their own: engine configuration and transmission. */
export function lotSpecs(line: unknown, configuration: string | null, transmission: string | null): LotHighlights {
  const h = parseLotHighlights(typeof line === "string" ? line : null);
  const hasLayout = h.engine !== null && new RegExp(`(?:^| )${LAYOUT}$`, "i").test(h.engine);
  return {
    ...h,
    engine: h.engine === null ? configuration : hasLayout || !configuration ? h.engine : `${h.engine} ${configuration}`,
    transmission: transmission ?? h.transmission,
  };
}
