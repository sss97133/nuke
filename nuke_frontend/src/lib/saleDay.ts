/** A row of public.sale_day_end_clock: the clock at which this house's stored end means "this day, hour unknown". */
export interface SaleDayRule { source_platform: string; time_zone: string; day_clock: string }

/** The sale day (YYYY-MM-DD, in the house's zone) when the stored end holds only a day; null when it is a real time. */
export function saleDayOf(rules: SaleDayRule[], platform: string, endIso: string | null): string | null {
  const rule = rules.find((r) => r.source_platform === platform);
  const end = rule && endIso ? new Date(endIso) : null;
  if (!rule || !end || Number.isNaN(end.getTime())) return null;
  const parts = new Intl.DateTimeFormat('en-US', { timeZone: rule.time_zone, hourCycle: 'h23', year: 'numeric', month: '2-digit',
    day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' }).formatToParts(end);
  const at = (type: string) => parts.find((p) => p.type === type)?.value ?? '';
  return `${at('hour')}:${at('minute')}:${at('second')}` === rule.day_clock.padEnd(8, ':00') ? `${at('year')}-${at('month')}-${at('day')}` : null;
}

/** "Sells Jan 8" */
export const saleDayText = (day: string) =>
  `Sells ${new Date(`${day}T00:00:00Z`).toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' })}`;
