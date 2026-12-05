// @vitest-environment jsdom
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import { expect, it } from 'vitest';
import ResearchWorkEvidence from './ResearchWorkEvidence';

const key = (n: number) => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const performed = { vehicle_id: key(1), work_order_id: key(2), operation_id: key(3), specification_id: key(4),
  kind: 'reported_performed_spec', direction: 'for', strength: 'corroborating', demonstrated_on: '2021-04-18',
  task_type: 'fabricate', line_number: 3, process_key: 'welding.mig', capabilities: ['welding_mig'],
  viewer_is_performer: true, public_job: true, compared_performed: [] };
const contrary = { ...performed, specification_id: key(5), direction: 'against', kind: 'requested_spec_conflict',
  capabilities: ['welding_tig'], process_key: 'welding.tig', compared_performed: [{ specification_id: key(4), process_key: 'welding.mig', process_relation:'different', material_relation:'different', material_key: 'mild_steel' }] };
function body(rows: unknown[], total = rows.length) {
  const doc = document.createElement('div');
  doc.innerHTML = renderToStaticMarkup(<MemoryRouter><ResearchWorkEvidence vehicles={[{vehicle_id:key(1),title:'Fixture truck'}]}
    evidence={{ witnesses: rows, total_witnesses: total }} /></MemoryRouter>);
  return doc;
}
it('shows dated performed work and contrary requests with exact source fields', () => {
  const doc = body([performed, contrary]);
  expect(doc.textContent).toContain('Reported performed');
  expect(doc.textContent).toContain('Corroborating evidence against the requested specification · TIG welding');
  expect(doc.textContent).toContain('Different process · Different material · mild steel');
  expect(doc.querySelector('time')?.dateTime).toBe('2021-04-18');
  expect(doc.querySelectorAll('li')).toHaveLength(2);
  expect([...doc.querySelectorAll('a')].map(a=>a.getAttribute('href'))).toEqual([4,5,4].map(n=>'/jobs/'+key(2)+'#job-specification-'+key(n)));
});
it('withholds unrelated cars, inaccessible jobs and conflicts without a current source pair', () => {
  const doc = body([{...performed, vehicle_id:key(9)}, {...contrary, compared_performed:[]},
    {...performed, viewer_is_performer:false,public_job:false}, {...performed,specification_id:'unknown'},
    {...performed,kind:'requested_spec_conflict'}]);
  expect(doc.childElementCount).toBe(0);
});
it('identifies a public job independently and describes a capped set', () => {
  const doc = body([{...performed,viewer_is_performer:false}], 65);
  expect(doc.textContent).toContain('Public job record');
  expect(doc.textContent).toContain('Showing 1 of 65');
});
