import type { ContributionDay } from './useContributionDays';

/**
 * A car's days on its page, as get_vehicle_days answers them: the day where the car was. Nothing on the page cuts a day out
 * of a time. A photo is on the day whose first and last photo it lies between.
 */

/** A day's first and last photo, as the database wrote them: ask for the photos from `first` to `last`, both included. */
export interface PhotoSpan { first: string; last: string }

/** Null when the car has no photo that day. */
export function photoSpan(days: ContributionDay[], day: string): PhotoSpan | null {
  const row = days.find(d => d.kind === 'photo' && d.day === day);
  return row?.first_at && row.last_at ? { first: row.first_at, last: row.last_at } : null;
}

const holds = (span: PhotoSpan, at: number) => at >= Date.parse(span.first) && at <= Date.parse(span.last);

/** The photo day a moment is on; null when no photo day holds it. Midnight UTC on the dot is a date stored as a time: that date. */
export function photoDayAt(days: ContributionDay[], at: string | null | undefined): ContributionDay | null {
  const moment = at ? Date.parse(at) : NaN;
  if (!Number.isFinite(moment)) return null;
  const photoDays = days.filter(d => d.kind === 'photo' && d.first_at && d.last_at);
  const date = moment % 86_400_000 === 0 ? new Date(moment).toISOString().slice(0, 10) : null;
  return photoDays.find(d => d.day === date)
    ?? photoDays.filter(d => holds({ first: d.first_at!, last: d.last_at! }, moment)).sort((a, b) => (a.day < b.day ? -1 : 1))[0]
    ?? null;
}

/** One open day, as the gallery filters by it. */
export interface OpenDay { date: string; photos: PhotoSpan | null }

/** A photo with no capture time is on the day it arrived. */
export function isPhotoOfDay(photo: { taken_at?: string | null; created_at?: string | null }, day: OpenDay): boolean {
  if (!photo.taken_at) return String(photo.created_at ?? '').slice(0, 10) === day.date;
  return !!day.photos && holds(day.photos, Date.parse(photo.taken_at));
}

/** Rows the photo pipeline leaves on the timeline. Each repeats a photo day as its writer cut it, most often at midnight UTC. */
export const isPhotoRow = (eventType: unknown) => ['pending_analysis', 'photo_session', 'batch_image_upload'].includes(String(eventType ?? '').trim().toLowerCase());

interface TimelineRow { event_type?: string | null; event_date?: string | null; metadata?: Record<string, unknown> | null }

/**
 * The timeline with its photo rows on the days of the photos, each with the count of its day. A set that knows when it started
 * is on the photo day of that moment; a row on a day without photos is not drawn. 'pending_analysis' says only how many
 * photos landed, which the day itself says.
 */
export function placePhotoRows<E extends TimelineRow>(events: E[], days: ContributionDay[]): E[] {
  const photoDays = new Map(days.filter(d => d.kind === 'photo').map(d => [d.day, d]));
  return events.flatMap(event => {
    if (!isPhotoRow(event.event_type)) return [event];
    const start = event.metadata?.session_start;
    const day = photoDayAt(days, typeof start === 'string' ? start : null) ?? photoDays.get(String(event.event_date ?? '').slice(0, 10));
    if (!day || String(event.event_type).trim().toLowerCase() === 'pending_analysis') return [];
    return [{ ...event, event_date: day.day, metadata: { ...event.metadata, image_count: day.n } }];
  });
}

/** The columns both car-page reads bring of a work session. */
export interface WorkSessionRow {
  id: string; session_date: string; days?: string[] | null; title?: string | null; work_type?: string | null; image_count?: number | null;
  duration_minutes?: number | null; total_parts_cost?: number | null; total_labor_cost?: number | null; total_job_cost?: number | null;
  work_description?: string | null; status?: string | null;
}

/** The days a session touches where the car was; its key, a UTC date, while a read does not bring them. */
export const workSessionDays = (session: { days?: string[] | null; session_date?: string | null }): string[] =>
  session.days?.length ? session.days : session.session_date ? [session.session_date] : [];

/**
 * A work session as timeline events: one for each day it touches where the car was (work_sessions.days). One that runs over
 * midnight has its minutes and its money on the last day; its photo count belongs to neither day, the days count their own.
 */
export function workSessionEvents(vehicleId: string, session: WorkSessionRow) {
  const days = workSessionDays(session);
  return days.map((day, index) => {
    const last = index === days.length - 1;
    return {
      id: session.id, vehicle_id: vehicleId, event_date: day, event_type: 'work_session', title: session.title, category: session.work_type,
      cost_amount: last ? session.total_job_cost ?? null : null,
      metadata: {
        work_type: session.work_type,
        image_count: days.length === 1 ? session.image_count : null,
        duration_minutes: last ? session.duration_minutes : null,
        total_parts_cost: last ? session.total_parts_cost : null,
        total_labor_cost: last ? session.total_labor_cost : null,
        total_job_cost: last ? session.total_job_cost : null,
        work_description: session.work_description,
        status: session.status,
        source: 'work_sessions',
      },
    };
  });
}
