// map/WireFindings.tsx — what the database's check says of a wire: its verdict in one line for a list, and on its record one
// row per rule that applies to it, with the reason. The wire's record and the connector's wire list draw both from here.

import React from 'react';
import type { CSSProperties } from 'react';
import type { Colorway } from '../connector-inspector/colorways';
import type { MapWire, WireRule } from './useWiringMap';
import { mask } from './useWorkspaceSelection';
import { findingsOf, verdictOf } from './wireChecks';
import './physical-record.css';

export function WireVerdict({ cw, w, rules }: { cw: Colorway; w: MapWire; rules: WireRule[] }) {
  const v = verdictOf(w);
  if (v === 'UNCHECKED') return null;
  const about = v === 'RIGHT' ? [] : findingsOf(w, rules, v === 'WRONG' ? 'fail' : 'hold');
  return (
    <span style={{ display: 'block', fontSize: 14, color: v === 'RIGHT' ? cw.ok : v === 'WRONG' ? cw.danger : cw.warn, fontWeight: 700 }}>
      {v}{about.length ? ` — ${about.map(f => f.rule.name.toUpperCase()).join(', ')}` : ''}
    </span>
  );
}

const WORD = { fail: 'Wrong', hold: 'Open', pass: 'Right' } as const;

export function WireChecked({ cw, w, rules }: { cw: Colorway; w: MapWire; rules: WireRule[] }) {
  return (
    <dl className="physical-record-fields" style={{ '--record-muted': cw.inkMuted, '--record-border': cw.border } as CSSProperties}>
      {rules.flatMap(rule => {
        const [result, note] = w.checks?.[rule.key] ?? [];
        return result ? [(
          <div key={rule.key} title={rule.says}>
            <dt>{rule.name}</dt>
            <dd>
              <b style={{ color: result === 'pass' ? cw.ok : result === 'fail' ? cw.danger : cw.warn }}>{WORD[result]}</b> — {mask(note)}
              {result !== 'pass' && <span style={{ display: 'block', color: cw.inkMuted }}>{rule.toDo}</span>}
            </dd>
          </div>
        )] : [];
      })}
    </dl>
  );
}
