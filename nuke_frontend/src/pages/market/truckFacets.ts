import type { TreemapNode } from '../HomePage';
import { getDefinedFamilyEras } from '../../lib/market/familyEras';

export const TRUCK_AXES = ['drive', 'bed', 'style', 'body', 'tonnage', 'era', 'series', 'trim', 'year', 'raw'] as const;
export type TruckAxis = typeof TRUCK_AXES[number];
export type TruckFilters = Partial<Record<TruckAxis, string>>;
export const TRUCK_AXIS_LABELS: Record<TruckAxis, string> = {
  drive: 'Drivetrain', bed: 'Bed length', style: 'Bed style', body: 'Cab / body', tonnage: 'Nominal class', era: 'Era', series: 'Series', trim: 'Trim', year: 'Year', raw: 'Recorded names',
};
/** What gm_truck_decode_v1 folded into vehicle_nomenclature for this vehicle (rule rows; the browser derives nothing). */
export type TruckDecoded = {
  series?: string; driven_wheels?: string; weight_class?: string; bed_length?: string; bed_style?: string;
  cab_style?: string; trim?: string; body?: string; special_edition?: string;
};
const DECODED_KEYS = ['series', 'driven_wheels', 'weight_class', 'bed_length', 'bed_style', 'cab_style', 'trim', 'body', 'special_edition'] as const;
export type TruckMember = {
  id: string; model: string | null; year: number | null; usd: number; source: string | null;
  sale_date: string | null; family: string | null; drive: string | null; body: string | null;
  cab: string | null; series: string | null; trim: string | null;
  drive_observed_at: string | null; drive_observation_id: string | null;
  decoded?: TruckDecoded | null;
};
export type TruckRead = { members: TruckMember[]; n: number; asOf: string; truncated: boolean };
function parseDecoded(value: unknown): Map<string, TruckDecoded> | null {
  const out = new Map<string, TruckDecoded>();
  if (value == null) return out; // a reader older than 20261213210700 sends no key: every fact reads unknown
  if (typeof value !== 'object' || Array.isArray(value)) return null;
  for (const [id, facts] of Object.entries(value as Record<string, unknown>)) {
    if (!facts || typeof facts !== 'object' || Array.isArray(facts)) return null;
    const d: TruckDecoded = {};
    for (const k of DECODED_KEYS) {
      const x = (facts as Record<string, unknown>)[k];
      if (x == null) continue;
      if (typeof x !== 'string') return null;
      d[k] = x;
    }
    out.set(id, d);
  }
  return out;
}
export function parseTruckMembers(value: unknown): TruckRead | null {
  const v = value as Record<string, unknown> | null;
  if (!v || !Array.isArray(v.rows) || !Number.isInteger(v.n) || typeof v.as_of !== 'string' || typeof v.truncated !== 'boolean') return null;
  const decoded = parseDecoded(v.decoded);
  if (!decoded) return null;
  const members: TruckMember[] = [];
  const ids = new Set<string>();
  for (const r of v.rows) {
    if (!Array.isArray(r) || r.length !== 14 || typeof r[0] !== 'string' || ids.has(r[0]) ||
      typeof r[3] !== 'number' || !Number.isFinite(r[3]) || r[3] <= 0 ||
      r.some((x, i) => i !== 2 && i !== 3 && x != null && typeof x !== 'string') ||
      (r[2] != null && !Number.isInteger(r[2]))) return null;
    ids.add(r[0]);
    members.push({ id: r[0], model: r[1], year: r[2], usd: r[3], source: r[4], sale_date: r[5],
      family: r[6], drive: r[7], body: r[8], cab: r[9], series: r[10], trim: r[11], drive_observed_at: r[12], drive_observation_id: r[13],
      decoded: decoded.get(r[0]) ?? null });
  }
  if ((v.n as number) < members.length || (!v.truncated && v.n !== members.length)) return null;
  return { members, n: v.n as number, asOf: v.as_of, truncated: v.truncated };
}

const TONNAGE: Record<string, string> = { '1500': '½-ton series', '2500': '¾-ton series', '3500': '1-ton series' };
const BED: Record<string, string> = { short: 'Short bed', long: 'Long bed' };
const CAB: Record<string, string> = { regular: 'Regular cab', extended: 'Extended cab', crew: 'Crew cab' };
const BODY: Record<string, string> = { chassis_cab: 'Cab & chassis', chassis_cowl: 'Chassis & cowl', stake: 'Stake bed', panel: 'Panel' };

/**
 * Every fact but drivetrain and year is the stored decode (vehicle_nomenclature, from rule rows). A truck the decode
 * has not read, or a fact it left open, is "Unknown": this file never reads a fact out of the model text.
 * Drivetrain stays the reader's custody-checked current configuration: a model designation is identity evidence,
 * never current drivetrain evidence.
 */
export function truckFacet(member: TruckMember, axis: TruckAxis, make: string): string {
  if (axis === 'raw') return member.model || 'Unknown recorded name';
  if (axis === 'year') return member.year == null ? 'Unknown year' : String(member.year);
  if (axis === 'drive') return ({ '2WD': '2WD', RWD: '2WD', FWD: '2WD', '4WD': '4WD', AWD: 'AWD', conflict: 'Conflicting drivetrain' } as Record<string, string>)[member.drive ?? ''] ?? 'Unknown drivetrain';
  const d = member.decoded ?? {};
  if (axis === 'trim') return d.special_edition ?? d.trim ?? 'Unknown trim';
  if (axis === 'series') return d.series ?? 'Unresolved series';
  if (axis === 'tonnage') return TONNAGE[d.weight_class ?? ''] ?? 'Unknown nominal class';
  if (axis === 'bed') return BED[d.bed_length ?? ''] ?? 'Unknown bed length';
  if (axis === 'style') return d.bed_style ?? 'Unknown bed style';
  if (axis === 'body') return BODY[d.body ?? ''] ?? CAB[d.cab_style ?? ''] ?? 'Unknown cab / body';
  if (member.year == null) return 'Unknown era';
  const eraFamily = d.series && /^(?:[CKRV](?:10|20|30)|[CKRV](?:1500|2500|3500))$/.test(d.series) ? 'C10' : d.series ?? '';
  const eras = getDefinedFamilyEras(make, eraFamily).filter(e => member.year! >= e.yearStart && member.year! <= e.yearEnd);
  if (eras.length > 1) return `${member.year} (era unresolved)`;
  const era = eras[0];
  // A model-year decade is explicitly a fallback, not a manufactured generation.
  return era?.label ?? `${Math.floor(member.year / 10) * 10}s (year band)`;
}
export function readTruckNavigation(params: URLSearchParams): { axis: TruckAxis | 'vehicles'; filters: TruckFilters } {
  const group = params.get('truck_group');
  const axis = group === 'vehicles' || TRUCK_AXES.includes(group as TruckAxis) ? group as TruckAxis | 'vehicles' : 'drive';
  const filters: TruckFilters = {};
  for (const a of TRUCK_AXES) { const value = params.get(`truck_${a}`); if (value) filters[a] = value; }
  return { axis, filters };
}
export function filterTruckMembers(members: readonly TruckMember[], filters: TruckFilters, make: string): TruckMember[] {
  return members.filter(m => TRUCK_AXES.every(a => !filters[a] || truckFacet(m, a, make) === filters[a]));
}
export function partitionTruckMembers(members: readonly TruckMember[], axis: TruckAxis | 'vehicles', make: string): TreemapNode[] {
  const groups = new Map<string, TreemapNode>();
  for (const m of members) {
    const key = axis === 'vehicles' ? m.id : truckFacet(m, axis, make);
    const existing = groups.get(key);
    if (existing) { existing.count++; existing.usd = (existing.usd ?? 0) + m.usd; existing.value += m.usd; }
    else groups.set(key, { name: axis === 'vehicles' ? [m.year, make, m.model].filter(Boolean).join(' ') : key,
      count: 1, usd: m.usd, value: m.usd, ...(axis === 'vehicles' ? { id: m.id, isVehicle: true } : {}) });
  }
  return [...groups.values()].sort((a, b) => b.value - a.value || a.name.localeCompare(b.name));
}
