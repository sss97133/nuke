import { useId, useRef, useState } from 'react';
import { SlidersHorizontal, X } from 'lucide-react';
import { states } from '../../map/listingQuery';
import { validation, type Criteria } from './criteria';

export function SearchControls({ current, onApply, reset }: {
  current: Criteria; onApply: (criteria: Criteria) => void; reset: Criteria;
}) {
  const panel = useRef<HTMLDialogElement>(null);
  const title = useId();
  const [values,setValues] = useState(current);
  const [problem,setProblem] = useState<string | null>(null);
  const update = (patch: Partial<Criteria>) => { setValues({ ...values,...patch }); setProblem(null); };
  const numeric = (name: 'from' | 'through' | 'min' | 'max', label: string) => {
    const year = name === 'from' || name === 'through';
    const value = values[name];
    return <label>{label}<input type="text" inputMode="numeric" pattern="[0-9]*" maxLength={year ? 4 : 9}
      value={value !== null && Number.isFinite(value) && value !== 0 ? value : ''}
      placeholder={year ? 'Any' : 'USD'} onChange={event => {
        const digits = event.target.value.replace(/[$, ]/g,'');
        if (/^\d*$/.test(digits)) update({ [name]: digits ? Number(digits) : year ? null : 0 });
      }} /></label>;
  };
  return <>
    <button className="cb-action cb-filters" type="button" onClick={() => {
      setValues(current); setProblem(null); panel.current?.showModal();
    }}><SlidersHorizontal size={17} aria-hidden />Filters</button>
    <dialog ref={panel} className="cb-panel" aria-labelledby={title} onClick={e => {
      if (e.target === panel.current) panel.current?.close();
    }}>
      <form onSubmit={event => {
        event.preventDefault();
        const error = validation(values);
        if (error) { setProblem(error); return; }
        panel.current?.close();
        onApply({ ...values, words: values.words.trim() });
      }}>
        <header><h2 id={title}>Search listings</h2>
          <button type="button" aria-label="Close filters" onClick={() => panel.current?.close()}><X size={20} /></button></header>
        <div className="cb-fields">
          <label className="cb-wide">Make or model<input type="search" maxLength={80} value={values.words}
            placeholder="Any make or model" onChange={e => update({words:e.target.value})} /></label>
          {numeric('min','Minimum price ($)')}{numeric('max','Maximum price ($)')}
          {numeric('from','First model year')}{numeric('through','Last model year')}
          <label>State<select value={values.state} onChange={e => update({state:e.target.value})}>
            <option value="">All states</option>{states.map(s => <option key={s.code} value={s.code}>{s.name}</option>)}
          </select></label>
          <label>Posted<select value={values.days ?? ''} onChange={e => update({days:Number(e.target.value) || null})}>
            <option value="">Any time</option><option value="1">Last 24 hours</option>
            {[3,7,30].map(n => <option key={n} value={n}>Last {n} days</option>)}
          </select></label>
          <label className="cb-wide">Seller’s description<select value={values.condition}
            onChange={e => update({condition:e.target.value as Criteria['condition']})}>
            <option value="driving">Running and driving</option>
            <option value="running">Running, driving unconfirmed is OK</option>
            <option value="any">Any description</option>
          </select></label>
          <label className="cb-wide">Listed on<select value={values.source} onChange={e => update({source:e.target.value as Criteria['source']})}>
            <option value="both">Craigslist and Facebook Marketplace</option>
            <option value="craigslist">Craigslist</option><option value="facebook_marketplace">Facebook Marketplace</option>
          </select></label>
          <label className="cb-wide cb-check"><input type="checkbox" checked={values.excludeWork}
            onChange={e => update({excludeWork:e.target.checked})} />Hide identified repairs and parts ads</label>
          <label className="cb-wide cb-check"><input type="checkbox" checked={values.photos}
            onChange={e => update({photos:e.target.checked})} />Require a cover photo</label>
          {problem && <p className="cb-wide" role="alert">{problem}</p>}
        </div>
        <footer><button type="button" onClick={() => {setValues(reset); setProblem(null);}}>Reset</button>
          <button type="submit" className="cb-action">Show listings</button></footer>
      </form>
    </dialog>
  </>;
}
