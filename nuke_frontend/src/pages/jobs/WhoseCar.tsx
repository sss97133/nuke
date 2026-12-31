/**
 * "Whose car was it?" on /work: the question, the answers and the words of the phone's Review (WhoseCar.swift). One car at a
 * time: answer_whose_car files the answer, settles those days and replies with the next car. Nothing is worked out here.
 */
import { useRef, useState, type FormEvent } from 'react';
import { Section, Text, plural } from '../../kit';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { supabase } from '../../lib/supabase';
import { askedFirst, carName, type WhoseCarQuestion, type WhoseCarQuestions } from './jobsReaders';
import { refusal } from './signDrafts';

type Answer = { whose: 'own' | 'other' | 'unknown' | 'take_back'; changedOn?: string };
/** settled is null while the half-hourly job is at those days; it settles them then. */
type Reply = { settled: number | null; cars_left: number; next: WhoseCarQuestion | null };

const month = (day: string) => new Date(`${day.slice(0, 10)}T00:00:00Z`).toLocaleDateString('en-US', { month: 'short', year: 'numeric', timeZone: 'UTC' });
const dayAfter = (day: string) => new Date(Date.parse(`${day}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);

export function workLine(q: WhoseCarQuestion): string {
  const n = plural(q.sessions, 'session'), first = month(q.from), last = month(q.until);
  return first === last ? `${n} in ${first}` : `${n}, ${first} to ${last}`;
}

/** What the record already says, so the answer can start from it. */
export function hintLine(q: WhoseCarQuestion): string | null {
  if (q.missing === 'arrival') return 'On record as yours later.';
  if (q.missing === 'departure') return 'On record as yours before.';
  const shops = (q.on_file ?? []).filter(s => s.name).map(s => `${s.name} as ${s.as === 'owner' || s.as === 'consigner' ? s.as : 'seller'}`);
  return shops.length ? `On file: ${shops.join(', ')}.` : null;
}

function answerWords(a: Answer): string {
  if (a.whose === 'unknown') return "you don't know";
  if (a.changedOn) return `yours ${a.whose === 'own' ? 'from' : 'until'} about ${month(a.changedOn)}`;
  return a.whose === 'own' ? 'yours' : 'not yours';
}

export function savedLine(q: WhoseCarQuestion, a: Answer, settled: number | null): string {
  const said = `${carName(q)}: ${answerWords(a)}.`;
  if (settled === null) return `${said} Your record follows within the hour.`;
  return settled === 0 ? said : `${said} ${plural(settled, 'session')} settled.`;
}

export function WhoseCar({ questions, asOf }: { questions?: WhoseCarQuestions | null; asOf: string }) {
  // After the first answer the replies lead; the list this page opened with is older.
  const [led, setLed] = useState<{ question: WhoseCarQuestion | null; cars: number } | null>(null);
  const [saved, setSaved] = useState<{ question: WhoseCarQuestion; text: string } | null>(null);
  const [changing, setChanging] = useState(false);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  // The same answer sent again after a failure keeps its id, so it is filed once.
  const attempt = useRef<{ tap: string; id: string } | null>(null);
  const question = led ? led.question : askedFirst(questions);
  const cars = led ? led.cars : questions?.cars ?? 0;
  if (!question && !saved) return null;

  const send = async (asked: WhoseCarQuestion, answer: Answer) => {
    if (busy) return;
    const tap = [asked.ref_id, asked.from, asked.until, answer.whose, answer.changedOn].join(' ');
    if (attempt.current?.tap !== tap) attempt.current = { tap, id: crypto.randomUUID() };
    setBusy(true); setFailure(null);
    const { data, error } = await supabase.rpc('answer_whose_car', { p_vehicle_id: asked.ref_id, p_from: asked.from, p_until: asked.until,
      p_whose: answer.whose, p_changed_on: answer.changedOn ?? null, p_request_id: attempt.current.id });
    setBusy(false);
    if (error) { setFailure(refusal(error)); return; }
    attempt.current = null;
    const reply = data as Reply;
    setChanging(false);
    if (answer.whose === 'take_back') { setSaved(null); setLed({ question: asked, cars: reply.cars_left }); return; }
    setSaved({ question: asked, text: savedLine(asked, answer, reply.settled) });
    setLed({ question: reply.next, cars: reply.cars_left });
  };

  const saveChange = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    if (question) void send(question, { whose: form.get('whose') === 'other' ? 'other' : 'own', changedOn: String(form.get('day')) });
  };

  const photo = question ? optimizeImageUrl(question.photo, 'medium') : null;
  const hint = question && hintLine(question);
  return <Section title="Whose car was it?" coverage={{ n: question ? 1 : 0, of: cars, grain: 'cars', as_of: asOf }}>
    {saved && <div className="jb-whose__saved" role="status">
      <Text role="body">{saved.text}</Text>
      <button type="button" className="btn-base btn-sm btn-secondary" disabled={busy} onClick={() => void send(saved.question, { whose: 'take_back' })}>Take back</button>
    </div>}
    {question ? <div className="jb-whose">
      {photo && <img className="jb-whose__photo" src={photo} alt={carName(question)} />}
      <div className="jb-whose__ask">
        <Text role="entity" as="h3">{carName(question)}</Text>
        <Text role="body" as="p">{workLine(question)}</Text>
        {hint && <Text role="body" as="p">{hint}</Text>}
        <div className="jb-actions" role="group" aria-label={`Whose car was the ${carName(question)}?`}>
          <button type="button" className="btn-base btn-secondary" disabled={busy} onClick={() => void send(question, { whose: 'own' })}>Mine</button>
          <button type="button" className="btn-base btn-secondary" disabled={busy} onClick={() => void send(question, { whose: 'other' })}>Not mine</button>
          {/* A stretch of one day can't have changed hands inside it. */}
          {question.from < question.until && <button type="button" className="btn-base btn-secondary" disabled={busy} aria-expanded={changing} onClick={() => setChanging(open => !open)}>It changed hands</button>}
          <button type="button" className="btn-base btn-secondary" disabled={busy} onClick={() => void send(question, { whose: 'unknown' })}>I don&apos;t know</button>
        </div>
        {changing && <form className="jb-field--row" key={`${question.ref_id} ${question.from}`} onSubmit={saveChange}>
          <label className="jb-field">What happened<select className="jb-input" name="whose"><option value="own">It became mine</option><option value="other">It stopped being mine</option></select></label>
          <label className="jb-field">About when<input className="jb-input" type="date" name="day" required min={dayAfter(question.from)} max={question.until} /></label>
          <button type="submit" className="btn-base btn-primary" disabled={busy}>Save</button>
          <Text role="caption" as="p">Near enough will do. It decides which of your work days were on your own car.</Text>
        </form>}
        {failure && <div role="alert"><Text role="body" className="jb-warn">{failure}</Text></div>}
        <Text role="caption" as="p">Your own word about the days you worked on it. It is not a title and not an ownership record.</Text>
      </div>
    </div> : <Text role="body" as="p">That was the last one.</Text>}
  </Section>;
}
