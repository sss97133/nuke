// Organizations directory: who the records come from, most cars on file first
import React, { useState, useEffect, useMemo } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { OrgLogo } from '../components/common/OrgLogo';
import { Search, Plus, ArrowUpDown } from 'lucide-react';

interface Organization {
  id: string;
  business_name: string;
  legal_name?: string;
  business_type: string;
  description?: string;
  logo_url?: string;
  website?: string;
  city?: string;
  state?: string;
  country?: string;
  is_tradable: boolean;
  stock_symbol?: string;
  created_at: string;
  total_vehicles?: number;
  total_images?: number;
  total_events?: number;
}

type SortKey = 'vehicles' | 'recent' | 'name';

const SORT_OPTIONS: { key: SortKey; label: string }[] = [
  { key: 'vehicles', label: 'Most cars' },
  { key: 'recent', label: 'Newest' },
  { key: 'name', label: 'Name' },
];

const TYPE_LABELS: Record<string, string> = {
  auction_house: 'Auction House',
  dealership: 'Dealership',
  collection: 'Collection',
  forum: 'Forum',
  specialty_shop: 'Specialty',
  restoration_shop: 'Restoration',
  performance_shop: 'Performance',
  body_shop: 'Body Shop',
  garage: 'Garage',
  builder: 'Builder',
  marketplace: 'Marketplace',
  dealer: 'Dealer',
  developer: 'Developer',
  motorsport_event: 'Motorsport',
  rally_event: 'Rally',
  fabrication: 'Fabrication',
  detailing: 'Detailing',
  concours: 'Concours',
  automotive_expo: 'Expo',
  club: 'Club',
  media: 'Media',
  registry: 'Registry',
  villa_rental: 'Villa / Rental',
  event_company: 'Event Company',
  restaurant_food: 'Restaurant / Food',
  hotel_lodging: 'Hotel / Lodging',
  property_management: 'Property',
  travel_tourism: 'Travel / Tourism',
  art_creative: 'Art / Creative',
  retail_other: 'Retail',
  health_medical: 'Health / Medical',
  professional_services: 'Professional Services',
  sport_recreation: 'Sport / Recreation',
  marine_nautical: 'Marine / Nautical',
  education: 'Education',
  construction_services: 'Construction',
  car_rental: 'Car Rental',
  other: 'Other',
};

function formatNum(value: number): string {
  if (value >= 1_000_000) return `${(value / 1_000_000).toFixed(1)}M`;
  if (value >= 10_000) return `${(value / 1_000).toFixed(0)}K`;
  if (value >= 1_000) return `${(value / 1_000).toFixed(1)}K`;
  return value.toLocaleString();
}

const SHOWN = 1000;   // what the API gives in one read

export default function Organizations() {
  const [searchParams] = useSearchParams();
  const urlSort = searchParams.get('sort') as SortKey;

  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [total, setTotal] = useState(0);
  const [everyone, setEveryone] = useState<{ all: number; withCars: number } | null>(null);
  const [types, setTypes] = useState<string[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [searchQuery, setSearchQuery] = useState(searchParams.get('search') || '');
  const [typeFilter, setTypeFilter] = useState(searchParams.get('type') || 'all');
  const [sortKey, setSortKey] = useState<SortKey>(SORT_OPTIONS.some(o => o.key === urlSort) ? urlSort : 'vehicles');
  const [attempt, setAttempt] = useState(0);

  // The database sorts and searches all of them. The page read the newest thousand of 4,552 and sorted those, so Bring a Trailer and
  // Mecum were not on it (2026-12-31).
  const words = searchQuery.replace(/[,()"\\%*]/g, ' ').trim().split(/\s+/).join('%');
  useEffect(() => {
    let live = true;
    const timer = setTimeout(async () => {
      let read = supabase
        .from('businesses')
        .select('id, business_name, legal_name, business_type, description, logo_url, website, city, state, country, is_tradable, stock_symbol, created_at, total_vehicles, total_images, total_events', { count: 'exact' })
        .eq('is_public', true);
      if (typeFilter !== 'all') read = read.eq('business_type', typeFilter);
      if (words) read = read.or(['business_name', 'description', 'city', 'state'].map(column => `${column}.ilike.%${words}%`).join(','));
      if (sortKey === 'vehicles') read = read.order('total_vehicles', { ascending: false, nullsFirst: false });
      if (sortKey === 'recent') read = read.order('created_at', { ascending: false });
      const { data, error, count } = await read.order('business_name').order('id').limit(SHOWN);
      if (!live) return;
      setLoadError(error ? 'Organization records could not be read.' : null);
      setOrganizations(error ? [] : (data as Organization[]) ?? []);
      setTotal(error ? 0 : count ?? 0);
      if (!error) setTypes(seen => [...new Set([...seen, ...(data ?? []).map(o => o.business_type).filter(Boolean)])].sort());
      setLoading(false);
    }, words ? 300 : 0);
    return () => { live = false; clearTimeout(timer); };
  }, [words, typeFilter, sortKey, attempt]);

  useEffect(() => {
    let live = true;
    const all = () => supabase.from('businesses').select('id', { count: 'exact', head: true }).eq('is_public', true);
    Promise.all([all(), all().gt('total_vehicles', 0)]).then(([a, b]) => {
      if (live && a.count != null && b.count != null) setEveryone({ all: a.count, withCars: b.count });
    }, () => {});
    return () => { live = false; };
  }, []);

  // One card a name: the record with the most cars stands for it.
  const displayOrgs = useMemo(() => {
    const best = new Map<string, Organization>();
    for (const o of organizations) {
      const name = (o.business_name || '').trim() || '(unnamed)';
      const kept = best.get(name);
      if (!kept || (o.total_vehicles || 0) > (kept.total_vehicles || 0)) best.set(name, o);
    }
    return organizations.filter(o => best.get((o.business_name || '').trim() || '(unnamed)') === o);
  }, [organizations]);

  if (loading) {
    return (
      <div style={{ padding: '40px', textAlign: 'center', color: 'var(--text-muted)', fontSize: '12px' }}>
        Loading organizations...
      </div>
    );
  }

  return (
    <div style={{ padding: '20px', maxWidth: '1400px', margin: '0 auto' }}>
      {loadError && <div role="alert">{loadError} <button type="button" onClick={() => setAttempt(n => n + 1)}>Read again</button></div>}
      {/* Header */}
      <div style={{ marginBottom: '16px', display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
        <div>
          <h1 style={{ fontSize: '19px', fontWeight: 700, marginBottom: '4px', letterSpacing: '-0.02em' }}>
            Organizations
          </h1>
          <p style={{ fontSize: '11px', color: 'var(--text-muted)', margin: 0 }}>
            Auction houses, dealers, shops and collections{everyone && `: ${everyone.all.toLocaleString('en-US')}, ${everyone.withCars.toLocaleString('en-US')} of them with cars on file`}
          </p>
        </div>
        <Link
          to="/org/create"
          className="button button-primary"
          style={{ textDecoration: 'none', fontSize: '11px', display: 'flex', alignItems: 'center', gap: '4px' }}
        >
          <Plus size={12} /> Add Organization
        </Link>
      </div>

      {/* Search + Sort + Filter Bar */}
      <div style={{
        display: 'flex',
        gap: '8px',
        marginBottom: '16px',
        alignItems: 'center',
        flexWrap: 'wrap',
      }}>
        {/* Search */}
        <div style={{ flex: 1, minWidth: '200px', position: 'relative' }}>
          <Search size={13} style={{
            position: 'absolute', left: '8px', top: '50%', transform: 'translateY(-50%)',
            color: 'var(--text-muted)',
          }} />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            placeholder="Search by name, location..."
            className="form-input"
            style={{ fontSize: '12px', paddingLeft: '28px', width: '100%' }}
          />
        </div>

        {/* Type filter */}
        <select
          value={typeFilter}
          onChange={(e) => setTypeFilter(e.target.value)}
          className="form-select"
          style={{ fontSize: '11px', minWidth: '120px' }}
        >
          <option value="all">All Types</option>
          {types.map(type => (
            <option key={type} value={type}>
              {TYPE_LABELS[type] || type.replace(/_/g, ' ').replace(/\b\w/g, c => c.toUpperCase())}
            </option>
          ))}
        </select>

        {/* Sort */}
        <div style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
          <ArrowUpDown size={12} style={{ color: 'var(--text-muted)' }} />
          <select
            value={sortKey}
            onChange={(e) => setSortKey(e.target.value as SortKey)}
            className="form-select"
            style={{ fontSize: '11px', minWidth: '100px' }}
          >
            {SORT_OPTIONS.map(opt => (
              <option key={opt.key} value={opt.key}>{opt.label}</option>
            ))}
          </select>
        </div>

        {/* Count */}
        <div style={{ fontSize: '9px', color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>
          {organizations.length < total ? `${organizations.length.toLocaleString('en-US')} of ${total.toLocaleString('en-US')} shown` : `${displayOrgs.length.toLocaleString('en-US')} shown`}
        </div>
      </div>

      {/* Organizations Grid */}
      {displayOrgs.length === 0 ? (
        <div style={{
          background: 'var(--surface)',
          border: '1px solid var(--border)', padding: '60px 20px',
          textAlign: 'center',
        }}>
          <div style={{ fontSize: '15px', fontWeight: 700, marginBottom: '8px' }}>
            No organizations match your filters
          </div>
          <div style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '16px' }}>
            Try adjusting your search or filters
          </div>
          <button
            onClick={() => { setSearchQuery(''); setTypeFilter('all'); }}
            className="button button-secondary button-small"
            style={{ fontSize: '11px' }}
          >
            Clear Filters
          </button>
        </div>
      ) : (
        <div style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fill, minmax(340px, 1fr))',
          gap: '12px',
        }}>
          {displayOrgs.map(org => (
            <OrgCard key={org.id} org={org} to={`/org/${org.id}`} />
          ))}
        </div>
      )}
    </div>
  );
}

/** One organization: who it is and what is on file with it */
function OrgCard({ org, to }: { org: Organization; to: string }) {
  const typeLabel = TYPE_LABELS[org.business_type] || org.business_type?.replace(/_/g, ' ').replace(/\b\w/g, c => c.toUpperCase()) || '—';
  const metrics = [
    { value: org.total_vehicles || 0, label: 'Vehicles' },
    { value: org.total_images || 0, label: 'Images' },
    { value: org.total_events || 0, label: 'Events' },
  ].filter(m => m.value > 0);

  const location = [org.city, org.state].filter(v => v && !/^(not provided|n\/a|unknown|none)$/i.test(v.trim())).join(', ');

  return (
    <Link
      to={to}
      className="hover-lift"
      style={{
        textDecoration: 'none',
        color: 'inherit',
        background: 'var(--white)',
        border: '1px solid var(--border)', overflow: 'hidden',
        transition: '0.12s',
        display: 'flex',
        flexDirection: 'column',
      }}
    >
      {/* Logo / Visual Header */}
      <div style={{ height: '120px', position: 'relative', overflow: 'hidden' }}>
        <OrgLogo
          website={org.website}
          logoUrl={org.logo_url}
          businessType={org.business_type}
          businessName={org.business_name}
          variant="card"
          style={{ width: '100%', height: '100%' }}
        />

        {/* Type badge - top left */}
        <div style={{
          position: 'absolute',
          top: '8px',
          left: '8px',
          background: 'rgba(0,0,0,0.75)',
          color: 'var(--surface-elevated)',
          padding: '2px 7px', fontSize: '9px',
          fontWeight: 600,
          backdropFilter: 'blur(4px)',
        }}>
          {typeLabel}
        </div>

        {/* Stock symbol badge */}
        {org.is_tradable && org.stock_symbol && (
          <div style={{
            position: 'absolute',
            top: '8px',
            right: '8px',
            background: 'rgba(0,0,0,0.85)',
            color: '#00ff00',
            padding: '2px 7px', fontSize: '9px',
            fontWeight: 700,
            fontFamily: "'Courier New', monospace",
          }}>
            ${org.stock_symbol}
          </div>
        )}

      </div>

      {/* Content */}
      <div style={{ padding: '10px 12px', flex: 1, display: 'flex', flexDirection: 'column' }}>
        {/* Name + location */}
        <div style={{ marginBottom: '6px' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '6px', marginBottom: '2px' }}>
            <OrgLogo
              website={org.website}
              logoUrl={org.logo_url}
              businessType={org.business_type}
              size={16}
              variant="icon"
              style={{ flexShrink: 0 }}
            />
            <h3 style={{
              fontSize: '12px',
              fontWeight: 700,
              margin: 0,
              flex: 1,
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}>
              {org.business_name}
            </h3>
          </div>
          {location && (
            <div style={{ fontSize: '9px', color: 'var(--text-muted)', marginLeft: '22px' }}>
              {location}
            </div>
          )}
        </div>

        {/* Description (truncated) */}
        {org.description && (
          <div style={{
            fontSize: '7.5pt',
            color: 'var(--text-secondary)',
            lineHeight: 1.4,
            marginBottom: '8px',
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}>
            {org.description}
          </div>
        )}

        {/* Spacer */}
        <div style={{ flex: 1 }} />

        {/* Quantitative metrics row */}
        {metrics.length > 0 ? (
          <div style={{
            display: 'grid',
            gridTemplateColumns: `repeat(${metrics.length}, 1fr)`,
            gap: '8px',
            paddingTop: '8px',
            borderTop: '1px solid var(--border-light, #eee)',
          }}>
            {metrics.map((m, i) => (
              <div key={i} style={{ textAlign: 'center' }}>
                <div style={{
                  fontSize: '15px',
                  fontWeight: 700,
                  color: 'var(--text)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: '3px',
                }}>
                  {formatNum(m.value)}
                </div>
                <div style={{
                  fontSize: '6.5pt',
                  color: 'var(--text-muted)',
                  marginTop: '1px',
                  textTransform: 'uppercase',
                  letterSpacing: '0.03em',
                }}>
                  {m.label}
                </div>
              </div>
            ))}
          </div>
        ) : (
          <div style={{
            paddingTop: '8px',
            borderTop: '1px solid var(--border)',
            textAlign: 'center',
            fontSize: '8px',
            fontWeight: 700,
            textTransform: 'uppercase' as const,
            letterSpacing: '0.08em',
            color: 'var(--text-muted)',
          }}>
            No cars on file yet
          </div>
        )}

      </div>
    </Link>
  );
}
