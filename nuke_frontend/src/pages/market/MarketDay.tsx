import React from 'react';
import { Text } from '../../kit';
import { useSecondClock } from '../../hooks/useSecondClock';
import { Link } from 'react-router-dom';
import { runningShare, useMarketDay, type DayState, type MarketDay as Day, type PastDay } from './useMarketDay';
import { houseName, usdBid, useMarketPulse, type LiveAuction } from './useMarketPulse';
import './MarketDay.css';

// Owner, 2026-12-23: the homepage says whether it is a good or a bad day for the market, red or green, and lets a
// viewer watch the day go by. The verdict is market_day_read()'s; this draws it and its basis.

const WORD: Record<DayState, string> = { up: 'Good day', up_slight: 'Slightly up', down_slight: 'Slightly down', down: 'Bad day', normal: 'Flat day', early: 'Too early to call', unknown: 'No reading' };

const clock = (ms: number) => new Date(ms).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
const of100 = (share: number) => Math.round(share * 100);

const money = (n: number) => `$${Math.round(n).toLocaleString('en-US')}`;
const two = (n: number) => String(n).padStart(2, '0');
/** Time left as a running clock: 3:51:12 over an hour, 4:07 under. */
function left(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(s / 3600);
  return h > 0 ? `${h}:${two(Math.floor((s % 3600) / 60))}:${two(s % 60)}` : `${Math.floor(s / 60)}:${two(s % 60)}`;
}
const ago = (ms: number) => (ms < 90_000 ? 'just now' : ms < 3_600_000 ? `${Math.round(ms / 60_000)} min ago` : `${Math.round(ms / 3_600_000)} h ago`);
/** The most recent finished day the reader returned, named as a person would: Yesterday, or Tue Dec 22. */
function lastDay(d: Day): { p: PastDay; name: string } | null {
  const p = [...d.days].reverse().find((x) => x.day < d.day && x.met + x.unmet > 0);
  if (!p) return null;
  const gap = Math.round((Date.parse(`${d.day}T12:00:00Z`) - Date.parse(`${p.day}T12:00:00Z`)) / 86_400_000);
  const name = gap === 1 ? 'Yesterday' : new Date(`${p.day}T12:00:00Z`).toLocaleDateString(undefined, { weekday: 'short', month: 'short', day: 'numeric', timeZone: 'UTC' });
  return { p, name };
}

/** The lots that close next, each with its clock, its bid and the expected price the live board already carries. */
function ClosingNext({ lots, houses, now, readAt }: { lots: LiveAuction[]; houses: Set<string>; now: number; readAt: number | null }) {
  // Only lots of the houses the day's verdict counts: the board also carries classified listings with an end date.
  const next = lots.filter((a) => a.endsAt > now && houses.has(houseName(a.house))).sort((a, b) => a.endsAt - b.endsAt).slice(0, 6);
  if (next.length === 0) return null;
  return (
    <div className="market-day__next" aria-label="Closing next">
      <div className="market-day__next-head">
        <Text role="label">Closing next</Text>
        {readAt != null && <Text role="caption">bids read {ago(now - readAt)}</Text>}
      </div>
      <ol className="market-day__next-list">
        {next.map((a) => {
          const bid = usdBid(a);
          const ms = a.endsAt - now;
          return (
            <li key={`${a.house}:${a.id}`}>
              <Link className="market-day__lotrow" to={`/vehicle/${a.id}`}>
                {a.imageUrl ? <img src={a.imageUrl} alt="" loading="lazy" /> : <span className="market-day__nophoto" />}
                <span className="market-day__lotname">
                  <Text role="body">{a.title ?? [a.year, a.make, a.model].filter(Boolean).join(' ')}</Text>
                  <Text role="caption">{houseName(a.house, true)}{a.noReserve ? ' · no reserve' : ''}</Text>
                </span>
                <span className="market-day__lotnums">
                  <Text role="measure" className={ms < 600_000 ? 'market-day__soon' : undefined}>{left(ms)}</Text>
                  <Text role="caption">{bid != null ? `bid ${money(bid)}` : 'no bid yet'}{a.band ? ` · expected ${money(a.band.p50)}` : ''}</Text>
                </span>
              </Link>
            </li>
          );
        })}
      </ol>
    </div>
  );
}

const SQ = 10; // one lot
const GAP = 2;
const LINE_H = 36; // the band the running share is drawn in
const BUCKETS = [1, 2, 5, 10, 15, 30, 60, 120];

/** The day as it goes by. Every lot is one square standing on its closing time; it fills in as it closes (green met
 *  its reserve, red did not, grey sold at no reserve, hollow still open). Above the squares, the share of reserves met
 *  so far against the usual share for the day. */
function DayTrack({ d, now }: { d: Day; now: number }) {
  if (d.lots.length < 2) return null;
  const first = d.lots[0].ends;
  const last = d.lots[d.lots.length - 1].ends;
  const spanMin = Math.max(1, (last - first) / 60_000);
  const bucketMin = BUCKETS.find((b) => spanMin / b <= 44) ?? 240;
  const bucket = bucketMin * 60_000;
  const cols = Math.floor((last - first) / bucket) + 1;
  const stacks: number[] = new Array(cols).fill(0);
  const cells = d.lots.map((lot) => {
    const col = Math.min(cols - 1, Math.floor((lot.ends - first) / bucket));
    const row = stacks[col]++;
    return { lot, col, row };
  });
  const tall = Math.max(...stacks);
  const step = SQ + GAP;
  const W = cols * step - GAP;
  const H = LINE_H + 6 + tall * step;
  const x = (ms: number) => Math.min(W, Math.max(0, ((ms - first) / (cols * bucket)) * (W + GAP)));
  // The line's scale is the share itself, 20% to 100%: the usual share sits where it is, not at a made-up middle.
  const y = (share: number) => 4 + (1 - Math.min(1, Math.max(0, (share - 0.2) / 0.8))) * (LINE_H - 8);
  const line = runningShare(d.lots).slice(4);
  const path = line.map((p, i) => `${i ? 'L' : 'M'}${x(p.ends).toFixed(1)} ${y(p.share).toFixed(1)}`).join(' ');
  const end = line[line.length - 1];
  return (
    <svg className="market-day__track" viewBox={`0 0 ${W} ${H}`} style={{ aspectRatio: `${W} / ${H}` }} role="img"
      aria-label={`Today's auctions in closing order: ${d.met} met reserve, ${d.unmet} did not, ${d.noReserveSold} sold at no reserve, ${d.upcoming + d.upcomingNoReserve} still open`}>
      {d.usualShare != null && <line className="market-day__usual" x1={0} x2={W} y1={y(d.usualShare)} y2={y(d.usualShare)} />}
      {d.usualShare != null && <text className="market-day__usual-label" x={W} y={y(d.usualShare) - 3} textAnchor="end">usual {of100(d.usualShare)} of 100</text>}
      {path && <path className={`market-day__line market-day__line--${d.state}`} d={path} />}
      {end && <circle className={`market-day__dot market-day__line--${d.state}`} cx={x(end.ends)} cy={y(end.share)} r={2.5} />}
      {cells.map(({ lot, col, row }, i) => (
        <rect key={i} className={`market-day__lot market-day__lot--${lot.result}`} x={col * step + 0.5} y={H - (row + 1) * step + GAP + 0.5}
          width={SQ - 1} height={SQ - 1}>
          <title>{`${clock(lot.ends)} · ${lot.result === 'met' ? 'reserve met' : lot.result === 'unmet' ? 'reserve not met' : lot.result === 'no_reserve' ? 'sold at no reserve' : lot.result === 'open_no_reserve' ? 'open, no reserve' : 'open'}`}</title>
        </rect>
      ))}
      {now > first && now < last && <line className="market-day__now" x1={x(now)} x2={x(now)} y1={0} y2={H} />}
    </svg>
  );
}

export default function MarketDay() {
  const { data: d } = useMarketDay();
  const pulse = useMarketPulse();
  const now = useSecondClock(!!d && d.upcoming + d.upcomingNoReserve > 0);
  if (!d) return <section className="market-day market-day--pending" aria-hidden="true" />;
  const closed = d.met + d.unmet;
  const open = d.upcoming + d.upcomingNoReserve;
  const first = d.lots[0]?.ends;
  const last = d.lots[d.lots.length - 1]?.ends;
  const before = closed + d.noReserveSold === 0;
  const prior = before ? lastDay(d) : null;
  // Before the first close the day has no verdict: the page leads with the last finished day and counts down.
  const shown: DayState = closed ? d.state : prior ? prior.p.state : 'early';
  const word = closed ? WORD[d.state] : prior ? `${prior.name}: ${WORD[prior.p.state].toLowerCase()}`
    : d.lots.length === 0 ? 'No auctions close today' : `${d.lots.length} auctions close today`;
  const count = closed ? `${d.met} of ${closed} reserves met so far` : prior ? `${prior.p.met} of ${prior.p.met + prior.p.unmet} reserves met` : '';
  const usual = d.usualShare != null ? `On a usual ${d.weekday || 'day'}, ${of100(d.usualShare)} of 100 lots with a reserve sell.` : '';
  const today = d.lots.length === 0 ? 'No auctions close today.'
    : before && first ? `Today: ${d.lots.length} close, first ${first > now ? `in ${left(first - now)}` : `at ${clock(first)}`}.`
    : open > 0 ? `${open} still open${d.noReserveSold > 0 ? `, ${d.noReserveSold} sold at no reserve` : ''}.`
    : `All ${d.lots.length} closed${d.noReserveSold > 0 ? `, ${d.noReserveSold} at no reserve` : ''}.`;
  const houses = d.houses.map((h) => `${h.label} ${h.lots}`).join(' · ');
  return (
    <section className={`market-day market-day--${shown}`} aria-label="Today's market">
      <div className="market-day__read">
        <Text role="figure" as="h2" className="market-day__word">{word}</Text>
        {count && <Text role="measure">{count}</Text>}
        <Text role="caption" className="market-day__basis">{[today, usual].filter(Boolean).join(' ')}</Text>
        {houses && <Text role="caption" className="market-day__basis">{houses}</Text>}
      </div>
      <div className="market-day__day">
        <DayTrack d={d} now={now} />
        {first != null && last != null && d.lots.length > 1 && (
          <div className="market-day__clocks">
            <Text role="caption">{clock(first)}</Text>
            <Text role="caption" className="market-day__key">
              one square per lot at its closing time ·
              <i className="market-day__lot--met" /> met reserve <i className="market-day__lot--unmet" /> did not
              <i className="market-day__lot--no_reserve" /> no reserve, sold <i className="market-day__lot--open" /> open
            </Text>
            <Text role="caption">{clock(last)}</Text>
          </div>
        )}
      </div>
      {open > 0 && pulse.data && <ClosingNext lots={pulse.data.auctions} houses={new Set(d.houses.map((h) => h.label))} now={now} readAt={pulse.data.syncedAt} />}
      {d.days.length > 0 && (
        <div className="market-day__past" aria-label={`The last ${d.days.length} days`}>
          {d.days.map((p) => (
            <span key={p.day} className={`market-day__square market-day__square--${p.state}`}
              title={`${p.day}: ${p.met} of ${p.met + p.unmet} reserves met`} />
          ))}
          <Text role="caption">last {d.days.length} days, newest on the right</Text>
        </div>
      )}
    </section>
  );
}
