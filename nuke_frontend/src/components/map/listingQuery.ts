import { SUPABASE_ANON_KEY, SUPABASE_URL } from '../../lib/env';

// USPS and Census FIPS are two identifiers for the same areas. The boundary tiles use both.
const stateRows = `01 AL Alabama
02 AK Alaska
04 AZ Arizona
05 AR Arkansas
06 CA California
08 CO Colorado
09 CT Connecticut
10 DE Delaware
11 DC District of Columbia
12 FL Florida
13 GA Georgia
15 HI Hawaii
16 ID Idaho
17 IL Illinois
18 IN Indiana
19 IA Iowa
20 KS Kansas
21 KY Kentucky
22 LA Louisiana
23 ME Maine
24 MD Maryland
25 MA Massachusetts
26 MI Michigan
27 MN Minnesota
28 MS Mississippi
29 MO Missouri
30 MT Montana
31 NE Nebraska
32 NV Nevada
33 NH New Hampshire
34 NJ New Jersey
35 NM New Mexico
36 NY New York
37 NC North Carolina
38 ND North Dakota
39 OH Ohio
40 OK Oklahoma
41 OR Oregon
42 PA Pennsylvania
44 RI Rhode Island
45 SC South Carolina
46 SD South Dakota
47 TN Tennessee
48 TX Texas
49 UT Utah
50 VT Vermont
51 VA Virginia
53 WA Washington
54 WV West Virginia
55 WI Wisconsin
56 WY Wyoming
60 AS American Samoa
66 GU Guam
69 MP Northern Mariana Islands
72 PR Puerto Rico
78 VI US Virgin Islands`;
export const states = stateRows.split('\n').map((row) => {
  const [fips, code, ...words] = row.split(' ');
  return { fips, code, name: words.join(' ') };
});

export type CohortQuery = {
  p_state?: string;
  p_county?: string;
  p_zip?: string;
  p_city?: string;
  p_coarse_only?: boolean;
  p_make?: string;
  p_body?: 'truck';
  p_year_min?: number;
  p_year_max?: number;
  p_posted_from?: string;
  p_posted_before?: string;
  // Local browsing dates never enter the public listing reader. Only its explicit bounded membership does.
  p_viewed?: boolean;
  p_viewed_from?: string;
  p_viewed_before?: string;
};
export type ListingArea = { key: string; label: string; count: number };
export type ListingVehicle = {
  id: string;
  year: number | null;
  make: string | null;
  model: string | null;
  city: string | null;
  state: string | null;
  county_fips: string | null;
  zip: string | null;
  place_precision: string;
  place_basis: string | null;
  source: string;
  listing_url: string | null;
  primary_image_url: string | null;
  asking_price: number | null;
  posted_at: string | null;
  observed_at: string | null;
};
export type ListingCohort = {
  total: number;
  coarse_count: number;
  area_level: 'state' | 'county' | 'zip' | null;
  areas: ListingArea[];
  vehicles: ListingVehicle[];
  next_offset: number | null;
  coverage_ready: boolean;
  as_of: string | null;
};

export function postedWindow(week: 'last' | 'rolling', now = new Date()) {
  const date = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  date.setUTCDate(date.getUTCDate() + (week === 'rolling' ? 1 : -(date.getUTCDay() + 6) % 7));
  return {
    p_posted_from: new Date(date.getTime() - 7 * 86400000).toISOString(),
    p_posted_before: date.toISOString(),
  };
}
export function withoutPlace(q: CohortQuery): CohortQuery {
  const vehicle = { ...q };
  for (const key of ['p_state', 'p_county', 'p_city', 'p_zip', 'p_coarse_only'] as const) delete vehicle[key];
  return vehicle;
}

export function parseListingSearch(input: string, previous: CohortQuery = {}, now = new Date()): CohortQuery {
  const text = input.trim();
  if (!text) return {};
  let s = text.replace(/[–—−]/g, '-').replace(/[,?.!]/g, ' ').replace(/\s+/g, ' ').trim();
  const q: CohortQuery = /\ball (?:the )?(?:trucks?|pickups?|vehicles?|listings?)\b/i.test(s)
    ? {}
    : { ...previous };
  function take(re: RegExp): RegExpMatchArray | null {
    const hit = s.match(re);
    if (hit) s = s.replace(hit[0], ' ').trim();
    return hit;
  }
  const national = take(/\b(?:united states(?: of america)?|u\s*s\s*a|usa|us|nationwide)\b/i);
  // "in" and "or" are also state codes. Ambiguous abbreviations require capitals or an explicit place phrase.
  const place =
    [...states].sort((a, b) => b.name.length - a.name.length).find((st) =>
      new RegExp('\\b' + st.name + '\\b', 'i').test(s)
    ) ??
      states.find((st) =>
        new RegExp('\\b' + st.code + '\\b').test(s) ||
        new RegExp('\\b(?:in|from)\\s+' + st.code + '\\b', 'i').test(s)
      );
  if (national || place) {
    Object.assign(q, {
      p_state: place?.code,
      p_county: undefined,
      p_zip: undefined,
      p_city: undefined,
      p_coarse_only: undefined,
    });
    if (place) {
      if (!take(new RegExp('\\b' + place.name + '\\b', 'i'))) take(new RegExp('\\b' + place.code + '\\b', 'i'));
    }
  }
  const last = /\blast week\b/i;
  const seven = /\b(?:in (?:the )?)?(?:last|past) (?:7|seven) days\b/i;
  if (take(/\b(?:posted|listed) last week\b/i)) Object.assign(q, postedWindow('last', now));
  if (take(/\b(?:posted|listed) (?:in (?:the )?)?(?:last|past) (?:7|seven) days\b/i)) {
    Object.assign(q, postedWindow('rolling', now));
  }
  const viewed = take(/\b(?:i (?:know i )?)?(?:saw|viewed|opened|my history)\b/i);
  const period = take(last) ? 'last' : take(seven) ? 'rolling' : null;
  if (viewed) {
    q.p_viewed = true;
    const dates = period ? postedWindow(period, now) : undefined;
    q.p_viewed_from = dates?.p_posted_from;
    q.p_viewed_before = dates?.p_posted_before;
  } else if (period) Object.assign(q, postedWindow(period, now));
  if (take(/\b(?:all time|any time|any date)\b/i)) {
    delete q.p_posted_from;
    delete q.p_posted_before;
  }
  const years = take(/\b((?:18|19|20)\d{2})(?:\s*(?:[-/]|to|through)\s*(\d{1,4}))?\b/i);
  if (years) {
    const high = years[2] ? years[1].slice(0, 4 - years[2].length) + years[2] : years[1];
    if (Number(high) < Number(years[1])) throw new Error('Enter the earlier model year first.');
    q.p_year_min = Number(years[1]);
    q.p_year_max = Number(high);
  }
  const zip = take(/\b(\d{5})\b/);
  if (zip) {
    if (!place) delete q.p_state;
    delete q.p_county;
    q.p_zip = zip[1];
    delete q.p_city;
    delete q.p_coarse_only;
  }
  if (take(/\b(?:trucks?|pick[ -]?ups?)\b/i)) q.p_body = 'truck';
  if (take(/\ball vehicles\b/i)) delete q.p_body;
  const aliases: [RegExp, string][] = [
    [/\b(?:(?:chevrolet|chevy) (?:and |or )?gmc|gmc (?:and |or )?(?:chevrolet|chevy)|general motors|gm)\b/i, 'GM'],
    [/\b(?:chevy|chevrolet)\b/i, 'Chevrolet'],
    [/\bgmc\b/i, 'GMC'],
  ];
  for (const [re, make] of aliases) {
    if (take(re)) {
      q.p_make = make;
      break;
    }
  }
  const rest = s.replace(
    /\b(?:show|me|find|search|for|all|the|vehicles?|listings?|that|were|posted|listed|in|from|of|a|an|and|this|it|was|on|browser)\b/gi,
    ' ',
  ).trim().replace(/\s+/g, ' ');
  if (rest) {
    // An explicit make expression also accepts makes that have no artwork in the identity catalogue.
    const make = rest.match(/^make\s+([\p{L}\d -]{1,65})$/iu);
    const knownMake = [
      'Ford',
      'Dodge',
      'Ram',
      'Toyota',
      'Nissan',
      'Jeep',
      'International',
      'Studebaker',
      'Porsche',
      'BMW',
      'Volkswagen',
      'Mercedes-Benz',
      'Honda',
      'Mazda',
      'Land Rover',
      'Volvo',
      'Subaru',
      'Cadillac',
      'Buick',
      'Oldsmobile',
      'Pontiac',
      'Lincoln',
      'Mercury',
      'Isuzu',
      'Mitsubishi',
    ].find((m) => m.toLowerCase() === rest.toLowerCase());
    if (make || knownMake) q.p_make = make?.[1] ?? knownMake;
    else {throw new Error(
        'Unrecognized search text “' + rest + '”. Search by make, model years, truck, state, ZIP or posting date.',
      );}
  }
  return q;
}

export function listingParams(q: CohortQuery, offset = 0): URLSearchParams {
  const p = new URLSearchParams({ view: 'listings' });
  for (const [field, value] of Object.entries(q)) {
    if (value !== undefined && value !== false) p.set(field.slice(2), String(value));
  }
  if (offset > 0) p.set('offset', String(offset));
  return p;
}
export function listingQueryFromParams(p: URLSearchParams): CohortQuery {
  const text = p.get('q');
  const q: CohortQuery = text ? parseListingSearch(text) : {};
  for (
    const key of [
      'state',
      'county',
      'zip',
      'city',
      'make',
      'posted_from',
      'posted_before',
      'viewed_from',
      'viewed_before',
    ] as const
  ) {
    const value = p.get(key);
    if (!value) continue;
    if (/(?:from|before)$/.test(key) && !Number.isFinite(Date.parse(value))) {
      throw new Error('Enter a valid map date.');
    }
    q[`p_${key}`] = value;
  }
  if (q.p_state) {
    const state = states.find((s) =>
      s.code === q.p_state!.toUpperCase() || s.name.toLowerCase() === q.p_state!.toLowerCase()
    );
    if (!state) throw new Error('Enter a U.S. state name or abbreviation.');
    q.p_state = state.code;
  }
  if (p.get('body') === 'truck') q.p_body = 'truck';
  if (p.get('viewed') === 'true') q.p_viewed = true;
  if (p.get('coarse_only') === 'true') q.p_coarse_only = true;
  for (const key of ['year_min', 'year_max'] as const) {
    if (/^\d{4}$/.test(p.get(key) ?? '')) q[`p_${key}`] = Number(p.get(key));
  }
  return q;
}

/** The IDs belong to this browser only. Never put them in route state or a shared response cache. */
export function viewedMembers(q: CohortQuery, history: { vehicleId: string; timestamp: number }[]) {
  if (!q.p_viewed) return undefined;
  const from = q.p_viewed_from ? Date.parse(q.p_viewed_from) : -Infinity;
  const before = q.p_viewed_before ? Date.parse(q.p_viewed_before) : Infinity;
  const valid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
  return [
    ...new Set(
      (Array.isArray(history) ? history : []).slice(0, 500)
        .filter((v) =>
          v && valid.test(v.vehicleId) && Number.isFinite(v.timestamp) && v.timestamp >= from &&
          v.timestamp < before
        )
        .map((v) => v.vehicleId),
    ),
  ];
}

const cache = new Map<string, { expires: number; value: ListingCohort }>();
export const listingPageSize = 24;
export async function readListingCohort(
  q: CohortQuery,
  offset: number,
  signal: AbortSignal,
  vehicleIds?: string[],
  refresh = false,
  limit = listingPageSize,
): Promise<ListingCohort> {
  if (q.p_viewed && !vehicleIds?.length) {
    return {
      total: 0,
      coarse_count: 0,
      areas: [],
      vehicles: [],
      area_level: null,
      next_offset: null,
      coverage_ready: true,
      as_of: null,
    };
  }
  const { p_viewed, ...serverFilters } = q;
  delete serverFilters.p_viewed_from;
  delete serverFilters.p_viewed_before;
  const key = limit + ':' + listingParams(q, offset).toString();
  const previous = !p_viewed && !refresh && cache.get(key);
  if (previous && previous.expires > Date.now()) return previous.value;
  const response = await fetch(`${SUPABASE_URL}/rest/v1/rpc/map_listing_cohort`, {
    method: 'POST',
    headers: { apikey: SUPABASE_ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      ...serverFilters,
      ...(p_viewed ? { p_vehicle_ids: vehicleIds } : {}),
      p_limit: limit,
      p_offset: offset,
    }),
    signal,
    cache: p_viewed ? 'no-store' : 'default',
  });
  if (!response.ok) throw new Error('Could not load listing records (' + response.status + ').');
  const value: ListingCohort = await response.json();
  if (!Array.isArray(value?.areas) || !Array.isArray(value?.vehicles) || typeof value.total !== 'number') {
    throw new Error('The listing reader returned an incomplete result.');
  }
  if (p_viewed || value.coverage_ready === false) return value;
  if (cache.size >= 32) cache.delete(cache.keys().next().value!);
  cache.set(key, { expires: Date.now() + 60_000, value });
  return value;
}

// A national count can be tens of thousands, while a narrow ZIP cohort can contain one.
export const countBands = [
  { label: '1–4', max: 5 },
  { label: '5–19', max: 20 },
  { label: '20–99', max: 100 },
  { label: '100–999', max: 1000 },
  { label: '1k–9.9k', max: 10000 },
  { label: '10k+', max: Infinity },
];
export const countBand = (count: number) => countBands.findIndex((b) => count < b.max);
