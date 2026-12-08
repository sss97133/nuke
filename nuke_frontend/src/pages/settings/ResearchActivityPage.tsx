import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { MakeIdentity } from '../../components/common/MakeIdentity';
import { useAuth } from '../../hooks/useAuth';
import { usePageTitle } from '../../hooks/usePageTitle';
import { setWebResearchEnabled, webResearchEnabled } from '../../hooks/useResearchProfileOpen';
import { supabase } from '../../lib/supabase';
import ResearchWorkEvidence from './ResearchWorkEvidence';
import './settings-workspace.css';

interface Topic {
  make: string; model: string; event_count: number; vehicle_count: number; active_days: number;
}
interface ResearchEvent {
  kind: string; at: string; page_kind: string | null; client: string;
  frame_key?: string; zone_key?: string; rule_frame_key?: string; datum_key?: string; destination?: string; image_id?: string;
}
interface VehicleActivity {
  vehicle_id: string; title: string; event_count: number; opens: number; photo_views: number;
  dwell_ms: number; dwell_events: number; impressions: number; active_days: number;
  photo_opens?: number; distinct_photos?: number; photos?: Array<{ image_id: string; opens: number; last_at: string }>;
  zone_panels?: number; other_events?: number; recent_events: ResearchEvent[];
}
interface PanelFocus {
  zone_key: string; event_count: number; vehicle_count: number; active_days: number; topic_count?: number;
  latest_vehicle_id: string; latest_vehicle_title: string;
}
type Result = { kind: 'topics'; rows: Topic[]; panels: PanelFocus[]; total: number; end: string } |
  { kind: 'detail'; rows: VehicleActivity[]; panels: PanelFocus[]; workEvidence: unknown; total: number; end: string };

const eventLabels: Record<string, string> = {
  photo_open: 'Opened photograph', impression: 'Card in view', open_profile: 'Opened vehicle profile', open_listing: 'Selected listing',
  dwell: 'Viewing interval', photo: 'Browsed photos', press: 'Pressed card', follow: 'Followed vehicle',
  choice: 'Changed preference', share: 'Opened share sheet', comment_open: 'Selected comments', page: 'Furthest card page reached',
};
const countLabel = (count: number, singular: string) => `${count.toLocaleString()} ${singular}${count === 1 ? '' : 's'}`;
const dateLabel = (at: string) => new Date(at).toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

function describeEvent(event: ResearchEvent) {
  if (event.kind === 'zone_panel_open' && event.destination === 'panel' && event.zone_key && event.frame_key) {
    const frame = event.frame_key.charAt(0).toUpperCase() + event.frame_key.slice(1);
    return `Opened ${event.zone_key.replaceAll('_', ' ')} panel · ${frame}`;
  }
  if (event.kind === 'open_profile' && event.client === 'ios') return 'Selected vehicle profile';
  if (event.kind === 'page' && event.page_kind) return `Reached ${event.page_kind} page`;
  return eventLabels[event.kind] || 'Recorded interaction';
}

const panelNames: Record<string, string> = { seller: 'Seller', title: 'Title status', cylinders: 'Engine cylinders',
  set: 'Catalogue & production', imprint: 'Publisher & edition' };

function PanelFocusList({ panels, overview = false }: { panels: PanelFocus[]; overview?: boolean }) {
  if (!panels.length) return null;
  const maximum = Math.max(...panels.map(panel => panel.event_count));
  return <section className="research-panels" aria-label="Card panels you opened">
    <h3>Card panels you opened</h3>
    <ul>{panels.map(panel => <li key={panel.zone_key}>
      <div className="research-panel-metric">
        <strong>{panelNames[panel.zone_key] || panel.zone_key}</strong>
        <span>{countLabel(panel.event_count, 'open')}</span>
      </div>
      <div className="research-panel-bar" aria-hidden="true"><i style={{ width: `${100 * panel.event_count / maximum}%` }} /></div>
      <div className="research-panel-detail">{countLabel(panel.vehicle_count, 'vehicle')} · {countLabel(panel.active_days, 'active day')}{overview && panel.topic_count ? ` · ${countLabel(panel.topic_count, 'topic')}` : ''}
        <span>Last opened on <Link to={`/vehicle/${panel.latest_vehicle_id}`}>{panel.latest_vehicle_title}</Link></span>
      </div>
    </li>)}</ul>
  </section>;
}

export default function ResearchActivityPage() {
  usePageTitle('Research activity');
  const { user, loading } = useAuth();
  if (!user || loading) return <p className="settings-workspace" role="status">{loading ? 'Checking your account…' : 'Sign in to see your research activity.'}</p>;
  return <ResearchAccount key={user.id} owner={user.id} />;
}

function ResearchAccount({ owner }: { owner: string }) {
  const [enabled, setEnabled] = useState(() => webResearchEnabled(owner));
  const [photosEnabled, setPhotosEnabled] = useState(() => webResearchEnabled(owner, 'photos'));
  const [settingError, setSettingError] = useState(false);
  const [topic, setTopic] = useState<Topic | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [result, setResult] = useState<Result | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    const sync = () => { setEnabled(webResearchEnabled(owner)); setPhotosEnabled(webResearchEnabled(owner, 'photos')); };
    window.addEventListener('storage', sync);
    return () => window.removeEventListener('storage', sync);
  }, [owner]);

  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      try {
        const query = topic ? supabase.rpc('get_my_research_activity_detail', { p_make: topic.make, p_model: topic.model })
          : supabase.rpc('get_my_research_activity');
        const { data, error } = await query.abortSignal(controller.signal);
        if (controller.signal.aborted) return;
        const rows = topic ? data?.vehicles : data?.topics;
        const total = topic ? data?.total_vehicles : data?.total_topics;
        if (error || data?.account_id !== owner || !Array.isArray(rows) || !Number.isSafeInteger(total) || !data?.window_end) {
          setFailed(true);
          return;
        }
        const panels: PanelFocus[] = Array.isArray(data.panel_focus) ? data.panel_focus : [];
        setResult(topic ? { kind: 'detail', rows, panels, workEvidence: data.work_evidence, total, end: data.window_end } : { kind: 'topics', rows, panels, total, end: data.window_end });
      } catch { if (!controller.signal.aborted) setFailed(true); }
    }
    void read();
    return () => controller.abort();
  }, [owner, topic, refresh]);

  function select(next: Topic | null) {
    setResult(null); setFailed(false); setTopic(next);
  }

  return <main className="settings-workspace" style={{ maxWidth: 760 }}>
    <nav aria-label="Account destinations"><Link to="/settings">Settings</Link> · <Link to="/profile">Profile and work record</Link></nav>
    <h1>Research activity</h1>
    <p className="settings-scope">Your last 30 days on public vehicles, grouped by make and model.</p>
    <section className="settings-surface" aria-label="Web collection">
      <label style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
        <input type="checkbox" checked={enabled} onChange={event => {
          try {
            setWebResearchEnabled(owner, event.target.checked);
            setEnabled(event.target.checked); setSettingError(false);
          } catch { setSettingError(true); }
        }} />
        Save vehicle profiles I open on this browser
      </label>
      <label style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
        <input type="checkbox" checked={photosEnabled} onChange={event => {
          try {
            setWebResearchEnabled(owner, event.target.checked, 'photos');
            setPhotosEnabled(event.target.checked); setSettingError(false);
          } catch { setSettingError(true); }
        }} />
        Save public gallery photos I open on this browser
      </label>
      {settingError && <p role="alert">Your browser could not save this preference.</p>}
    </section>
    <section aria-label="Recorded activity" style={{ marginTop: 24 }}>
      {topic && <button type="button" onClick={() => select(null)}>All makes and models</button>}
      <h2>{topic ? <><MakeIdentity make={topic.make || 'Unknown make'} compact /> {topic.model || 'Unknown model'}</> : 'Makes and models'}</h2>
      {failed ? <div role="alert">Research activity could not be loaded. <button type="button" onClick={() => { setFailed(false); setRefresh(n => n + 1); }}>Try again</button></div> :
        !result ? <p role="status">Loading research activity…</p> :
        !result.rows.length ? <p role="status">{topic ? 'No visible vehicle activity for this topic in the last 30 days.' :
          'No activity to show yet. With saving enabled here, open a public vehicle profile or gallery photo. Explore activity can also be saved on iOS.'}</p> : <>
          <p className="settings-scope">Showing {result.rows.length} of {countLabel(result.total, result.kind === 'topics' ? 'topic' : 'vehicle')} · As of {dateLabel(result.end)}</p>
          {result.kind === 'topics' && result.panels.length > 0 && <details className="research-overview">
            <summary>Card fields across all vehicles</summary>
            <PanelFocusList panels={result.panels} overview />
          </details>}
          {result.kind === 'detail' && <>
            <PanelFocusList panels={result.panels} />
            <ResearchWorkEvidence evidence={result.workEvidence} vehicles={result.rows} />
          </>}
          {result.kind === 'topics' ? <ul className="research-list">{result.rows.map(row => <li key={JSON.stringify([row.make, row.model])}>
            <button type="button" onClick={() => select(row)}>
              <span><MakeIdentity make={row.make || 'Unknown make'} compact /> {row.model || 'Unknown model'}</span>
              <span>{countLabel(row.vehicle_count, 'vehicle')} · {countLabel(row.event_count, 'event')} · {countLabel(row.active_days, 'active day')}</span>
            </button>
          </li>)}</ul> : <ul className="research-list">{result.rows.map(row => <li key={row.vehicle_id}>
            <Link to={`/vehicle/${row.vehicle_id}`}>{row.title}</Link>
            <p>{countLabel(row.event_count, 'event')} · {countLabel(row.active_days, 'active day')}</p>
            <p className="settings-muted">{[row.impressions && countLabel(row.impressions, 'card impression'), row.opens && countLabel(row.opens, 'listing or profile open'),
              row.zone_panels && countLabel(row.zone_panels, 'card panel open'),
              (row.photo_views - (row.photo_opens || 0)) > 0 && countLabel(row.photo_views - (row.photo_opens || 0), 'photo browsing event'),
              row.photo_opens && countLabel(row.photo_opens, 'photo open'), row.dwell_events && `${Math.round(row.dwell_ms / 1000)}s of recorded viewing time`].filter(Boolean).join(' · ')}</p>
            {Array.isArray(row.photos) && row.photos.length > 0 && <div>
              <strong>Photographs opened</strong>
              <p className="settings-muted">Showing {row.photos.length} of {countLabel(row.distinct_photos ?? row.photos.length, 'photograph')}</p>
              <ul aria-label="Photographs opened">{row.photos.map(photo => <li key={photo.image_id}>
                <Link to={`/vehicle/${row.vehicle_id}?photo=${encodeURIComponent(photo.image_id)}`}>Open photograph viewed {dateLabel(photo.last_at)}</Link>
                <span>{countLabel(photo.opens, 'open')}</span>
              </li>)}</ul>
            </div>}
            <ul aria-label="Latest interactions">{row.recent_events.map((event, i) => <li key={i}>
              <span>{event.kind === 'photo_open' && event.destination === 'photo' && event.image_id
                ? <Link to={`/vehicle/${row.vehicle_id}?photo=${encodeURIComponent(event.image_id)}`}>{describeEvent(event)}</Link>
                : describeEvent(event)}{event.kind === 'zone_panel_open' && event.datum_key && <small> · {event.datum_key.replaceAll('_', ' ')}</small>}</span>
              <span>{event.client === 'web' ? 'Web' : event.client === 'ios' ? 'iOS' : ''} · <time dateTime={event.at}>{dateLabel(event.at)}</time></span>
            </li>)}</ul>
          </li>)}</ul>}
        </>}
    </section>
  </main>;
}
