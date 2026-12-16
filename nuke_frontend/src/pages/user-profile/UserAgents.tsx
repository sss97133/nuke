/**
 * UserAgents: the AI agents of the person whose profile this is. Connect one, see what each used and what it made.
 *
 * The iOS profile's Agents section (AgentsSection.swift, AgentPage.swift): the same readers, words and order. A row opens
 * in place where the phone pushes a page, and so does a photo. Own profile only: a visitor gets no heading and no request,
 * and the readers refuse anyone signed out (42501).
 *
 * The photos are the person's own uploads, read by id as the signed-in viewer. That is not the gallery gate
 * (vehicle_image_gallery_eligible), which says what a visitor may see on a car: it holds back every photo not on a car yet,
 * and those are most of what an agent reads.
 */
import React, { useEffect, useRef, useState } from 'react';
import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import PrefetchLink from '../../components/PrefetchLink';
import { ReadState } from '../../components/finance/CloseItem';
import { Row, Rows, Section, Text, day as date, plural } from '../../kit';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { supabase } from '../../lib/supabase';
import {
  SQUARE_COLUMNS, action, age, agentRows, answerValues, asked, clientName, connectable, dayName, dayWords, did, foldPhotos, footer, hitLimitOn,
  isConnected, last, lines, noReads, payers, price, priced, readSteps, readWords, squares, squaresLabel, tileName, tokens, unbilled, webUrl, withoutConnection,
  type AgentAction, type AgentCar, type AgentConnection, type AgentOutputs, type AgentPhoto, type AgentReading, type AgentUsage, type MyAgent, type MyAgents,
} from './agentWords';

const DAYS = 30;
const RANGES = [7, 30, 90];
const ACTIONS_HERE = 4;
const CARS_HERE = 5;

// ── Reads and the one write ──

async function call<T>(name: string, args: Record<string, unknown>, signal?: AbortSignal): Promise<T> {
  const query = supabase.rpc(name, args);
  const { data, error } = await (signal ? query.abortSignal(signal) : query);
  if (error) throw error;
  return data as T;
}

const usageKey = (userId: string) => ['my-agents', userId];

function useAgents(userId: string, days: number, onReturn = false) {
  return useQuery({
    queryKey: [...usageKey(userId), days],
    queryFn: ({ signal }) => call<MyAgents>('my_agent_usage', { p_days: days, p_tz: Intl.DateTimeFormat().resolvedOptions().timeZone }, signal),
    refetchOnWindowFocus: onReturn ? 'always' : false,
  });
}

interface Made { readings: AgentReading[]; urls: Record<string, string>; cars: AgentCar[]; next: number | null }

/** One page of what an agent made, with the pictures this viewer may see. The server drops private photos after cutting a
 *  page, so one can come back short or empty: follow the cursor until something shows, never the count. */
async function readMade(userId: string, agent: string, before: number | null, signal: AbortSignal): Promise<Made> {
  const made: Made = { readings: [], urls: {}, cars: [], next: before };
  for (let page = 0; page < 5 && !made.readings.length; page++) {
    const out = await call<AgentOutputs>('my_agent_outputs', { p_agent: agent, p_before: made.next }, signal);
    if (out.cars) made.cars = out.cars;
    made.next = out.next_before;
    const ids = [...new Set(out.photos.map(reading => reading.image_id))];
    if (ids.length) {
      const { data, error } = await supabase.from('vehicle_images').select('id, image_url, thumbnail_url').in('id', ids).eq('user_id', userId)
        .not('is_sensitive', 'is', true).not('is_superseded', 'is', true).abortSignal(signal);
      if (error) throw error;
      for (const row of data ?? []) if (row.image_url || row.thumbnail_url) made.urls[row.id] = row.image_url || row.thumbnail_url;
      made.readings = out.photos.filter(reading => made.urls[reading.image_id]);
    }
    if (made.next === null) break;
  }
  return made;
}

// ── Pieces ──

/** Stays in place and keeps the keyboard's focus while it works: a removed or disabled button would drop it. */
const More = ({ children, onClick, busy, open }: { children: React.ReactNode; onClick: () => void; busy?: boolean; open?: boolean }) =>
  <div className="up-agent__more"><button type="button" className="btn-base btn-xs btn-secondary" aria-disabled={busy} aria-expanded={open} onClick={() => { if (!busy) onClick(); }}><Text role="label">{children}</Text></button></div>;

/** The first few, and a button for the rest. */
function Few<T>({ all, here, many, children }: { all: T[]; here: number; many: string; children: (one: T) => React.ReactNode }) {
  const [open, setOpen] = useState(false);
  return <>
    {(open ? all : all.slice(0, here)).map(children)}
    {all.length > here && <More open={open} onClick={() => setOpen(!open)}>{open ? 'Show fewer' : `All ${all.length} ${many}`}</More>}
  </>;
}

/** Reads a day in the garage card's squares; a day its plan ran out is ringed. With `onPick` a day can be chosen. */
function DaySquares({ usage, read, steps, picked, onPick }: {
  usage: AgentUsage; read: MyAgents; steps: number[]; picked?: string | null; onPick?: (day: string) => void;
}) {
  const { rows, cells } = squares(usage, read, steps);
  if (!cells.length) return null;
  const across = cells[cells.length - 1].column + 1; // the drawing is as wide as its days; a square keeps one size
  const found = cells.findIndex(cell => cell.day === picked), at = found < 0 ? cells.length - 1 : found;
  const choose = onPick && {
    tabIndex: 0, role: 'slider', 'aria-valuemin': 0, 'aria-valuemax': cells.length - 1, 'aria-valuenow': at, 'aria-valuetext': cells[at].title,
    onClick: (event: React.MouseEvent<SVGSVGElement>) => {
      const box = event.currentTarget.getBoundingClientRect(), side = box.width / across;
      const column = Math.floor((event.clientX - box.left) / side), row = rows === 1 ? 0 : Math.floor((event.clientY - box.top) / side);
      const cell = cells.find(c => c.column === column && c.row === row);
      if (cell) onPick(cell.day);
    },
    onKeyDown: (event: React.KeyboardEvent) => {
      const end = cells.length - 1;
      const to = ({ ArrowLeft: at - 1, ArrowDown: at - 1, ArrowRight: at + 1, ArrowUp: at + 1, Home: 0, End: end } as Record<string, number>)[event.key];
      if (to === undefined) return;
      event.preventDefault();
      onPick(cells[Math.min(end, Math.max(0, to))].day);
    },
  };
  const ring = (cell: typeof cells[number], why: string) =>
    <rect key={`${why}${cell.day}`} className="up-squares__ring" data-ring={why} x={cell.column - 0.08} y={cell.row - 0.08} width={1} height={1} rx={0.2} />;
  return <svg className="up-squares" width={`${(across / SQUARE_COLUMNS) * 100}%`} viewBox={`-0.08 -0.08 ${across} ${rows}`} data-rows={rows} role="img" aria-label={squaresLabel(usage, cells)} {...choose}>
    {cells.map(cell => <rect key={cell.day} x={cell.column} y={cell.row} width={0.84} height={0.84} rx={0.15} data-level={cell.level}><title>{cell.title}</title></rect>)}
    {cells.filter(cell => cell.limit).map(cell => ring(cell, 'limit'))}
    {found >= 0 && ring(cells[found], 'picked')}
  </svg>;
}

/** The shortest way its platform allows: straight to the filled-in page when the platform takes Nuke's address in the link, else the steps. */
function Connect({ agent, label, open, onOpen, onLeave }: { agent: MyAgent; label: string; open: boolean; onOpen: () => void; onLeave: () => void }) {
  const url = agent.connect?.prefilled ? webUrl(agent.connect.url) : null;
  const shared = { className: 'btn-base btn-xs btn-secondary', 'aria-label': `Connect ${agent.name}`, children: <Text role="label">{label}</Text> };
  return url ? <a {...shared} href={url} target="_blank" rel="noopener noreferrer" onClick={onLeave} /> : <button {...shared} type="button" aria-expanded={open} onClick={onOpen} />;
}

function ConnectSteps({ agent, address, onLeave }: { agent: MyAgent; address: string | null; onLeave: () => void }) {
  const [copied, setCopied] = useState<boolean | null>(null);
  const url = webUrl(agent.connect?.url);
  const copy = () => navigator.clipboard.writeText(address!).then(() => setCopied(true), () => setCopied(false));
  return <div className="up-agent__panel" role="group" aria-label={`Connect ${agent.name}`}>
    {address && <div className="up-agent__line">
      <span className="up-agent__address"><Text role="label">Nuke address</Text><Text role="body">{address}</Text></span>
      <button type="button" className="btn-base btn-xs btn-secondary" onClick={copy}><Text role="label">{copied ? 'Copied' : 'Copy'}</Text></button>
    </div>}
    {copied === false && <Text role="caption" as="p">This browser did not allow the copy. Select the address instead.</Text>}
    <ol className="up-agent__steps">{(agent.connect?.steps ?? []).map(step => <Text key={step} role="body" as="li">{step}</Text>)}</ol>
    {url && <a className="btn-base btn-xs btn-primary" href={url} target="_blank" rel="noopener noreferrer" onClick={onLeave}><Text role="label">Open {agent.name}</Text></a>}
  </div>;
}

// ── One agent, opened ──

function Usage({ usage, read }: { usage: AgentUsage; read: MyAgents }) {
  const [picked, setPicked] = useState<string | null>(null);
  const cost = price(usage.list_cost_usd), hit = usage.plan_limit_days ?? 0;
  const note = [unbilled(usage), hit > 0 && 'Orange means its plan ran out that day.'].filter(Boolean).join(' ');
  return <>
    {(usage.reads_asked ?? 0) > 0 && <>
      <DaySquares usage={usage} read={read} steps={readSteps(read.agents)} picked={picked} onPick={setPicked} />
      <Text role="body" as="p" className="up-agent__reads">{picked ? dayWords(picked, usage)
        : `${readWords(usage.reads, usage.reads_asked)}, ${dayName(read.from)} to ${dayName(read.to)}`}</Text>
    </>}
    {payers(usage).map(([label, value]) => <Row key={label} label={label}>{value}</Row>)}
    {hit > 0 && <Row label="Plan limit hit">{plural(hit, 'day')} <Text role="caption">{last(usage.plan_limit_last_at)}</Text></Row>}
    {tokens(usage) && <Row label="Tokens">{tokens(usage)}</Row>}
    {cost && priced(usage) && <Row label="At list price">{cost} <Text role="caption">{priced(usage)}</Text></Row>}
    <Few<AgentAction> all={usage.by_action ?? []} here={ACTIONS_HERE} many="actions">{a => <Row key={a.action ?? ''} label={action(a)}>{asked(a)}</Row>}</Few>
    {note && <Text role="caption" as="p" className="up-agent__note">{note}</Text>}
  </>;
}

function Reading({ photo, url }: { photo: AgentPhoto; url: string }) {
  const car = photo.readings.find(reading => reading.vehicle_id);
  return <figure className="up-agent__reading">
    <img src={optimizeImageUrl(url, 'large') || url} alt="" width={640} height={480} />
    <figcaption>
      {photo.readings.map(reading => {
        const values = answerValues(reading);
        return <div key={reading.id}>
          <Text role="caption" as="p">{[reading.model, age(reading.at)].filter(Boolean).join(' · ')}</Text>
          {reading.said && <Text role="body" as="p">{reading.said}</Text>}
          {values.map(([label, value]) => <Row key={label} label={label}>{value}</Row>)}
          {!reading.said && !values.length && <Text role="body" as="p">No answers recorded for this read.</Text>}
        </div>;
      })}
      {car ? <PrefetchLink to={`/vehicle/${car.vehicle_id}?photo=${photo.id}`}><Text role="body">{car.vehicle ?? 'Vehicle record'} ›</Text></PrefetchLink>
        : <Text role="caption">Not on a car yet</Text>}
    </figcaption>
  </figure>;
}

/** One tile a photo, however many times it was read. A tile opens under its own row. */
function Photos({ photos, urls }: { photos: AgentPhoto[]; urls: Record<string, string> }) {
  const [open, setOpen] = useState<string | null>(null);
  const [broken, setBroken] = useState<ReadonlySet<string>>(new Set());
  return <div className="up-agent__photos">
    {photos.filter(photo => !broken.has(photo.id)).map(photo => <React.Fragment key={photo.id}>
      <button type="button" aria-expanded={open === photo.id} aria-label={tileName(photo)}
        onClick={() => setOpen(open === photo.id ? null : photo.id)}>
        <img src={optimizeImageUrl(urls[photo.id], 'thumbnail') || urls[photo.id]} alt="" width={56} height={56} loading="lazy" decoding="async"
          onError={() => setBroken(seen => new Set(seen).add(photo.id))} />
      </button>
      {open === photo.id && <Reading photo={photo} url={urls[photo.id]} />}
    </React.Fragment>)}
  </div>;
}

function Outputs({ userId, agent }: { userId: string; agent: MyAgent }) {
  const made = useInfiniteQuery({
    queryKey: ['my-agent-outputs', userId, agent.agent],
    initialPageParam: null as number | null,
    queryFn: ({ pageParam, signal }) => readMade(userId, agent.agent, pageParam, signal),
    getNextPageParam: page => page.next,
  });
  if (!made.data) return did(agent) ? <ReadState what="What it did" failed={made.isError} onRetry={() => void made.refetch()} /> : null;
  const pages = made.data.pages, photos = pages.reduce<AgentPhoto[]>((seen, page) => foldPhotos(page.readings, seen), []);
  const urls = Object.assign({}, ...pages.map(page => page.urls)) as Record<string, string>, cars = pages[0].cars;
  return <>
    {(photos.length > 0 || made.hasNextPage) && <Rows title="Photos it read" count={agent.outputs?.photos_read || photos.length}>
      <Photos photos={photos} urls={urls} />
      {(made.hasNextPage || pages.length > 1) && <More busy={made.isFetchingNextPage || !made.hasNextPage} onClick={() => void made.fetchNextPage()}>
        {!made.hasNextPage ? 'No older photos' : made.isFetchNextPageError ? 'Could not load more. Try again' : 'More photos'}</More>}
    </Rows>}
    {cars.length > 0 && <Rows title="Facts it filed">
      <Few<AgentCar> all={cars} here={CARS_HERE} many="cars">{car => <PrefetchLink key={car.vehicle_id} className="up-agent__line up-agent__link" to={`/vehicle/${car.vehicle_id}`}>
        <Text role="body">{car.vehicle ?? 'Vehicle record'}</Text>
        <Text role="caption" className="up-agent__age">{[car.facts && plural(car.facts, 'fact'), age(car.newest_at)].filter(Boolean).join(' · ')}</Text>
      </PrefetchLink>}</Few>
    </Rows>}
  </>;
}

/** One sign-in and its own request: what happens to it is said on its row, whatever is pressed on another. */
function SignIn({ userId, agent, connection, onEnded }: { userId: string; agent: MyAgent; connection: AgentConnection; onEnded: (said: string) => void }) {
  const client = useQueryClient(), { id } = connection;
  const [asking, setAsking] = useState(false);
  const sent = useRef(false), kept = useRef(false); // `sent`: a second press in the same instant. `kept`: give the button its focus back.
  const name = clientName(connection, agent), seen = age(connection.last_seen_at), when = seen ? `Last seen ${seen}` : 'Last seen not recorded';
  const end = useMutation({
    mutationFn: () => call<boolean>('disconnect_assistant', { p_connection_id: id }),
    onSuccess: ended => {
      onEnded(ended === false ? 'That sign-in had already ended.' : 'That sign-in has ended.');
      client.setQueriesData<MyAgents>({ queryKey: usageKey(userId) }, read => read && withoutConnection(read, id));
      void client.invalidateQueries({ queryKey: usageKey(userId) });
    },
    onSettled: () => { sent.current = false; },
  });
  const disconnect = () => { if (!sent.current) { sent.current = true; end.mutate(); } };
  const keep = () => { if (!end.isPending) { kept.current = true; end.reset(); setAsking(false); } };
  return <div className="up-agent__signin">
    <div className="up-agent__line">
      <span className="up-agent__address">
        <Text role="entity" dense>{name}</Text>
        <Text role="caption">{when}{connection.connected_at ? ` · Connected ${date(connection.connected_at)}` : ''}</Text>
      </span>
      {!asking && <button type="button" className="btn-base btn-xs btn-secondary" autoFocus={kept.current} aria-label={`Disconnect ${name}, ${when.toLowerCase()}`} onClick={() => setAsking(true)}>
        <Text role="label">Disconnect</Text></button>}
    </div>
    {asking && <div className="up-agent__panel" role="group" aria-label={`Disconnect ${name}, ${when.toLowerCase()}?`}>
      <Text role="body" as="p">This ends the sign-in {when.toLowerCase()}. What it filed stays.</Text>
      {end.isError && <p role="alert"><Text role="body">It is still connected: the request failed.</Text></p>}
      <div className="up-agent__buttons">
        <button type="button" className="btn-base btn-xs btn-danger" aria-disabled={end.isPending} onClick={disconnect}><Text role="label">{end.isPending ? 'Disconnecting' : end.isError ? 'Try again' : 'Disconnect'}</Text></button>
        <button type="button" className="btn-base btn-xs btn-secondary" autoFocus aria-disabled={end.isPending} onClick={keep}><Text role="label">Keep it</Text></button>
      </div>
    </div>}
  </div>;
}

function SignIns({ userId, agent }: { userId: string; agent: MyAgent }) {
  const [said, setSaid] = useState<string | null>(null);
  const sentence = useRef<HTMLParagraphElement>(null), all = agent.connections ?? [];
  // The pressed button went with its row, so the sentence takes the focus, unless the person has moved on.
  useEffect(() => { if (said && document.activeElement === document.body) sentence.current?.focus(); }, [said, all.length]);
  if (!all.length && !said) return null;
  return <Rows title={all.length > 1 ? 'Sign-ins' : 'Sign-in'} count={all.length > 1 ? all.length : null}>
    {all.map(c => <SignIn key={c.id} userId={userId} agent={agent} connection={c} onEnded={setSaid} />)}
    {said && <p ref={sentence} role="status" tabIndex={-1}><Text role="caption">{said}</Text></p>}
  </Rows>;
}

function Detail({ userId, agent }: { userId: string; agent: MyAgent }) {
  const [days, setDays] = useState(DAYS);
  const { data: read, isError, refetch } = useAgents(userId, days);
  const usage = read?.agents.find(a => a.agent === agent.agent)?.usage, plan = webUrl(agent.plan_usage_url);
  const none = noReads({ ...agent, usage: null }, days);
  return <div className="up-agent__detail">
    <div className="up-agent__ranges" role="group" aria-label="Range">
      {RANGES.map(n => <button key={n} type="button" aria-pressed={n === days} onClick={() => setDays(n)}><Text role="label">{n} days</Text></button>)}
    </div>
    {!read ? <ReadState what={`${days} days of use`} failed={isError} onRetry={() => void refetch()} />
      : usage ? <Usage key={days} usage={usage} read={read} />
        : none !== lines(agent, DAYS).what && <Text role="caption" as="p">{none}</Text>}
    {plan && <a className="up-agent__line up-agent__link" href={plan} target="_blank" rel="noopener noreferrer"><Text role="label">What's left on your plan</Text><span aria-hidden>↗</span></a>}
    <Outputs userId={userId} agent={agent} />
    <SignIns userId={userId} agent={agent} />
  </div>;
}

// ── The section ──

function Agents({ userId }: { userId: string }) {
  const [open, setOpen] = useState<string | null>(null);
  const [joining, setJoining] = useState<string | null>(null);
  // Once a platform's page was opened, coming back to this tab reads again: a sign-in made there shows here.
  const [left, setLeft] = useState(false);
  const { data: read, isPending, refetch } = useAgents(userId, DAYS, left);
  if (isPending) return null;
  if (!read) return <Section title="Agents" coverage={{ n: 0, of: 0, grain: 'agents read (the read failed)', as_of: null }}>
    <ReadState what="Your agents" failed onRetry={() => void refetch()} />
  </Section>;

  const rows = agentRows(read), others = connectable(read), steps = readSteps(read.agents);
  if (!rows.length && !others.length) return null;
  const leave = () => setLeft(true);
  const connect = (agent: MyAgent, label: string) =>
    <Connect key={agent.agent} agent={agent} label={label} open={joining === agent.agent} onLeave={leave} onOpen={() => setJoining(joining === agent.agent ? null : agent.agent)} />;
  const panel = (agents: MyAgent[]) => {
    const agent = agents.find(a => a.agent === joining && !isConnected(a));
    return agent && <ConnectSteps key={agent.agent} agent={agent} address={read.server_url} onLeave={leave} />;
  };
  return <Section title="Agents" coverage={{ n: rows.filter(isConnected).length, of: read.agents.filter(a => a.connect || isConnected(a)).length, grain: 'agents connected', as_of: null }}>
    <ul className="up-agents">
      {rows.map(agent => {
        const { what, under } = lines(agent, read.days), opened = open === agent.agent, limit = hitLimitOn(agent, read.to);
        return <li key={agent.agent} className="up-agent">
          <div className="up-agent__row">
            <button type="button" className="up-agent__open" aria-expanded={opened} onClick={() => setOpen(opened ? null : agent.agent)}>
              <span className="up-agent__line">
                <Text role="entity" dense>{agent.name}</Text>
                {isConnected(agent) && <Text role="label" className={limit ? 'up-agent__status up-agent__status--limit' : 'up-agent__status'}>{limit ? 'Plan limit hit today' : 'Connected'}</Text>}
              </span>
              <span className="up-agent__line"><Text role="caption">{what}</Text><Text role="caption" className="up-agent__age">{age(agent.last_active_at)}</Text></span>
              {!opened && (under ? <Text role="caption">{under}</Text> : agent.usage && (agent.usage.reads_asked ?? 0) > 0 && <DaySquares usage={agent.usage} read={read} steps={steps} />)}
            </button>
            {!isConnected(agent) && agent.connect && connect(agent, 'Connect')}
          </div>
          {panel([agent])}
          {opened && <Detail userId={userId} agent={agent} />}
        </li>;
      })}
      {others.length > 0 && <li className="up-agent">
        <div className="up-agent__row up-agent__row--connect"><Text role="entity" dense>Connect</Text><span className="up-agent__buttons">{others.map(agent => connect(agent, agent.name))}</span></div>
        {panel(others)}
      </li>}
    </ul>
    <Text role="caption" as="p" className="up-agent__note">{footer(read, open)}</Text>
  </Section>;
}

const UserAgents: React.FC<{ userId: string; isOwnProfile: boolean }> = ({ userId, isOwnProfile }) =>
  // The person's own session only. For anyone else nothing renders and nothing is requested.
  (isOwnProfile && userId ? <Agents userId={userId} /> : null);

export default UserAgents;
