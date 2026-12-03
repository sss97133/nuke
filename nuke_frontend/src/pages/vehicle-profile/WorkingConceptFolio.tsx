import { lazy, Suspense, useEffect, useRef, useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { useAuthContext } from '../../contexts/AuthContext';
import { supabase } from '../../lib/supabase';
import './working-concept-folio.css';

interface Proposal {
  id: string;
  title: string;
  brief: string;
  public_author_name: string | null;
  public_author_id: string | null;
  published_at: string;
}
const Markdown = lazy(() => import('react-markdown'));
const ConceptBooklet = lazy(() => import('./WorkingConceptBooklet'));
type Role = 'exterior' | 'diagram' | 'booklet';
type Reading = { proposal?: Proposal; roles: Set<Role>; mediaUnavailable: boolean };
const labels = { exterior: 'Exterior study', diagram: 'Exploded study', booklet: 'Concept booklet' };
function mediaURL(vehicle: string, revision: string, role: Role) {
  return '/api/working-concept-media?' + new URLSearchParams({ vehicle_id: vehicle, revision_id: revision, role });
}

function Artwork({ url, label }: { url: string; label: string }) {
  const [failed, setFailed] = useState(false);
  if (failed) return <p className="concept-folio-unavailable" role="status">{label} couldn’t be displayed. <button onClick={() => setFailed(false)}>Try again</button></p>;
  // Opening the original image lets the browser handle native magnification, pan, and pinch.
  return <a className="concept-folio-art" href={url} target="_blank" rel="noopener noreferrer" aria-label={'Open full-size ' + label.toLowerCase() + ' in a new tab'}>
    <img src={url} alt={label} loading="lazy"
      onError={() => setFailed(true)} />

  </a>;
}

export default function WorkingConceptFolio({ vehicleId, revisionId }: { vehicleId: string; revisionId: string }) {
  const { user } = useAuthContext();
  const location = useLocation();
  const [sourcesOpen, setSourcesOpen] = useState(false);
  const [reading, setReading] = useState<Reading | null>(null);
  const [readFailed, setReadFailed] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const returnLink = '/vehicle/' + vehicleId + location.search;
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => {
    const recheck = () => { setSourcesOpen(false); setReading(null); setRefresh(n => n + 1); };
    const foreground = () => { if (document.visibilityState === 'visible') recheck(); };
    const restore = (event: PageTransitionEvent) => { if (event.persisted) recheck(); };
    document.addEventListener('visibilitychange', foreground);
    window.addEventListener('pageshow', restore);
    return () => { document.removeEventListener('visibilitychange', foreground); window.removeEventListener('pageshow', restore); };
  }, []);
  useEffect(() => {
    const abort = new AbortController();
    setReading(null); setReadFailed(false);
    const args = { p_vehicle_id: vehicleId };
    async function read() {
      const [head, manifest] = await Promise.allSettled([
        supabase.rpc('vehicle_working_concepts', args).abortSignal(abort.signal),
        supabase.rpc('vehicle_working_concept_media', { ...args, p_revision_id: revisionId }).abortSignal(abort.signal),
      ]);
      if (abort.signal.aborted) return;
      if (head.status === 'rejected' || head.value.error || !Array.isArray(head.value.data?.proposals)) {
        setReadFailed(true); return;
      }
      const proposal = (head.value.data.proposals as Proposal[]).find(p => p.id === revisionId);
      const mediaUnavailable = manifest.status === 'rejected' || !!manifest.value.error || !Array.isArray(manifest.value.data);
      const rows: { role: Role; content_type: string }[] = manifest.status === 'fulfilled' && !mediaUnavailable ? manifest.value.data : [];
      const roles = new Set(rows.filter(r => (r.role === 'booklet' && r.content_type === 'application/pdf') ||
        ((r.role === 'exterior' || r.role === 'diagram') && r.content_type === 'image/png')).map(r => r.role));
      setReading({ proposal, roles, mediaUnavailable });
    }
    void read().catch(() => { if (!abort.signal.aborted) setReadFailed(true); });
    return () => abort.abort();
  }, [vehicleId, revisionId, user?.id, refresh]);
  const publishedTitle = reading?.proposal?.title;
  useEffect(() => {
    if (publishedTitle) {
      const previous = document.title;
      document.title = publishedTitle + ' · Nuke';
      return () => { document.title = previous; };
    }
  }, [publishedTitle]);
  useEffect(() => { window.scrollTo(0, 0); heading.current?.focus({ preventScroll: true }); }, [vehicleId, revisionId]);
  const proposal = reading?.proposal;
  const booklet = reading?.roles.has('booklet') === true;
  const back = <Link to={returnLink}>Return to vehicle</Link>;
  const url = (role: Role) => mediaURL(vehicleId, revisionId, role);
  const sourceMaterial = proposal && <>
    <h2>{proposal.title}</h2>
    {proposal.public_author_id && proposal.public_author_name && <p>Working concept by <Link to={'/profile/' + proposal.public_author_id}>{proposal.public_author_name}</Link></p>}
    <Suspense fallback={<p>Opening the brief…</p>}><Markdown skipHtml disallowedElements={['img','video','audio','iframe']}>
      {proposal.brief.replace(/^#\s+[^\n]+\r?\n/, match => match.slice(1).trim() === proposal.title.trim() ? '' : match)}
    </Markdown></Suspense>
    {(['exterior','diagram'] as const).map(role => reading?.roles.has(role) && <figure key={role}>
      <figcaption>{labels[role]}</figcaption><Artwork url={url(role)} label={labels[role]} />
    </figure>)}
  </>;
  return <main className="concept-folio">
    <h1 className="concept-folio-sr" tabIndex={-1} ref={heading}>{proposal?.title ?? 'Working concept'}</h1>
    {proposal && booklet ? <Suspense fallback={<nav aria-label="Booklet controls">{back}<span role="status">Opening booklet…</span></nav>}>
      <ConceptBooklet key={url('booklet')} url={url('booklet')} returnLink={back}/>
    </Suspense> : <nav aria-label="Concept navigation">{back}</nav>}
    {!proposal && <p role="status">{readFailed ? 'The concept couldn’t load.' : reading ? 'This revision is no longer public.' : 'Opening the concept…'}
      {readFailed && <button onClick={() => setRefresh(n => n + 1)}>Retry</button>}</p>}
    {proposal && reading && <>
      {reading.mediaUnavailable && <p role="status">Artwork availability couldn’t be checked. <button onClick={() => setRefresh(n => n + 1)}>Retry</button></p>}
      {booklet ? <details className="concept-folio-sources" onToggle={e => setSourcesOpen(e.currentTarget.open)}>
        <summary>Design brief and source artwork</summary>
        {sourcesOpen && sourceMaterial}
      </details> : <section className="concept-folio-sources">{sourceMaterial}</section>}
    </>}
  </main>;
}
