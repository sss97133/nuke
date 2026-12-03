import { lazy, Suspense, useEffect, useRef, useState } from 'react';
import Markdown from 'react-markdown';
import { useLocation } from 'react-router-dom';
import { PrefetchLink } from '../../components/PrefetchLink';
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
const ConceptBooklet = lazy(() => import('./WorkingConceptBooklet'));
type Role = 'exterior' | 'diagram' | 'booklet';
type Reading = { proposal?: Proposal; roles: Set<Role>; mediaUnavailable: boolean };
const labels = { exterior: 'Exterior study', diagram: 'Exploded study', booklet: 'Concept booklet' };
function mediaURL(vehicle: string, revision: string, role: Role) {
  return '/api/working-concept-media?' + new URLSearchParams({ vehicle_id: vehicle, revision_id: revision, role });
}

function Artwork({ url, label, primary }: { url: string; label: string; primary?: boolean }) {
  const [failed, setFailed] = useState(false);
  if (failed) return <p className="concept-folio-unavailable" role="status">{label} couldn’t be displayed. <button onClick={() => setFailed(false)}>Try again</button></p>;
  // Opening the original image lets the browser handle native magnification, pan, and pinch.
  return <a className="concept-folio-art" href={url} target="_blank" rel="noopener noreferrer" aria-label={'Open full-size ' + label.toLowerCase() + ' in a new tab'}>
    <img src={url} alt={label} width={primary ? 1536 : 1600} height={primary ? 1024 : 900} loading={primary ? 'eager' : 'lazy'}
      onError={() => setFailed(true)} />
    <span className="concept-folio-zoom" aria-hidden="true">⤢ &nbsp; Full size</span>
  </a>;
}

export default function WorkingConceptFolio({ vehicleId, revisionId }: { vehicleId: string; revisionId: string }) {
  const { user } = useAuthContext();
  const location = useLocation();
  const [bookletOpen, setBookletOpen] = useState(false);
  const [reading, setReading] = useState<Reading | null>(null);
  const [readFailed, setReadFailed] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const returnLink = '/vehicle/' + vehicleId + location.search;
  const opener = useRef<HTMLAnchorElement>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => {
    const recheck = () => { setBookletOpen(false); setReading(null); setRefresh(n => n + 1); };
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
  const primary = reading?.roles.has('exterior') ? 'exterior' : reading?.roles.has('diagram') ? 'diagram' : null;
  const booklet = reading?.roles.has('booklet');
  const parts = proposal?.title.split(/\s+[—–]\s+/);
  const subject = parts && parts.length > 1 ? parts[0] : null;
  const title = parts && parts.length > 1 ? parts.slice(1).join(' — ') : proposal?.title;
  const url = (role: Role) => mediaURL(vehicleId, revisionId, role);
  return <main className="concept-folio">
    <nav aria-label="Concept navigation"><PrefetchLink to={returnLink}>← Vehicle profile</PrefetchLink>
      {booklet && proposal && <a ref={opener} href={url('booklet')} onClick={event => {
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
        event.preventDefault(); setBookletOpen(true);
      }}>Open booklet <span aria-hidden="true">↗</span></a>}</nav>
    {bookletOpen && proposal && booklet && <Suspense fallback={<p role="status">Opening booklet…</p>}>
      <ConceptBooklet url={url('booklet')} title={proposal.title} onClose={() => { setBookletOpen(false); opener.current?.focus(); }} />
    </Suspense>}
    {!proposal && <div className="concept-folio-status" role="status">
      <h1 ref={heading} tabIndex={-1}>{readFailed ? 'The concept couldn’t load.' : reading ? 'This revision is no longer public.' : 'Opening the concept…'}</h1>
      {readFailed && <button onClick={() => setRefresh(n => n + 1)}>Retry</button>}
    </div>}
    {proposal && reading && <>
      <section className={'concept-folio-cover' + (primary ? ' with-art' : '')} aria-labelledby="concept-name">
        <header>
          {subject && <div className="concept-folio-subject">{subject}</div>}
          <h1 tabIndex={-1} id="concept-name" ref={heading}>{title}</h1>
          <p className="concept-folio-credit">Working concept{proposal.public_author_name && proposal.public_author_id && <> by <PrefetchLink to={'/profile/' + proposal.public_author_id}>{proposal.public_author_name}</PrefetchLink></>}</p>
        </header>
        {primary && <Artwork key={url(primary)} url={url(primary)} label={labels[primary]} primary />}
      </section>
      {primary === 'exterior' && reading.roles.has('diagram') && <figure className="concept-folio-diagram">
        <figcaption>Exploded study</figcaption><Artwork url={url('diagram')} label={labels.diagram} />
      </figure>}
      {reading.mediaUnavailable && <p className="concept-folio-unavailable">Artwork availability couldn’t be checked. <button onClick={() => setRefresh(n => n + 1)}>Retry</button></p>}
      <details className="concept-folio-brief" open={!primary || undefined}>
        <summary>Read the design brief</summary>
        <div><Markdown skipHtml disallowedElements={['img','video','audio','iframe']}>
          {proposal.brief.replace(/^#\s+[^\n]+\r?\n/, match => match.slice(1).trim() === proposal.title.trim() ? '' : match)}
        </Markdown></div>
      </details>
    </>}
  </main>;
}
