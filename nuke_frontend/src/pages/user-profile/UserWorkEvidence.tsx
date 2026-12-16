// An owner can keep a question and pivot the same evidence between subjects.
// The database decides membership, date boundaries and what evidence is missing.
import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import PrefetchLink from '../../components/PrefetchLink';
import { Text, plural, day } from '../../kit';
import {
  changeQuestion, compareAnswers, compareLabels, compareSources, definition, describe, grains, photoURL, recordAnswer, reopenStep, selectYear, withinMatches,
  type Focus, type Grain, type Photo, type Question, type Step, type WorkAnswer,
} from '../stacks/workEvidence';
import { readPictures, readWorkEvidence } from '../stacks/workEvidenceReader';
import './userWorkEvidence.css';

const deviceZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
const defaultQuestion = (): Question => {
  // Match the existing private work summary until the person changes calendars.
  const zone='America/Los_Angeles';
  const today=new Intl.DateTimeFormat('sv-SE',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  return {
    grain: 'day', zone, from: '2000-01-01', to: today,
    include_endpoints:true, routes: [['photo:any']],
  };
};
const labels: Record<Grain,string> = {
  image: 'In one photo', day: 'On one day', vehicle_day: 'Same vehicle and day', vehicle: 'On one vehicle',
};
const dateLabel = (t: string, zone: string, clock = false) => new Date(t).toLocaleString('en-US', {
  timeZone: zone, month: 'short', day: 'numeric', year: 'numeric', ...(clock ? { hour: 'numeric', minute: '2-digit' } : {}),
});
const vehicleName = (picture: Photo | undefined) => [picture?.vehicles?.year, picture?.vehicles?.make,
  picture?.vehicles?.model].filter(Boolean).join(' ');
const routeLabel = (keys: string[]) => keys.map(describe).join(' + ');
const recipeLabel = (step:Step) => step.routes.map(routeLabel).join(' or ');

function usePictures(owner: string, ids: string[]) {
  return useQuery({
    queryKey: ['work-pictures', owner, ids],
    queryFn: ({ signal }) => readPictures(owner, ids, signal),
    enabled: ids.length > 0, retry: false, gcTime: 0, staleTime: 0,
  });
}

function Picture({ photo, label, large = false }: { photo?: Photo; label: string; large?: boolean }) {
  const [failed, setFailed] = useState(false);
  const primary = photoURL(large ? photo?.image_url : photo?.thumbnail_url);
  const fallback = photoURL(large ? photo?.thumbnail_url : photo?.image_url);
  const url = failed ? fallback : primary ?? fallback;
  const [broken, setBroken] = useState(false);
  if (!url || broken) return <span className="we-no-image"><Text role="caption">{broken ? 'Open original' : 'No preview'}</Text></span>;
  return <img loading="lazy" src={url} alt={label} width={large ? 480 : 80} height={large ? 320 : 60}
    referrerPolicy="no-referrer" onError={() => failed ? setBroken(true) : setFailed(true)} />;
}

function Criteria({ value, answer, change }: {
  value: Question; answer?: WorkAnswer; change: (q: Question) => void;
}) {
  const [term, setTerm] = useState('');
  const [route, setRoute] = useState(0);
  const active = Math.min(route, value.routes.length);
  const row = value.routes[active] ?? [];
  const selected = row.filter(k => k !== 'photo:any');
  const search = term.trim().toLowerCase();
  const options = answer?.conditions.filter(o => o.k !== 'photo:any' && !row.includes(o.k)
    && (!search || `${o.k} ${describe(o.k)}`.toLowerCase().includes(search))) ?? [];
  const toggle = (num: number, key: string) => {
    const next = changeQuestion(value,num,key);
    setTerm(''); setRoute(Math.min(num, next.routes.length - 1)); change(next);
  };
  return <div className="we-criteria">
    <Text role="label" as="label">Match together
      <select value={value.grain} onChange={e => change({ ...value, grain: e.target.value as Grain })}>
        {Object.keys(labels).map(k => <option key={k} value={k}>{labels[k as Grain]}</option>)}
      </select>
    </Text>
    <div className="we-dates">{(['from','to'] as const).map(field =>
      <Text key={field} role="label" as="label">{field === 'from' ? 'From' : 'Through'}
        <input type="date" min="0001-01-01" max="9999-12-30" value={value[field]}
          onChange={e => change({ ...value, [field]: e.target.value })} />
      </Text>)}</div>
    <Text role="label" as="label">Calendar
      <select value={value.zone} onChange={e => change({ ...value, zone:e.target.value })}>
        {[...new Set([deviceZone(), 'UTC', 'America/Los_Angeles', value.zone])].map(z => <option key={z}>{z}</option>)}
      </select>
    </Text>
    <Text role="label" as="label">Evidence
      <select value={value.include_endpoints?'all':'labels'} onChange={e=>change({...value,include_endpoints:e.target.value==='all'})}>
        <option value="all">Work labels and session photos</option>
        <option value="labels">Work labels only</option>
      </select>
    </Text>
    {value.vehicle_id && <button className="we-pill" type="button" onClick={() => change({ ...value, vehicle_id:undefined })}>One vehicle · Show all ×</button>}
    {value.routes.map((keys, n) => <div key={n} className="we-route" data-active={active === n}>
      {value.routes.length > 1 && <button type="button" className="we-choice" onClick={() => setRoute(n)} aria-pressed={active === n}>
        <Text role="label">{n ? 'Or · ' : ''}Group {n+1} {n === active ? ' · editing' : ''}</Text>
      </button>}
      {keys.map(k => k === 'photo:any' ? <Text key={k} role="body">{value.within?.length ? 'All photos carried forward' : 'All eligible photos'}</Text> :
        <button type="button" key={k} className="we-pill" title={k} aria-label={`Remove ${describe(k)}`}
          onClick={() => toggle(n,k)}>{describe(k)} ×</button>)}
    </div>)}
    {active === value.routes.length
      ? <button type="button" className="we-action" onClick={() => setRoute(0)}>Adding an alternative · Cancel</button>
      : value.routes.length < 8 && value.routes[0][0] !== 'photo:any' &&
      <button type="button" className="we-action" onClick={() => { setRoute(value.routes.length); setTerm(''); }}>+ Add an alternative</button>}
    <Text role="label" as="label">{!row.length ? 'Start another group' : selected.length ? 'Also require' : 'Look for'}
      <input type="search" placeholder="Skill, activity or session" value={term} onChange={e => setTerm(e.target.value)} />
    </Text>
    {answer && <div className="we-choices">
      {options.slice(0,search ? 50 : 8).map(o => <button key={o.k} type="button" disabled={selected.length >= 8}
        title={o.k} onClick={() => toggle(active,o.k)}>
        <Text role="body">{describe(o.k)}</Text>
        <Text role="measure" dense>{answer.coverage.supported===answer.coverage.subjects ? o.subjects.toLocaleString() :
          `${o.among_matches.toLocaleString()} / ${o.subjects.toLocaleString()}`}</Text>
      </button>)}
      {!options.length && <Text role="caption">No other labels in this selection.</Text>}
      {!!options.length && <Text role="caption" as="p">{answer.coverage.supported===answer.coverage.subjects
        ? `Number of ${grains[answer.grain].toLowerCase()} with each label.` : 'In your matches / in the full selection.'}
        {' '}{options.length > (search ? 50 : 8) && 'Type to narrow the list.'}</Text>}
    </div>}
  </div>;
}

function Evidence({ userId, answer, back, move, change, witness }: {
  userId: string; answer: WorkAnswer; back: () => void; move: (where: Focus,id?:string) => void;
  change: (q: Question, where?:Focus, gaps?:boolean) => void; witness?:string;
}) {
  const d = answer.detail;
  const read = usePictures(userId, [...new Set(d?.sources.map(s => s.image_id) ?? [])]);
  const q = { from:answer.from,to:answer.to,zone:answer.zone,grain:answer.grain,routes:answer.routes,
    include_endpoints:answer.include_endpoints,within:answer.within,vehicle_id:answer.vehicle_id ?? undefined };
  return <div className="we-detail">
    <button className="we-action" type="button" onClick={back}>← Back to results</button>
    {!d ? <Text role="body" as="p">This group is no longer available.</Text> : <>
      <Text role="measure" as="h3">{d.verdict.state === 'supported' ? 'Why it matched' : 'What’s missing'}</Text>
      {d.verdict.routes.map(r => <div key={r.n} className="we-reason">
        {d.verdict.routes.length > 1 && <Text role="label">Group {r.n}</Text>}
        {r.met.map(k=>{
          const item=d.proof.find(p=>p.k===k);
          if (!item || k==='photo:any') return <Text key={k} role="body" as="p">{describe(k)}</Text>;
          return <button type="button" className="we-action we-proof" key={k}
            onClick={()=>move({subject:d.subject,offset:40*Math.floor(item.position/40)},item.witness_id)}>
            {describe(k)} · {plural(item.photos,'photo')} ↓
          </button>;
        })}
        {r.missing.length > 0 && <Text role="body" as="p">Missing · {routeLabel(r.missing)}</Text>}
      </div>)}
      <Text role="caption" as="p">This group includes all eligible photos in scope. A shared date and vehicle give context. Only a direct photo reference identifies a session start or end. Sessions can be inferred.</Text>
      {read.isError && <button type="button" className="we-action" onClick={() => void read.refetch()}>Retry photos</button>}
      {witness && !d.sources.some(s=>s.witness_id===witness) &&
        <Text role="body" as="p">The source list changed. Select the condition again to find its current support.</Text>}
      {d.sources.map(s => {
        const candidate = read.data?.get(s.image_id);
        const picture = !read.isError && candidate?.vehicle_id === s.vehicle_id ? candidate : undefined;
        const url = photoURL(picture?.image_url);
        const stamp = dateLabel(s.taken_at,answer.zone,true);
        const image = <Picture photo={picture} label={stamp} large key={url} />;
        return <article className="we-source" key={s.witness_id} tabIndex={-1} data-selected={s.witness_id===witness}>
          {s.witness_id===witness && <Text role="label">Supporting photo · {s.ordinal+1} of {d.readings}</Text>}
          {url ? <a href={url} target="_blank" rel="noopener noreferrer" aria-label={`Open photo from ${stamp}`}>{image}</a> : image}
          <Text role="measure" as="h4">{stamp}</Text>
          {!s.reading_id && <Text role="body" as="p">Linked by a session · No eligible work label</Text>}
          {!picture && !read.isPending && <Text role="caption" as="p">Photo unavailable or changed.</Text>}
          {s.vehicle_id && <div className="we-vehicle">
            <PrefetchLink to={`/vehicle/${s.vehicle_id}`} target="_blank" rel="noopener noreferrer">{vehicleName(picture) || 'Open linked vehicle'} ↗</PrefetchLink>
            {!q.vehicle_id && <button type="button" className="we-action" onClick={() => change({ ...q,vehicle_id:s.vehicle_id! })}>Only this vehicle</button>}
          </div>}
          {q.within?.map((stage,i) => <button type="button" className="we-action" key={i}
            onClick={()=>change(reopenStep(q,i),{subject:s.dimensions[stage.grain]!,offset:0},stage.carry==='one_missing')}>
            {stage.carry==='one_missing' ? 'What was missing at step' : 'Why this photo passed step'} {i+1} · {labels[stage.grain]} ↗
          </button>)}
          <div className="we-tags">{s.keys.filter(k=>k !== 'photo:any' && k !== 'link:vehicle').map(k =>
            <button type="button" key={k} className="we-pill" title={`Find other matches for ${k}`}
              onClick={() => change({ ...q, routes:[[k]] })}>{describe(k)}</button>)}</div>
          <details>
            <summary><Text role="caption">Source and session links</Text></summary>
            {s.reading_id && <Text role="caption" as="p">{s.pass} · Level {s.analysis_tier} · Read {day(s.analyzed_at)} · Filed {day(s.recorded_at)}</Text>}
            <Text role="caption" as="p">Photo {s.image_id}</Text>
            {s.reading_id && <Text role="caption" as="p">Reading {s.reading_id}</Text>}
            {s.sessions.map(r => <Text role="caption" as="p" key={r.id + r.kind}>{describe(r.kind)} · {day(r.date)} · {r.type?.replaceAll('_',' ')} · {r.id}</Text>)}
          </details>
        </article>;
      })}
      <div className="we-paging">
        {d.offset>0 && <button type="button" onClick={() => move({ subject:d.subject, offset: Math.max(0,d.offset-40) })}>Previous readings</button>}
        <Text role="caption">{d.offset + d.sources.length} of {d.readings} sources</Text>
        {d.offset + d.sources.length < d.readings && <button type="button" onClick={() => move({ subject:d.subject, offset:d.offset+40 })}>More readings</button>}
      </div>
    </>}
  </div>;
}
type Changes = ReturnType<typeof compareAnswers>;
type ListPage = { gaps:boolean; start:number; difference?:boolean };
function Matches({ owner, answer, changes, open, current, turn, narrow, follow, year, basis, inspect }: {
  owner:string; answer:WorkAnswer; changes:Changes; open:(id:string)=>void;
  current:ListPage; turn:(next:ListPage)=>void; narrow:(grain:Grain)=>void; follow:(key:string)=>void;
  year:(n:number)=>void;
  inspect:(key:'photo:work'|'link:vehicle')=>void;
  basis?:ReturnType<typeof recordAnswer>;
}) {
  const {gaps,start}=current;
  const setStart=(next:number)=>turn({gaps,start:next,difference:current.difference});
  const [grain,setGrain]=useState<Grain>(answer.grain==='image' ? 'day':'image');
  const comparison=basis && compareSources(basis,answer);
  const delta=comparison || changes;
  const additions=new Set(delta?.entered),revisions=new Set(delta?.revised);
  const changed=additions.size+revisions.size;
  const list = gaps ? answer.near : current.difference && changed ?
    answer.matches.filter(m=>additions.has(m.subject)||revisions.has(m.subject)) : answer.matches;
  const offset = Math.min(start, Math.max(Math.floor((list.length-1)/10)*10,0));
  const page = list.slice(offset,offset+10);
  const pictures = usePictures(owner, page.map(m => m.latest));
  const c = answer.coverage;
  const all = answer.routes.length===1 && answer.routes[0].length===1 && answer.routes[0][0]==='photo:any';
  const overview = !answer.within?.length && all;
  const title = grains[answer.grain].toLowerCase();
  const select = (near:boolean) => turn({gaps:near,start:0});
  const endpoints = answer.conditions.filter(o => o.opens || o.relies_on);
  const comparisons=compareLabels(answer);
  return <>
    <div className="we-numbers" role="group" aria-label="View results">
      {all ? <div className="we-total">
        <Text role="figure">{c.supported.toLocaleString()}</Text>
        <Text role="body">{answer.grain==='image' ? 'photos in this selection' : `${title} with photos`}</Text>
      </div> : <button type="button" aria-pressed={!gaps} onClick={() => select(false)}>
        <Text role="figure">{c.supported.toLocaleString()}</Text><Text role="body">of {c.subjects.toLocaleString()} {title} match</Text>
      </button>}
      {overview && c.endpoint_only>0 ? <button type="button" className="we-shortcut" onClick={()=>inspect('photo:work')}>
        <Text role="figure">{c.endpoint_only.toLocaleString()}</Text><Text role="body">session photos without work labels →</Text>
      </button> : !all && <button type="button" aria-pressed={gaps} onClick={() => select(true)}>
        <Text role="figure">{answer.near.length.toLocaleString()}</Text><Text role="body">missing one condition</Text>
      </button>}
    </div>
    {delta && <div className="we-reason">
      {comparison && <Text role="label" as="p">{answer.include_endpoints?'Adding':'Removing'} session-only photos
        {' · '}{comparison.from_photos.toLocaleString()} → {c.included_photos.toLocaleString()} photos
        {' · '}{comparison.from_count} → {c.supported} matches</Text>}
      <Text role="body" as="p" aria-label={comparison?'Difference between sources':'Changes since last read'}>
        {additions.size} new · {revisions.size} changed · {delta.left} no longer match
      </Text>
      {changed>0 && <button className="we-action" type="button" aria-pressed={!!current.difference}
        onClick={()=>turn({gaps:false,start:0,difference:!current.difference})}>
        {current.difference?'Show every match':'Show new and changed matches'}
      </button>}
    </div>}
    <Text role="caption" as="p">{c.included_photos!==c.photos && `${c.included_photos.toLocaleString()} of `}{c.photos.toLocaleString()} eligible photos.
      {(!overview || !c.unlinked) && ` ${c.unlinked.toLocaleString()} without an accepted vehicle link.`}
      {' '}Across the range, {c.labeled_photos.toLocaleString()} have work labels{!overview && answer.include_endpoints && ` and ${c.endpoint_only.toLocaleString()} come from session links alone`}.
      {c.last_analysis && ` Last work analysis ${dateLabel(c.last_analysis,answer.zone)}.`}</Text>
    {overview && c.unlinked>0 && <button type="button" className="we-action" onClick={()=>inspect('link:vehicle')}>
      {c.unlinked.toLocaleString()} without an accepted vehicle link →
    </button>}
    {!gaps && (c.withdrawn>0 || c.review>0) && <details>
      <summary><Text role="caption">Which vehicle links were left out?</Text></summary>
      <Text role="body" as="p">{c.review} await review and {c.withdrawn} were withdrawn. These photos can still appear by day or photo. Vehicle results include approved links and earlier records that predate review.</Text>
    </details>}
    {!gaps && !!answer.years.length && <details className="we-years">
      <summary><Text role="body">Browse years · {answer.years[0].year}{answer.years.length>1 ? `–${answer.years[answer.years.length-1].year}` : ''}</Text></summary>
      <Text role="caption" as="p">Each year shows photos in matching groups, all eligible photos and work labels. Session counts use the recorded session date. A session can exist without a linked photo.</Text>
      {answer.years.map(y=><button type="button" className="we-year" key={y.year} onClick={()=>year(y.year)}
        disabled={answer.from.startsWith(String(y.year)) && answer.to.startsWith(String(y.year))}>
        <Text role="measure" dense>{y.year}</Text>
        <span>
          <Text role="body">{y.photos ? `${y.matched.toLocaleString()} of ${plural(y.photos,'photo')} in matches` : 'No eligible photo'}</Text>
          <Text role="caption">{plural(y.labeled,'labeled photo')} · {plural(y.sessions,'recorded session')}</Text>
        </span>
      </button>)}
    </details>}
    {(gaps ? answer.near.length>0 : c.supported>0) && answer.stages.length<4 && <div className="we-narrow">
      <select aria-label={gaps?'Regroup photos from gaps by':'Regroup matching photos by'} value={grain} onChange={e=>setGrain(e.target.value as Grain)}>
        {Object.keys(grains).map(k=><option key={k} value={k}>{grains[k as Grain]}</option>)}
      </select>
      <button type="button" onClick={()=>narrow(grain)}>{gaps?'Explore these gaps':'Explore within matches'} →</button>
    </div>}
    {!gaps && comparisons.length>0 && <details>
      <summary><Text role="body">What stands out in these matches?</Text></summary>
      <Text role="caption" as="p">Largest differences in label frequency, compared with the remaining {title}. Select a label to find it inside these matches.</Text>
      {comparisons.slice(0,5).map(row=><button type="button" className="we-contrast" key={row.key} disabled={answer.stages.length>=4}
        onClick={()=>follow(row.key)}>
        <Text role="body">{describe(row.key)}</Text>
        <Text role="caption">{row.inside} of {row.total} here · {row.rest} of {row.other} elsewhere</Text>
      </button>)}
    </details>}
    {gaps && endpoints.some(o => o.opens>0) && <div className="we-reason">
      <Text role="label">What could change the result</Text>
      {endpoints.filter(o=>o.opens>0).map(o=><Text key={o.k} role="body" as="p">{describe(o.k)} · {o.opens} more matches if supported</Text>)}
      <Text role="caption">Alternatives may overlap.</Text>
    </div>}
    {!gaps && endpoints.some(o => o.relies_on>0 && o.k!=='photo:any') && <details>
      <summary><Text role="caption">Which evidence matters?</Text></summary>
      {endpoints.filter(o=>o.relies_on>0).map(o=><Text role="body" as="p" key={o.k}>{describe(o.k)} · required by {o.relies_on} of {c.supported} matches</Text>)}
    </details>}
    {pictures.isError && <button type="button" className="we-action" onClick={()=>void pictures.refetch()}>Retry previews</button>}
    {page.map(m => {
      const currentPhoto = pictures.isError ? undefined : pictures.data?.get(m.latest);
      const photo = m.vehicle_id && currentPhoto?.vehicle_id!==m.vehicle_id ? undefined : currentPhoto;
      const car = m.vehicle_id && photo?.vehicle_id===m.vehicle_id ? vehicleName(photo) : '';
      const date = dateLabel(m.last_at,answer.zone,answer.grain==='image');
      const badge = additions.has(m.subject) ? 'New · ' : revisions.has(m.subject) ? 'Changed · ' : '';
      return <button className="we-group" key={m.subject} type="button" onClick={()=>open(m.subject)}>
        <Picture photo={photo} label="" key={photo?.id}/>
        <span>
          <Text role="entity" dense>{badge}{answer.grain==='vehicle' ? car || 'Linked vehicle' : date}</Text>
          <Text role="caption">{answer.grain==='vehicle' ? dateLabel(m.first_at,answer.zone) + ' – ' + date :
            car || (m.vehicle_id ? 'Linked vehicle' : answer.grain==='image' ? 'Unlinked' : 'Across the day')} · {plural(m.n,'photo')}</Text>
          {m.opens_with && <Text role="caption">Missing · {m.opens_with.map(describe).join(' or ')}</Text>}
        </span>
        <span aria-hidden="true">›</span>
      </button>;
    })}
    {!page.length && <Text role="body" as="p">{!c.photos ? 'No eligible photos in this range.' :
      gaps ? 'No groups are one condition away.' : 'No matches. Try a broader grouping or remove a condition.'}</Text>}
    {list.length>10 && <div className="we-paging">
      <button type="button" disabled={!offset} onClick={()=>setStart(offset-10)}>Previous</button>
      <Text role="caption">{offset+1}–{offset+page.length} of {list.length}</Text>
      <button type="button" disabled={offset+page.length>=list.length} onClick={()=>setStart(offset+10)}>Next</button>
    </div>}
  </>;
}

type Place = ListPage & {q:Question; focus?:Focus; witness?:string; listY:number; detailY:number};
const startAt = (q:Question,focus?:Focus): Place => ({ q,focus,gaps:false,start:0,listY:0,detailY:0 });
type Kept = { q:Question; reference:ReturnType<typeof recordAnswer> };

function Investigation({ owner, close, kept, keep }: {
  owner:string; close:()=>void; kept?:Kept; keep:(k?:Kept)=>void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [trail,setTrail] = useState<Place[]>(()=>[startAt(kept?.q??defaultQuestion())]);
  const here=trail[trail.length-1];
  const {q,focus}=here;
  const [draft,setDraft] = useState(q);
  const [editing,setEditing] = useState(false);
  const [reset,setReset] = useState(0);
  const [changes,setChanges] = useState<Changes>(null);
  const [basis,setBasis] = useState<ReturnType<typeof recordAnswer>>();
  const previous = useRef(kept?.reference);
  const dirty = definition(q) !== definition(draft);
  const keeping = kept && definition(kept.q)===definition(q);
  const problem = !draft.from || !draft.to || draft.from>draft.to || draft.from<'0001-01-01' || draft.to>'9999-12-30';
  const read = useQuery({
    queryKey:['work-conditions',owner,definition(q),focus],
    queryFn:({signal})=>readWorkEvidence(owner,q,focus,signal),
    gcTime:0, retry:false, staleTime:0, refetchOnWindowFocus:true,
  });
  const result = read.isError ? undefined : read.data;
  const ready = !!result;
  const content = useRef<HTMLDivElement>(null);
  useEffect(()=>{
    const el = dialog.current;
    el?.showModal();
    return () => { el?.close(); };
  },[]);
  useEffect(()=>{
    if (!result) return;
    if (previous.current) {
      const delta = compareAnswers(previous.current,result);
      if (!delta || delta.entered.length || delta.revised.length || delta.left || !focus) setChanges(delta);
    }
    previous.current=recordAnswer(result);
  },[result,focus]);
  // Restore position after the newly requested group is present. A refresh
  // should preserve the current reading position, even on a narrow phone.
  useLayoutEffect(()=>{
    if (!content.current || editing || !ready) return;
    const source=content.current.querySelector<HTMLElement>('.we-source[data-selected=true]');
    if (source && here.detailY===0) {
      source.scrollIntoView({block:'start'});source.focus({preventScroll:true});
    } else content.current.scrollTop=focus ? here.detailY : here.listY;
  },[here,ready,editing,focus]);
  const position=()=>content.current?.scrollTop??0;
  const remember=()=>focus ? {...here,detailY:position()} : {...here,listY:position()};
  const replace=(next:Place)=>setTrail(t=>[...t.slice(0,-1),next]);
  const move=(where?:Focus,witness?:string)=>replace({...remember(),focus:where,witness,detailY:0});
  const cancel=()=>{
    if (!editing) replace(remember());
    setDraft(q); setEditing(false); setReset(n=>n+1);
  };
  const apply = (next:Question,where?:Focus,gaps=false) => {
    setBasis(result && q.include_endpoints!==next.include_endpoints &&
      definition({...q,include_endpoints:next.include_endpoints})===definition(next) ? recordAnswer(result) : undefined);
    if (definition(q)!==definition(next)) {
      previous.current=kept && definition(kept.q)===definition(next) ? kept.reference : undefined;
      const last=editing?here:remember();
      setTrail(t=>[...t.slice(-19,-1),last,{...startAt(next,where),gaps}]);
    } else replace({...startAt(next,where),gaps});
    setDraft(next); setEditing(false); setChanges(null);
  };
  const undo = () => {
    if (trail.length<2) return;
    const prior=trail[trail.length-2];
    previous.current=kept && definition(kept.q)===definition(prior.q) ? kept.reference : undefined;
    setDraft(prior.q); setTrail(t=>t.slice(0,-1)); setEditing(false); setChanges(null); setBasis(undefined);
  };
  const keepDefinition=()=>{
    if (keeping) keep();
    else if (result) keep({q,reference:recordAnswer(result)});
  };
  return <dialog className="we-dialog" ref={dialog} onCancel={e=>{
    if (editing || focus) { e.preventDefault(); if(editing)cancel();else move(); }
    else close();
  }} aria-label="Explore work in photos">
    <div className="we-head">
      <div>
        <Text role="entity" as="h2">Work in photos</Text>
        <Text role="caption">Private · {q.zone.replaceAll('_',' ')}</Text>
      </div>
      <button type="button" className="we-edit" onClick={()=>{ if(editing)cancel();else {replace(remember());setEditing(true);} }}>
        {editing?'Results':'Edit question'}
      </button>
      <button type="button" onClick={close}>Close</button>
    </div>
    <div className="we-body" data-edit={editing}>
      <div className="we-side">
        {!!q.within?.length && <Text role="caption" as="p">Dates, calendar, sources and vehicle apply to every step.</Text>}
        <Criteria key={definition(q)+reset} value={draft} answer={result} change={setDraft}/>
        {problem && <Text role="caption" as="p">Choose a valid date range.</Text>}
        <div className="we-actions">
          <button type="button" className="we-apply" disabled={problem || read.isFetching}
            onClick={()=>{if(dirty)apply(draft);else { setEditing(false); void read.refetch(); }}}>{dirty ? 'Apply' : 'Refresh'}</button>
          {dirty && <button type="button" onClick={cancel}>Cancel</button>}
          <button type="button" onClick={()=>apply(defaultQuestion())}>Reset</button>
        </div>
      </div>
      <div className="we-results" ref={content} aria-live="polite" aria-busy={read.isFetching}>
        {trail.length>1 && <button type="button" className="we-action we-back" onClick={undo}>← Previous question</button>}
        {q.within?.map((s,i)=>{
          const stage=result?.stages[i];
          const gaps=s.carry==='one_missing';
          return <button type="button" key={i} className="we-step" onClick={()=>apply(reopenStep(q,i),undefined,gaps)}>
            <Text role="label">Step {i+1} · {labels[s.grain]}{gaps?' · Missing one condition':''}</Text>
            <Text role="body">{recipeLabel(s)}</Text>
            {stage && <Text role="caption">{stage.selected} of {stage.subjects} {gaps?'one condition away':'matched'} · {plural(stage.retained,'source')} carried forward</Text>}
          </button>;
        })}
        <div className="we-summary">
          <div>
            <Text role="label">{q.within?.length ? `Step ${q.within.length+1} · `:''}{labels[q.grain]}{q.vehicle_id?' · One vehicle':''}</Text>
            <Text role="entity" dense>{recipeLabel(q)}</Text>
          </div>
          {result && <button type="button" onClick={keepDefinition} aria-pressed={!!keeping}>
            {keeping?'Forget':kept?'Replace kept question':'Keep question'}
          </button>}
        </div>
        {keeping && <Text role="caption" as="p">Kept while this profile stays open. Reopening checks for changes.</Text>}
        {dirty && <Text role="caption" as="p">Apply your changes to update these results.</Text>}
        {read.isFetching && <Text role="body" as="p">Checking the recorded evidence…</Text>}
        {read.isError && <div><Text role="body" as="p">{(read.error as {code?:string})?.code==='54000'
          ? 'This period has more than 8,192 readings. Choose a shorter period.'
          : 'Couldn’t load your work history.'}</Text>
          <button type="button" onClick={()=>void read.refetch()}>Try again</button></div>}
        {result && <>
          {focus ? <Evidence userId={owner} answer={result} move={move} back={()=>move()} change={apply} witness={here.witness}/> :
            <Matches key={definition(q)} owner={owner} answer={result} changes={changes} current={here} basis={basis}
              turn={next=>replace({...here,...next,listY:0})} narrow={g=>apply(withinMatches(q,g,here.gaps))}
              year={year=>apply(selectYear(q,year))}
              inspect={key=>apply(withinMatches({...q,grain:'image',routes:[[key]]},'day',true))}
              follow={key=>apply({...withinMatches(q,q.grain),routes:[[key]]})}
              open={subject=>move({subject,offset:0})}/>}
          <div className="we-origin">
            <Text role="body" as="p">Missing a photo?</Text>
            <Text role="caption" as="p">An upload can be waiting for a vehicle, have only metadata or have no work label yet. The capture ledger shows what the phone sent and which sets need a decision.</Text>
            <PrefetchLink to="/capture/ledger" target="_blank" rel="noopener noreferrer">Open capture ledger ↗</PrefetchLink>
          </div>
          <Text role="caption" as="p">Checked {dateLabel(result.as_of,q.zone,true)}.
            {' '}Photo labels describe documented activity. They do not establish who performed it or how many hours were worked.</Text>
        </>}
      </div>
    </div>
  </dialog>;
}

function WorkDoor({ owner }: { owner:string }) {
  const [open,setOpen] = useState(false);
  const [kept,keep] = useState<Kept>();
  return <div className="we-door">
    <button className="we-trigger" type="button" onClick={()=>setOpen(true)} aria-haspopup="dialog">
      <span><Text role="entity" dense>{kept?'Resume work in photos':'Explore work in photos'}</Text>
        <Text role="caption">{kept ? recipeLabel(kept.q) : 'Find skills, activities and sessions across your history'}</Text></span>
      <span aria-hidden="true">›</span>
    </button>
    {open && <Investigation owner={owner} close={()=>setOpen(false)} kept={kept} keep={keep}/>}
  </div>;
}


export default function UserWorkEvidence({ userId, isOwnProfile }: { userId:string; isOwnProfile:boolean }) {
  return isOwnProfile && userId ? <WorkDoor key={userId} owner={userId}/> : null;
}
