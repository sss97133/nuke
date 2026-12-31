import React from 'react';
import { Text } from '../../kit';
import { useSecondClock } from '../../hooks/useSecondClock';
import { Link } from 'react-router-dom';
import { runningShare, useMarketDay, type DayState, type MarketDay as Day, type PastDay } from './useMarketDay';
import { trackFor, trackSentence, useFinishEstimates, useFinishTrackRecord, type FinishEstimate } from './useFinishEstimates';
import { BAT_HOUSE, houseName, moneyIn, useMarketPulse, type LiveAuction } from './useMarketPulse';
import './MarketDay.css';

// Owner, 2026-12-23: the homepage says whether it is a good or a bad day for the market, red or green, and lets a
// viewer watch the day go by. The verdict is market_day_read()'s; this draws it and its basis.

const WORD: Record<DayState, string> = { up: 'Good day', up_slight: 'Slightly up', down_slight: 'Slightly down', down: 'Bad day', normal: 'Flat day', early: 'Few results', unknown: 'No reading' };
// The one-word answer. The reader's state decides it; the page never does.
const COLOUR: Record<DayState, string> = { up: 'Green.', up_slight: 'Green.', down_slight: 'Red.', down: 'Red.', normal: 'Flat.', early: 'Few results.', unknown: 'No reading.' };
const DEGREE: Record<DayState, string> = { up: 'Well above a usual day.', up_slight: 'Slightly above a usual day.', down_slight: 'Slightly below a usual day.', down: 'Well below a usual day.', normal: 'A usual day.', early: '', unknown: '' };

const clock = (ms: number) => new Date(ms).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
const of100 = (share: number) => Math.round(share * 100);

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

/** Where the lot should finish. The range was written before the newest bid, so it starts at that bid when the bid is
 *  higher: the lot can no longer close under it, and how often the range holds does not change. */
function likely(e: Pick<FinishEstimate, 'low' | 'high'>, bid: number | null): string {
  const usd = (n: number) => moneyIn(n, 'USD', true);
  return bid != null && bid > e.high ? `past its likely ${usd(e.high)}` : `likely ${usd(Math.max(e.low, bid ?? 0))}–${usd(e.high)}`;
}

/** The lots that close next, each with its clock, its bid and the range it should finish in: live_finish_estimates(), the
 *  estimates finish_track_record() grades, with that record under the list. The board's own band is the middle of similar
 *  sales, not a finish, and it can sit under a bid already placed, so it is never shown here as a price to expect. */
function ClosingNext({ lots, houses, now, readAt }: { lots: LiveAuction[]; houses: Set<string>; now: number; readAt: number | null }) {
  // Only lots of the houses the day's verdict counts: the board also carries classified listings with an end date.
  const next = lots.filter((a) => a.endsAt > now && houses.has(houseName(a.house))).sort((a, b) => a.endsAt - b.endsAt).slice(0, 6);
  const finish = useFinishEstimates(next.length > 0).data;
  const record = useFinishTrackRecord(next.length > 0).data;
  if (next.length === 0) return null;
  // Estimates are in dollars, so a lot bid in another currency shows its bid alone.
  const finishOf = (a: LiveAuction) => (a.currency === 'USD' ? finish?.byId.get(a.id) : undefined);
  // The grader reads Bring a Trailer closes only: the record shown is the one for the first such lot in the list.
  const graded = next.find((a) => a.house === BAT_HOUSE && finishOf(a));
  const track = graded ? trackFor(record, finishOf(graded)!, graded.endsAt) : null;
  return (
    <div className="market-day__next" aria-label="Closing next">
      <div className="market-day__next-head">
        <Text role="label">Closing next</Text>
        {readAt != null && <Text role="caption">bids read {ago(now - readAt)}</Text>}
      </div>
      <ol className="market-day__next-list">
        {next.map((a) => {
          const bid = a.currentBid;
          const ms = a.endsAt - now;
          const e = finishOf(a);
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
                  <Text role="caption">{bid != null ? `bid ${moneyIn(bid, a.currency)}` : 'no bid yet'}{e ? ` · ${likely(e, bid)}` : ''}</Text>
                </span>
              </Link>
            </li>
          );
        })}
      </ol>
      {track && <Text role="caption" as="p" className="market-day__record">{trackSentence(track)}</Text>}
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
  // Until the day has a verdict of its own the page leads with the last finished day and says where today stands.
  const prior = before || d.state === 'early' ? lastDay(d) : null;
  const shown: DayState = prior ? prior.p.state : closed ? d.state : 'early';
  const none = d.lots.length === 0 && !prior;
  // Owner, 2026-12-31: "its never too early to look at the market". Until the day has a verdict, say what is open.
  const word = none ? 'No auctions today.' : shown !== 'early' ? COLOUR[shown] : open > 0 ? `${open} open now.` : COLOUR.early;
  const when = prior ? `Last finished day · ${prior.name}` : closed ? 'Today so far' : 'Today';
  const count = prior ? `${prior.p.met} of ${prior.p.met + prior.p.unmet} lots with a reserve sold.` : closed ? `${d.met} of ${closed} lots with a reserve sold.` : '';
  const soFar = prior && closed > 0 ? `Today so far: ${d.met} of ${closed} lots with a reserve sold${open > 0 ? `, ${open} open` : ''}.` : '';
  const usual = d.usualShare != null ? `A usual ${d.weekday || 'day'}: ${of100(d.usualShare)} of 100.` : '';
  const houses = d.houses.map((h) => `${h.label} ${h.lots}`).join(' · ');
  return (
    <section className={`market-day market-day--${shown}`} aria-label="Today's market">
      <div className="market-day__read">
        <Text role="caption" className="market-day__when">{when}</Text>
        <h2 className="market-day__word">{word}</h2>
        {(closed > 0 || prior) && <Text role="body" className="market-day__degree">{`${DEGREE[shown]} ${count}`.trim()}</Text>}
        {soFar && <Text role="body" className="market-day__degree">{soFar}</Text>}
        {d.lots.length > 0 && (
          <div className="market-day__countdown">
            {before && first && first > now ? (
              <>
                <Text role="caption">Today's first close in</Text>
                <span className="market-day__clock">{left(first - now)}</span>
                <Text role="caption">{d.lots.length} lots · {clock(first)} to {last ? clock(last) : ''} · {usual}</Text>
              </>
            ) : (
              <>
                <Text role="caption">{open > 0 ? 'Still open' : 'All closed'}</Text>
                <span className="market-day__clock">{open > 0 ? open : d.lots.length}</span>
                <Text role="caption">{d.noReserveSold > 0 ? `${d.noReserveSold} more sold at no reserve · ` : ''}{usual}</Text>
              </>
            )}
            {houses && <Text role="caption">{houses}</Text>}
          </div>
        )}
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
