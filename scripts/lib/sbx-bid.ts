// The money in an SBX listing's bid box, read only where the page labels it and names its currency.
// The box's first number is often not money: "Unsold - Ended 9 May" was stored as a bid of 9 and "40 Watching" sits
// in the same box, so a number without a currency sign or code is never a price.
export type SbxMoney = { kind: 'bid' | 'sold'; amount: number; currency: string };
export type SbxBox = { state: 'sold' | 'unsold' | 'live' | null; money: SbxMoney | null };

const SIGN: Record<string, string> = { 'US$': 'USD', $: 'USD', '€': 'EUR', '£': 'GBP' };
const CODE = 'AED|USD|EUR|GBP|CHF';
const NUM = '(\\d[\\d,]*(?:\\.\\d+)?)';
const MONEY = `(?:(US\\$|(?<![A-Z])\\$|€|£|${CODE})\\s*${NUM}|${NUM}\\s*(${CODE}|€|£))`;
const LABELLED: [SbxMoney['kind'], RegExp][] = [
  ['bid', new RegExp(`${MONEY}\\s*Current bid by`)],
  ['bid', new RegExp(`(?:Highest|Current) bid:\\s*${MONEY}`)],
  ['sold', new RegExp(`Sold (?:privately )?for\\s*${MONEY}`, 'i')],
];

export function readSbxBox(text: string | null | undefined): SbxBox {
  const t = (text ?? '').replace(/\s+/g, ' ').trim();
  let money: SbxMoney | null = null;
  for (const [kind, re] of LABELLED) {
    const m = t.match(re);
    if (!m) continue;
    const mark = m[1] ?? m[4];
    const amount = Number((m[2] ?? m[3]).replace(/,/g, ''));
    if (amount > 0) { money = { kind, amount, currency: SIGN[mark] ?? mark }; break; }
  }
  const state = /^Unsold\b/i.test(t) ? 'unsold' : /^Sold\b/i.test(t) || money?.kind === 'sold' ? 'sold' : money ? 'live' : null;
  return { state, money };
}
