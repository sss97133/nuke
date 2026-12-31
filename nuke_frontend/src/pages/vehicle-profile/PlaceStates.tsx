import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { openVehiclePhoto } from './VehiclePhotoLightbox';
import type { CarPlace, PlaceDay, PlaceState } from './hooks/useBuildReconstruction';
import './build-record.css';

/** What the photographs say happened to a place of the car. Places, states, days and counts come from vehicle_place_states; nothing is worked out here. */
const sentence = (value: string) => value.charAt(0).toUpperCase() + value.slice(1).toLowerCase();
const day = (value: string, options: Intl.DateTimeFormatOptions) => new Date(`${value}T00:00:00Z`).toLocaleDateString('en-US', { ...options, timeZone: 'UTC' });
const onDay = (value: string) => day(value, { month: 'short', day: 'numeric', year: 'numeric' });
const inMonth = (value: string) => day(value, { month: 'short', year: 'numeric' });
const between = (first: string, last: string, words: (value: string) => string) => words(first) === words(last) ? words(first) : `${words(first)} – ${words(last)}`;
const photos = (n: number) => `${n.toLocaleString('en-US')} ${n === 1 ? 'photo' : 'photos'}`;
export const placeName = (place: CarPlace) => `${sentence(place.place)}${place.side ? `, ${place.side} side` : ''}`;
/** The registry's label, in its first wording: "Rust-Through/Perforation" reads "Rust-through". */
export const stateName = (state: PlaceState) => sentence(state.state.split('/')[0]);

/** One phrase per place for a closed row: replaced and when, or how it was last seen. */
export function placeFacts(places: CarPlace[]): string[] {
  const facts = new Map<string, { text: string; sides: Set<string | null>; replaced: boolean; first: string; last: string }>();
  for (const place of places) {
    const now = place.replaced_on ? place.states.find(state => state.fitted)
      : [...place.states].sort((a, b) => b.last_day.localeCompare(a.last_day) || b.photos - a.photos)[0];
    if (!now) continue;
    const replaced = !!place.replaced_on;
    const text = `${place.place.toLowerCase()}${replaced ? ' replaced' : `: ${stateName(now).toLowerCase()}`}`;
    const fact = facts.get(text);
    if (fact) { fact.sides.add(place.side); if (now.first_day < fact.first) fact.first = now.first_day; if (now.last_day > fact.last) fact.last = now.last_day; }
    else facts.set(text, { text, sides: new Set([place.side]), replaced, first: now.first_day, last: now.last_day });
  }
  return [...facts.values()].map(fact => {
    const named = [...fact.sides].filter(Boolean);
    const sides = named.length > 1 ? ' on both sides' : named.length === 1 ? ` on the ${named[0]} side` : '';
    return `${fact.text}${sides}, ${fact.replaced ? between(fact.first, fact.last, inMonth) : `last seen ${inMonth(fact.last)}`}`;
  });
}

function Shots({ shown, label, open }: { shown: PlaceDay['sample']; label: string; open?: string }) {
  if (!shown.length) return null;
  return <div className="vp-build-photos">{shown.map(photo => {
    const picture = <img src={optimizeImageUrl(photo.image_url, 'thumbnail') || photo.image_url} alt="" loading="lazy" />;
    return open ? <Link key={photo.image_id} to={`/vehicle/${open}?photo=${photo.image_id}`} aria-label={`Open photo: ${label}`}>{picture}</Link>
      : <button type="button" key={photo.image_id} onClick={() => openVehiclePhoto(photo.image_id)} aria-label={`Open photo: ${label}`}>{picture}</button>;
  })}</div>;
}

/** In a system's opened row: each place with its states in the order they were photographed. A photograph stands once per place. */
export function PlaceRows({ places }: { places: CarPlace[] }) {
  return <>{places.map(place => {
    const used = new Set<string>();
    return <React.Fragment key={`${place.place_key}:${place.side}`}>
      <h5>{placeName(place)}</h5>
      {place.states.map(state => {
        // the old state as it was last seen, the new part from its first day
        const days = state.fitted ? state.days : [...state.days].reverse();
        const shown = days.flatMap(one => one.sample).filter(photo => !used.has(photo.image_id)).slice(0, 6);
        shown.forEach(photo => used.add(photo.image_id));
        return <React.Fragment key={state.state_key}>
          <p className="vp-build-note">{stateName(state)} · {between(state.first_day, state.last_day, onDay)} · {photos(state.photos)}</p>
          <Shots shown={shown} label={`${placeName(place)}, ${stateName(state).toLowerCase()}`} />
        </React.Fragment>;
      })}
    </React.Fragment>;
  })}</>;
}

export interface PlaceOnDay { place: CarPlace; state: PlaceState; day: PlaceDay }

/** The same places on one day. An unreadable answer leaves the day as it is without them. */
export function usePlacesOnDay(vehicleId: string | undefined, date: string | undefined, ready: boolean): PlaceOnDay[] {
  const [read, setRead] = useState<{ subject: string; rows: PlaceOnDay[] } | null>(null);
  const subject = `${vehicleId}:${date}`;
  useEffect(() => {
    if (!vehicleId || !date || !ready) return;
    let active = true; const controller = new AbortController();
    const deadline = window.setTimeout(() => controller.abort(), 10_000);
    (async () => {
      try {
        const { data, error } = await supabase.rpc('vehicle_place_states', { p_vehicle_id: vehicleId }).abortSignal(controller.signal);
        if (!active || error || data?.vehicle_id !== vehicleId || !Array.isArray(data.places)) return;
        setRead({ subject, rows: (data.places as CarPlace[]).flatMap(place => place.states.flatMap(state => state.days.filter(one => one.day === date).map(one => ({ place, state, day: one })))) });
      } catch { /* the day stands without its places */ } finally { window.clearTimeout(deadline); }
    })();
    return () => { active = false; controller.abort(); window.clearTimeout(deadline); };
  }, [vehicleId, date, ready, subject]);
  return read?.subject === subject ? read.rows : [];
}

export function PlacesOnDay({ rows, vehicleId }: { rows: PlaceOnDay[]; vehicleId: string }) {
  if (!rows.length) return null;
  return <section className="vp-build vp-build--day" aria-label="Seen on the car this day">{rows.map(({ place, state, day: one }) => {
    const label = `${placeName(place)}: ${stateName(state).toLowerCase()}`;
    return <React.Fragment key={`${place.place_key}:${place.side}:${state.state_key}`}>
      <h2>{label} <small>{photos(one.photos)}</small></h2>
      <Shots shown={one.sample} label={label} open={vehicleId} />
    </React.Fragment>;
  })}</section>;
}
