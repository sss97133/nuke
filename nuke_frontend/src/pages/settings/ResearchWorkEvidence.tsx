import React from 'react';
import { Link } from 'react-router-dom';

type Vehicle = { vehicle_id: string; title: string };
type RecordValue = Record<string, unknown>;
const uuid = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/i;
const record = (x: unknown): x is RecordValue => x !== null && typeof x === 'object' && !Array.isArray(x);
const id = (x: unknown): x is string => typeof x === 'string' && uuid.test(x);
const processName = (key: unknown) => {
  if (typeof key !== 'string') return '';
  const words = key.replace(/[._]/g, ' ');
  const welding = /^welding (tig|mig)$/i.exec(words);
  return welding ? welding[1].toUpperCase() + ' welding' : words;
};
const day = (value: unknown) => {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(value + 'T00:00:00Z');
  return Number.isFinite(date.getTime()) ? date.toLocaleDateString(undefined, { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' }) : null;
};

export default function ResearchWorkEvidence({ evidence, vehicles }: { evidence: unknown; vehicles: readonly Vehicle[] }) {
  if (!record(evidence) || !Array.isArray(evidence.witnesses)) return null;
  const titles = new Map(vehicles.map(vehicle => [vehicle.vehicle_id, vehicle.title]));
  const rows = evidence.witnesses.flatMap((w: unknown) => {
    if (!record(w) || !id(w.vehicle_id) || !titles.has(w.vehicle_id) || !id(w.work_order_id) || !id(w.operation_id) || !id(w.specification_id)) return [];
    if (w.viewer_is_performer !== true && w.public_job !== true) return [];
    const supports = w.direction === 'for' && w.kind === 'reported_performed_spec';
    const against = w.direction === 'against' && w.kind === 'requested_spec_conflict';
    if ((!supports && !against) || !['corroborating', 'direct'].includes(String(w.strength))) return [];
    const compared = Array.isArray(w.compared_performed) ? w.compared_performed.filter((p): p is RecordValue & { specification_id: string } => record(p) && id(p.specification_id)) : [];
    if (against && compared.length === 0) return [];
    const base = '/jobs/' + w.work_order_id + '#job-specification-';
    const skills = Array.isArray(w.capabilities) ? w.capabilities.map(processName).filter(Boolean).join(', ') : '';
    const operation = Number.isInteger(w.line_number) ? 'Operation ' + w.line_number : 'Job operation';
    const date = day(w.demonstrated_on);
    return [<li key={w.specification_id}>
      <strong>{supports ? 'Reported performed' : 'Requested work differs from performed work'}{processName(w.process_key) && ' · ' + processName(w.process_key)}</strong>
      <p>{titles.get(w.vehicle_id)} · {operation}{date && <> · <time dateTime={String(w.demonstrated_on)}>{date}</time></>}</p>
      <p>{w.strength === 'direct' ? 'Direct' : 'Corroborating'} {against ? 'evidence against the requested specification' : 'evidence for the reported work'}{skills && ' · ' + skills}</p>
      {processName(w.material_key) && <p>{against ? 'Requested' : 'Reported'} material · {processName(w.material_key)}</p>}
      <p>{[w.viewer_is_performer === true && 'You are listed as a performer', w.public_job === true && 'Public job record'].filter(Boolean).join(' · ')} · <Link to={base + w.specification_id}>{against ? 'Open requested specification' : 'Open performed specification'}</Link></p>
      {against && compared.map(p => <p key={p.specification_id}><Link to={base + p.specification_id}>
        Open performed specification{processName(p.process_key) && ' · ' + processName(p.process_key)}
      </Link>
        {p.process_relation === 'different' && ' · Different process'}
        {p.material_relation === 'different' && ' · Different material'}
        {processName(p.material_key) && ' · ' + processName(p.material_key)}
      </p>)}
    </li>];
  });
  if (!rows.length) return null;
  return <section aria-label="Work on these vehicles">
    <h2>Work on these vehicles</h2>
    <p>Dated job records for vehicles in this research topic.</p>
    {typeof evidence.total_witnesses === 'number' && evidence.total_witnesses > 50 &&
      <p>Showing {rows.length} of {evidence.total_witnesses} work records, most recent first.</p>}
    <ul className="research-list">{rows}</ul>
  </section>;
}
