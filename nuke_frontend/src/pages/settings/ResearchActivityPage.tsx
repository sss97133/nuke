import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { MakeIdentity } from '../../components/common/MakeIdentity';
import { useAuth } from '../../hooks/useAuth';
import { usePageTitle } from '../../hooks/usePageTitle';
import { setWebResearchEnabled, webResearchEnabled } from '../../hooks/useResearchProfileOpen';
import { supabase } from '../../lib/supabase';
import './settings-workspace.css';

interface Topic {
  make: string; model: string; event_count: number; vehicle_count: number; active_days: number;
}
interface VehicleActivity {
  vehicle_id: string; title: string; event_count: number; opens: number; photo_views: number;
  dwell_ms: number; dwell_events: number; impressions: number; active_days: number;
  recent_events: { kind: string; at: string; page_kind: string | null; client: string }[];
}
type Result = { kind: 'topics'; rows: Topic[]; total: number; end: string } |
  { kind: 'detail'; rows: VehicleActivity[]; total: number; end: string };

const eventLabels: Record<string, string> = {
  impression: 'Card in view', open_profile: 'Opened vehicle profile', open_listing: 'Selected listing',
  dwell: 'Viewing interval', photo: 'Browsed photos', press: 'Pressed card', follow: 'Followed vehicle',
  choice: 'Changed preference', share: 'Opened share sheet', comment_open: 'Selected comments', page: 'Furthest card page reached',
};
const countLabel = (count: number, singular: string) => `${count.toLocaleString()} ${singular}${count === 1 ? '' : 's'}`;
const dateLabel = (at: string) => new Date(at).toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

export default function ResearchActivityPage() {
  usePageTitle('Research activity');
  const { user, loading } = useAuth();
  if (!user || loading) return <p className="settings-workspace" role="status">{loading ? 'Checking your account…' : 'Sign in to see your research activity.'}</p>;
  return <ResearchAccount key={user.id} owner={user.id} />;
}

function ResearchAccount({ owner }: { owner: string }) {
  const [enabled, setEnabled] = useState(() => webResearchEnabled(owner));
  const [settingError, setSettingError] = useState(false);
  const [topic, setTopic] = useState<Topic | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [result, setResult] = useState<Result | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    const sync = () => setEnabled(webResearchEnabled(owner));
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
        setResult(topic ? { kind: 'detail', rows, total, end: data.window_end } : { kind: 'topics', rows, total, end: data.window_end });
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
      {settingError && <p role="alert">Your browser could not save this preference.</p>}
    </section>
    <section aria-label="Recorded activity" style={{ marginTop: 24 }}>
      {topic && <button type="button" onClick={() => select(null)}>All makes and models</button>}
      <h2>{topic ? <><MakeIdentity make={topic.make || 'Unknown make'} compact /> {topic.model || 'Unknown model'}</> : 'Makes and models'}</h2>
      {failed ? <div role="alert">Research activity could not be loaded. <button type="button" onClick={() => { setFailed(false); setRefresh(n => n + 1); }}>Try again</button></div> :
        !result ? <p role="status">Loading research activity…</p> :
        !result.rows.length ? <p role="status">{topic ? 'No visible vehicle activity for this topic in the last 30 days.' :
          'No activity to show yet. Open a public vehicle profile with saving enabled here, or use Explore with activity enabled on iOS.'}</p> : <>
          <p className="settings-scope">Showing {result.rows.length} of {countLabel(result.total, result.kind === 'topics' ? 'topic' : 'vehicle')} · As of {dateLabel(result.end)}</p>
          {result.kind === 'topics' ? <ul className="research-list">{result.rows.map(row => <li key={JSON.stringify([row.make, row.model])}>
            <button type="button" onClick={() => select(row)}>
              <span><MakeIdentity make={row.make || 'Unknown make'} compact /> {row.model || 'Unknown model'}</span>
              <span>{countLabel(row.vehicle_count, 'vehicle')} · {countLabel(row.event_count, 'event')} · {countLabel(row.active_days, 'active day')}</span>
            </button>
          </li>)}</ul> : <ul className="research-list">{result.rows.map(row => <li key={row.vehicle_id}>
            <Link to={`/vehicle/${row.vehicle_id}`}>{row.title}</Link>
            <p>{countLabel(row.event_count, 'event')} · {countLabel(row.active_days, 'active day')}</p>
            <p className="settings-muted">{[row.impressions && countLabel(row.impressions, 'card impression'), row.opens && countLabel(row.opens, 'listing or profile open'),
              row.photo_views && countLabel(row.photo_views, 'photo activity event'), row.dwell_events && `${Math.round(row.dwell_ms / 1000)}s of recorded viewing time`].filter(Boolean).join(' · ')}</p>
            <ul aria-label="Latest interactions">{row.recent_events.map((event, i) => <li key={i}>
              <span>{event.kind === 'open_profile' && event.client === 'ios' ? 'Selected vehicle profile' :
                event.kind === 'page' && event.page_kind ? `Reached ${event.page_kind} page` : eventLabels[event.kind] || 'Recorded interaction'}</span>
              <span>{event.client === 'web' ? 'Web' : event.client === 'ios' ? 'iOS' : ''} · <time dateTime={event.at}>{dateLabel(event.at)}</time></span>
            </li>)}</ul>
          </li>)}</ul>}
        </>}
    </section>
  </main>;
}
