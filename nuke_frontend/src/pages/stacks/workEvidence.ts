// An expression contains alternatives. Every term in one alternative must
// have support at the chosen grain. PostgreSQL owns all membership decisions.

export const grains = {
  day: 'Days',
  vehicle_day: 'Vehicle days',
  vehicle: 'Vehicles',
  image: 'Photos',
} as const;
export type Grain = keyof typeof grains;
export interface Step {
  grain: Grain;
  routes: string[][];
}
export interface Question extends Step {
  zone: string;
  include_endpoints: boolean;
  from: string;
  to: string;
  vehicle_id?: string;
  within?: (Step & { carry?: 'one_missing' | 'supported' })[];
}
export interface Condition {
  k: string;
  subjects: number;
  among_matches: number;
  opens: number;
  relies_on: number;
}
export interface EvidenceGroup {
  subject: string;
  n: number;
  vehicle_id: string | null;
  first_at: string;
  last_at: string;
  latest: string;
  revision: string;
  opens_with?: string[];
}
export interface WorkSource {
  witness_id: string;
  ordinal: number;
  reading_id: string | null;
  dimensions: Record<Grain, string | null>;
  image_id: string;
  vehicle_id: string | null;
  taken_at: string;
  analyzed_at: string | null;
  recorded_at: string | null;
  pass: string | null;
  analysis_tier: number | null;
  keys: string[];
  sessions: { id: string; date: string; type: string | null; kind: string }[];
}
export interface WorkAnswer extends Question {
  method: 'work-conditions/1';
  person: string;
  as_of: string;
  coverage: { photos: number; readings: number; unlinked: number; included_photos: number; subjects: number;
    endpoint_only:number; labeled_photos:number; withdrawn:number; review:number;
    supported: number; unresolved: number; last_analysis: string | null };
  conditions: Condition[];
  stages: { n:number; subjects:number; supported:number; selected:number; included:number; retained:number }[];
  years: { year:number; photos:number; labeled:number; matched:number; sessions:number }[];
  matches: EvidenceGroup[];
  near: EvidenceGroup[];
  detail: null | {
    subject: string;
    readings: number;
    offset: number;
    proof: { k:string; photos:number; position:number; witness_id:string }[];
    sources: WorkSource[];
    verdict: {
      state: string;
      relies_on: string[];
      opens_with: string[];
      routes: { n: number; state: string; met: string[]; missing: string[]; opposed: string[]; disputed: string[] }[];
    };
  };
}
export type Focus = { subject: string; offset: number };
export type Photo = {
  id: string; user_id: string; vehicle_id: string | null; image_url: string | null; thumbnail_url: string | null;
  vehicles?: { year?: number; make?: string; model?: string } | null;
};

export function describe(key: string) {
  switch (key) {
    case 'photo:any': return 'All eligible photos';
    case 'photo:work': return 'Work label';
    case 'link:vehicle': return 'Accepted vehicle link';
    case 'link:withdrawn': return 'Vehicle link withdrawn';
    case 'link:review': return 'Vehicle link awaiting review';
    case 'link:legacy': return 'Vehicle link predates review';
    case 'session:coincides': return 'Session on that date and vehicle';
    case 'session:start': return 'Session start photo';
    case 'session:end': return 'Session end photo';
    default: {
      const [kind, ...parts] = key.split(':');
      const value = parts.join(':').replaceAll('_', ' ').replaceAll('.', ' · ');
      return (kind === 'activity' ? 'Activity · ' : 'Skill · ') + value;
    }
  }
}

export function changeQuestion(q: Question, route: number, key: string): Question {
  const routes = q.routes.map(row => [...row]);
  const keys = (routes[route] ?? []).filter(k => k !== 'photo:any');
  const next = keys.includes(key) ? keys.filter(k => k !== key) : [...keys, key];
  if (next.length > 8 || route < 0 || route > routes.length || route >= 8) return q;
  if (next.length) routes[route] = next;
  else routes.splice(route, 1);
  return { ...q, routes: routes.length ? routes : [['photo:any']] };
}

// Keep a recipe, never a frozen whitelist of rows. The allowed population,
// clock and date range are shared by every stage when the recipe is rerun.
export function withinMatches(q: Question, grain: Grain, gaps = false): Question {
  const stages = q.within ?? [];
  if (stages.length >= 4) return q;
  return {
    ...q, within: [...stages, { grain:q.grain, routes:q.routes, ...(gaps ? {carry:'one_missing' as const} : {}) }],
    grain, routes:[['photo:any']],
  };
}
export function reopenStep(q: Question, index: number): Question {
  const step = q.within?.[index];
  if (!step) return q;
  return { ...q, grain:step.grain, routes:step.routes, within:q.within?.slice(0,index) };
}
export function selectYear(q:Question, year:number):Question {
  const y=String(year).padStart(4,'0');
  if(y<q.from.slice(0,4)||y>q.to.slice(0,4))return q;
  return {...q,from:q.from.startsWith(y) ? q.from : y+'-01-01', to:q.to.startsWith(y) ? q.to : y+'-12-31'};
}

// Keep the definition independent of its answer and the current drill. A different
// person, window, vehicle, time zone or expression is never an evidence change.
export function definition(q: Question) {
  return JSON.stringify([q.zone, q.from, q.to, q.vehicle_id ?? null, q.include_endpoints,
    (q.within ?? []).map(s=>[s.grain,s.routes,s.carry ?? 'supported']), q.grain, q.routes]);
}
export function recordAnswer(a: WorkAnswer) {
  const { person,method,as_of,from,to,grain,routes,zone,vehicle_id,within,include_endpoints }=a;
  return { person,method,as_of,from,to,grain,routes,zone,vehicle_id,within,include_endpoints,
    included_photos:a.coverage.included_photos,
    matches:a.matches.map(({subject,revision})=>({subject,revision})) };
}
type Reference=ReturnType<typeof recordAnswer>;
export function compareAnswers(previous: Reference, current: WorkAnswer) {
  if (previous.person !== current.person || previous.method !== current.method ||
    definition(previous) !== definition(current) || Date.parse(previous.as_of) > Date.parse(current.as_of)) return null;
  const before = new Map(previous.matches.map(m => [m.subject, m.revision]));
  const now = new Map(current.matches.map(m => [m.subject, m.revision]));
  return {
    entered: current.matches.filter(m => !before.has(m.subject)).map(m => m.subject),
    revised: current.matches.filter(m => before.has(m.subject) && before.get(m.subject) !== m.revision).map(m => m.subject),
    // Do not retain or show withdrawn evidence.
    left: [...before.keys()].filter(k => !now.has(k)).length,
  };
}

// An explicit change of source is a comparison, never a new arrival.
export function compareSources(previous:Reference, current:WorkAnswer) {
  if (previous.include_endpoints===current.include_endpoints) return null;
  const delta=compareAnswers({...previous,include_endpoints:current.include_endpoints},current);
  return delta && {...delta,from_count:previous.matches.length,from_photos:previous.included_photos};
}

// Show the two actual denominators. A contrast is a way to keep exploring,
// never a confidence score, proof of performance, or evidence of causation.
export function compareLabels(a:WorkAnswer) {
  const total=a.coverage.supported;
  const other=a.coverage.subjects-total;
  if (!total || !other) return [];
  const terms = new Set(a.routes.flat());
  return a.conditions.filter(t=>t.k!=='photo:any' && !terms.has(t.k)).map(t=>{
    const rest=t.subjects-t.among_matches;
    return { key:t.k,inside:t.among_matches,total,rest,other,
      difference:t.among_matches/total-rest/other };
  }).filter(row=>row.difference!==0)
    .sort((a,b)=>Math.abs(b.difference)-Math.abs(a.difference) || a.key.localeCompare(b.key));
}

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const validKeys = (v: unknown): v is string[] => Array.isArray(v) && v.every(k => typeof k === 'string' && k.length > 0);
const validTime = (v: unknown) => typeof v === 'string' && Number.isFinite(Date.parse(v));
const count = (v: number) => Number.isSafeInteger(v) && v >= 0;
const validGroup = (m: EvidenceGroup) => m && typeof m.subject === 'string' && typeof m.revision === 'string'
  && uuid.test(m.latest) && (!m.vehicle_id || uuid.test(m.vehicle_id))
  && validTime(m.first_at) && validTime(m.last_at) && count(m.n) && m.n > 0;

export function parseAnswer(raw: unknown, owner: string, q: Question, focus?: Focus): WorkAnswer {
  const a = raw as WorkAnswer;
  const c = a?.coverage;
  const d = a?.detail;
  if (a?.method !== 'work-conditions/1' || a.person !== owner || !Array.isArray(a.within)
    || !a.within.every(s=>s && s.grain && Array.isArray(s.routes) &&
      (s.carry===undefined || s.carry==='supported' || s.carry==='one_missing')) || definition(a) !== definition(q)
    || !validTime(a.as_of) || !c || ![c.photos, c.readings, c.unlinked, c.included_photos, c.subjects, c.supported, c.unresolved].every(count)
    || !count(c.labeled_photos) || !count(c.endpoint_only) || c.labeled_photos+c.endpoint_only!==c.photos
    || !count(c.review) || !count(c.withdrawn) || c.review+c.withdrawn>c.unlinked
    || (!q.include_endpoints && c.endpoint_only>0)
    || c.supported + c.unresolved !== c.subjects || c.included_photos > c.photos || c.photos > c.readings || c.unlinked > c.photos
    || !Array.isArray(a.stages) || a.stages.length !== a.within.length || a.stages.some((s,i) =>
      !s || s.n !== i+1 || ![s.subjects,s.supported,s.selected,s.included,s.retained].every(count)
      || (a.within?.[i].carry==='one_missing' ? s.selected+s.supported>s.subjects : s.selected!==s.supported)
      || s.selected>s.retained || (s.selected===0 && s.retained>0)
      || s.supported>s.subjects || s.subjects>s.included || s.retained > s.included
      || s.included > (i===0 ? c.readings : a.stages[i-1].retained))
    || (a.stages.length && c.included_photos > a.stages[a.stages.length-1].retained)
    || !Array.isArray(a.years) || a.years.some((y,i)=>!y || ![y.year,y.photos,y.labeled,y.matched,y.sessions].every(count)
      || (i>0 && a.years[i-1].year>=y.year) || y.year<Number(q.from.slice(0,4)) || y.year>Number(q.to.slice(0,4))
      || y.labeled>y.photos || y.matched>y.photos)
    || a.years.reduce((n,y)=>n+y.photos,0)!==c.photos || a.years.reduce((n,y)=>n+y.labeled,0)!==c.labeled_photos
    || !Array.isArray(a.matches) || a.matches.length !== c.supported || !a.matches.every(validGroup)
    || !Array.isArray(a.near) || a.near.length > c.unresolved || !a.near.every(m => validGroup(m) && validKeys(m.opens_with))
    || !Array.isArray(a.conditions) || !a.conditions.every(t => t && typeof t.k === 'string'
      && [t.among_matches,t.opens,t.relies_on,t.subjects].every(count)
      && t.among_matches<=c.supported && t.among_matches<=t.subjects && t.subjects-t.among_matches<=c.unresolved
      && t.opens<=c.unresolved && t.relies_on<=t.among_matches)
    || (d !== null && (!d || !focus || d.subject !== focus.subject || d.offset !== focus.offset
       || !Array.isArray(d.sources) || !count(d.readings) || d.sources.length!==Math.min(40,Math.max(0,d.readings-d.offset))
       || !d.sources.every((s,i) => s && s.ordinal===d.offset+i && uuid.test(s.image_id) && validTime(s.taken_at) && validKeys(s.keys)
         && s.dimensions?.[a.grain]===d.subject && s.dimensions.image===s.image_id && s.dimensions.vehicle===s.vehicle_id
         && (a.within??[]).every(step=>!!s.dimensions[step.grain])
         && (!s.vehicle_id || uuid.test(s.vehicle_id)) && Array.isArray(s.sessions)
         && ((!s.keys.includes('link:review') && !s.keys.includes('link:withdrawn')) || !s.vehicle_id)
         && (s.reading_id===null ? q.include_endpoints && s.witness_id==='link:'+s.image_id
           && (!!s.vehicle_id || s.keys.includes('link:review')) && !s.keys.includes('link:withdrawn')
           && !s.keys.some(k=>k==='photo:work'||k.startsWith('skill:')||k.startsWith('activity:'))
           && s.sessions.some(t=>t && (t.kind==='session:start'||t.kind==='session:end') && s.keys.includes(t.kind))
           : uuid.test(s.reading_id) && s.witness_id==='read:'+s.reading_id && s.keys.includes('photo:work'))
         && s.sessions.every(t => t && uuid.test(t.id) && typeof t.kind === 'string' && validTime(t.date)))
       || !Array.isArray(d.proof) || d.proof.some(p=>!p || !q.routes.flat().includes(p.k) || !count(p.photos)
         || p.photos<1 || p.photos>d.readings || !count(p.position) || p.position>=d.readings || !p.witness_id
         || (p.position>=d.offset && p.position<d.offset+40 &&
           (d.sources[p.position-d.offset]?.witness_id!==p.witness_id || !d.sources[p.position-d.offset].keys.includes(p.k))))
       || !Array.isArray(d.verdict?.routes) || d.verdict.routes.some(r => !r || !validKeys(r.met) || !validKeys(r.missing)
         || !r.met.every(k=>d.proof.some(p=>p.k===k)))))) {
    throw new Error('Work evidence response did not match the question');
  }
  return a;
}

export function photoURL(value?: string | null) {
  try {
    const url = new URL(value ?? '');
    return url.protocol === 'https:' && !url.username && !url.password ? url.href : undefined;
  } catch { return undefined; }
}
