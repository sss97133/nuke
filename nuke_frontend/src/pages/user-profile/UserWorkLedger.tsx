/**
 * Builder history: what a person's work sessions add up to, for anyone who opens the profile.
 *
 * The numbers are the phone app's (Profile/BuilderHistory.swift): the same reader, profile_labor_read_v1, in the same
 * words. It answers everyone with totals and years and nobody but the person with ids. The person also gets the ten
 * newest sessions and what they recorded as cost: only the account can read those rows.
 */
import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { Row, Rows, Section, ShareBar, Text, day, formatMeasure, plural } from '../../kit';
import { workSessionDays } from '../vehicle-profile/vehicleDays';

interface LaborYear { year: number; sessions: number; minutes: number | null; vehicles: number }
type Whose = 'own' | 'other' | 'open';
type LaborSplit = Partial<Record<Whose, Omit<LaborYear, 'year'>>>;
interface LaborBasis {
  sessions: number;
  hours: number | null;
  vehicles: number;
  last_day: string | null;
  sessions_without_duration: number;
  by_year?: LaborYear[] | null;
  for_whom?: LaborSplit | null;
  by_status?: Record<string, { sessions: number; minutes: number }> | null;
}
interface LaborRead { inferred: LaborBasis | null; owner_confirmed: LaborBasis | null; as_of: string | null; rule: string }

interface OwnSession {
  id: string;
  session_date: string;
  days?: string[] | null;
  duration_minutes: number | null;
  vehicle_id: string | null;
  title: string | null;
  work_type: string | null;
}

/** "1,445h"; under ten hours one decimal, "1.4h": the phone's rule (LaborCopy.hours). */
const hours = (h: number): string => `${h < 10 ? Number(h.toFixed(1)) : Math.round(h).toLocaleString('en-US')}h`;

/** "562 sessions · 53 vehicles · 223h"; without hours where nobody timed any. */
const workLine = (w: Omit<LaborYear, 'year'>): string =>
  [plural(w.sessions, 'session'), plural(w.vehicles, 'vehicle'), w.minutes == null ? null : hours(w.minutes / 60)].filter(Boolean).join(' · ');

/** Every year from the first to the last, so a year without work is a gap that shows. */
const everyYear = (rows: LaborYear[]): LaborYear[] => {
  if (rows.length === 0) return [];
  const known = new Map(rows.map(row => [row.year, row]));
  const first = Math.min(...known.keys());
  return Array.from({ length: Math.max(...known.keys()) - first + 1 }, (_, i) =>
    known.get(first + i) ?? { year: first + i, sessions: 0, minutes: null, vehicles: 0 });
};

const WorkByYear = ({ rows }: { rows: LaborYear[] }) => {
  const years = everyYear(rows);
  if (years.length < 2) return null;
  const most = Math.max(...years.map(y => y.sessions));
  return <Rows title="By year">
    {years.map(y => <div key={y.year} className="up-year">
      <Text role="label">{y.year}</Text>
      <ShareBar share={(y.sessions / most) * 100} />
      <Text role="caption">{y.sessions === 0 ? 'nothing on record' : workLine(y)}</Text>
    </div>)}
  </Rows>;
};

const WHOSE: Array<[Whose, string]> = [['own', 'Own cars'], ['other', 'Other people’s'], ['open', 'Not settled']];

/** Whose cars the work was on. A visitor sees it once a day is settled; the person sees what is left too, and where to answer. */
const ForWhom = ({ split, isOwnProfile }: { split: LaborSplit; isOwnProfile: boolean }) => {
  const rows = WHOSE.flatMap(([whose, label]) => { const s = split[whose]; return s && s.sessions > 0 ? [{ whose, label, s }] : []; });
  if (rows.length === 0 || (!isOwnProfile && !split.own && !split.other)) return null;
  const most = Math.max(...rows.map(r => r.s.sessions));
  return <Rows title="Whose cars">
    {rows.map(({ whose, label, s }) => <div key={whose} className="up-year up-year--whose">
      <Text role="label">{whose === 'open' && isOwnProfile ? <Link to="/work">{label}</Link> : label}</Text>
      <ShareBar share={(s.sessions / most) * 100} />
      <Text role="caption">{workLine(s)}</Text>
    </div>)}
  </Rows>;
};

const OwnSessions = ({ userId }: { userId: string }) => {
  const [sessions, setSessions] = useState<OwnSession[]>([]);
  const [cost, setCost] = useState<{ n: number; total: number } | null>(null);
  useEffect(() => {
    let current = true;
    setSessions([]); setCost(null);
    void (async () => {
      const [recent, costs] = await Promise.all([
        supabase.from('work_sessions').select('id, session_date, days, duration_minutes, vehicle_id, title, work_type')
          .eq('user_id', userId).order('session_date', { ascending: false, nullsFirst: false }).order('id', { ascending: false }).limit(10),
        supabase.from('work_sessions').select('total_job_cost').eq('user_id', userId).gt('total_job_cost', 0).limit(1000),
      ]);
      if (!current) return;
      setSessions((recent.data ?? []) as OwnSession[]);
      const amounts = ((costs.data ?? []) as Array<{ total_job_cost: number | string }>).map(row => Number(row.total_job_cost)).filter(Number.isFinite);
      if (amounts.length > 0) setCost({ n: amounts.length, total: amounts.reduce((sum, x) => sum + x, 0) });
    })();
    return () => { current = false; };
  }, [userId]);

  return <>
    {cost && <Row label="Recorded cost">{`${formatMeasure(cost.total, 'USD')} on ${plural(cost.n, 'session')} · only you see this`}</Row>}
    <Rows title="Newest sessions">
      {sessions.map(s => {
        const name = s.title || s.work_type?.replace(/_/g, ' ') || 'work session';
        return <Row key={s.id} label={day(workSessionDays(s).at(-1))}>
          {s.vehicle_id ? <Link to={`/vehicle/${s.vehicle_id}`}>{name}</Link> : name}
          {s.duration_minutes ? ` · ${hours(s.duration_minutes / 60)}` : null}
        </Row>;
      })}
    </Rows>
  </>;
};

const UserWorkLedger: React.FC<{ userId: string; isOwnProfile: boolean }> = ({ userId, isOwnProfile }) => {
  const [read, setRead] = useState<LaborRead | null>(null);
  const [answered, setAnswered] = useState(false);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    if (!userId) return;
    let current = true;
    setRead(null); setAnswered(false); setFailed(false);
    void (async () => {
      const { data, error } = await supabase.rpc('profile_labor_read_v1', { p_user_id: userId });
      if (!current) return;
      if (error) setFailed(true); else setRead(data as LaborRead | null);
      setAnswered(true);
    })();
    return () => { current = false; };
  }, [userId]);

  if (failed) return <Text role="caption" as="p" className="up-note">Work history unavailable</Text>;
  const inferred = read?.inferred ?? null;
  const confirmed = read?.owner_confirmed ?? null;
  const main = inferred ?? confirmed;
  // Not answered yet: hold the column. Nobody's sessions: no section, never "0h".
  if (!answered) return <div aria-hidden="true" />;
  if (!read || !main) return null;
  const confirmedLine = confirmed && confirmed.sessions > 0
    ? [`${confirmed.hours == null ? '' : `${hours(confirmed.hours)} `}${isOwnProfile ? 'confirmed by you' : 'owner-confirmed'}`, plural(confirmed.sessions, 'session')].join(' · ') : null;

  return <Section title="Builder history"
    coverage={{ n: main.sessions - main.sessions_without_duration, of: main.sessions, grain: 'sessions timed', as_of: read.as_of ?? undefined }}>
    {inferred && <>
      {inferred.hours != null && <Text role="figure" as="div">{hours(inferred.hours)} inferred</Text>}
      <Text role="body" as="div">{[`${plural(inferred.sessions, 'session')} on ${plural(inferred.vehicles, 'vehicle')}`,
        inferred.last_day ? `last ${day(inferred.last_day)}` : null].filter(Boolean).join(' · ')}</Text>
    </>}
    {confirmedLine && <Text role={inferred ? 'caption' : 'body'} as="div">{confirmedLine}</Text>}
    <ForWhom split={main.for_whom ?? {}} isOwnProfile={isOwnProfile} />
    <WorkByYear rows={main.by_year ?? []} />
    {isOwnProfile && <OwnSessions userId={userId} />}
    <details className="up-how">
      <summary><Text role="label">How this is computed</Text></summary>
      <Text role="caption" as="p">{read.rule}</Text>
      {Object.entries(main.by_status ?? {}).sort(([a], [b]) => a.localeCompare(b)).map(([status, s]) =>
        <Row key={status} label={status.replace(/_/g, ' ')} role="caption">{`${plural(s.sessions, 'session')} · ${hours(s.minutes / 60)}`}</Row>)}
    </details>
  </Section>;
};

export default UserWorkLedger;
