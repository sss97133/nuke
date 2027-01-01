/** What Nuke holds on the ad behind the marble: listing_read ranks it in the database, most worth knowing first. */
import { useEffect, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';

export type Fact = { key: string; value: string; says: string; word_of: string; quote: string | null };
export type Known = { listing_id: string; car: string; facts: Fact[]; of: number; not_said: string[] };

/** As many lines as the screen has room for above the keyboard: two on a small phone, five at most. */
export const room = (height: number) => Math.min(5, Math.max(2, Math.floor((height - 360) / 90)));

const list = (words: string[]) => words.length < 2 ? words.join('') : `${words.slice(0, -1).join(', ')} or ${words[words.length - 1]}`;
export function lines(k: Known, most: number): string[] {
  const left = k.not_said.length ? [`The ad doesn’t mention ${list(k.not_said)}.`] : [];
  return [...k.facts.slice(0, most - left.length).map(f => f.says), ...left];
}

/** What the agent is told besides the card. A question may carry 4,000 characters of screen, so the least worth knowing goes first. */
export function forAgent(k: Known, most = 2800) {
  const told = { not_said: k.not_said, facts: k.facts.map(f => ({ says: f.says, by: f.word_of, words: f.quote?.slice(0, 120) })) };
  while (told.facts.length && JSON.stringify(told).length > most) told.facts.pop();
  return told;
}

export async function readListing(id: string): Promise<Known | null> {
  const { data, error } = await supabase.rpc('listing_read', { p_listing: id }); return error ? null : (data as Known | null);
}

/** Read once per ad, and only while the marble is open on it. */
export function useKnown(id: string | null): Known | null {
  const had = useRef(new Map<string, Known | null>()); const [known, setKnown] = useState<Known | null>(null);
  useEffect(() => {
    if (!id) { setKnown(null); return; }
    if (had.current.has(id)) { setKnown(had.current.get(id) ?? null); return; }
    let on = true; setKnown(null);
    void readListing(id).then(k => { had.current.set(id, k); if (on) setKnown(k); }, () => undefined);
    return () => { on = false; };
  }, [id]);
  return known;
}
