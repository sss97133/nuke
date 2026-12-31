// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { marketNoteFile, type NoteEvidence } from './noteDocument';
import type { MarketRecord } from './marketRecords';

const finding: NoteEvidence = {
  scope: 'All makes · Without A',
  selection: { label: '30 days', dates: 'January', n: 50, usd: 1250000 },
  comparison: [{ label: 'Earlier', dates: 'December', n: 80, usd: 1500000 }],
  asOf: '2026-02-01T04:05:06Z',
  viewPath: '/?paceWithout=A&paceDay=2026-01-31&paceView=window&paceCheck=' + 'a'.repeat(64), rounded: true,
};
const sample: MarketRecord = {
  vehicleId: '00000000-0000-4000-abcd-000000000001', year: 1975, make: 'Example',
  model: '<i>Roadster</i>', house: 'Other', day: '2026-01-21', usd: 56000, imageUrl: 'https://example.test/a.jpg',
};

it('preserves the words, comparison, dates and links as an offline document without copying media', () => {
  const title = 'A < B & C';
  const words = 'What changed?\n<script>plain text</script>';
  const content = marketNoteFile(finding, title, words, [sample]);
  const doc = new DOMParser().parseFromString(content, 'text/html');
  expect(doc.title).toBe(title);
  expect(doc.querySelector('article')?.textContent).toBe(words);
  expect(doc.querySelectorAll('script,img,iframe,form,i').length).toBe(0);
  expect(content).not.toContain('example.test');
  expect(doc.querySelectorAll('tbody tr')).toHaveLength(2);
  expect(doc.querySelector('tbody')?.textContent).toContain('$1,500,000');
  expect(doc.body.textContent).toContain('rounded');
  expect(doc.body.textContent).toContain('2026-01-21');
  expect(doc.body.textContent).toContain('01 Feb 2026 04:05:06 GMT');
  expect(Array.from(doc.links, a => a.href)).toEqual([
    window.location.origin + '/vehicle/' + sample.vehicleId,
    window.location.origin + finding.viewPath,
  ]);
});

it('can omit examples and only accepts a public link on the same origin', () => {
  const content = marketNoteFile(finding, 'A', '', []);
  expect(content).not.toContain('/vehicle/');
  expect(() => marketNoteFile({ ...finding, viewPath: 'https://example.test/' }, 'A', '', [])).toThrow();
});
