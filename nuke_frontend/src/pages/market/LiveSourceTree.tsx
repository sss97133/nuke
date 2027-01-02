import { useEffect, useRef, useState } from 'react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { OrgLogo } from '../../components/common/OrgLogo';
import { Text } from '../../kit';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { sourceLogoInk } from './sourceLogoInk';
import {
  freshWords, openWords, priceWords, quietWords, readLiveListings, whenWords,
  type LiveGroup, type LiveListing, type LiveListings, type LiveSort, type LiveSource, type LiveTree,
} from './liveSourceTree';
import './LiveSourceTree.css';

// Kind of source, then source, then its makes and the listings open now. Owner, 2027-01-01: "All sources should be findable
// right? Like a tree down of all live sources of active listings". Every source is on the page at once; a source with nothing
// open stays findable under its kind, with the day it last listed.
const count = (n: number) => Math.round(n).toLocaleString('en-US');
const MAKES_SHOWN = 12;

function Listing({ row }: { row: LiveListing }) {
  const [failed, setFailed] = useState(false);
  const title = [row.year, row.make, row.model].filter(Boolean).join(' ');
  return <li className="live-tree__listing">
    <PrefetchLink to={`/vehicle/${encodeURIComponent(row.vehicleId)}`} className="live-tree__car">
      {row.imageUrl && !failed
        ? <img src={optimizeImageUrl(row.imageUrl, 'thumbnail') || row.imageUrl} alt="" width="96" height="72" loading="lazy" decoding="async" onError={() => setFailed(true)} />
        : <span className="live-tree__blank" aria-hidden="true" />}
      <span className="live-tree__words">
        <Text role="entity" dense className="live-tree__clip" title={title}>{title}</Text>
        <Text role="measure" dense>{priceWords(row)}</Text>
        <Text role="caption" className="live-tree__clip">{[row.preferred ? 'Preferred' : null, row.place, whenWords(row)].filter(Boolean).join(' · ')}</Text>
      </span>
    </PrefetchLink>
    {row.listingUrl && <a href={row.listingUrl} target="_blank" rel="noreferrer noopener" className="live-tree__out" aria-label={`Open the listing: ${title}`}>
      <Text role="label">Listing</Text></a>}
  </li>;
}

/** One source opened: its makes, and its listings a page at a time. Only the newest request may answer. */
function SourceListings({ source }: { source: LiveSource }) {
  const [make, setMake] = useState<string | null>(null);
  const [sort, setSort] = useState<LiveSort>(source.preferred > 0 ? 'preferred' : 'newest');
  const [allMakes, setAllMakes] = useState(false);
  const [read, setRead] = useState<LiveListings | null>(null);
  const [state, setState] = useState<'busy' | 'ready' | 'failed'>('busy');
  const asked = useRef(0);
  const load = (page: number, before: LiveListings | null) => {
    const mine = ++asked.current;
    setState('busy');
    readLiveListings(source.slug, make, sort, page).catch(() => null).then((next) => {
      if (asked.current !== mine) return;
      if (!next) { setState('failed'); return; }
      const held = new Set(before?.rows.map((r) => r.eventId));
      setRead(before ? { ...next, rows: [...before.rows, ...next.rows.filter((r) => !held.has(r.eventId))] } : next);
      setState('ready');
    });
  };
  // eslint-disable-next-line react-hooks/exhaustive-deps -- a new make or order starts again at page 1
  useEffect(() => { load(1, null); return () => { asked.current += 1; }; }, [source.slug, make, sort]);

  if (!read) return <div className="live-tree__open" aria-busy={state === 'busy'}>
    {state === 'failed'
      ? <span role="alert"><Text role="caption">These listings could not be read. </Text>
        <button type="button" className="live-tree__chip" onClick={() => load(1, null)}><Text role="label">Try again</Text></button></span>
      : <Text role="caption">Reading {source.name}…</Text>}
  </div>;
  const makes = allMakes ? read.makes : read.makes.slice(0, MAKES_SHOWN);
  const more = read.page * read.pageSize < read.total;
  return <div className="live-tree__open" aria-busy={state === 'busy'}>
    <div className="live-tree__chips" role="group" aria-label={`${source.name} by make`}>
      <button type="button" className="live-tree__chip" aria-pressed={make === null} onClick={() => setMake(null)}><Text role="label">All makes</Text></button>
      {makes.map((m) => <button key={m.make} type="button" className="live-tree__chip" aria-pressed={make === m.make} onClick={() => setMake(m.make)}>
        <Text role="label">{m.make} {count(m.n)}</Text></button>)}
      {read.makes.length > MAKES_SHOWN && <button type="button" className="live-tree__chip" aria-expanded={allMakes} onClick={() => setAllMakes((x) => !x)}>
        <Text role="label">{allMakes ? 'Fewer makes' : `${count(read.makes.length - MAKES_SHOWN)} more makes`}</Text></button>}
    </div>
    <div className="live-tree__bar">
      <Text role="caption">{count(read.total)} {make ?? ''} {read.total === 1 ? 'listing' : 'listings'} open</Text>
      {source.preferred > 0 && <label className="live-tree__order"><Text role="label">Order </Text>
        <select value={sort} onChange={(e) => setSort(e.target.value === 'newest' ? 'newest' : 'preferred')}>
          <option value="preferred">Preferred first</option><option value="newest">Newest first</option>
        </select></label>}
    </div>
    <ul className="live-tree__listings">{read.rows.map((r) => <Listing key={r.eventId} row={r} />)}</ul>
    {state === 'failed' && <span role="alert"><Text role="caption">The next listings could not be read.</Text></span>}
    {more && <button type="button" className="live-tree__chip" aria-disabled={state === 'busy'} onClick={() => { if (state !== 'busy') load(read.page + 1, read); }}>
      <Text role="label">{state === 'busy' ? 'Reading…' : 'More listings'}</Text></button>}
  </div>;
}

function Source({ source, open, onToggle }: { source: LiveSource; open: boolean; onToggle: () => void }) {
  const ink = sourceLogoInk(source.logoUrl);
  return <li className="live-tree__source">
    <button type="button" className="live-tree__row" aria-expanded={open} onClick={onToggle}>
      <span className="live-tree__twist" aria-hidden="true" />
      <span className="live-tree__mark"><OrgLogo logoUrl={source.logoUrl} businessType={source.businessType} businessName={source.name} size={16} maxWidth={44} variant="logo"
        className={`live-tree__logo${ink ? ` live-tree__logo--${ink}` : ''}`} /></span>
      <Text role="entity" dense className="live-tree__name">{source.name}</Text>
      <span className="live-tree__facts">
        <Text role="measure" dense>{openWords(source)}</Text>
        <Text role="caption" className={source.late ? 'live-tree__late' : undefined}>{[
          source.preferred > 0 ? `${count(source.preferred)} preferred` : null,
          source.undated > 0 ? (source.undated === source.upcoming ? 'sale day not recorded' : `${count(source.undated)} with no sale day recorded`) : null,
          freshWords(source) || null,
        ].filter(Boolean).join(' · ')}</Text>
      </span>
    </button>
    {open && <SourceListings source={source} />}
  </li>;
}

function Group({ group, openSource, onOpen }: { group: LiveGroup; openSource: string | null; onOpen: (slug: string | null) => void }) {
  const [open, setOpen] = useState(group.sources.length > 0);
  const [quiet, setQuiet] = useState(false);
  const n = group.sources.length;
  return <li className="live-tree__group">
    <button type="button" className="live-tree__row live-tree__row--group" aria-expanded={open} onClick={() => setOpen((x) => !x)}>
      <span className="live-tree__twist" aria-hidden="true" />
      <Text role="entity" dense className="live-tree__name">{group.label}</Text>
      <span className="live-tree__facts"><Text role="measure" dense>{count(group.live)}</Text>
        <Text role="caption">{n > 0 ? `${n} live ${n === 1 ? 'source' : 'sources'}` : 'none live'}</Text></span>
    </button>
    {open && <ul className="live-tree__sources">
      {group.sources.map((s) => <Source key={s.slug} source={s} open={openSource === s.slug} onToggle={() => onOpen(openSource === s.slug ? null : s.slug)} />)}
      {group.elsewhere.length > 0 && <li className="live-tree__aside"><Text role="caption">Their cars are open at an auction now, counted there: </Text>
        {group.elsewhere.map((s, i) => <Text key={s.slug} role="caption">{i > 0 ? ', ' : ''}<PrefetchLink to={`/sources/${encodeURIComponent(s.slug)}`}>{s.name}</PrefetchLink> {count(s.lots)}</Text>)}</li>}
      {group.quiet.length > 0 && <li className="live-tree__aside">
        <button type="button" className="live-tree__chip" aria-expanded={quiet} onClick={() => setQuiet((x) => !x)}>
          <Text role="label">{quiet ? 'Hide' : 'Show'} {count(group.quiet.length)} quiet {group.quiet.length === 1 ? 'source' : 'sources'}</Text></button>
        {quiet && <ul className="live-tree__quiet">{group.quiet.map((s) => <li key={s.slug}>
          <PrefetchLink to={`/browse?source=${encodeURIComponent(s.slug)}`}><Text role="label">{s.name}</Text></PrefetchLink>
          <Text role="caption">{quietWords(s)}</Text></li>)}</ul>}
      </li>}
    </ul>}
  </li>;
}

export function LiveSourceTree({ tree }: { tree: LiveTree }) {
  const [openSource, setOpenSource] = useState<string | null>(null);
  const clock = new Date(tree.foldedAt ?? tree.asOf);
  return <div className="live-tree">
    <div className="live-tree__sum">
      <Text role="measure">{count(tree.live)} listings open at {count(tree.sources)} sources</Text>
      <Text role="caption">{[tree.preferred > 0 ? `${count(tree.preferred)} preferred` : null, tree.quiet > 0 ? `${count(tree.quiet)} more sources quiet` : null,
        Number.isNaN(clock.getTime()) ? null : `as of ${clock.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' })}`].filter(Boolean).join(' · ')}</Text>
    </div>
    <ul className="live-tree__groups">{tree.groups.map((g) => <Group key={g.species} group={g} openSource={openSource} onOpen={setOpenSource} />)}</ul>
    <details className="live-tree__how"><summary><Text role="label">What counts as open</Text></summary>
      <Text role="caption" as="p">A for-sale ad counts while it was seen within the time that site’s ads usually last and nothing says it ended. An auction lot counts until its
        end, and a lot entered in a sale counts until its sale day. Each car counts once per auction, and once across all ads. A source is quiet when it has nothing open.</Text></details>
  </div>;
}
