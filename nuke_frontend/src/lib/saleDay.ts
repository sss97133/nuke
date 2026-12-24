/** A row of public.sale_day_end_clock: a clock at which this house's stored end means "this day, hour unknown". A house may have several. */
export interface SaleDayRule { source_platform: string; time_zone: string; day_clock: string }

/** The sale day (YYYY-MM-DD, in the house's zone) when the stored end holds only a day; null when it is a real time. */
export function saleDayOf(rules: SaleDayRule[], platform: string, endIso: string | null): string | null {
  const end = endIso ? new Date(endIso) : null;
  if (!end || Number.isNaN(end.getTime())) return null;
  for (const rule of rules) {
    if (rule.source_platform !== platform) continue;
    const day = dayAt(rule, end);
    if (day) return day;
  }
  return null;
}

function dayAt(rule: SaleDayRule, end: Date): string | null {
  const parts = new Intl.DateTimeFormat('en-US', { timeZone: rule.time_zone, hourCycle: 'h23', year: 'numeric', month: '2-digit',
    day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' }).formatToParts(end);
  const at = (type: string) => parts.find((p) => p.type === type)?.value ?? '';
  return `${at('hour')}:${at('minute')}:${at('second')}` === rule.day_clock.padEnd(8, ':00') ? `${at('year')}-${at('month')}-${at('day')}` : null;
}

/** How long a day-only lot stays open after its stored clock: the sale day itself. */
export const SALE_DAY_MS = 24 * 60 * 60 * 1000;

/** When a lot stops being open: its end, or a day after the stored clock when the house gave only a day. */
export function openUntilMs(endIso: string | null, saleDay: string | null | undefined): number | null {
  const end = endIso ? Date.parse(endIso) : NaN;
  return Number.isFinite(end) ? end + (saleDay ? SALE_DAY_MS : 0) : null;
}

/** "Sells Jan 8" */
export const saleDayText = (day: string) =>
  `Sells ${new Date(`${day}T00:00:00Z`).toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' })}`;
