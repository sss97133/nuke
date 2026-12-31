// @vitest-environment jsdom
import React from 'react';
import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { BuildRecord, TokenBuildRecord } from './BuildRecord';
import type { BuildReconstruction } from './hooks/useBuildReconstruction';

const record = (amounts: boolean): BuildReconstruction => ({
  version: 1, as_of: '2026-11-20T00:00:00Z', amounts_visible: amounts, rule: '', systems_without_paper: ['paint', 'tires'],
  totals: { lines: 4, placed_lines: 4, receipts: 2, first_day: '2024-10-07', last_day: '2025-05-04', part_lines: 2, paper_work_lines: 2,
    paper_hours: 4.5, reference_hours: 8, reference_operations: 1, parts_without_reference: 1, recorded_amount: amounts ? 900 : null },
  systems: [
    { system_key: 'machining', first_day: '2024-10-07', last_day: '2024-10-07', part_lines: 0, backordered_lines: 0, suppliers: [],
      paper: { lines: 2, lines_without_hours: 1, hours: 4.5, performers: 1, shops: ['Machine Shop'] },
      reference: { hours: null, parts_without_reference: 0, operations: [] }, priced_lines: 1, recorded_amount: amounts ? 500 : null,
      lines: [{ item_id: 'a', receipt_id: 'r1', kind: 'labor', day: '2024-10-07', source: 'Machine Shop', description: 'Bore cylinders .060', part_number: null, paper_hours: 4.5, operation_code: null, amount: null },
        { item_id: 'b', receipt_id: 'r1', kind: 'service', day: '2024-10-07', source: 'Machine Shop', description: 'Valve Job', part_number: null, paper_hours: null, operation_code: null, amount: amounts ? 500 : null }] },
    { system_key: 'electrical', first_day: '2025-05-04', last_day: '2025-05-04', part_lines: 2, backordered_lines: 0, suppliers: ['Supplier'],
      paper: { lines: 0, lines_without_hours: 0, hours: null, performers: 0, shops: [] },
      reference: { hours: 8, parts_without_reference: 1, operations: [{ code: 'ELEC-WIRING-HARNESS', name: 'Wiring harness R&R', hours: 8, part_lines: 1, basis: 'part_on_receipt' }] },
      priced_lines: 2, recorded_amount: amounts ? 400 : null,
      lines: [{ item_id: 'c', receipt_id: 'r2', kind: 'part', day: '2025-05-04', source: 'Supplier', description: 'UNDERDASH WIRING HRNS', part_number: 'W1', paper_hours: null, operation_code: 'ELEC-WIRING-HARNESS', amount: amounts ? 300 : null },
        { item_id: 'd', receipt_id: 'r2', kind: 'part', day: '2025-05-04', source: 'Supplier', description: 'MINI BULB', part_number: 'B1', paper_hours: null, operation_code: null, amount: amounts ? 100 : null }] },
  ],
});

describe('BuildRecord', () => {
  it('shows paper hours and reference time as separate measures and never a sum', () => {
    const html = renderToStaticMarkup(<BuildRecord record={record(false)} />);
    expect(html).toContain('4.5 h');
    expect(html).toContain('8 h');
    expect(html).not.toContain('12.5');
    expect(html).toContain('1 of 2');
    expect(html).toContain('Paint (known from photographs), Wheels &amp; tires (known from photographs)');
    expect(html).toContain('1 line printed without hours');
  });
  it('shows recorded amounts only when the reader says the viewer may see them', () => {
    expect(renderToStaticMarkup(<BuildRecord record={record(false)} />)).not.toContain('$');
    const own = renderToStaticMarkup(<BuildRecord record={record(true)} />);
    expect(own).toContain('$900.00');
    expect(own).toContain('visible to you only');
  });
  it('tells what happened to a place: on the closed row in one phrase, opened with its days and photographs, each photograph once', () => {
    const day = (value: string, ids: string[]) => ({ day: value, photos: ids.length, sample: ids.map(id => ({ image_id: id, image_url: `https://x/${id}.jpg` })), observation_ids: ids });
    const state = (key: string, label: string, fitted: boolean, days: ReturnType<typeof day>[]) => ({ state_key: key, state: label, fitted, first_day: days[0].day, last_day: days[days.length - 1].day,
      photos: days.reduce((sum, one) => sum + one.photos, 0), days });
    const rust = (days: ReturnType<typeof day>[]) => state('exterior.metal.perforation', 'Rust-Through/Perforation', false, days);
    const place = (side: string | null, name: string, system: string, on: string | null, states: ReturnType<typeof state>[]) => ({ place_key: name, place: name, side, system_key: system, replaced_on: on, states });
    const places = [
      place('driver', 'Rocker Panel', 'electrical', '2021-07-23', [rust([day('2021-04-12', ['p1']), day('2021-07-18', ['p2', 'p3'])]), state('exterior.metal.pitting', 'Metal Pitting', false, [day('2021-07-18', ['p2'])]),
        state('exterior.body.panel_replaced', 'Body Panel Replaced', true, [day('2021-07-23', ['p4'])])]),
      place('passenger', 'Rocker Panel', 'electrical', '2021-08-23', [state('exterior.body.panel_replaced', 'Body Panel Replaced', true, [day('2021-08-23', ['p5'])])]),
      place(null, 'Floor', 'machining', null, [rust([day('2021-08-21', ['p6'])])]),
    ];
    const html = renderToStaticMarkup(<BuildRecord record={record(false)} places={places} />);
    expect(html).toContain('2 parts · rocker panel replaced on both sides, Jul 2021 – Aug 2021');
    expect(html).toContain('floor: rust-through, last seen Aug 2021');
    expect(html).toContain('<h5>Rocker panel, driver side</h5>');
    expect(html).toContain('Rust-through · Apr 12, 2021 – Jul 18, 2021 · 3 photos');
    expect(html).toContain('Metal pitting · Jul 18, 2021 · 1 photo<');
    expect(html).toContain('Body panel replaced · Jul 23, 2021 · 1 photo<');
    // the old state opens with its last day, and the photograph it shares with the pitting stands once
    expect([...html.matchAll(/src="[^"]*\/(p\d)\.jpg/g)].map(match => match[1])).toEqual(expect.arrayContaining(['p1', 'p2', 'p3', 'p4', 'p5', 'p6']));
    expect(html.match(/p2\.jpg/g)?.length).toBe(1);
    expect(html.indexOf('p2.jpg')).toBeLessThan(html.indexOf('p1.jpg'));
    expect(renderToStaticMarkup(<BuildRecord record={record(false)} places={[]} />)).toBe(renderToStaticMarkup(<BuildRecord record={record(false)} />));
  });
  it('shows a system seen only in photos, with its photographs and no invented paper', () => {
    const withPhotos = record(false); withPhotos.totals.photo_images = 9;
    withPhotos.systems.push({ system_key: 'tires', first_day: null, last_day: null, part_lines: 0, backordered_lines: 0, suppliers: [],
      paper: { lines: 0, lines_without_hours: 0, hours: null, performers: 0, shops: [] }, reference: { hours: null, parts_without_reference: 0, operations: [] },
      priced_lines: 0, recorded_amount: null, lines: null,
      photos: { images: 9, readings: 9, first_day: '2026-10-28', last_day: '2026-10-28', sample: [{ image_id: 'p1', image_url: 'https://x.test/1.jpg' }] } });
    const html = renderToStaticMarkup(<BuildRecord record={withPhotos} />);
    expect(html).toContain('Wheels &amp; tires');
    expect(html).toContain('Known from photographs');
    expect(html).not.toContain('No paper on file');
    expect(html).toContain('As photographed · 9 photos, Oct 2026');
    expect(html).toContain('Open Wheels &amp; tires photo');
  });
  it('gives a header token only the systems it names, first one open, and nothing for a token with no build system', () => {
    const html = renderToStaticMarkup(<TokenBuildRecord record={record(false)} dimension="engine" />);
    expect(html).toContain('Work on record');
    expect(html).toContain('Engine machine work');
    expect(html).toContain('Bore cylinders .060');
    expect(html).not.toContain('Electrical');
    expect(html).toMatch(/<details[^>]*open/);
    expect(renderToStaticMarkup(<TokenBuildRecord record={record(false)} dimension="mileage" />)).toBe('');
    expect(renderToStaticMarkup(<TokenBuildRecord record={record(false)} dimension="transmission" />)).toBe('');
  });
  it('shows a stage seen only in prints with its stored range, and never a day for a print', () => {
    const staged = record(false); staged.totals.stage_hours = { typical: 16, min: 8, max: 24, stages: 1 };
    staged.systems.push({ system_key: 'paint', first_day: null, last_day: null, part_lines: 0, backordered_lines: 0, suppliers: [],
      paper: { lines: 0, lines_without_hours: 0, hours: null, performers: 0, shops: [] }, reference: { hours: null, parts_without_reference: 0, operations: [] },
      priced_lines: 0, recorded_amount: null, lines: null, photos: null,
      stages: [{ phase: 'paint_prep', images: 2, prints: 2, first_day: null, last_day: null, sample: [{ image_id: 's1', image_url: 'https://x.test/s1.jpg' }],
        reference: { description: 'Full body block sand', hours_typical: 16, hours_min: 8, hours_max: 24, confidence: 'medium', source: 'stage_transition_labor_map', transition: 'primed > blocked' } }] });
    const html = renderToStaticMarkup(<BuildRecord record={staged} />);
    expect(html).toContain('Paint preparation · seen in 2 photos');
    expect(html).toContain('Prints of older photographs');
    expect(html).toContain('Full body block sand): 8 h to 24 h');
    expect(html).toContain('Stages seen in photos');
    expect(html).toContain('paint preparation photographed');
  });
  it('gives each system on the page an anchor a letter can link to, and none inside a header popup', () => {
    expect(renderToStaticMarkup(<BuildRecord record={record(false)} />)).toMatch(/id="build-[a-z_]+"/);
    expect(renderToStaticMarkup(<TokenBuildRecord record={record(false)} dimension="engine" />)).not.toMatch(/id="build-/);
  });
  it('marks a bought part that a photograph shows on the car, and says nothing for one that none shows', () => {
    const base = record(false);
    const part = base.systems.flatMap(system => system.lines ?? []).find(line => line.kind === 'part')!;
    const html = renderToStaticMarkup(<BuildRecord record={base} evidence={{ limitation: 'x', totals: { part_lines: 3, lines_seen: 1, lines_not_photographed: 2 },
      lines: [{ item_id: part.item_id, status: 'seen', seen_images: 2, first_day: '2026-10-28', last_day: '2026-10-28', seen: [{ image_id: 'p1', image_url: 'https://x.test/1.jpg' }] }] }} />);
    expect(html).toContain('Seen on the car in 2 photos, Oct 2026');
    expect(html.match(/vp-build-seen/g)).toHaveLength(1);
    expect(html).toContain('1 of 3 bought parts are seen on the car in a photograph');
    expect(renderToStaticMarkup(<BuildRecord record={base} />)).not.toContain('vp-build-seen');
  });
  it('quotes what the shop paper printed as its subject', () => {
    const subject = record(false);
    const machining = subject.systems.find(system => system.paper.lines > 0)!;
    machining.paper.subjects = ['1970 Pontiac Block, Heads, Crank; Engine: 455'];
    expect(renderToStaticMarkup(<BuildRecord record={subject} />)).toContain('Written up by the shop as: “1970 Pontiac Block, Heads, Crank; Engine: 455”');
  });
  it('leads a line with the supplier product title and keeps the printed words beside it', () => {
    const named = record(false);
    const part = named.systems.flatMap(system => system.lines ?? []).find(line => line.kind === 'part')!;
    const printed = part.description!;
    part.name = '1970-81 Camaro, Firebird; Upper Rear Body Panel';
    const html = renderToStaticMarkup(<BuildRecord record={named} />);
    expect(html).toContain('1970-81 Camaro, Firebird; Upper Rear Body Panel');
    expect(html).toContain(`Printed as “${printed}”`);
  });
  it('says where the printed shop hours sit when more than one system carries them', () => {
    const split = record(false);
    const [a, b] = split.systems;
    a.paper.hours = 50.75; b.paper.hours = 3;
    for (const other of split.systems.slice(2)) other.paper.hours = null;
    const html = renderToStaticMarkup(<BuildRecord record={split} />);
    expect(html).toMatch(/shop work lines?: [^<]+ 50\.75 h · [^<]+ 3 h</);
    expect(html).toContain('that carry a part or work line');
  });
  it('gives a system with no paper its reconstructed window and how it is known, never a request for paper', () => {
    const rebuilt = record(false);
    rebuilt.systems_without_paper = ['paint'];
    rebuilt.systems.push({ system_key: 'paint', first_day: null, last_day: null, part_lines: 0, backordered_lines: 0, suppliers: [],
      paper: { lines: 0, lines_without_hours: 0, hours: null, performers: 0, shops: [] }, reference: { hours: null, parts_without_reference: 0, operations: [] },
      priced_lines: 0, recorded_amount: null, lines: null,
      window: { kind: 'bounded', earliest: '2024-09-12', latest: '2025-10-06', basis: [
        { end: 'earliest', kind: 'receipt_line', id: 'r1', day: '2024-09-12', phrase: 'body panels bought through this day' },
        { end: 'latest', kind: 'photograph', id: 'p7', day: '2025-10-06', phrase: 'first photograph showing finished paint' }] } });
    const html = renderToStaticMarkup(<BuildRecord record={rebuilt} />);
    expect(html).toContain('Done between Sep 2024 and Oct 2025');
    expect(html).toContain('body panels bought through this day, Sep 12, 2024');
    expect(html).toContain('first photograph showing finished paint, Oct 6, 2025');
    expect(html).toContain('Reconstructed from the evidence around them: Paint (done between Sep 2024 and Oct 2025)');
    expect(html).not.toMatch(/No receipt or work order|No paper on file|needed/i);
  });
  it('renders nothing when the vehicle has no receipt lines', () => {
    const empty = record(false); empty.totals.lines = 0;
    expect(renderToStaticMarkup(<BuildRecord record={empty} />)).toBe('');
  });
});
