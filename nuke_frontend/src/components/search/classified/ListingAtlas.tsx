import { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { ChevronLeft, ChevronRight } from 'lucide-react';
import { stateShapes, northing } from '../../map/stateShapes';
import { states } from '../../map/listingQuery';
import { publicIdentity } from '../../../lib/publicCopy';
import { price, type Listing } from './criteria';

const usa = [-125,northing(50),59,northing(24)-northing(50)];
const places = new Map(states.map(s => [s.code,s.name]));
type Point = { x:number; y:number; row:Listing };
const point = (r:Listing): Point[] => r.latitude != null && r.longitude != null &&
  Math.abs(r.latitude) < 85 && Math.abs(r.longitude) <= 180
  ? [{x:Number(r.longitude),y:northing(r.latitude),row:r}] : [];

// Zoom to the selected state's listing positions. Display the reported
// place only, never exact coordinates or turn-by-turn directions.
function frame(points: Point[], focus: string) {
  if (!focus || !points.length) return usa;
  const xs = points.map(p=>p.x), ys = points.map(p=>p.y);
  const x = (Math.min(...xs)+Math.max(...xs))/2, y = (Math.min(...ys)+Math.max(...ys))/2;
  const w = Math.max(4, (Math.max(...xs)-Math.min(...xs))*1.36, (Math.max(...ys)-Math.min(...ys))*2.2);
  return [x-w/2,y-w*0.32,w,w*0.64];
}

export default function ListingAtlas({rows,total,state,onState}: {
  rows:Listing[]; total:number; state:string; onState:(state:string)=>void;
}) {
  const {data: shapes,isError,refetch} = useQuery({queryKey:['classified-states'],queryFn:stateShapes,staleTime:Infinity,retry:1});
  const [picked,setPicked] = useState('');
  const counts = useMemo(() => {
    const m = new Map<string,number>();
    for (const r of rows) if (r.state) m.set(r.state,(m.get(r.state) ?? 0)+1);
    return [...m].sort((a,b)=>b[1]-a[1] || a[0].localeCompare(b[0]));
  },[rows]);
  const all = useMemo(()=>rows.flatMap(point),[rows]);
  const [left,top,width,height] = frame(all,state);
  const scale = width/380;
  const pins = all.filter(p=>p.x>=left&&p.x<=left+width&&p.y>=top&&p.y<=top+height);
  const i = Math.max(0,pins.findIndex(p=>p.row.listing_event_id===picked));
  const selected = pins[i];
  const move = (inc:number)=>setPicked(pins[(i+inc+pins.length)%pins.length].row.listing_event_id);
  const focus = (r:Listing) => {
    const target = document.getElementById('ad-' + r.listing_event_id);
    target?.scrollIntoView({block:'center'});
    target?.querySelector('a')?.focus({preventScroll:true});
  };
  return <section className="cb-atlas" aria-label="Map of this search">
    <div className="cb-area-list">
      {state && <button onClick={()=>onState('')}><ChevronLeft size={14}/>All states</button>}
      {counts.map(([code,n])=><button key={code} aria-pressed={code===state} onClick={()=>onState(code===state?'':code)}>
        {places.get(code) ?? code} <b>{n}</b></button>)}
    </div>
    {isError ? <p>Map unavailable. <button onClick={()=>void refetch()}>Retry</button></p>
      : !shapes ? <p role="status">Loading state outlines…</p>
        : <div className="cb-map">
          <svg role="group" aria-label="Approximate listing locations" viewBox={[left,top,width,height].join(' ')}>
            {shapes.map(shape=><path key={shape.key} d={shape.path} fillRule="evenodd"
              className={shape.key===state ? 'cb-map-active' : undefined}
              onClick={()=> {if (!state && counts.some(([c])=>c===shape.key)) onState(shape.key);}}>
              <title>{shape.name}</title>
            </path>)}
            {pins.map((p,n)=> <g key={p.row.listing_event_id} role="button" className="cb-pin"
              aria-label={publicIdentity(p.row) + ' · ' + [p.row.city,p.row.state,price(p.row.display_price)].filter(Boolean).join(' ')}
              tabIndex={0} transform={'translate(' + p.x + ' ' + p.y + ')'}
              onClick={()=>setPicked(p.row.listing_event_id)}
              onKeyDown={e=>{ if(e.key==='Enter'||e.key===' '){e.preventDefault();setPicked(p.row.listing_event_id);} }}>
              <circle r={10*scale} fill="transparent"/>
              <circle className="cb-pin-dot" r={(i===n?5:3.2)*scale} strokeWidth={scale}/>
            </g>)}
            {selected && <g pointerEvents="none">
              <circle r={5*scale} cx={selected.x} cy={selected.y} className="cb-current" strokeWidth={1.7*scale}/>
              <text x={Math.min(left+width-59*scale,Math.max(left+59*scale,selected.x))} textAnchor="middle"
                y={selected.y+(selected.y-top>20*scale?-10:18)*scale} fontSize={12*scale} strokeWidth={3*scale}>
                {selected.row.city || selected.row.state} · {price(selected.row.display_price)}
              </text>
            </g>}
          </svg>
          <small>{pins.length} of {total} mapped · Approximate locations</small>
        </div>}
    {selected && <div className="cb-map-pick">
      <button onClick={()=>move(-1)} disabled={pins.length<2} aria-label="Previous map listing"><ChevronLeft size={18}/></button>
      <button className="cb-map-result" onClick={()=>focus(selected.row)}>
        <strong>{publicIdentity(selected.row)}</strong><span>{[selected.row.city,selected.row.state].filter(Boolean).join(', ')} · {price(selected.row.display_price)} ↓</span>
      </button>
      <button onClick={()=>move(1)} disabled={pins.length<2} aria-label="Next map listing"><ChevronRight size={18}/></button>
    </div>}
    {rows.length<total && <p>Showing the {rows.length} loaded listings. Load more below or choose a state.</p>}
    {!selected && <p>Choose a state or browse the listings below. Some locations are missing or outside this view.</p>}
  </section>;
}
