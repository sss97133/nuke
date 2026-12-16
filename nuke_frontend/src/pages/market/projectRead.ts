import type { Assessment, ProjectCall, SellerTerm, Signal } from '../../lib/projectBoard';
import { projectNeed, type ProjectNeed, type Step } from './discoveryGuide';
import type { Excerpt, Find, Project } from './homeFinds';
import { listingPrice } from './listingLabels';

const calls: Record<ProjectCall, string> = { donor: 'Donor candidate', project: 'Project candidate', open: 'Still unclear' };
const terms: Record<SellerTerm, string> = {
  parts_only: 'Parts only', parts: 'For parts', options: 'Parts are an option',
  project: 'Project', mechanic: 'Mechanic’s special',
};
const reports: Record<Signal, string> = {
  running: 'Engine runs', body: 'Usable bodywork', rebuilt_gearbox: 'Rebuilt transmission',
  clean_title: 'Clean title', frame: 'Frame or underbody trouble', impact: 'Damage reported',
  inspection_rust: 'Inspection trouble and rust', missing_pair: 'No engine or transmission',
  missing_drivetrain: 'Drivetrain missing',
  engine: 'Engine trouble', rear: 'Rear end needs work', gearbox: 'Transmission problem',
  reverse_only: 'Only moves in reverse', brakes: 'Soft brake pedal', fuel: 'Needs a fuel pump',
  by_hand: 'Engine turns by hand', radiator: 'Radiator missing or needs replacement',
  no_run: 'Starting or running trouble', rust: 'Rust', title_issue: 'Title issue',
};

export function assessment(r: Assessment) {
  return calls[r.call];
}

export function seller(r: Assessment, need?: ProjectNeed) {
  const key = need?.value;
  const fact = key === 'running' || key === 'body' || key === 'clean_title' ? key : null;
  return [r.seller && terms[r.seller], r.whole && 'Whole vehicle',
    fact && r.facts.includes(fact) && reports[fact]].filter(Boolean).join(' · ');
}

export function reported(r: Assessment) {
  return [r.unsafe_frame && 'Frame unsafe to drive on', r.dead_battery && 'Dead battery',
    ...r.facts.filter(key => !(r.unsafe_frame && key === 'frame')).map(key => reports[key])].filter(Boolean).join(' · ');
}

// The server makes the judgment. Explain the evidence that supports it,
// and leave room for the reader to take a different view.
export function reason(r: Assessment) {
  const has = (s: Signal) => r.facts.includes(s);
  if (r.call === 'donor') {
    if (r.unsafe_frame) {
      const warning = 'The seller warns against driving on this frame. ';
      if (has('body') && has('running')) return warning + (r.dead_battery
        ? 'The ad reports usable bodywork and a running engine, but also a dead battery.'
        : 'The ad reports usable bodywork and a running engine.');
      return warning + 'Check which parts are usable and what it would cost to move the car.';
    }
    if (has('missing_drivetrain') && has('title_issue')) {
      return 'The ad reports a missing drivetrain and a title issue. Check the paperwork and which parts are included.';
    }
    if (has('missing_pair')) return has('body')
      ? 'The ad mentions usable bodywork. The engine and transmission are missing.'
      : 'With the engine and transmission gone, check what’s left of the body and interior.';
    if (has('frame')) return has('running')
      ? 'With frame trouble reported, the running engine is the draw.'
      : has('engine') ? 'With frame and engine trouble, check what’s left before valuing the parts.'
      : 'With frame trouble reported, start by checking which parts are usable.';
    return has('inspection_rust') ? 'A running engine stands out against the rust and inspection problems.'
      : 'The engine reportedly runs despite the damage. Check what survived.';
  }
  if (r.call === 'project') {
    const repair = r.facts.find(s => ['engine','rear','gearbox','reverse_only','brakes','fuel','radiator'].includes(s));
    if (repair) return reports[repair] + (has('running') ? '. The ad says the engine runs.'
      : has('title_issue') ? '. Check the title before pricing the work.' : '. Start by pricing that repair.');
    return 'Check the repair history and get an estimate.';
  }
  if (has('missing_drivetrain')) return 'The ad says the drivetrain is missing. Check which components come with the car.';
  if (has('no_run')) return 'It’s unclear what keeps it from running or what it would take to fix.';
  if (has('engine')) return 'The ad flags engine trouble without enough detail to judge the repair.';
  if (has('title_issue')) return 'Check the paperwork and condition before deciding what can be saved.';
  if (has('running')) return 'A running engine alone tells us little about the rest of the car.';
  return 'The ad gives too little detail to choose between repair and parts.';
}

export function question(r: Assessment, need?: ProjectNeed, where: 'note' | 'comparison' = 'note') {
  const has = (s: Signal) => r.facts.includes(s);
  // The comparison already asks the shared question above both cars.
  // Keep the individual checks tied to each ad in the two columns.
  const prompt = where === 'note' ? need : undefined;
  if ((!prompt || prompt.value === 'running') && r.dead_battery && has('running')) {
    return 'Can the seller show a cold start with a working battery?';
  }
  if (need?.value === 'running' && has('running') && has('fuel')) {
    return 'Was the last cold start before or after the reported fuel pump issue?';
  }
  if (prompt) return prompt.single;
  if (has('missing_drivetrain')) return 'What is still fitted, what comes loose, and what paperwork goes with the car?';
  if (has('missing_pair')) return 'Which panels and interior pieces are intact, and what else has been removed?';
  if (has('frame')) return has('running')
    ? 'Can I see a cold start, the affected frame sections and the drivetrain numbers?'
    : 'Which parts still work, and do photos show how far the frame damage goes?';
  if (has('impact')) return 'What caused the damage, and which systems have been tested since?';
  if (has('inspection_rust')) return 'What does the inspection report say about the rust?';
  if (has('rear')) return 'What failed in the rear end, and is there a written estimate?';
  if (has('fuel')) return 'What test pointed to the fuel pump, and is there a repair estimate?';
  if (has('gearbox') || has('reverse_only')) return 'Which gears still engage, and has a shop diagnosed the problem?';
  if (has('engine')) return 'What did the last engine test show, and is there an estimate for the work?';
  if (has('brakes')) return 'Has a shop identified the cause of the soft brake pedal?';
  if (has('radiator')) return 'Why does it need a radiator, and has the engine overheated?';
  if (has('title_issue')) return 'What paperwork comes with it, and does it match the VIN?';
  if (has('no_run') || has('by_hand')) return 'When did it last run, and what has been tested since?';
  return 'What still works, what is missing, and can it be bought whole?';
}

// The US board supplies amounts without a currency code. Carry its
// display convention into new citations without altering saved records.
export const askUnit = 'US dollars assumed.';

export function assessmentReceipt(r: Assessment) {
  const version = r.by_board == null ? 'v1' : 'v2';
  return ['Nuke’s take (' + version + ') · ' + assessment(r), askUnit, seller(r) && 'Seller · ' + seller(r),
    reported(r) && 'Ad reports · ' + reported(r)].filter(Boolean).join('\n');
}

export function filterProjects(items: Project[], params: URLSearchParams) {
  const term = params.get('seller');
  const need = params.get('need');
  const view = params.get('view');
  const matches = items.filter(({ review: r }) => {
    if (term === 'only' && r.seller !== 'parts_only') return false;
    if (term === 'parts' && !['parts_only', 'parts', 'options'].includes(r.seller ?? '')) return false;
    if (term === 'project' && r.seller !== 'project' && r.seller !== 'mechanic') return false;
    if (need === 'whole') return r.whole;
    if (need === 'running' || need === 'body' || need === 'clean_title') return r.facts.includes(need);
    return true;
  });
  const choice = view === 'donor' || view === 'project' || view === 'open' ? view : '';
  const shown = matches.filter(f => !choice || f.review.call === choice);
  if (params.get('order') === 'price') shown.sort((a,b) => a.row.asking_price! - b.row.asking_price!);
  return { matches, shown, choice };
}

// A question on Home belongs to a car only if the current ad still
// satisfies the whole search, including the seller and Nuke filters.
export function homeInquiry(item: Find, step?: Step) {
  if (item.kind !== 'ask' || !item.review || !step || !('filters' in step) || !step.filters) return;
  const params = new URLSearchParams(step.filters);
  const need = projectNeed(params);
  if (need && filterProjects([{ ...item, review: item.review }], params).shown.length) {
    return { need, filters: step.filters };
  }
}

// Quote the reader's complete, already screened excerpt so a caveat
// stays beside the claim. Never search the unscreened ad for extra copy.
export function shortAdQuote(item: Find, excerpt?: Excerpt | null) {
  if (item.kind !== 'ask' || !item.review || item.source !== 'craigslist' || !excerpt?.text || excerpt.text.length > 110 ||
      !excerpt.observation || excerpt.observation !== item.row.observation_id) return;
  return excerpt.text;
}

export function homeQuote(item: Project, need?: ProjectNeed, excerpt?: Excerpt | null) {
  const text = shortAdQuote(item, excerpt);
  if (!need || !text) return;
  const topic = need.value === 'body' ? /\b(body|bodywork|panels?)\b/i
    : need.value === 'clean_title' ? /\btitle\b/i
    : need.value === 'running' ? /\b(runs?|running|starts?|started)\b/i
    : /\b(whole|complete|entire)\b/i;
  if (topic.test(text)) return text;
}

// Explain the order returned by the reader. A higher asking price is
// interesting only when Nuke put the better documented donor first.
function higherAsk(first: Project, second: Project) {
  const a = first.review, b = second.review;
  if (a.priority <= b.priority) return null;
  const cents = (price: number | null | undefined) => {
    if (!price || price <= 0) return null;
    const value = Math.round(price * 100);
    return Number.isSafeInteger(value) && value / 100 === price ? value : null;
  };
  const high = cents(first.row.asking_price), low = cents(second.row.asking_price);
  if (!high || !low || high <= low) return null;

  const both = (key: Signal) => a.facts.includes(key) && b.facts.includes(key);
  const shared = both('body') ? 'Both sellers describe usable bodywork. '
    : both('running') ? 'Both sellers say the engine runs. ' : '';
  const leads: [Signal, string][] = [
    ['running', 'a running engine'], ['body', 'usable bodywork'], ['rebuilt_gearbox', 'a rebuilt transmission'],
  ];
  const extra = leads.filter(([key]) => a.facts.includes(key) && !b.facts.includes(key)).map(([, phrase]) => phrase);
  const whole = a.priority === 1 && a.whole && !b.whole;
  if (!extra.length && !whole) return null;
  const name = first.make === second.make ? 'first vehicle' : first.make;
  const why = whole ? 'Nuke put the ' + name + ' first because the seller mentions taking the whole vehicle.'
    : shared + 'The ' + name + ' leads because its seller reports ' +
      new Intl.ListFormat('en-US').format(extra) + '.';
  const warning = !a.facts.includes('frame') ? ''
    : 'unsafe_frame' in a && a.unsafe_frame === true ? ' That seller warns against driving it.'
    : ' The first ad also flags frame or underbody trouble.';
  const amount = (n: number) => listingPrice({ asking_price: n / 100 }, true);
  return {
    label: 'Why start with the higher ask?',
    question: 'Why rank ' + amount(high) + ' above ' + amount(low) + '?',
    reason: why + warning + ' The ' + amount(high - low) + ' gap assumes US dollars.',
  };
}

// Keep the reader's actual order. Never skip a higher-priority car to
// manufacture a contrast, or imply these parts are interchangeable.
export function donorPair(shown: Project[], priceOrder: boolean) {
  const [a, b] = shown;
  if (!a || !b || a.review.call !== 'donor' || b.review.call !== 'donor' ||
      a.id === b.id || a.url === b.url || a.row.observation_id === b.row.observation_id) return null;
  const explanation = !priceOrder && higherAsk(a, b);
  if (explanation) return { items: [a, b], ...explanation };
  const panels = (p: Project) => p.review.facts.includes('body') && !p.review.facts.includes('running');
  const motor = (p: Project) => p.review.facts.includes('running') && !p.review.facts.includes('body');
  const contrast = (panels(a) && motor(b)) || (motor(a) && panels(b));
  const cheaperFirst = a.row.asking_price != null && b.row.asking_price != null &&
    a.row.asking_price < b.row.asking_price;
  const tie = !priceOrder && cheaperFirst && a.review.priority === b.review.priority;
  return {
    items: [a, b],
    label: contrast ? 'Bodywork or a running engine?' : 'Compare the first two donors',
    question: 'What would you keep?',
    reason: tie ? 'Nuke gave both ads equal priority. The lower asking price put the ' +
      a.year + ' ' + a.make + ' first.' : null,
  };
}

// Compare the names on current ads. The same label does not establish
// a common generation, identical equipment or parts compatibility.
export function otherModelCalls(first: Find, all: Find[]): Project[] {
  if (first.kind !== 'ask' || !first.review || !first.row.observation_id) return [];
  const name = (s: string) => s.trim().toLowerCase();
  const make = name(first.make), model = name(first.model);
  const placeholder = /^(?:other|unknown|unspecified|n\/a|none|model|-+)?$/;
  if (placeholder.test(make) || placeholder.test(model)) return [];
  const seen = new Set([first.review.call]);
  const picks: Project[] = [];
  for (const f of all) {
    if (f.kind !== 'ask' || !f.review || !f.row.observation_id || seen.has(f.review.call) ||
        name(f.make) !== make || name(f.model) !== model) continue;
    if ([first, ...picks].some(p => p.id === f.id || p.url === f.url ||
        p.row.observation_id === f.row.observation_id)) continue;
    picks.push({ ...f, review: f.review });
    seen.add(f.review.call);
  }
  return picks;
}

// A contrast worth opening in one tap. Do not equate trims, suggest
// interchangeability, or infer a condition from a seller's choice of words.
export function studyPair(items: Project[]) {
  const identities = new Map<string, Project>();
  let parts: Project | undefined;
  let labels: Project[] | undefined;
  for (const item of items) {
    const distinct = (other: Project) => other.id !== item.id && other.url !== item.url && other.review.call !== item.review.call;
    if (item.review.call !== 'open') {
      const key = JSON.stringify([item.make.trim().toLowerCase(), item.model.trim().toLowerCase()]);
      const other = identities.get(key);
      if (other && distinct(other)) {
        const name = other.model.length <= 24 ? other.model : '';
        return { items: [other, item], label: name ? 'Compare two ' + name + ' ads' : 'Compare two ads for the same model',
          question: 'Which one would you rebuild?' };
      }
      if (!other) identities.set(key, item);
    }
    if (item.review.seller === 'parts_only') {
      if (!parts) parts = item;
      else if (!labels && distinct(parts)) labels = [parts, item];
    }
  }
  return labels ? { items: labels, label: 'Compare two “parts only” ads',
    question: 'Both say “parts only.” What’s left?' } : null;
}
