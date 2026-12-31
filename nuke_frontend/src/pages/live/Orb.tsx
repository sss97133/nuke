/**
 * The marble over the whole site. It opens from any page: say what you want to see and it takes you to a feed made of that,
 * or, signed in, ask it anything and it answers from the database. The feed draws its own, because there it reads the picture under it.
 */
import { useEffect, useRef, useState, type FormEvent, type PointerEvent } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { track } from '../../lib/track';
import { useAuth } from '../../hooks/useAuth';
import { MarbleMark } from '../../components/common/MarbleMark';
import { readAsk, type Filter } from './readAsk';
import './live.css';

const KEEP = 'nuke_orb_at', SIZE = 76;
const OWN = /^\/(feed|login|signup|embed|storefront|auth|oauth)(\/|$)/;
type Turn = { who: 'me' | 'it'; text: string };

export function Orb() {
  const { pathname } = useLocation(), go = useNavigate(), { user } = useAuth();
  const [open, setOpen] = useState(false), [busy, setBusy] = useState(false), [said, setSaid] = useState(''), [talk, setTalk] = useState<Turn[]>([]);
  const grip = useRef<HTMLButtonElement>(null), drag = useRef<{ x: number; y: number; l: number; t: number; moved: boolean } | null>(null);
  const hidden = OWN.test(pathname);

  useEffect(() => {
    const place = () => {
      const g = grip.current; if (!g) return; let at = { x: 1, y: .72 }; try { at = { ...at, ...JSON.parse(localStorage.getItem(KEEP) ?? '{}') }; } catch { /* first visit */ }
      g.style.left = `${Math.max(8, Math.min(innerWidth - SIZE - 12, at.x * innerWidth))}px`; g.style.top = `${Math.max(8, Math.min(innerHeight - SIZE - 12, at.y * innerHeight))}px`;
    };
    place(); addEventListener('resize', place); return () => removeEventListener('resize', place);
  }, [hidden]);
  if (hidden) return null;

  const down = (e: PointerEvent<HTMLButtonElement>) => { const r = e.currentTarget.getBoundingClientRect(); e.currentTarget.setPointerCapture(e.pointerId); drag.current = { x: e.clientX, y: e.clientY, l: r.left, t: r.top, moved: false }; };
  const move = (e: PointerEvent<HTMLButtonElement>) => {
    const d = drag.current, g = e.currentTarget; if (!d) return; const dx = e.clientX - d.x, dy = e.clientY - d.y; if (Math.hypot(dx, dy) > 6) d.moved = true; if (!d.moved) return;
    g.style.left = `${Math.max(0, Math.min(innerWidth - SIZE, d.l + dx))}px`; g.style.top = `${Math.max(0, Math.min(innerHeight - SIZE, d.t + dy))}px`;
  };
  const up = (e: PointerEvent<HTMLButtonElement>) => { if (!drag.current?.moved) return; const r = e.currentTarget.getBoundingClientRect(); try { localStorage.setItem(KEEP, JSON.stringify({ x: r.left / innerWidth, y: r.top / innerHeight })); } catch { /* not kept */ } track('orb.moved'); };
  const tap = () => { const moved = drag.current?.moved; drag.current = null; if (moved) return; track(open ? 'orb.closed' : 'orb.opened'); setOpen(!open); };
  const show = (f: Filter, words: string) => { track('feed.want', { filter: f, said: words }); setOpen(false); go('/feed'); };

  const ask = async (e: FormEvent) => {
    e.preventDefault(); const words = said.trim(); if (!words || busy) return;
    if (!user) return show(readAsk(words, null), words);
    const turns: Turn[] = [...talk, { who: 'me', text: words }], t0 = performance.now(); setTalk(turns); setSaid(''); setBusy(true);
    const { data, error } = await supabase.functions.invoke('agent-chat', { body: { messages: turns.slice(-12).map(t => ({ role: t.who === 'me' ? 'user' : 'assistant', content: t.text })), context: { surface: 'feed', on_screen: { page: pathname, title: document.title } } } });
    const calls = (data?.actions ?? []) as { tool: string; input?: { filter?: Filter; sql?: string }; result?: { rows?: unknown[]; error?: string } }[];
    const text: string = !error && data?.reply ? data.reply : 'That didn’t go through. Try it again.';
    track('orb.turn', { said: words, reply: text.slice(0, 2000), ran: calls.map(a => ({ tool: a.tool, sql: a.input?.sql, rows: a.result?.rows?.length, error: a.result?.error })), ms: Math.round(performance.now() - t0) });
    setTalk([...turns, { who: 'it', text }]); setBusy(false);
    const f = calls.filter(a => a.tool === 'shape_feed').pop(); if (f) show(f.input?.filter ?? {}, words);
  };

  return (
    <div className="lf lf-over">
      {open && (
        <section className="lf-panel" aria-label="Ask the marble">
          <div className="lf-talk" role="log">
            {!talk.length && <p>{user ? 'Ask anything, or say what you want to see.' : 'Say what you want to see: no rust Broncos under 15k, 70s trucks in Arizona.'}</p>}
            {talk.map((t, i) => <p key={i} className={t.who}>{t.text}</p>)}
            {busy && <p>Working on it</p>}
            {!user && <p><Link to="/login">Sign in</Link> and it can answer questions from the whole database.</p>}
          </div>
          <form onSubmit={ask}><input autoFocus aria-label="Ask the marble" value={said} onChange={e => setSaid(e.target.value)} autoComplete="off" /><button type="submit" disabled={busy}>Send</button></form>
        </section>
      )}
      <button ref={grip} type="button" className="lf-grip" aria-label={open ? 'Close the marble' : 'Open the marble'} aria-expanded={open} onPointerDown={down} onPointerMove={move} onPointerUp={up} onClick={tap}><MarbleMark size={SIZE} label="" /></button>
    </div>
  );
}
