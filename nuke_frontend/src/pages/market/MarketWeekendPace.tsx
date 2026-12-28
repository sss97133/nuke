import { useLayoutEffect, useState } from 'react';
import { Text } from '../../kit';
import { clock, movement, number, rangeLabel, type Period, type Side } from './weekendComparison';

type Samples = [number,number][];

interface Props {
  current: Samples;
  reference: Samples;
  currentLots: number;
  referenceLots: number;
  currentDate: Period;
  referenceDate: Period;
  delta?: number | null;
  hour: number;
  pin: (hour: number) => void;
  open: (key: Side, hour: number) => void;
}

/** One scale and one cursor. A point is the cumulative count and rate delivered
 * for that elapsed hour. No smoothing, interpolation of missing days or client ratios. */
export function MarketWeekendPace({current, reference, currentLots, referenceLots, currentDate, referenceDate, delta, hour, pin, open}: Props) {
  const [drag, setDrag] = useState<number | null>(null);
  // React Router may commit the selected URL after the next key repeat.
  // Keep the native slider at the latest step until that selection arrives.
  const [pending,setPending] = useState<number | null>(null);
  useLayoutEffect(() => {
    if (pending === hour) setPending(null);
  },[pending,hour]);
  const selected = drag ?? pending ?? hour;
  const max = Math.max(0.01,current[48][1],reference[48][1]);
  // Use three or four grid intervals. Keep the y axis at zero even when the lines are close.
  const power = Math.pow(10, Math.floor(Math.log10(max/3)));
  const step = ([1,2,2.5,5,10].find(x => x*power >= max / 4) ?? 10) * power;
  const top = Math.ceil(max*1.04/step);
  const x = (n: number) => 100*n/48;
  const y = (v: number) => 100-100*v/(step*top);
  const points = (values: Samples) => values.map(([,v],i) => x(i) + ',' + y(v)).join(' ');
  const label = (period: Period) => selected === 48 ? rangeLabel(period,'bids') : clock(period.cut - (48-selected)*3600);
  const describe = (period: Period, row: Samples) => label(period) + ' · ' + row[selected][1].toFixed(2) + ' bids per vehicle';
  const commit = (value: number) => {
    setDrag(null);
    if (value !== (pending ?? hour)) {
      setPending(value);
      pin(value);
    }
  };

  function sample(period: Period, row: Samples, primary: boolean) {
    const [n,ratio] = row[selected];
    const lots = primary ? currentLots : referenceLots;
    const basis = number(n) + (n === 1 ? ' bid / ' : ' bids / ') + number(lots) + (lots === 1 ? ' vehicle' : ' vehicles');
    const change = primary && selected === 48 ? movement(delta) : null;
    return <button type="button" className={'mw-sample' + (primary ? ' mw-now' : '')}
      aria-label={describe(period,row) + ', ' + basis} onClick={() => open(period.key,selected)}>
      <span className="mw-result">
        <Text role={primary ? 'figure' : 'entity'}>{ratio.toFixed(2)}</Text>
        {change && <Text role="measure" className="mw-delta">{change}</Text>}
      </span>
      <Text role="label" className="mw-key">{label(period)}</Text>
      {selected !== 48 && <Text role="caption">{basis}</Text>}
    </button>;
  }

  return <section className="mw-pace" aria-label="Bids per vehicle over 48 hours">
    <div className="mw-samples">
      {sample(currentDate,current,true)}
      {sample(referenceDate,reference,false)}
    </div>
    <div className="mw-timechart">
      <div className="mw-y" aria-hidden="true">
        {Array.from({length:top+1},(_,i) => <Text role="caption" key={i}>{Number(((top-i)*step).toPrecision(5))}</Text>)}
      </div>
      <div className="mw-plot">
        <svg width="100%" height="100%" aria-hidden="true">
          {Array.from({length:top+1},(_,i) => <line key={i} x1={0} x2="100%" y1={100*i/top+'%'} y2={100*i/top+'%'} />)}
          <svg width="100%" height="100%" viewBox="0 0 100 100" preserveAspectRatio="none">
            <polyline className="mw-previous" points={points(reference)} />
            <polyline className="mw-current" points={points(current)} />
          </svg>
          {selected !== 48 && <line className="mw-cursor" x1={x(selected)+'%'} x2={x(selected)+'%'} y1="0" y2="100%" />}
          <circle className="mw-previous" cx={x(selected)+'%'} cy={y(reference[selected][1])+'%'} r="3.5"/>
          <circle className="mw-current" cx={x(selected)+'%'} cy={y(current[selected][1])+'%'} r="4"/>
        </svg>
        <input type="range" min="0" max="48" step="1" value={selected}
          aria-label="Cumulative bids per vehicle"
          aria-valuetext={selected + ' hours. ' + describe(currentDate,current) + '. ' + describe(referenceDate,reference)}
          onPointerDown={e => { e.currentTarget.setPointerCapture?.(e.pointerId); setDrag(selected); }}
          onPointerUp={e => commit(e.currentTarget.valueAsNumber)}
          onPointerCancel={() => setDrag(null)}
          onChange={e => drag === null ? commit(e.target.valueAsNumber) : setDrag(e.target.valueAsNumber)}
          onBlur={() => setDrag(null)} />
      </div>
      <div className="mw-x" aria-hidden="true">
        {[0,12,24,36,48].map(n => <Text role="caption" key={n}>{n}h</Text>)}
      </div>
    </div>
    <div className="mw-between mw-timing">
      <Text role="caption">{selected === 48 ? '48 hours ending Sunday at 10:15 AM Pacific' : selected + 'h elapsed · Pacific time'}</Text>
      {selected !== 48 && <button type="button" onClick={() => commit(48)}><Text role="label">Full weekend</Text></button>}
    </div>
  </section>;
}
