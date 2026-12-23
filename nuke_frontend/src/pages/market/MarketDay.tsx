import React from 'react';
import { Text } from '../../kit';
import { useSecondClock } from '../../hooks/useSecondClock';
import { runningShare, useMarketDay, type DayState, type MarketDay as Day } from './useMarketDay';
import './MarketDay.css';

// Owner, 2026-12-23: the homepage says whether it is a good or a bad day for the market, red or green, and lets a
// viewer watch the day go by. The verdict is market_day_read()'s; this draws it and its basis.

const WORD: Record<DayState, string> = { up: 'Good day', up_slight: 'Slightly up', down_slight: 'Slightly down', down: 'Bad day', normal: 'Flat day', early: 'Too early to call', unknown: 'No reading' };
const W = 600;
const H = 72;
const TOP = 6;
const BASE = 50;

const clock = (ms: number) => new Date(ms).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
const of100 = (share: number) => Math.round(share * 100);

function headline(d: Day): string {
  const closed = d.sold + d.unsold;
  if (closed === 0 && d.lots.length > 0) return `${d.lots.length} auctions close today`;
  if (d.lots.length === 0) return 'No auctions close today';
  return WORD[d.state];
}

/** The day as it goes by: the running sold share against the usual one, each closed lot a mark on its clock. */
function DayTrack({ d, now }: { d: Day; now: number }) {
  if (d.lots.length < 2) return null;
  const first = d.lots[0].ends;
  const last = d.lots[d.lots.length - 1].ends;
  const span = Math.max(last - first, 60_000);
  const x = (ms: number) => Math.min(W, Math.max(0, ((ms - first) / span) * W));
  // The line's scale is the share itself, 50% to 100%: the usual share sits where it is, not at a made-up middle.
  const y = (share: number) => TOP + (1 - Math.min(1, Math.max(0, (share - 0.5) / 0.5))) * (BASE - TOP);
  const line = runningShare(d.lots).slice(4);
  const path = line.map((p, i) => `${i ? 'L' : 'M'}${x(p.ends).toFixed(1)} ${y(p.share).toFixed(1)}`).join(' ');
  return (
    <svg className="market-day__track" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" role="img"
      aria-label={`Today's auctions in close order: ${d.sold} sold, ${d.unsold} not sold, ${d.upcoming} still open`}>
      {d.usualShare != null && <line className="market-day__usual" x1={0} x2={W} y1={y(d.usualShare)} y2={y(d.usualShare)} />}
      {path && <path className={`market-day__line market-day__line--${d.state}`} d={path} />}
      {d.lots.map((lot, i) => (
        <line key={i} className={`market-day__lot market-day__lot--${lot.result}`} x1={x(lot.ends)} x2={x(lot.ends)}
          y1={lot.result === 'unsold' ? BASE + 9 : BASE + 2} y2={lot.result === 'sold' ? BASE + 9 : BASE + 16} />
      ))}
      {now > first && now < last && <line className="market-day__now" x1={x(now)} x2={x(now)} y1={0} y2={H} />}
    </svg>
  );
}

export default function MarketDay() {
  const { data: d } = useMarketDay();
  const now = useSecondClock(!!d && d.upcoming > 0);
  if (!d) return <section className="market-day market-day--pending" aria-hidden="true" />;
  const closed = d.sold + d.unsold;
  const first = d.lots[0]?.ends;
  const last = d.lots[d.lots.length - 1]?.ends;
  return (
    <section className={`market-day market-day--${closed ? d.state : 'early'}`} aria-label="Today's market">
      <div className="market-day__read">
        <Text role="figure" as="h2" className="market-day__word">{headline(d)}</Text>
        {closed > 0 && <Text role="measure">{d.sold} of {closed} sold</Text>}
        <Text role="caption" className="market-day__basis">
          {d.usualShare != null ? `Usually ${of100(d.usualShare)} of 100 sell` : 'Usual share not measured yet'}
          {d.upcoming > 0 ? ` · ${d.upcoming} still open` : ''}
          {closed === 0 && first ? ` · first closes ${clock(first)}` : ''}
          {` · ${d.houses.join(' and ')}`}
        </Text>
      </div>
      <div className="market-day__day">
        <DayTrack d={d} now={now} />
        {first != null && last != null && d.lots.length > 1 && (
          <div className="market-day__clocks">
            <Text role="caption">{clock(first)}</Text>
            <Text role="caption">sold above · not sold below</Text>
            <Text role="caption">{clock(last)}</Text>
          </div>
        )}
      </div>
      {d.days.length > 0 && (
        <div className="market-day__past" aria-label={`The last ${d.days.length} days`}>
          {d.days.map((p) => (
            <span key={p.day} className={`market-day__square market-day__square--${p.state}`}
              title={`${p.day}: ${p.sold} of ${p.sold + p.unsold} sold`} />
          ))}
          <Text role="caption">last {d.days.length} days</Text>
        </div>
      )}
    </section>
  );
}
