/**
 * The marble over the whole site: it bends the page under it, moves with every auction bid, and can be thrown and squeezed. It opens from any page: say what you want to see and it takes you to a feed made of that,
 * or, signed in, ask it anything and it answers from the database. The feed draws its own, because there it reads the picture under it.
 */
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { track } from '../../lib/track';
import { useAuth } from '../../hooks/useAuth';
import { newestBid, type Bid } from '../../lib/bidPulse';
import { paintPage } from './pageUnder';
import { readAsk, type Filter } from './readAsk';
import { useGrip } from './useGrip';
import './live.css';

const SIZE = 76, REST = 60_000;
const OWN = /^\/(feed|login|signup|embed|storefront|auth|oauth)(\/|$)/;
type Turn = { who: 'me' | 'it'; text: string };

export function Orb() {
  const { pathname } = useLocation(), go = useNavigate(), { user } = useAuth();
  const [open, setOpen] = useState(false), [busy, setBusy] = useState(false), [said, setSaid] = useState(''), [talk, setTalk] = useState<Turn[]>([]);
  const hidden = OWN.test(pathname), panel = useRef<HTMLElement>(null);
  const { grip, cv, flat, handlers } = useGrip({
    size: SIZE, keep: 'nuke_orb_at', off: hidden, start: () => ({ x: innerWidth - SIZE - 12, y: innerHeight * .72 }),
    under: (m, at, g) => m.paint((x, n) => paintPage(x, n, at, g)),
    onTap: () => { track(open ? 'orb.closed' : 'orb.opened'); setOpen(!open); }, onAct: act => track('orb.' + act),
  });
  // left alone, it goes back to being a marble; so does a tap outside it, or Escape
  useEffect(() => {
    if (!open || busy) return; const shut = () => setOpen(false); let id = said ? 0 : window.setTimeout(shut, REST);
    const again = () => { clearTimeout(id); if (!said) id = window.setTimeout(shut, REST); }, out = (e: globalThis.PointerEvent) => { const t = e.target as Node; if (!panel.current?.contains(t) && !grip.current?.contains(t)) shut(); }, key = (e: KeyboardEvent) => { if (e.key === 'Escape') shut(); else again(); };
    addEventListener('pointerdown', out); addEventListener('keydown', key); addEventListener('scroll', again, true);
    return () => { clearTimeout(id); removeEventListener('pointerdown', out); removeEventListener('keydown', key); removeEventListener('scroll', again, true); };
  }, [open, busy, said, talk, grip]);
  useEffect(() => { setOpen(false); }, [pathname]);
  if (hidden) return null;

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
        <section ref={panel} className="lf-panel" aria-label="Ask the marble">
          <LastBid />
          <div className="lf-talk" role="log">
            {!talk.length && <p>{user ? 'Ask anything, or say what you want to see.' : 'Say what you want to see: no rust Broncos under 15k, 70s trucks in Arizona.'}</p>}
            {talk.map((t, i) => <p key={i} className={t.who}>{t.text}</p>)}
            {busy && <p>Working on it</p>}
            {!user && <p><Link to="/login">Sign in</Link> and it can answer questions from the whole database.</p>}
          </div>
          <form onSubmit={ask}><input autoFocus aria-label="Ask the marble" value={said} onChange={e => setSaid(e.target.value)} autoComplete="off" /><button type="submit" disabled={busy}>Send</button></form>
        </section>
      )}
      <button ref={grip} type="button" className="lf-grip" aria-label={open ? 'Close the marble' : 'Open the marble'} aria-expanded={open} {...handlers}>{flat ? <img data-mark src="/nuke.png" alt="" width={SIZE} height={SIZE} /> : <canvas ref={cv} width={285} height={285} />}</button>
    </div>
  );
}

/** What just moved the light: the newest bid anywhere, named, one tap from the car. */
function LastBid() {
  const [bid, setBid] = useState<Bid | null>(newestBid), [car, setCar] = useState<{ id: string; name: string } | null>(null), id = bid?.vehicleId;
  useEffect(() => { const on = (e: Event) => setBid((e as CustomEvent<Bid>).detail); addEventListener('nuke:bid', on); return () => removeEventListener('nuke:bid', on); }, []);
  useEffect(() => {
    if (!id) return; let live = true;
    void supabase.from('vehicles').select('id,year,make,model').eq('id', id).maybeSingle().then(({ data }) => { if (live && data) setCar({ id, name: [data.year, data.make, data.model].filter(Boolean).join(' ') }); });
    return () => { live = false; };
  }, [id]);
  if (!bid || car?.id !== bid.vehicleId || !car.name) return null;
  const money = new Intl.NumberFormat('en-US', { style: 'currency', currency: bid.currency, maximumFractionDigits: 0 }).format(bid.amount);
  return <p className="lf-bid"><Link to={`/vehicle/${bid.vehicleId}`} onClick={() => track('orb.bid_opened', { vehicle: bid.vehicleId })}>{car.name}</Link> just went to {money}{bid.hot ? ' in its last two minutes' : ''}</p>;
}
