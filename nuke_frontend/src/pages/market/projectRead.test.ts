import { describe, expect, it, vi } from 'vitest';
import { leadMethod, projectCoverage, readAssessment, type Assessment } from '../../lib/projectBoard';
import { citation, clip, pagesFrom, readingList } from './findNotebook';
import { activeProgress, advance, pairStep, projectFilters, projectNeed, reading, type Progress, type Step } from './discoveryGuide';
import { arrange, hour, readProject, related, type Project } from './homeFinds';
import { assessmentReceipt, donorPair, otherModelCalls, filterProjects, homeInquiry, homeQuote, question, reason, seller, shortAdQuote, studyPair } from './projectRead';
import type { AskRow } from './useAskBoard';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));
const now = Date.now();
const at = (minutes: number) => new Date(now + minutes * 60_000).toISOString();
const id = (n: number) => '00000000-0000-4000-8000-00000000000' + n;
const review: Assessment = { call: 'donor', seller: 'parts_only', whole: true, facts: ['frame','engine'], priority: 1,
  method: 'fb_direct_input', by_price: true, by_share: false, matched_by: 'item', recorded_at: at(-32), ingested_at: at(-27) };
function ad(n = 1, changes: Partial<Assessment> = {}) {
  const row = { year: 1986, make: 'Test', model: 'Truck', source: 'facebook_marketplace', vehicle_id: id(n),
    event_id: id(n + 1), observation_id: id(n + 2), region: 'NY',
    url: 'https://www.facebook.com/marketplace/item/9123456' + n + '/', asking_price: 1300 - 100 * n,
    first_seen_at: at(-300), witnessed_at: at(-30), live_until: at(200), condition: 'for parts only',
    image: 'https://sample.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + id(n) + '/images/car.jpg' } as AskRow;
  return { ...row, project: { ...review, ...changes } };
}

describe('continuing the question from a public sample', () => {
  const pair = [readProject(ad(1), now, now)!, readProject(ad(3), now, now)!];
  const params = new URLSearchParams('seller=only&view=donor&pair=unknown&url=outside&need=bad');
  const step = pairStep(pair, params);

  it('keeps only explicit filters and stable subjects without freezing claims or prices', () => {
    expect(projectFilters(params)).toBe('view=donor&seller=only');
    expect(step).toEqual({ kind: 'compare', filters: 'view=donor&seller=only',
      cars: pair.map(({ key, make, model, year }) => ({ key, make, model, year })) });
    const recorded = advance(undefined, step, now)!;
    expect(advance(recorded, reading(pair[0], false), now + hour)).toBe(recorded);
    expect(advance(recorded, reading(pair[0], true), now + hour)?.step.kind).toBe('source');
    expect(activeProgress(recorded, now + 168 * hour)).toBeUndefined();
    expect(activeProgress(recorded, now - 1)).toBeUndefined();
    expect(advance(recorded, reading(pair[0], false), now + 168 * hour)?.step.kind).toBe('read');
  });

  it('ignores malformed restored keys, unrelated paths, duplicate vehicles and invalid bids', () => {
    const bad: unknown[] = [
      { kind: 'source', fromDiscover: true, car: { ...pair[0], key: 5 }, filters: 'need=body' },
      { kind: 'source', fromDiscover: 'true', car: pair[0], filters: 'need=body' },
      { kind: 'source', fromDiscover: true, car: pair[0], filters: 'view=donor' },
      { kind: 'read', fromDiscover: true, car: pair[0], filters: 'need=body' },
      { kind: 'source', car: { ...pair[0], key: pair[0].key + '&find=another' } },
      { kind: 'browse', filters: 'view=donor&next=https%3A%2F%2Fexample.org' },
      { kind: 'compare', filters: '', cars: [null, pair[0]] },
      { kind: 'compare', filters: '', cars: [pair[0], { ...pair[0], key: 'ask.' + pair[0].id + '.' + id(7) }] },
      { kind: 'saved', page: { savedAt: now, key: 'https://example.org' } },
      { kind: 'replay', story: id(2), lot: id(3), bid: -1 },
    ];
    for (const value of bad) expect(activeProgress({ step: value, at: now } as Progress, now)).toBeUndefined();
  });

  it('requires a current match for the home question even after restoring the same source', () => {
    const item = readProject(ad(3, { facts: ['body','missing_pair'] }), now, now)!;
    const filters = 'view=donor&seller=only&need=body';
    const saved = advance(undefined, { ...reading(item, true), fromDiscover: true, filters }, now);
    const restored = activeProgress(JSON.parse(JSON.stringify(saved)), now + hour);
    expect(restored).toEqual(saved);
    const need = homeInquiry(item, restored?.step)?.need;
    expect(need?.value).toBe('body');
    expect(seller(item.review, need)).toContain('Usable bodywork');
    expect(seller(pair[0].review, need)).not.toContain('Usable bodywork');
    for (const change of [{ facts: ['frame','engine'] }, { call: 'open' }, { seller: 'parts' }] as Partial<Assessment>[]) {
      const current = readProject(ad(3, { ...item.review, ...change }), now, now)!;
      expect(homeInquiry(current, restored?.step)).toBeUndefined();
    }
    expect(homeInquiry(item, activeProgress(restored, now + 168 * hour)?.step)).toBeUndefined();
  });

  it('keeps the whole short reader quote and checks topic, platform and observation identity', () => {
    const item = { ...pair[0], source: 'craigslist', review: { ...review, facts: ['body' as const] } };
    const need = projectNeed(new URLSearchParams('need=body'));
    const line = { text: 'Body is solid, NO RUST. … Buyer must tow it.', observation: item.row.observation_id!,
      recorded: at(-32), ingested: at(-27), captured: null, confidence: 1, method: 'html_parse' };
    expect(homeQuote(item, need, line)).toBe(line.text);
    expect(shortAdQuote(item, { ...line, detail: 'Body is solid, NO RUST.' })).toBe(line.text);
    expect(shortAdQuote({ ...item, review: undefined }, line)).toBeUndefined();
    expect(shortAdQuote(item, { ...line, observation: id(9) })).toBeUndefined();
    const copy = { ...line, detail: 'Body is solid, NO RUST.', caution: 'Buyer must tow it.' };
    expect(citation(item, copy)).toContain('“' + line.text + '”');
    expect(citation(item, copy).split(copy.caution)).toHaveLength(2);
    expect(citation(item, { ...copy, observation: id(9) })).toBe(citation(item, null));
    expect(citation(pair[0], { ...line, detail: 'Frame rot.' })).not.toContain('Buyer must tow it.');
    expect(citation(item, { ...copy, text: line.text.repeat(3) })).not.toContain(line.text.repeat(3));
    expect(citation(item, { ...copy, text: line.text.repeat(3) })).toContain('“Buyer must tow it.”');
    expect(homeQuote(item, undefined, line)).toBeUndefined();
    expect(homeQuote(pair[0], need, line)).toBeUndefined();
    expect(homeQuote(item, need, { ...line, observation: id(9) })).toBeUndefined();
    expect(homeQuote(item, need, { ...line, text: 'Buyer must tow it.' })).toBeUndefined();
    expect(homeQuote(item, need, { ...line, text: line.text.repeat(3) })).toBeUndefined();
  });

  it('leads with another eligible car and keeps the seller and Nuke filters independent', () => {
    const other = readProject(ad(4, { call: 'open', facts: ['engine'] }), now, now)!;
    const donor = readProject(ad(5, { seller: 'parts', priority: 2, facts: ['body','missing_pair'] }), now, now)!;
    const both = readProject(ad(6), now, now)!;
    const asks = [...pair, other, donor, both];
    const find = (question: Step) => arrange([], asks, now, [], [], question);
    const next = find(step);
    expect(next.lead).toEqual([both]);
    expect(find({ kind: 'browse', filters: 'view=open&seller=only' }).lead).toEqual([other]);
    expect(find({ kind: 'browse', filters: 'view=donor&seller=parts&need=body' }).lead).toEqual([donor]);
    expect(new Set([...next.lead, ...next.sections.flatMap(s => s.items)].map(f => f.key)).size).toBe(5);
    expect(arrange([], asks, now, [], [other.key], step).lead).toEqual([other]);
  });

  it('restores a late shelf position from a current key without repeating a car or reviving its terms', () => {
    const another = readProject(ad(6), now, now)!;
    const pool = [...pair, another, another];
    const opening = [pair[0].key];
    const revisit = (cars: Project[]) => arrange([], cars, now, [], opening, undefined, { first: another.key });
    const shown = revisit(pool);
    expect(shown.lead).toEqual([pair[0]]);
    expect(shown.sections[0].items).toEqual([another, pair[1]]);
    expect(revisit(pair).sections[0].items).toEqual([pair[1]]);
    expect(revisit(pair).firstAd).toBeUndefined();
  });
});

describe('project assessment contract', () => {
  it('explains why a higher ask leads without making it a value estimate', () => {
    const truck = readProject({ ...ad(1, { priority: 3, whole: false, seller: 'parts',
      facts: ['running','body','clean_title','frame'] }), asking_price: 750 }, now, now)!;
    const shell = readProject({ ...ad(3, { priority: 2, whole: false, seller: 'parts',
      facts: ['body','missing_pair'] }), asking_price: 300 }, now, now)!;
    const first = donorPair([truck, shell], false)!;
    expect(first.items).toEqual([truck, shell]);
    expect(first.label).toBe('Why start with the higher ask?');
    expect(first.reason).toContain('The $450 gap assumes US dollars.');
    expect(assessmentReceipt(truck.review)).toContain('US dollars assumed.');
    expect(citation(truck, null)).toContain('US dollars assumed.');
    expect(clip(truck).receipt?.text).toContain('US dollars assumed.');
    expect(first.question).toBe('Why rank $750 above $300?');
    expect(first.reason).toMatch(/both sellers.*bodywork.*running engine.*frame/i);
    expect(first.reason).not.toMatch(/worth|premium|drive it|fits|more valuable/i);
    const warned = { ...truck, make: 'Toyota', review: { ...truck.review, unsafe_frame: true as const } };
    expect(donorPair([warned, shell], false)?.reason).toMatch(/Toyota.*running engine.*warns against driving/i);
    const impact = { ...warned, review: { ...warned.review, facts: ['running','body','impact'] as Assessment['facts'] } };
    expect(donorPair([impact, shell], false)?.reason).not.toContain('warns against driving');
    expect(donorPair([truck, shell], true)?.reason).toBeNull();
    expect(donorPair([shell, truck], false)?.reason).toBeNull();
    const priced = (price: number) => ({ ...truck, row: { ...truck.row, asking_price: price } });
    expect(donorPair([priced(300), shell], false)?.reason).toBeNull();
    expect(donorPair([priced(300.01), shell], false)?.reason).toContain('The $0.01 gap assumes US dollars.');
    expect(donorPair([priced(3450.99), shell], false)?.question).toBe('Why rank $3,450.99 above $300?');
    expect(donorPair([priced(300.001), shell], false)?.reason).toBeNull();
    expect(donorPair([priced(NaN), shell], false)?.reason).toBeNull();
    const same = { ...shell, review: { ...truck.review, priority: 2 } };
    expect(donorPair([truck, same], false)?.reason).toBeNull();
  });

  it('distinguishes a reported rebuild, bodywork and a whole-car offer in higher asks', () => {
    const car = (i: number, priority: number, facts: Assessment['facts'], whole = false) =>
      readProject(ad(i, { priority, facts, whole }), now, now)!;
    const runs = car(3, 2, ['running','impact']);
    const gearbox = car(1, 3, ['running','rebuilt_gearbox','impact']);
    const panels = car(2, 3, ['running','body','impact']);
    const whole = car(4, 1, ['frame'], true);
    const bare = car(5, 0, ['missing_pair']);
    expect(donorPair([gearbox, runs], false)?.reason).toMatch(/both sellers.*engine.*rebuilt transmission/i);
    expect(donorPair([panels, runs], false)?.reason).toMatch(/both sellers.*engine.*bodywork/i);
    expect(donorPair([runs, whole], false)?.reason).toContain('running engine');
    expect(donorPair([whole, bare], false)?.reason).toMatch(/whole/i);
    expect(donorPair([whole, { ...bare, review: whole.review }], false)?.reason).toBeNull();
  });

  it('keeps the first two visible donors and attributes a price tiebreak only in reader order', () => {
    const shell = readProject(ad(6, { priority: 2, seller: 'parts', facts: ['missing_pair', 'body'] }), now, now)!;
    const motor = readProject(ad(3, { priority: 2, seller: 'options', facts: ['running', 'impact'] }), now, now)!;
    const other = readProject(ad(2), now, now)!;
    const ranked = donorPair([shell, motor, other], false)!;
    expect(ranked.items).toEqual([shell, motor]);
    expect(ranked.label).toBe('Bodywork or a running engine?');
    expect(ranked.reason).toContain('lower asking price');
    expect(donorPair([shell, motor], true)?.reason).toBeNull();
    expect(donorPair([motor, shell], false)?.reason).toBeNull();
    expect(donorPair([motor, shell], false)?.label).toBe(ranked.label);
    expect(donorPair([shell, other, motor], false)).toMatchObject({
      items: [shell, other], reason: null, label: 'Compare the first two donors',
    });
    expect(donorPair([shell, { ...motor, row: { ...motor.row, asking_price: shell.row.asking_price } }], false)?.reason).toBeNull();
    expect(donorPair([shell], false)).toBeNull();
    expect(donorPair([shell, { ...motor, url: shell.url }], false)).toBeNull();
    expect(donorPair([shell, { ...motor, id: shell.id }], false)).toBeNull();
    expect(donorPair([shell, { ...motor, row: { ...motor.row, observation_id: shell.row.observation_id } }], false)).toBeNull();
    const unclear = readProject(ad(4, { call: 'open', facts: ['engine'] }), now, now)!;
    expect(donorPair([shell, unclear], false)).toBeNull();
    expect(studyPair([shell, motor])).toBeNull();
    // Narrowing the filters never creates new matches from a seller label.
    const narrowed = filterProjects([shell, motor, other], new URLSearchParams('view=donor&need=running'));
    expect(narrowed.shown).toEqual([motor]);
    expect(donorPair(narrowed.shown, false)).toBeNull();
  });

  it('accepts a real whole-vehicle lead without a family comparison or taste score', () => {
    const p = readProject(ad(6), now, now)!;
    expect(p.headline).toBe('$700 asking');
    expect(p.review).toEqual(review);
    expect(reason(p.review)).toMatch(/frame and engine/i);
    expect(question(p.review)).toMatch(/photos/);
  });

  it('preserves the original observation clock after a recheck, and never loosens the unkeyed match', () => {
    const old = ad(1, { recorded_at: at(-280) });
    expect(readProject(old, now, now)).toBeNull();
    const linked = ad(1, { recorded_at: at(-280), matched_by: 'pointer' });
    expect(readProject(linked, now, now)?.review.recorded_at).toBe(at(-280));
    expect(readProject({ ...linked, source: 'craigslist' }, now, now)).toBeNull();
    expect(readProject({ ...linked, observation_id: null }, now, now)).toBeNull();
    expect(readProject(ad(1, { ingested_at: at(1) }), now, now)).toBeNull();
  });

  it('retires expired or incomplete terms and handles exact age boundaries', () => {
    const offer = ad();
    expect(readProject(offer, now, now + 20 * 60_000)).toBeNull();
    expect(readProject(offer, now + 1, now)).toBeNull();
    for (const change of [{ live_until: at(0) }, { first_seen_at: at(-4320) }, { event_id: 'changed' },
      { url: 'https://example.com' }, { price_kind: 'monthly' }, { image: null }, { asking_price: null }]) {
      expect(readProject({ ...offer, ...change }, now, now)).toBeNull();
    }
  });

  it('uses the specific running claim without transferring a problem to another car or search', () => {
    const need = projectNeed(new URLSearchParams('need=running'));
    const battery = { ...review, facts: ['running', 'frame'], dead_battery: true } satisfies Assessment;
    const pump = { ...review, facts: ['running', 'fuel'] } satisfies Assessment;
    expect(question(battery, need)).toMatch(/cold start.*working battery/i);
    expect(question(pump, need)).toMatch(/cold start.*fuel pump/i);
    expect(question(pump)).toMatch(/test pointed to the fuel pump/i);
    const body = projectNeed(new URLSearchParams('need=body'));
    expect(question(battery, body)).toMatch(/panels/i);
    expect(question(battery, body, 'comparison')).toMatch(/working battery/i);
    expect(question(pump, body, 'comparison')).toMatch(/test pointed to the fuel pump/i);
    expect(projectNeed(new URLSearchParams('need=constructor'))).toBeUndefined();
  });

  it('keeps the seller warning ahead of positive parts evidence in the question and the saved note', () => {
    const raw = ad(1, { by_board: false, seller: 'parts', priority: 3, whole: false,
      facts: ['running','body','clean_title','frame'] });
    const data = { ...raw.project, unsafe_frame: true, dead_battery: true };
    const accepted = readAssessment(data, leadMethod)!;
    expect(accepted).toEqual(data);
    const item = readProject({ ...raw, project: accepted }, now, now)!;
    expect(reason(item.review)).toMatch(/seller.*driving/i);
    expect(reason(item.review)).toMatch(/bodywork.*running engine.*dead battery/i);
    expect(question(item.review)).toMatch(/cold start.*working battery/i);
    const receipt = assessmentReceipt(item.review);
    expect(receipt).toContain('Ad reports · Frame unsafe to drive on · Dead battery · Engine runs · Usable bodywork');
    expect(receipt).not.toContain('Frame or underbody trouble');
    expect(clip(item).receipt?.text).toContain(receipt);
    expect(citation(item, null)).toContain(receipt);
    expect(filterProjects([item], new URLSearchParams('seller=parts&need=running')).shown).toEqual([item]);
    expect(filterProjects([item], new URLSearchParams('seller=only')).shown).toEqual([]);
  });

  it('does not turn a battery comment, seller label or the old sort into a driving warning', () => {
    const open = readAssessment({ ...review, by_board: false, call: 'open', facts: [], priority: 0,
      unsafe_frame: true, dead_battery: true }, leadMethod)!;
    expect(assessmentReceipt(open)).toContain('Ad reports · Dead battery');
    expect(assessmentReceipt(open)).not.toMatch(/unsafe|engine|running/i);
    expect(readAssessment({ ...review, unsafe_frame: true, dead_battery: true })).toEqual(review);
    const malformed = readAssessment({ ...review, by_board: false,
      unsafe_frame: 'Seller Name', dead_battery: ['Battery'] }, leadMethod);
    expect(malformed).toEqual({ ...review, by_board: false });
  });

  it('never promotes free-form testimony, unknown categories or impossible totals', () => {
    expect(readAssessment({ ...review, ad: 'private' })).toEqual(review);
    for (const change of [{ priority: 4 }, { facts: ['engine', 'unrelated'] }, { call: 'junk' },
      { seller: 'stripped' }, { method: 'html_parse' }, { by_price: false }]) {
      expect(readAssessment({ ...review, ...change })).toBeNull();
    }
    const zero = { priced: 15, sampled: 9, regions: 2, with_photo: 4, with_account: 2, with_signal: 0,
      assessed: 0, matching: 0, by_call: null, by_source: null };
    expect(projectCoverage(zero).by_call.open).toBe(0);
    for (const change of [{ assessed: 1 }, { sampled: 18 }, { regions: 52 }, { by_call: { donor: 1 } },
      { with_signal: -1 }, { with_account: 1.5 }]) expect(() => projectCoverage({ ...zero, ...change })).toThrow();
  });

  it('keeps the original and the observation in a save even if the linked text is too short for the profile', () => {
    const p = readProject(ad(), now, now)!;
    const c = citation(p, null);
    const saved = clip(p, 'Personal thought');
    const text = readingList(pagesFrom(JSON.stringify([saved])));
    for (const output of [c, text]) {
      expect(output).toContain(assessmentReceipt(review));
      expect(output).toContain('Seller · Parts only · Whole vehicle');
      expect(output).toContain('Nuke’s take (v1) · Donor candidate');
      expect(output).toContain('Ad reports · Frame or underbody trouble · Engine trouble');
      expect(output).toContain(p.url);
      expect(output).toContain('/observation/' + id(3));
      expect(output).not.toContain('#listing-');
    }
    expect(text).toContain('Personal thought');
    expect(c).not.toContain('Personal thought');
  });

  it('links one distinct ad for each contrasting assessment on the same make and model', () => {
    const lead = readProject(ad(1), now, now)!;
    const project = readProject(ad(2, { call: 'project', facts: ['rear'] }), now, now)!;
    const undecided = readProject(ad(3, { call: 'open', facts: ['engine'] }), now, now)!;
    const other = readProject(ad(4, { call: 'project', facts: ['gearbox'] }), now, now)!;
    const unrelated = [
      { ...project, make: 'Elsewhere' }, { ...project, model: 'Truck GT' },
      { ...project, review: undefined }, { ...project, id: lead.id }, { ...project, url: lead.url },
      { ...project, row: { ...project.row, observation_id: lead.row.observation_id } },
      { ...project, review: lead.review },
    ];
    expect(otherModelCalls(lead, [lead, ...unrelated])).toEqual([]);
    const current = { ...lead, year: 1990, model: ' TRUCK ', make: 'test' };
    expect(otherModelCalls(current, [lead, ...unrelated, project, other, undecided])).toEqual([project, undecided]);
    expect(otherModelCalls(project, [lead, other, { ...undecided, url: lead.url }])).toEqual([lead]);
    expect(otherModelCalls({ ...lead, review: undefined }, [undecided])).toEqual([]);
    expect(otherModelCalls({ ...lead, model: 'Other' }, [{ ...undecided, model: 'Other' }])).toEqual([]);
  });

  it('filters the server order by independent seller, use and component choices', () => {
    const items = [ad(1, { seller: 'options', call: 'project', facts: ['running','rear'], whole: false }),
      ad(2), ad(3, { call: 'open', facts: ['engine'], whole: false }), ad(4, { seller: null, facts: ['body','missing_pair'] })]
      .map(row => readProject(row, now, now) as Project);
    const read = (q: string) => filterProjects(items, new URLSearchParams(q)).shown.map(f => f.id);
    expect(read('seller=only')).toEqual([id(2),id(3)]);
    expect(read('seller=only&view=open')).toEqual([id(3)]);
    expect(read('seller=only&need=whole')).toEqual([id(2)]);
    expect(read('seller=parts&need=running&view=project')).toEqual([id(1)]);
    expect(read('view=donor&need=body')).toEqual([id(4)]);
    expect(read('order=price')).toEqual([id(4),id(3),id(2),id(1)]);
    expect(read('')).toEqual([id(1),id(2),id(3),id(4)]);
    expect(related(items[1], items).items).toEqual([items[3]]);
  });
});

it('treats a missing drivetrain as the reported condition without naming a missing engine', () => {
  const r: Assessment = { ...review, seller: null, facts: ['missing_drivetrain', 'title_issue'],
    by_board: true, by_price: false, whole: false };
  expect(readAssessment(r)).toBeNull();
  expect(readAssessment(r, leadMethod)).toEqual(r);
  expect(readAssessment({ ...r, by_share: true }, leadMethod)).toBeNull();
  expect(readAssessment({ ...r, by_board: false }, leadMethod)).toBeNull();
  expect(reason(r)).toMatch(/drivetrain/);
  expect(reason(r)).not.toMatch(/engine|transmission/i);
  expect(question(r)).toContain('paperwork');
  expect(assessmentReceipt(r)).toContain('Nuke’s take (v2)');
  expect(assessmentReceipt(review)).toContain('Nuke’s take (v1)');
});

it('offers a model comparison before the label comparison and never pairs a car with itself', () => {
  const donor = readProject(ad(1), now, now)!;
  const unclear = readProject(ad(2, { call: 'open', facts: ['engine'], whole: false }), now, now)!;
  const repair = readProject(ad(3, { seller: 'options', call: 'project', facts: ['running','rear'] }), now, now)!;
  expect(studyPair([donor, unclear])?.label).toContain('“parts only”');
  expect(studyPair([donor, unclear, { ...repair, model: 'TRUCK' }])?.items.map(f => f.id)).toEqual([donor.id, repair.id]);
  expect(studyPair([donor, { ...repair, make: 'Other' }])).toBeNull();
  expect(studyPair([donor, { ...repair, model: 'Truck SE' }])).toBeNull();
  expect(studyPair([donor, { ...repair, id: donor.id }])).toBeNull();
  expect(studyPair([donor, { ...repair, url: donor.url }])).toBeNull();
  expect(studyPair([donor, { ...unclear, review: donor.review }])).toBeNull();
});
