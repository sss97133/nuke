/**
 * Region phrases in a search: "Ford Bronco in Texas", "trucks within 100 mi of 89101", "Porsche near Las Vegas, NV".
 * A region is read only after "in", "near", "around" or "within N mi of": "Chevrolet Colorado" and "Dodge Dakota" stay
 * model searches. The phrase must end the query. The rest of the query is what the vehicle must match.
 * The region goes to search_vehicles_region (vehicle_place_search); this module only parses.
 */
export interface RegionQuery {
  words: string;
  state?: string;
  zip?: string;
  city?: string;
  radiusMi?: number;
}

export const US_STATES: Record<string, string> = {
  alabama: "AL", alaska: "AK", arizona: "AZ", arkansas: "AR", california: "CA", colorado: "CO", connecticut: "CT",
  delaware: "DE", "district of columbia": "DC", florida: "FL", georgia: "GA", hawaii: "HI", idaho: "ID",
  illinois: "IL", indiana: "IN", iowa: "IA", kansas: "KS", kentucky: "KY", louisiana: "LA", maine: "ME",
  maryland: "MD", massachusetts: "MA", michigan: "MI", minnesota: "MN", mississippi: "MS", missouri: "MO",
  montana: "MT", nebraska: "NE", nevada: "NV", "new hampshire": "NH", "new jersey": "NJ", "new mexico": "NM",
  "new york": "NY", "north carolina": "NC", "north dakota": "ND", ohio: "OH", oklahoma: "OK", oregon: "OR",
  pennsylvania: "PA", "rhode island": "RI", "south carolina": "SC", "south dakota": "SD", tennessee: "TN",
  texas: "TX", utah: "UT", vermont: "VT", virginia: "VA", washington: "WA", "west virginia": "WV",
  wisconsin: "WI", wyoming: "WY", "puerto rico": "PR",
};
const USPS = new Set(Object.values(US_STATES));

/** A state name or USPS code (case-insensitive) → USPS, else null. */
export function stateCode(text: string): string | null {
  const t = text.trim().toLowerCase().replace(/\s+/g, " ");
  if (US_STATES[t]) return US_STATES[t];
  const u = t.toUpperCase();
  return u.length === 2 && USPS.has(u) ? u : null;
}

const RADIUS = String.raw`(?:within\s+)?(\d{1,3})\s*(?:mi|mile|miles)\s+(?:of|from|around)`;
const NEAR = String.raw`(?:in|near|around)`;

export function parseRegionQuery(query: string): RegionQuery | null {
  const q = query.trim().replace(/\s+/g, " ");
  if (q.length < 4) return null;

  // "... within 100 mi of 89101", "... 50 miles from 89101"
  let m = q.match(new RegExp(String.raw`^(?:(.*)\s+)?${RADIUS}\s+(\d{5})$`, "i"));
  if (m) return { words: words(m[1]), zip: m[3], radiusMi: clampRadius(Number(m[2])) };

  // "... within 100 mi of Las Vegas, NV" / "... 25 miles from Dallas"
  m = q.match(new RegExp(String.raw`^(?:(.*)\s+)?${RADIUS}\s+([A-Za-z][A-Za-z .'-]{1,40}?)(?:,\s*([A-Za-z][A-Za-z ]{1,20}))?$`, "i"));
  if (m) {
    const place = placeOf(m[3], m[4]);
    if (place) return { words: words(m[1]), radiusMi: clampRadius(Number(m[2])), ...place };
  }

  // "... near 89101", "... in 89101"
  m = q.match(new RegExp(String.raw`^(?:(.*)\s+)?${NEAR}\s+(\d{5})$`, "i"));
  if (m) return { words: words(m[1]), zip: m[2] };

  // "... in Las Vegas, NV" / "... near Austin, Texas"
  m = q.match(new RegExp(String.raw`^(?:(.*)\s+)?${NEAR}\s+([A-Za-z][A-Za-z .'-]{1,40}?),\s*([A-Za-z][A-Za-z ]{1,20})$`, "i"));
  if (m) {
    const place = placeOf(m[2], m[3]);
    if (place) return { words: words(m[1]), ...place };
  }

  // "... in Texas", "... in CA", "... in New Mexico"
  m = q.match(new RegExp(String.raw`^(?:(.*)\s+)?${NEAR}\s+([A-Za-z][A-Za-z ]{1,20})$`, "i"));
  if (m) {
    const st = stateCode(m[2]);
    if (st) return { words: words(m[1]), state: st };
    // "... in Las Vegas NV": a city then its state, without the comma.
    const parts = m[2].trim().split(" ");
    for (const n of [2, 1]) {
      if (parts.length <= n) continue;
      const tst = stateCode(parts.slice(-n).join(" "));
      if (tst) return { words: words(m[1]), city: parts.slice(0, -n).join(" "), state: tst };
    }
    // "... near Las Vegas" / "... in Austin": a city without a state. The reader refuses an unknown city, and the
    // caller then runs the ordinary search, so "Ford Bronco in red" still finds Broncos.
    return { words: words(m[1]), city: m[2].trim() };
  }
  return null;
}

/** The vehicle words before the region phrase, without a dangling "within". */
function words(prefix: string | undefined): string {
  return (prefix ?? "").replace(/\s*\bwithin$/i, "").trim();
}

function placeOf(city: string, state: string | undefined): { city: string; state?: string } | null {
  const c = city.trim();
  if (!c) return null;
  if (state === undefined) return { city: c };
  const st = stateCode(state);
  return st ? { city: c, state: st } : null;
}

function clampRadius(n: number): number {
  return Math.min(Math.max(Math.round(n), 1), 500);
}
