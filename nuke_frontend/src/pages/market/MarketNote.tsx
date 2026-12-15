import { useRef, useState } from 'react';
import { marketNoteFile, noteNumber, vehicleName, type NoteEvidence } from './noteDocument';
import type { MarketRecord } from './marketRecords';
import './MarketNote.css';

export default function MarketNote({ evidence, rows }: { evidence: NoteEvidence; rows: MarketRecord[] }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [opened, setOpened] = useState(false);
  const [result, setResult] = useState<'requested' | 'failed' | null>(null);
  const { selection } = evidence;
  const download = (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const title = String(form.get('title') ?? '').trim() || evidence.scope + ' · ' + selection.dates;
    const text = String(form.get('thought') ?? '').trim();
    const pick = form.get('example');
    const examples = pick === 'top' ? rows.slice(0, 3) : rows.filter(row => row.vehicleId === pick);
    try {
      const content = marketNoteFile(evidence, title, text, examples);
      const url = URL.createObjectURL(new Blob([content], { type: 'text/html;charset=utf-8' }));
      const link = document.createElement('a');
      link.href = url;
      link.download = 'Nuke-market-' + evidence.asOf.slice(0, 10) + '.html';
      document.body.append(link);
      link.click();
      link.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
      setResult('requested');
    } catch { setResult('failed'); }
  };
  return <>
    <button type="button" className="market-note-open" aria-haspopup="dialog" onClick={() => {
      setOpened(true);
      dialog.current?.showModal();
    }}>Save note</button>
    <dialog className="market-note" aria-labelledby="market-note-heading" ref={dialog}>
      {opened && <form method="dialog" onSubmit={download} onChange={() => setResult(null)} autoComplete="off">
        <header>
          <strong id="market-note-heading">Save a market note</strong>
          <button type="button" onClick={() => dialog.current?.close()}>Close</button>
        </header>
        <div>{evidence.scope} · {selection.label}</div>
        <div>{selection.dates} · {noteNumber(selection.n)} {selection.n === 1 ? 'record' : 'records'} · ${noteNumber(selection.usd)}</div>
        {evidence.change && <p>{evidence.change}</p>}
        <label>Title
          <input name="title" maxLength={140} placeholder={evidence.scope} />
        </label>
        <label>What did you notice?
          <textarea name="thought" maxLength={2000} rows={4} />
        </label>
        {rows.length > 0 && <label>Include examples
          <select name="example" defaultValue="top">
            <option value="top">Highest recorded amounts ({Math.min(3, rows.length)})</option>
            <option value="">No examples</option>
            {rows.map(row => <option key={row.vehicleId} value={row.vehicleId}>
              {vehicleName(row)} · ${noteNumber(row.usd)}
            </option>)}
          </select>
        </label>}
        <p>Download a page with the figures and links. Your writing stays on this device. Changing the view clears the draft.</p>
        <button type="submit">Download note</button>
        {result && <div role="status">{result === 'failed' ? 'Download unavailable. Your draft is still here.' : 'Download requested. Check your downloads.'}</div>}
      </form>}
    </dialog>
  </>;
}
