/** Pure mapping from OpenStreetMap Overpass elements to create_organization_batch candidates. */

export const US_STATES = ["AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "DC", "FL", "GA", "HI", "ID", "IL", "IN", "IA", "KS", "KY",
  "LA", "ME", "MD", "MA", "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ", "NM", "NY", "NC", "ND", "OH", "OK", "OR", "PA", "RI",
  "SC", "SD", "TN", "TX", "UT", "VT", "VA", "WA", "WV", "WI", "WY"];

// Shared platforms are not a place's own website: a storefront there belongs to the platform's feed, not the place's.
const NOT_OWN_SITE = /(^|\.)(facebook|instagram|yelp|google|goo\.gl|business\.site|linktr\.ee|twitter|x|tiktok|youtube|carfax|cargurus|cars|autotrader|dealerrater|ebay|craigslist|wixsite|godaddysites)\.(com|ee|gl|site|org)$/i;

export function ownWebsite(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const first = raw.split(/[;\s]+/).find(Boolean);
  if (!first) return null;
  try {
    const u = new URL(/^https?:\/\//i.test(first) ? first : `https://${first}`);
    if (!/\./.test(u.hostname) || NOT_OWN_SITE.test(u.hostname)) return null;
    return `https://${u.hostname.toLowerCase().replace(/^www\./, "")}`;
  } catch { return null; }
}

export function osmPlaceCandidates(elements: any[], state: string, observedAt: string) {
  const byDomain = new Map<string, any>();
  for (const e of elements ?? []) {
    const t = e?.tags ?? {};
    const name = typeof t.name === "string" ? t.name.trim() : "";
    const website = ownWebsite(t.website ?? t["contact:website"] ?? t.url);
    if (!name || !website) continue;
    const lat = typeof e.lat === "number" ? e.lat : e.center?.lat, lon = typeof e.lon === "number" ? e.lon : e.center?.lon;
    const tags = Object.fromEntries(Object.entries(t).filter(([k]) =>
      ["shop", "craft", "amenity", "brand", "operator", "service:vehicle:car_repair", "second_hand", "car_repair", "opening_hours"].includes(k)));
    const key = { key: "osm", value: `${e.type}/${e.id}`, source: "openstreetmap", licence: "ODbL",
      method: "overpass@v1", observed_at: observedAt, tags, latitude: lat ?? null, longitude: lon ?? null };
    const prior = byDomain.get(website);
    // Chains share a domain: one organization per domain, every OSM place kept as its own key.
    if (prior) { prior.external_keys.push(key); continue; }
    byDomain.set(website, {
      business_name: name, website,
      city: t["addr:city"] ?? null, state: (t["addr:state"] ?? state)?.toString().slice(0, 20),
      zip_code: t["addr:postcode"] ?? null, country: "US",
      latitude: lat ?? null, longitude: lon ?? null,
      external_keys: [key],
    });
  }
  return [...byDomain.values()];
}
