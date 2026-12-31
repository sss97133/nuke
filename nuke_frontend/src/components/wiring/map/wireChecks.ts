// map/wireChecks.ts — reading the database's own check of each wire (harness_wire_checks). The rules, their order, their
// words and the notes are rows (harness_model_rules, harness_model_checks); nothing is judged here.

import type { MapWire, WireResult, WireRule } from './useWiringMap';

export type Verdict = 'RIGHT' | 'WRONG' | 'INCOMPLETE' | 'UNCHECKED';

/** One rule broken makes a wire wrong, one point left open makes it incomplete, and no answer at all is not a pass. */
export function verdictOf(w: MapWire): Verdict {
  const v = Object.values(w.checks ?? {});
  if (!v.length) return 'UNCHECKED';
  return v.some(x => x[0] === 'fail') ? 'WRONG' : v.some(x => x[0] === 'hold') ? 'INCOMPLETE' : 'RIGHT';
}

export function tallyOf(wires: MapWire[]): Record<Verdict, number> {
  const t: Record<Verdict, number> = { RIGHT: 0, WRONG: 0, INCOMPLETE: 0, UNCHECKED: 0 };
  wires.forEach(w => { t[verdictOf(w)] += 1; });
  return t;
}

/** What a wire's check says with this result, in the order the rules stand in. */
export function findingsOf(w: MapWire, rules: WireRule[], result: WireResult): { rule: WireRule; note: string }[] {
  return rules.flatMap(rule => {
    const c = w.checks?.[rule.key];
    return c && c[0] === result ? [{ rule, note: c[1] }] : [];
  });
}
