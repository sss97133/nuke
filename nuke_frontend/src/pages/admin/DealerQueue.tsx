/**
 * Private admin weekly dealer queue. Gated by RequireAdmin + AdminShell.
 * Data comes from the aeo-dealer-queue edge function (admin JWT, service_role
 * stays on the server). Copy draft note only — nothing is sent.
 */
import React, { useEffect, useMemo, useState } from 'react';
import { Bar, BarChart, CartesianGrid, Legend, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { supabase } from '../../lib/supabase';
import './DealerQueue.css';

type ContactField = { value: string | null; source_url: string | null };
type DealerQueueRow = {
  handle: string;
  display_name: string | null;
  source: string;
  first_seen: string | null;
  location: string | null;
  location_source_url: string | null;
  bat_member_url: string | null;
  vehicle_url: string | null;
  vehicle_year: number | null;
  vehicle_make: string | null;
  vehicle_model: string | null;
  website: ContactField;
  phone: ContactField;
  email: ContactField;
  status: 'matched' | 'candidate' | 'needs_enrichment';
  draft_note: string | null;
};
type RateRow = {
  week_start: string;
  source: string;
  new_dealer?: number | null;
  new_private?: number | null;
};

/** UTC ISO Monday, same rule as aeo_new_dealers_weekly / map.utcMonday. */
export function utcMonday(input?: string | Date | null): string {
  const date = input
    ? (input instanceof Date ? input : new Date(`${input}T00:00:00Z`))
    : new Date();
  const day = date.getUTCDay();
  const offset = day === 0 ? -6 : 1 - day;
  const monday = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate() + offset));
  return monday.toISOString().slice(0, 10);
}

type QueueResponse = {
  week_start: string;
  dealers: DealerQueueRow[];
  rates: RateRow[];
};

function useNoIndex() {
  useEffect(() => {
    const existing = document.querySelector('meta[name="robots"]');
    const el = existing ?? document.createElement('meta');
    const previous = existing?.getAttribute('content') ?? null;
    if (!existing) {
      el.setAttribute('name', 'robots');
      document.head.appendChild(el);
    }
    el.setAttribute('content', 'noindex, nofollow');
    document.title = 'Dealer queue — Admin — Nuke';
    return () => {
      if (existing) {
        if (previous == null) existing.removeAttribute('content');
        else existing.setAttribute('content', previous);
      } else {
        el.remove();
      }
    };
  }, []);
}

function formatWhen(value: string | null): string {
  if (!value) return '—';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat('en-US', {
    timeZone: 'UTC',
    year: 'numeric',
    month: 'short',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    timeZoneName: 'short',
  }).format(date);
}

function ContactCell({ label, field }: { label: string; field: DealerQueueRow['website'] }) {
  if (!field.value) return null;
  return (
    <span>
      {label}: {field.source_url
        ? <a href={field.source_url} target="_blank" rel="noreferrer">{field.value}</a>
        : field.value}
    </span>
  );
}

function chartRows(rates: RateRow[]) {
  const byWeek = new Map<string, Record<string, string | number>>();
  for (const row of rates) {
    const week = (row.week_start || '').slice(0, 10);
    if (!week) continue;
    const entry = byWeek.get(week) ?? { week };
    const source = (row.source || 'unknown').toLowerCase();
    entry[`${source}_dealer`] = Number(row.new_dealer || 0);
    entry[`${source}_private`] = Number(row.new_private || 0);
    byWeek.set(week, entry);
  }
  return [...byWeek.values()];
}

async function copyText(text: string) {
  await navigator.clipboard.writeText(text);
}

export default function DealerQueue() {
  useNoIndex();
  const [week, setWeek] = useState(() => utcMonday());
  const [payload, setPayload] = useState<QueueResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    (async () => {
      const { data, error: fnError } = await supabase.functions.invoke('aeo-dealer-queue', {
        body: { week },
      });
      if (cancelled) return;
      if (fnError) {
        setPayload(null);
        setError(fnError.message || 'Could not load the dealer queue.');
        setLoading(false);
        return;
      }
      const body = data as QueueResponse | { error?: string };
      if (body && 'error' in body && body.error && !('dealers' in body)) {
        setPayload(null);
        setError(String(body.error));
        setLoading(false);
        return;
      }
      setPayload(body as QueueResponse);
      if ((body as QueueResponse).week_start) setWeek((body as QueueResponse).week_start);
      setLoading(false);
    })();
    return () => { cancelled = true; };
  }, [week]);

  const chart = useMemo(() => chartRows(payload?.rates || []), [payload]);

  return (
    <div className="dealer-queue">
      <h1>Dealer queue</h1>
      <p className="dealer-queue-lead">
        New dealers first seen in the selected UTC week. Copy a draft note to the clipboard;
        nothing is sent from this page.
      </p>
      <div className="dealer-queue-toolbar">
        <label>
          Week starting (UTC Monday)
          <input
            type="date"
            value={week}
            onChange={(event) => {
              const next = event.target.value;
              if (next) setWeek(utcMonday(next));
            }}
          />
        </label>
        <span className="dealer-queue-status">
          {loading ? 'Loading…' : `${payload?.dealers.length ?? 0} dealers`}
        </span>
      </div>
      {error ? <p className="dealer-queue-error" role="alert">{error}</p> : null}

      <div className="dealer-queue-chart" aria-label="Weekly new seller rates">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={chart} margin={{ top: 8, right: 12, left: 0, bottom: 0 }}>
            <CartesianGrid strokeDasharray="3 3" />
            <XAxis dataKey="week" />
            <YAxis allowDecimals={false} />
            <Tooltip />
            <Legend />
            <Bar dataKey="bat_dealer" name="BaT dealer" stackId="bat" fill="#2563eb" />
            <Bar dataKey="bat_private" name="BaT private" stackId="bat" fill="#93c5fd" />
            <Bar dataKey="cars_and_bids_dealer" name="C&B dealer" stackId="cab" fill="#b45309" />
            <Bar dataKey="cars_and_bids_private" name="C&B private" stackId="cab" fill="#fcd34d" />
          </BarChart>
        </ResponsiveContainer>
      </div>

      <div className="dealer-queue-table-wrap">
        <table className="dealer-queue-table">
          <thead>
            <tr>
              <th>Handle</th>
              <th>Source</th>
              <th>First seen</th>
              <th>Location</th>
              <th>Vehicle</th>
              <th>Contact</th>
              <th>Status</th>
              <th>Draft</th>
            </tr>
          </thead>
          <tbody>
            {(payload?.dealers || []).map((row) => {
              const vehicleLabel = [row.vehicle_year, row.vehicle_make, row.vehicle_model].filter(Boolean).join(' ') || 'Vehicle page';
              return (
                <tr key={`${row.source}:${row.handle}`}>
                  <td>
                    {row.bat_member_url
                      ? <a href={row.bat_member_url} target="_blank" rel="noreferrer">{row.handle}</a>
                      : row.handle}
                    {row.display_name && row.display_name !== row.handle
                      ? <div>{row.display_name}</div>
                      : null}
                  </td>
                  <td>{row.source}</td>
                  <td>{formatWhen(row.first_seen)}</td>
                  <td>
                    {row.location
                      ? (row.location_source_url
                        ? <a href={row.location_source_url} target="_blank" rel="noreferrer">{row.location}</a>
                        : row.location)
                      : '—'}
                  </td>
                  <td>
                    {row.vehicle_url
                      ? <a href={row.vehicle_url} target="_blank" rel="noreferrer">{vehicleLabel}</a>
                      : '—'}
                  </td>
                  <td>
                    <div className="dealer-queue-contacts">
                      <ContactCell label="Website" field={row.website} />
                      <ContactCell label="Phone" field={row.phone} />
                      <ContactCell label="Email" field={row.email} />
                      {!row.website.value && !row.phone.value && !row.email.value ? '—' : null}
                    </div>
                  </td>
                  <td>
                    <span className={`dealer-queue-badge dealer-queue-badge--${row.status}`}>{row.status.replace('_', ' ')}</span>
                  </td>
                  <td>
                    <button
                      type="button"
                      className="dealer-queue-copy"
                      disabled={!row.draft_note}
                      title={row.draft_note ? 'Copy the draft outreach note' : 'No public vehicle page to cite'}
                      onClick={async () => {
                        if (!row.draft_note) return;
                        await copyText(row.draft_note);
                        setCopied(row.handle);
                      }}
                    >
                      {copied === row.handle ? 'Copied' : 'Copy draft note'}
                    </button>
                  </td>
                </tr>
              );
            })}
            {!loading && (payload?.dealers.length ?? 0) === 0 && !error ? (
              <tr><td colSpan={8}>No new dealers in this week.</td></tr>
            ) : null}
          </tbody>
        </table>
      </div>
    </div>
  );
}
