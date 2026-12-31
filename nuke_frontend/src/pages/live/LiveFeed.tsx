/**
 * The endless feed. Every post is picked by feed_next from what this person has done here; every action they take is one
 * row in app_events (track.ts), and that log is the only thing the next pick reads. The marble floats over it and takes requests.
 */
import { useCallback, useEffect, useRef, useState, type FormEvent, type PointerEvent } from 'react';
import { Link } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { flushNow, sessionKey, track } from '../../lib/track';
import { useAuth } from '../../hooks/useAuth';
import { usePageTitle } from '../../hooks/usePageTitle';
import { Marble } from './marble';
import { readAsk, type Filter } from './readAsk';
import './live.css';

type Post = { listing_id: string; vehicle_id: string; model_year: number; make: string; model: string; family: string; ask: number; peers: number; cheaper: number; location: string | null; state: string | null; url: string | null; platform: string | null; image: string; because: string };
type Turn = { who: 'me' | 'it'; text: string };

const WHY: Record<string, string> = { asked: 'You asked for this', family: 'Because you keep stopping on these', make: 'Because you like this make', low: 'Priced near the bottom of its kind', new: 'New in the last two days', try: 'Something different' };
const usd = (n: number) => `$${n.toLocaleString('en-US')}`;
const facts = (p: Post) => ({ id: p.listing_id, vehicle: p.vehicle_id, make: p.make, family: p.family, year: p.model_year, ask: p.ask, state: p.state, because: p.because });
/** Like it: same make and model, model years within six of each other. */
const against = (p: Post) => p.peers < 8 ? null : p.cheaper === 0 ? `The cheapest of ${p.peers} like it for sale` : `${p.cheaper} of the ${p.peers} like it for sale ${p.cheaper === 1 ? 'is' : 'are'} cheaper`;

export default function LiveFeed() {
  usePageTitle('Feed');
  const { user } = useAuth();
  const [posts, setPosts] = useState<Post[]>([]); const [state, setState] = useState<'loading' | 'ok' | 'failed' | 'done'>('loading');
  const [open, setOpen] = useState(false); const [busy, setBusy] = useState(false); const [talk, setTalk] = useState<Turn[]>([]); const [said, setSaid] = useState('');
  const roll = useRef<HTMLDivElement>(null), grip = useRef<HTMLButtonElement>(null), cv = useRef<HTMLCanvasElement>(null), marble = useRef<Marble | null>(null);
  const list = useRef<Post[]>([]), at = useRef(-1), since = useRef(0), loading = useRef<Promise<Post[]> | null>(null), drag = useRef<{ x: number; y: number; l: number; t: number; moved: boolean } | null>(null);

  const put = (next: Post[]) => { list.current = next; setPosts(next); };
  /** Ask for what comes next. fresh: they just told us something, so what they have not reached yet is picked again. */
  const more = useCallback((fresh = false): Promise<Post[]> => {
    if (loading.current) return fresh ? loading.current.then(() => more(true)) : loading.current;
    const run = (async () => {
      const kept = fresh ? list.current.slice(0, at.current + 1) : list.current, have = new Set(kept.map(p => p.listing_id)), ahead = kept.length - 1 - at.current;
      await flushNow();
      const { data, error } = await supabase.rpc('feed_next', { p_session: sessionKey(), p_limit: Math.min(20, 6 + ahead) });
      if (error) { setState('failed'); return []; }
      const got = ((data ?? []) as Post[]).filter(p => !have.has(p.listing_id));
      put([...kept, ...got]); setState(got.length ? 'ok' : 'done'); return got;
    })().finally(() => { loading.current = null; });
    return loading.current = run;
  }, []);

  const leave = useCallback(() => { const p = list.current[at.current]; if (p && since.current) track('feed.dwell', { ...facts(p), ms: Math.round(performance.now() - since.current), position: at.current }); since.current = 0; }, []);
  const under = useCallback(() => { const img = roll.current?.querySelectorAll<HTMLImageElement>('.lf-post img')[at.current]; if (img && cv.current) marble.current?.under(img, cv.current.getBoundingClientRect()); }, []);

  useEffect(() => { track('feed.start', { w: innerWidth, h: innerHeight, touch: navigator.maxTouchPoints > 0 }); void more(); }, [more]);
  useEffect(() => {
    const hide = () => { if (document.visibilityState === 'hidden') { leave(); void flushNow(true); } else since.current = performance.now(); };
    document.addEventListener('visibilitychange', hide); return () => { document.removeEventListener('visibilitychange', hide); leave(); void flushNow(); };
  }, [leave]);
  useEffect(() => {
    if (!roll.current) return;
    const io = new IntersectionObserver(es => { for (const e of es) if (e.isIntersecting) {
      const i = Number((e.target as HTMLElement).dataset.i), p = list.current[i]; if (i === at.current || !p) continue;
      const back = i < at.current; leave(); at.current = i; since.current = performance.now(); track(back ? 'feed.back' : 'feed.see', { ...facts(p), position: i });
      const low = p.peers >= 8 ? 1 - p.cheaper / p.peers : .3; marble.current?.pluck(low, p.peers >= 8 && low > .95); under();
      if (list.current.length - i < 4) void more();
    } }, { root: roll.current, threshold: .6 });
    roll.current.querySelectorAll('.lf-post').forEach(n => io.observe(n)); return () => io.disconnect();
  }, [posts, leave, more, under]);
  useEffect(() => {
    if (!cv.current || !grip.current) return;
    const g = grip.current; g.style.left = `${Math.min(innerWidth, innerWidth / 2 + innerHeight * .31) - 116}px`; g.style.top = `${innerHeight * .4}px`;
    try { marble.current = new Marble(cv.current); } catch { return; }
    const still = matchMedia('(prefers-reduced-motion: reduce)').matches; let id = 0, last = performance.now();
    const go = (t: number) => { marble.current?.frame(Math.min(.05, (t - last) / 1000)); last = t; if (!still) id = requestAnimationFrame(go); };
    id = requestAnimationFrame(go); return () => cancelAnimationFrame(id);
  }, []);

  const act = (event: string, p: Post) => { track(event, { ...facts(p), position: at.current }); marble.current?.pluck(.6); if (event !== 'feed.open') void more(true).then(() => { if (event === 'feed.less') next(); }); };
  const next = () => roll.current?.scrollBy({ top: roll.current.clientHeight, behavior: 'smooth' });

  /** A request becomes the feed: the filter is logged, and every pick after it reads it until they ask for something else. */
  const shape = async (f: Filter, words: string) => {
    track('feed.want', { filter: f, said: words }); const got = await more(true), hits = got.filter(p => p.because === 'asked').length;
    if (hits) next(); return Object.keys(f).length === 0 ? 'Back to everything.' : hits ? 'Done. This is the first one.' : 'Nothing live fits that right now. If one turns up while you scroll, it comes first.';
  };
  const ask = async (e: FormEvent) => {
    e.preventDefault(); const words = said.trim(); if (!words || busy) return;
    const p = list.current[at.current] ?? null, t0 = performance.now(), before = talk; setSaid(''); setBusy(true); setTalk([...before, { who: 'me', text: words }]); marble.current?.pluck(.8, true);
    let text = '', ran: unknown = null;
    try {
      if (user) {
        const { data, error } = await supabase.functions.invoke('agent-chat', { body: { messages: [...before, { who: 'me', text: words } as Turn].slice(-12).map(m => ({ role: m.who === 'me' ? 'user' : 'assistant', content: m.text })), context: { surface: 'feed', on_screen: p ? facts(p) : null, vehicle_id: p?.vehicle_id } } });
        if (!error && data?.reply) {
          text = data.reply; const calls = (data.actions ?? []) as { tool: string; input: { filter?: Filter; sql?: string }; result?: { rows?: unknown[]; error?: string } }[];
          ran = calls.map(a => ({ tool: a.tool, sql: a.input?.sql, rows: a.result?.rows?.length, error: a.result?.error }));
          const f = calls.filter(a => a.tool === 'shape_feed').pop(); if (f?.input) await shape(f.input.filter ?? {}, words);
        }
      }
      if (!text) text = await shape(readAsk(words, p), words);
    } catch { text = 'That didn’t go through. Try it again.'; }
    track('feed.turn', { said: words, reply: text.slice(0, 2000), ran, on_screen: p?.listing_id ?? null, ms: Math.round(performance.now() - t0) });
    setTalk(t => [...t, { who: 'it', text }]); setBusy(false);
  };

  const down = (e: PointerEvent<HTMLButtonElement>) => { const r = e.currentTarget.getBoundingClientRect(); e.currentTarget.setPointerCapture(e.pointerId); drag.current = { x: e.clientX, y: e.clientY, l: r.left, t: r.top, moved: false }; };
  const move = (e: PointerEvent<HTMLButtonElement>) => {
    const d = drag.current, g = grip.current; if (!d || !g) return; const dx = e.clientX - d.x, dy = e.clientY - d.y; if (Math.hypot(dx, dy) > 6) d.moved = true; if (!d.moved) return;
    g.style.left = `${Math.max(-16, Math.min(innerWidth - 88, d.l + dx))}px`; g.style.top = `${Math.max(-16, Math.min(innerHeight - 88, d.t + dy))}px`; under();
  };
  const up = () => { if (drag.current?.moved) { track('feed.marble', { act: 'moved' }); marble.current?.pluck(.4); } };
  const tap = () => { if (drag.current?.moved) { drag.current = null; return; } drag.current = null; track('feed.marble', { act: open ? 'closed' : 'opened' }); marble.current?.pluck(.7); setOpen(!open); };

  return (
    <div className="lf">
      <div className="lf-roll" ref={roll}>
        {posts.map((p, i) => (
          <article className="lf-post" key={p.listing_id} data-i={i}>
            <img src={p.image} alt={`${p.model_year} ${p.make} ${p.model}`} crossOrigin={p.image.includes('supabase.co') ? 'anonymous' : undefined} loading={i < 2 ? 'eager' : 'lazy'} onLoad={() => { if (i === at.current) under(); }} />
            <div className="lf-low">
              <h2>{p.model_year} {p.make} {p.model}</h2>
              <p className="lf-ask">{usd(p.ask)}</p>
              {against(p) && <p>{against(p)}</p>}
              {p.location && <p>{p.location}</p>}
              <p className="lf-why">{WHY[p.because]}</p>
              <div className="lf-acts">
                <button type="button" onClick={() => act('feed.more', p)}>More like this</button>
                <button type="button" onClick={() => act('feed.less', p)}>Not for me</button>
                {p.url && <a href={p.url} target="_blank" rel="noopener noreferrer" onClick={() => act('feed.open', p)}>See the ad</a>}
              </div>
            </div>
          </article>
        ))}
        {state !== 'ok' && <div className="lf-end">{state === 'loading' ? 'Finding cars' : <><span>{state === 'failed' ? 'The next cars didn’t load.' : 'You’ve seen everything live right now.'}</span><button type="button" onClick={() => { setState('loading'); void more(); }}>Try again</button></>}</div>}
      </div>
      {open && (
        <section className="lf-panel" aria-label="Ask the marble">
          <div className="lf-talk" role="log">
            {!talk.length && <p>{user ? 'Ask anything, or say what you want to see.' : 'Say what you want to see: no rust Broncos under 15k, 70s trucks in Arizona, cheaper.'}</p>}
            {talk.map((t, i) => <p key={i} className={t.who}>{t.text}</p>)}
            {busy && <p>Working on it</p>}
            {!user && <p><Link to="/login">Sign in</Link> and it can answer questions from the whole database.</p>}
          </div>
          <form onSubmit={ask}><input autoFocus aria-label="Ask the marble" value={said} onChange={e => setSaid(e.target.value)} autoComplete="off" /><button type="submit" disabled={busy}>Send</button></form>
        </section>
      )}
      <button ref={grip} type="button" className="lf-grip" aria-label={open ? 'Close the marble' : 'Open the marble'} aria-expanded={open} onPointerDown={down} onPointerMove={move} onPointerUp={up} onClick={tap}><canvas ref={cv} width={208} height={208} /></button>
    </div>
  );
}
