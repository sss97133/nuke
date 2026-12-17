// Public contract of the projects sort on classified_ask_finds. The RPC
// owns the call and order. The cache accepts no free-form ad text or scores.
const signals = [
  'running', 'body', 'rebuilt_gearbox', 'clean_title', 'frame', 'impact', 'inspection_rust',
  'missing_pair', 'engine', 'rear', 'gearbox', 'reverse_only', 'brakes', 'fuel', 'by_hand',
  'radiator', 'no_run', 'rust', 'title_issue', 'missing_drivetrain',
] as const;
const calls = ['donor', 'project', 'open'] as const;
const terms = ['parts_only', 'parts', 'options', 'project', 'mechanic'] as const;
const methods = ['fb_direct_input', 'html_parse', 'ebay_browse_api_v1'] as const;

export type Signal = typeof signals[number];
export const projectMethod = 'classified_projects_v1';
export const leadMethod = 'classified_projects_v2';
export const offerMethod = 'classified_discovery_v1';
type Method = typeof projectMethod | typeof leadMethod;
export type ProjectCall = typeof calls[number];
export type SellerTerm = typeof terms[number];
export type Assessment = {
  call: ProjectCall;
  seller: SellerTerm | null;
  facts: Signal[];
  whole: boolean;
  priority: number;
  by_price: boolean;
  by_share: boolean;
  by_board?: boolean;
  unsafe_frame?: true;
  dead_battery?: true;
  method: typeof methods[number];
  matched_by: 'pointer' | 'item';
  recorded_at: string;
  ingested_at: string;
};

const countFields = ['priced', 'sampled', 'regions', 'with_photo', 'with_account', 'with_signal', 'assessed', 'matching'] as const;
const sources = ['facebook_marketplace', 'craigslist', 'ebay_motors'] as const;
export type ProjectCoverage = Record<typeof countFields[number], number> & {
  added?: number;
  added_matching?: number;
  by_source: Record<typeof sources[number], number>;
  by_call: Record<ProjectCall, number>;
};

function oneOf<T extends string>(choices: readonly T[], value: unknown): value is T {
  return typeof value === 'string' && choices.some(s => s === value);
}
function validSellerLabel(value: unknown): value is SellerTerm | null {
  return value === null || oneOf(terms, value);
}
function instant(value: unknown): value is string {
  return typeof value === 'string' && Number.isFinite(Date.parse(value));
}

export function readAssessment(input: unknown, version: Method = projectMethod): Assessment | null {
  if (!input || typeof input !== 'object') return null;
  const { call, seller, facts, priority, whole, by_price, by_share, by_board, unsafe_frame, dead_battery,
    method, matched_by, recorded_at, ingested_at } =
    input as Record<string, unknown>;
  if (!oneOf(calls, call) || !validSellerLabel(seller) || !oneOf(methods, method) ||
      (matched_by !== 'pointer' && (matched_by !== 'item' || method !== 'fb_direct_input')) ||
      !Array.isArray(facts) || facts.length > signals.length || !facts.every(f => oneOf(signals, f)) ||
      typeof priority !== 'number' || !Number.isInteger(priority) || priority < 0 || priority > 3 ||
      typeof whole !== 'boolean' || typeof by_price !== 'boolean' || typeof by_share !== 'boolean' ||
      !instant(recorded_at) || !instant(ingested_at)) return null;
  if (version === projectMethod) {
    if ((!by_price && !by_share) || by_board !== undefined || facts.includes('missing_drivetrain')) return null;
  } else if (by_board !== !(by_price || by_share)) return null;
  return { call, seller, facts, priority, whole, by_price, by_share, method, matched_by, recorded_at, ingested_at,
    ...(version === leadMethod && unsafe_frame === true && call === 'donor' && facts.includes('frame') &&
      { unsafe_frame: true as const }),
    ...(version === leadMethod && dead_battery === true && { dead_battery: true as const }),
    ...(typeof by_board === 'boolean' && { by_board }) };
}

function counts<T extends string>(fields: readonly T[], input: unknown, optional = false): Record<T, number> {
  const values = input as Record<string, unknown> | null;
  return Object.fromEntries(fields.map(key => {
    const n = values?.[key] ?? (optional ? 0 : null);
    if (typeof n !== 'number' || !Number.isSafeInteger(n) || n < 0) throw Error('Invalid project count');
    return [key, n];
  })) as Record<T, number>;
}

export function projectCoverage(input: unknown, version: Method = projectMethod): ProjectCoverage {
  const c = input as Record<string, unknown>;
  const coverage = counts(countFields, c);
  const by_source = counts(sources, c.by_source, true);
  const by_call = counts(calls, c.by_call, true);
  const { priced, sampled, regions, with_photo, with_account, with_signal, assessed, matching } = coverage;
  const extra = version === leadMethod ? counts(['added', 'added_matching'] as const, c) : undefined;
  const added = extra?.added ?? 0;
  const addedMatching = extra?.added_matching ?? 0;
  if (added > 160 || addedMatching > added || addedMatching > matching || matching - addedMatching > sampled - added ||
      regions > 51 || regions > sampled - added || sampled - added > regions * 16 || sampled > priced ||
      with_photo > sampled || with_account > with_photo || with_signal > with_account ||
      assessed > with_signal || matching > assessed ||
      Object.values(by_source).reduce((a,b) => a+b, 0) !== matching ||
      Object.values(by_call).reduce((a,b) => a+b, 0) !== matching) throw Error('Invalid project coverage');
  return { ...coverage, ...extra, by_source, by_call };
}
