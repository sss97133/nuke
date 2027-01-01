import { describe, expect, it } from 'vitest';
import { forAgent, lines, room, type Known } from './known';

const fact = (says: string, quote: string | null = null) => ({ key: 'k', value: 'v', says, word_of: 'the ad', quote });
const known = (n: number, not_said: string[]): Known => ({ listing_id: 'x', car: '1969 Pontiac GTO', of: n, not_said, facts: Array.from({ length: n }, (_, i) => fact(`Fact ${i}.`, 'w'.repeat(180))) });

describe('what the marble says about the ad behind it', () => {
  it('keeps the order of the database and leaves room for what the ad leaves out', () => {
    expect(lines(known(6, ['the title', 'rust', 'whether it runs']), 3)).toEqual(['Fact 0.', 'Fact 1.', 'The ad doesn’t mention the title, rust or whether it runs.']);
    expect(lines(known(6, []), 3)).toHaveLength(3);
    expect(lines(known(0, ['rust']), 3)).toEqual(['The ad doesn’t mention rust.']);
    expect(lines(known(0, []), 3)).toEqual([]);
  });
  it('says more on a taller screen', () => { expect([568, 667, 844, 1200].map(room)).toEqual([2, 3, 5, 5]); });
  it('fits the limit on what a question may carry, and drops the least worth knowing', () => {
    const k = known(12, ['the title', 'rust']); k.facts.forEach((f, i) => { f.says = `${i} ${'long sentence '.repeat(11)}`; });
    const told = forAgent(k); expect(JSON.stringify(told).length).toBeLessThanOrEqual(2800);
    expect(told.facts.length).toBeGreaterThan(5); expect(told.facts[0].says.startsWith('0 ')).toBe(true);
  });
});
