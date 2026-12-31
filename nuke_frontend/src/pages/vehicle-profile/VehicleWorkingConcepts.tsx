import { lazy, Suspense, useEffect, useId, useRef, useState } from 'react';
import Markdown from 'react-markdown';
import { Link, useLocation } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import './vehicle-working-concepts.css';

const WorkingConceptMediaPublisher = lazy(() => import('./WorkingConceptMediaPublisher'));

interface Proposal {
  id: string;
  title: string;
  brief: string;
  published_at: string;
  public_author_id: string | null;
  public_author_name: string | null;
}

interface ConceptRead {
  can_publish: boolean;
  own_head: { id: string; published: boolean } | null;
  proposals: Proposal[];
}

const maxBriefBytes = 65536;

// Markdown backslash escapes apply to ASCII punctuation. The title field
// is plain text, so decode before limiting its length or comparing headings.
function headingText(value: string) {
  return value.trim().replace(/\\([!-/:-@\[-`{-~])/g, '$1');
}

function briefForDisplay(row: Proposal) {
  const heading = row.brief.match(/^#([^\S\n]+)([^\n]+)\r?\n/);
  return heading && (heading[2].trim() === row.title.trim() || headingText(heading[2]) === row.title.trim()) ? row.brief.slice(heading[0].length) : row.brief;
}

export default function VehicleWorkingConcepts({ vehicleId, accountId }: { vehicleId: string; accountId?: string }) {
  const location = useLocation();
  const { hash } = location;
  const id = useId();
  const targeted = hash === '#working-concepts' || hash.startsWith('#working-concept-');
  const [data, setData] = useState<ConceptRead | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const [editing, setEditing] = useState(false);
  const [draftBase, setDraftBase] = useState<string | null>(null);
  const [title, setTitle] = useState('');
  const [brief, setBrief] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState('');
  const [withdrawalFor, setWithdrawalFor] = useState<string | null>(null);
  const writing = useRef(false);
  const upload = useRef(0);
  const focus = useRef<HTMLElement>(null);

  useEffect(() => {
    let alive = true;
    setLoadError(false);
    // Clearing on retry also removes any previously withdrawn or ineligible material.
    setData(null);
    void (async () => {
      try {
        const result = await supabase.rpc('vehicle_working_concepts', { p_vehicle_id: vehicleId });
        if (!alive) return;
        if (result.error || !Array.isArray(result.data?.proposals)) throw Error('Read failed');
        setData(result.data as ConceptRead);
      } catch {
        if (alive) setLoadError(true);
      }
    })();
    return () => { alive = false; };
  }, [vehicleId, accountId, hash, refresh]);

  useEffect(() => {
    const visible = () => { if (document.visibilityState === 'visible') setRefresh(n => n + 1); };
    const restored = (event: PageTransitionEvent) => { if (event.persisted) setRefresh(n => n + 1); };
    document.addEventListener('visibilitychange', visible);
    window.addEventListener('pageshow', restored);
    return () => {
      document.removeEventListener('visibilitychange', visible);
      window.removeEventListener('pageshow', restored);
    };
  }, []);

  useEffect(() => {
    if (!targeted || !data) return;
    const target = document.getElementById(hash.slice(1)) ?? focus.current;
    if (!target) return;
    const show = () => target.scrollIntoView?.({ block: 'start', behavior: 'instant' });
    show();
    // Like a listing citation, this can land before the measured masthead
    // and seller description finish loading. Never fight the reader's scroll.
    const profile = target.closest('.vehicle-profile-page');
    if (!profile || typeof ResizeObserver === 'undefined') return;
    const controller = new AbortController();
    const correct = () => {
      if (controller.signal.aborted) return;
      const top = target.getBoundingClientRect().top;
      if (top < parseFloat(getComputedStyle(target).scrollMarginTop) - 1 || top > window.innerHeight * .8) show();
    };
    const observer = new ResizeObserver(correct);
    observer.observe(profile);
    const header = profile.querySelector('.vp-header-sticky');
    if (header) observer.observe(header);
    // Desktop has its own scrolling column. A late seller description can
    // displace the heading without resizing the column or the page.
    const column = target.closest('.vp-col-left');
    const watchPreceding = () => {
      if (!column || controller.signal.aborted) return;
      for (const child of Array.from(column.children)) {
        observer.observe(child);
        if (child.contains(target)) break;
      }
      correct();
    };
    const children = new MutationObserver(watchPreceding);
    if (column) {
      watchPreceding();
      children.observe(column, { childList: true });
    }
    const stop = () => { controller.abort(); observer.disconnect(); children.disconnect(); };
    for (const event of ['pointerdown', 'touchstart', 'wheel', 'keydown']) {
      window.addEventListener(event, stop, { passive: true, capture: true, signal: controller.signal });
    }
    return stop;
  }, [hash, targeted, data]);

  const own = data?.proposals.find(row => row.id === data?.own_head?.id);
  const currentRevision = data?.own_head?.id ?? null;
  const draftChanged = editing && data !== null && draftBase !== currentRevision;
  const begin = () => {
    setDraftBase(currentRevision);
    setTitle(own?.title ?? '');
    setBrief(own?.brief ?? '');
    setNotice('');
    setError('');
    setEditing(true);
  };

  async function importBrief(file?: File) {
    const generation = ++upload.current;
    if (!file) return;
    setError('');
    try {
      if (file.size > maxBriefBytes) throw Error('Choose a text or Markdown file up to 64 KiB.');
      const body = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(await file.arrayBuffer());
      if (body.includes(String.fromCharCode(0)) || !body.trim()) throw Error('Choose a nonempty UTF-8 text or Markdown file.');
      const subjectLink = body.match(/\[Vehicle profile\]\(https:\/\/nuke\.ag\/vehicle\/([\da-f-]{36})\/?\)/i);
      if (subjectLink && subjectLink[1].toLowerCase() !== vehicleId.toLowerCase()) {
        throw Error('This brief links to a different vehicle. Open that vehicle or choose another file.');
      }
      if (generation !== upload.current) return;
      setBrief(body);
      const heading = body.match(/^#[ \t]+(.+)$/m)?.[1];
      setTitle(current => current || (heading ? headingText(heading) : file.name.replace(/\.[^.]+$/, '').trim()).slice(0, 160));
    } catch (e) {
      if (generation === upload.current) setError(e instanceof TypeError ? 'Choose a UTF-8 text or Markdown file.' : (e as Error).message);
    }
  }

  async function publish(withdraw: boolean) {
    const expected = withdraw ? withdrawalFor : draftBase;
    if (writing.current || !accountId || !data || expected !== currentRevision || (withdraw && !expected)) return;
    writing.current = true;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const { error: problem } = await supabase.rpc('publish_vehicle_working_concept', {
        p_vehicle_id: vehicleId, p_expected_author: accountId, p_expected_revision: expected,
        p_title: withdraw ? null : title.trim(), p_brief: withdraw ? null : brief, p_withdraw: withdraw,
      });
      if (problem) {
        if (problem.code === '40001') {
          // Retain the draft while showing the newly current revision for comparison.
          setRefresh(n => n + 1);
          setWithdrawalFor(null);
          throw Error('The publication changed. Review its current state before trying again.');
        }
        throw Error(problem.message || 'The publication could not be confirmed. Try again.');
      }
      setEditing(false);
      setWithdrawalFor(null);
      setNotice(withdraw ? 'Working concept withdrawn.' : 'Working concept published.');
      setRefresh(n => n + 1);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'The publication could not be confirmed. Try again.');
    } finally {
      writing.current = false;
      setBusy(false);
    }
  }

  if (!data && !loadError && !targeted && !editing) return null;
  if (data && !data.proposals.length && !data.can_publish && !data.own_head?.published && !targeted && !notice && !error) return null;
  const currentAnchorMissing = hash.startsWith('#working-concept-') && data && !data.proposals.some(p => '#working-concept-' + p.id === hash);
  return <section className="vehicle-working-concepts" id="working-concepts" ref={focus} aria-label="Working concepts">
    <header><h2>Working concepts</h2>
      {accountId && data?.can_publish && !editing && <button type="button" onClick={begin}>{own ? 'Revise concept' : 'Publish a concept'}</button>}
    </header>
    {notice && <p role="status">{notice}</p>}
    {error && <p role="alert">{error}</p>}
    {loadError && <p role="alert">Working concepts couldn’t load. <button onClick={() => setRefresh(n => n + 1)}>Retry</button></p>}
    {targeted && !data && !loadError && <p>Loading working concepts…</p>}
    {currentAnchorMissing && <p>This revision is no longer public.</p>}
    {targeted && data && !data.proposals.length && <p>No working concept is published for this vehicle.</p>}
    {hash === '#working-concepts' && accountId && data && !data.can_publish && <p>
      You don’t have publishing access here. A public vehicle profile and verified ownership or an active owner, co-owner or restorer role are required. <Link to="/?tab=garage&publish=concept">Choose another vehicle</Link>
    </p>}
    {editing && <form onSubmit={e => { e.preventDefault(); void publish(false); }}>
      <div><label htmlFor={id + '-file'}>Import a working brief</label><input id={id + '-file'} type="file" accept=".md,.txt,text/plain,text/markdown" disabled={busy} onChange={e => { void importBrief(e.target.files?.[0]); e.target.value = ''; }} /></div>
      <div><label htmlFor={id + '-title'}>Concept title</label><input id={id + '-title'} value={title} maxLength={160} required disabled={busy} onChange={e => setTitle(e.target.value)} /></div>
      <div><label htmlFor={id + '-brief'}>Working brief</label><textarea id={id + '-brief'} value={brief} rows={9} required disabled={busy} onChange={e => { ++upload.current; setBrief(e.target.value); }} /></div>
      <small>Everyone can read the text and links you publish on this vehicle’s profile.</small>
      {draftChanged && <div role="alert">
        <p>{own ? 'A newer revision appears below.' : 'The previous publication was withdrawn.'} Your edits are still here.</p>
        <button type="button" onClick={() => { setDraftBase(currentRevision); setError(''); }}>Keep my draft and use the current revision as its base</button>
      </div>}
      <div><button type="submit" className="button button-primary" disabled={!data?.can_publish || draftChanged || busy || !title.trim() || !brief.trim() || new TextEncoder().encode(brief).length > maxBriefBytes}>Publish working concept</button>
        <button type="button" disabled={busy} onClick={() => { ++upload.current; setEditing(false); setError(''); }}>Cancel</button></div>
    </form>}
    {data?.proposals.map(row => <article key={row.id} id={'working-concept-' + row.id}>
      <details open={(draftChanged && row.id === currentRevision) || (targeted && (!hash.startsWith('#working-concept-') || hash === '#working-concept-' + row.id)) ? true : undefined}>
        <summary><h3><Link to={location.pathname + location.search + '#working-concept-' + row.id}>{row.title}</Link></h3></summary>
        <p className="vehicle-working-concept-byline">
          {row.public_author_id && row.public_author_name && <><Link to={'/profile/' + row.public_author_id}>{row.public_author_name}</Link> · </>}
          Working proposal · <a href={'#working-concept-' + row.id}><time dateTime={row.published_at}>{new Date(row.published_at).toLocaleDateString()}</time></a>
        </p>
        <div className="vehicle-working-concept-text"><Markdown skipHtml disallowedElements={['img','video','audio','iframe']}>{briefForDisplay(row)}</Markdown></div>
      </details>
      <Link className="working-concept-open" to={'/vehicle/' + vehicleId + '#working-concept-' + row.id}>Open concept presentation <span aria-hidden="true">↗</span></Link>
    </article>)}
    {targeted && !accountId && data && <Link to={'/login?returnUrl=' + encodeURIComponent('/vehicle/' + vehicleId + '#working-concepts')}>Builder sign-in</Link>}
    {accountId && data?.can_publish && data.own_head?.published && own && !editing &&
      <Suspense fallback={null}><WorkingConceptMediaPublisher key={own.id + ':' + accountId} accountId={accountId} vehicleId={vehicleId} revisionId={own.id}
        onPublished={() => setNotice('Attachment published on this concept.')} /></Suspense>}
    {accountId && data?.own_head?.published && !editing && (withdrawalFor && withdrawalFor === currentRevision
      ? <div><p>Withdraw this concept from the public profile?</p><button disabled={busy} onClick={() => void publish(true)}>Confirm withdrawal</button><button disabled={busy} onClick={() => setWithdrawalFor(null)}>Keep published</button></div>
      : <button onClick={() => setWithdrawalFor(currentRevision)}>Withdraw concept</button>)}
  </section>;
}
