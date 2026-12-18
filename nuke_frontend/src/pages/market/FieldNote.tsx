import { useState } from 'react';
import { BookOpen, Check, Download } from 'lucide-react';
import { Sheet } from './FindSheet';
import { type Notebook, type Page, type Reference, reference } from './findNotebook';
import { downloadNote } from './noteDocument';
import {
  bidCaption, workingBrief, fieldLimit, fieldNoteFile, fieldSource, sampleDetail, sampleFor, sampleLimit, sampleTitle,
  type Choice, type FieldSource,
} from './fieldNoteFile';
import './FieldNote.css';

function Stamp({ value }: { value: string }) {
  return <time dateTime={value} title={value}>{new Date(value).toLocaleString('en-US', {
    dateStyle: 'medium', timeStyle: 'short', timeZone: 'UTC',
  })} UTC</time>;
}

function Source({ item: s, order, privateNote }: { item: FieldSource; order: number; privateNote?: string }) {
  const [reading, setReading] = useState(false);
  return <section className="df-cited">
    <small>{order} / {s.label}</small>
    <h3>{s.title}</h3>
    {s.evidence && <p className="df-copy">{s.evidence}</p>}
    {s.plots && <figure className="df-note-bids">
      {s.plots.map(plot => <div key={plot.label}>
        <strong>{plot.label}</strong>
        <div aria-hidden="true">{plot.heights.map((height, i) => <span key={i} style={{ height: height + '%' }} />)}</div>
      </div>)}
      <figcaption>{bidCaption}</figcaption>
    </figure>}
    {s.assessment && <small>Nuke interpreted the ad. No independent inspection.</small>}
    {s.writing && <p className="df-copy">My note<br />{s.writing}</p>}
    {privateNote && !s.writing && <>
      <button type="button" className="df-link" aria-expanded={reading} onClick={() => setReading(!reading)}>
        {reading ? 'Hide my note' : 'Read my note'}
      </button>
      {reading && <div className="df-private-reading">
        <small>Only in your notebook. Select “Include my note” to add it to the file.</small>
        <p className="df-copy">{privateNote}</p>
      </div>}
    </>}
    {s.sample && <div className="df-sample">
      <strong>{sampleTitle(s.sample)}</strong>
      <p>{sampleDetail(s.sample)}</p>
      <small>{sampleLimit}</small>
    </div>}
    {s.links.map(a => <a key={a.label} href={a.href} className="df-link" target="_blank" rel="noreferrer noopener">{a.label}</a>)}
    <small>{s.observed && <>Observed <Stamp value={s.observed} /><br /></>}Saved <Stamp value={s.saved} /></small>
  </section>;
}

export default function FieldNote({ page, initial, question, book, close }: {
  page?: Page; initial?: Reference[]; question?: string; book: Notebook; close: () => void;
}) {
  const [base, setBase] = useState(page);
  const [title, setTitle] = useState(page?.title || '');
  const [text, setText] = useState(page?.note || '');
  const [choices, setChoices] = useState<Choice[]>(() => (page?.references ?? initial ?? []).map(reference));
  const [view, setView] = useState<'edit' | 'sources' | 'review'>('edit');
  const [result, setResult] = useState('');
  const sources = book.pages.filter(p => !p.references);
  const byKey = new Map(sources.map(p => [p.key, p]));
  const selected = choices.flatMap(c => {
    const source = byKey.get(c.key);
    const item = source && fieldSource(source, c);
    return item ? [item] : [];
  });
  const references = choices.map(reference);
  const readable = selected.length > 0 && selected.length === choices.length;
  const ready = !!title.trim() && readable;
  const changed = base && !book.pages.some(p => p.key === base.key && p.savedAt === base.savedAt);
  const dirty = title.trim() !== (base?.title || '') || text.trim() !== (base?.note || '') ||
    JSON.stringify(references) !== JSON.stringify(base?.references ?? initial ?? []);
  const pick = (p: Page, checked: boolean) => {
    setChoices(checked ? [...choices, reference(p)] : choices.filter(c => c.key !== p.key));
  };
  const replace = (key: string, value: Choice) => setChoices(choices.map(c => c.key === key ? value : c));
  const leave = () => {
    if (!dirty || window.confirm('Close without saving your changes in this notebook?')) close();
  };
  const keep = () => {
    if (!ready) return;
    const previous = changed ? undefined : base;
    const entry = { key: previous?.key || 'note.' + crypto.randomUUID(), title: title.trim(), note: text.trim(),
      savedAt: Date.now(), url: '', references };
    if (book.save(entry, previous)) setBase(entry);
  };
  const brief = view === 'review' && ready ? workingBrief(title.trim(), text.trim(), selected) : null;
  const download = (markdown = false) => {
    if (!ready) return;
    try {
      const now = Date.now();
      if (markdown) {
        if (!brief) return;
        downloadNote(brief, 'Nuke-build-plan-' + new Date(now).toISOString().slice(0, 10) + '.md', 'markdown');
      } else downloadNote(fieldNoteFile(title.trim(), text.trim(), selected, now),
        'Nuke-field-note-' + new Date(now).toISOString().slice(0, 10) + '.html');
      setResult('Download requested. Check your downloads.');
    } catch { setResult('Download unavailable. Your writing is still here.'); }
  };
  // A changed source invalidates both views. Reading a private note never
  // changes the writer's choices or passes that text to the file preview.
  if ((view === 'review' && !ready) || (view === 'sources' && !readable)) setView('edit');
  const preview = view === 'review' && ready;
  const reading = view === 'sources' && readable;
  return <Sheet title={reading ? 'Saved evidence' : 'Field note'} changed={view} close={leave}
    back={preview || reading ? () => setView('edit') : undefined} backLabel="Edit field note">
    <div className="df-sheet-text df-field">
      {reading ? <>
        <h2>Saved evidence</h2>
        {selected.map((item, i) => <Source item={item} order={i + 1} key={choices[i].key}
          privateNote={byKey.get(choices[i].key)?.note} />)}
        <p>{fieldLimit}</p>
      </> : preview ? <>
        <small>File preview · Only these sources and words will be included.</small>
        <h2>{title.trim()}</h2>
        {text.trim() && <p className="df-copy">{text.trim()}</p>}
        {selected.map((item, i) => <Source item={item} order={i + 1} key={choices[i].key} />)}
        <p>{fieldLimit}</p>
        <button type="button" className="df-primary" onClick={() => download()}><Download size={18} />Download field note</button>
        <details className="df-brief">
          <summary>Use this research in a build plan</summary>
          {brief ? <>
            <p>Download your text and citations as Markdown. Charts stay in the illustrated field note.</p>
            <button type="button" className="df-secondary" onClick={() => download(true)}>Download working brief</button>
            <p>Choose your vehicle and open Working concepts. If you have publishing access, import the file and review it before publishing.</p>
            <a className="df-link" target="_blank" rel="noopener noreferrer" href="/?tab=garage&publish=concept">Choose a vehicle in a new tab ↗</a>
          </> : <p>A working brief needs public sources only. Remove personal leads and uncheck “Include my note”. Keep the file under 64 KiB.</p>}
        </details>
        {result && <p role="status">{result}</p>}
      </> : <>
        <div className="df-field-heading">
          <h2>Field note</h2>
          {readable && <button type="button" className="df-link" onClick={() => setView('sources')}>
            <BookOpen size={17} aria-hidden />Read evidence
          </button>}
        </div>
        <p>{initial?.length === 1 ? 'Start with the saved source. Choose which evidence to include below.'
          : question ? question + ' You can change the evidence below.'
          : 'Write what you found, then choose the evidence in reading order.'} Nothing is published.</p>
        <label className="df-field-text">Title
          <input autoComplete="off" maxLength={150} value={title} onChange={e => setTitle(e.target.value)}
            placeholder="What caught your eye?" /></label>
        <label className="df-field-text">Your take
          <textarea rows={4} maxLength={5000} value={text} onChange={e => setText(e.target.value)}
            placeholder="What do the sources tell you? What would you check next?" /></label>
        <h3>Evidence · {choices.length} selected</h3>
        <p>Personal notes and links you added stay out of the file unless you include them here.</p>
        {choices.filter(c => !byKey.has(c.key)).map(c => <div key={c.key} role="alert">
          Source {choices.indexOf(c) + 1} has been removed.{' '}
          <button type="button" className="df-link" onClick={() => setChoices(choices.filter(x => x !== c))}>Remove reference</button>
        </div>)}
        {sources.map(p => {
          const index = choices.findIndex(c => c.key === p.key);
          const c = choices[index];
          const s = sampleFor(p);
          const unavailable = !fieldSource(p, reference(p));
          return <div key={p.key} className="df-choice">
            <label>
              <input type="checkbox" checked={!!c} disabled={unavailable && !c} onChange={e => pick(p, e.target.checked)} />
              <strong>{c && <span aria-hidden="true">{index + 1} · </span>}{p.title}</strong>
            </label>
            {p.receipt && <small>{p.receipt.text.split('\n')[0]}</small>}
            {unavailable && <small>This source needs a supported HTTPS link to be included.</small>}
            {c && !unavailable && (c.savedAt !== p.savedAt ? <div role="alert">This source has changed.{' '}
              <button type="button" className="df-link" onClick={() => replace(c.key, reference(p))}>Use updated source</button>
            </div> : <>
              {p.note && <label><input type="checkbox" checked={!!c.writing}
                onChange={e => replace(c.key, { ...c, writing: e.target.checked })} />Include my note</label>}
              {!p.source && p.url && <label><input type="checkbox" checked={!!c.link}
                onChange={e => replace(c.key, { ...c, link: e.target.checked })} />Include my link</label>}
              {s && <label><input type="checkbox" checked={!!c.sample}
                onChange={e => replace(c.key, { ...c, sample: e.target.checked })} />Include price sample ({s.n} other ads)</label>}
              {s?.context === 'model_year' && <small>Model-year context only. Condition and included parts can differ.</small>}
            </>)}
          </div>;
        })}
        <div className="df-field-controls">
          <button type="button" className="df-secondary" disabled={!ready || (!dirty && !changed)} onClick={keep}>
            {changed ? 'Save a copy' : base && !dirty ? <><Check size={16} />Saved</> : 'Save in notebook'}</button>
          <button type="button" className="df-primary" disabled={!ready}
            onClick={() => { setResult(''); setView('review'); }}>Preview file</button>
        </div>
        {changed && <p role="alert">This field note changed or was removed in another tab. Save a copy to keep this draft.</p>}
        {book.error && <p role="alert">{book.error}</p>}
        <small>The notebook keeps your writing and source choices in this browser. You choose extras for each download.</small>
      </>}
    </div>
  </Sheet>;
}
