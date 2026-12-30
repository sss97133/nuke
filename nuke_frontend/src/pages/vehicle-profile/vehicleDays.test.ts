import { describe, expect, it } from 'vitest';
import { isPhotoOfDay, isPhotoRow, photoDayAt, photoSpan, placePhotoRows, workSessionDays, workSessionEvents } from './vehicleDays';

// A car in Las Vegas: the evening of the 2nd is the 3rd in UTC. On the 20th it was in Miami.
const DAYS = [
  { day: '2026-03-02', kind: 'photo', n: 3, first_at: '2026-03-02T20:00:00.123456+00:00', last_at: '2026-03-03T06:30:00.5+00:00' },
  { day: '2026-03-02', kind: 'work', n: 2 },
  { day: '2026-03-03', kind: 'photo', n: 2, first_at: '2026-03-03T19:00:00+00:00', last_at: '2026-03-04T05:00:00+00:00' },
  { day: '2026-03-04', kind: 'work', n: 1 },
  { day: '2026-03-10', kind: 'photo', n: 1, first_at: '2026-03-10T00:00:00+00:00', last_at: '2026-03-10T00:00:00+00:00' },
];

describe('photoSpan', () => {
  it('gives the first and last photo as the database wrote them, and null for a day with none', () => {
    expect(photoSpan(DAYS, '2026-03-02')).toEqual({ first: '2026-03-02T20:00:00.123456+00:00', last: '2026-03-03T06:30:00.5+00:00' });
    expect(photoSpan(DAYS, '2026-03-04')).toBeNull();
    expect(photoSpan([{ day: '2026-03-02', kind: 'photo', n: 1 }], '2026-03-02')).toBeNull();
  });
});

describe('photoDayAt', () => {
  it('puts a moment on the day whose photos it lies between, whatever its UTC date', () => {
    expect(photoDayAt(DAYS, '2026-03-03T02:00:00Z')?.day).toBe('2026-03-02');
    expect(photoDayAt(DAYS, '2026-03-03T06:30:00.5+00:00')?.n).toBe(3);
    expect(photoDayAt(DAYS, '2026-03-02T20:00:00.123456+00:00')?.day).toBe('2026-03-02');
    expect(photoDayAt(DAYS, '2026-03-04T05:00:00Z')?.day).toBe('2026-03-03');
  });
  it('is null between two days, before the first, without a time and without the days', () => {
    expect(photoDayAt(DAYS, '2026-03-03T10:00:00Z')).toBeNull();
    expect(photoDayAt(DAYS, '2026-02-01T10:00:00Z')).toBeNull();
    expect(photoDayAt(DAYS, null)).toBeNull();
    expect(photoDayAt(DAYS, 'not a time')).toBeNull();
    expect(photoDayAt([], '2026-03-03T02:00:00Z')).toBeNull();
  });
  it('reads midnight UTC on the dot as the date an import stored', () => {
    expect(photoDayAt(DAYS, '2026-03-10T00:00:00Z')?.day).toBe('2026-03-10');
    expect(photoDayAt(DAYS, '2026-03-03T00:00:00Z')?.day).toBe('2026-03-03');
  });
  it('takes the earlier day when a car that travelled has two days that overlap', () => {
    const travelled = [{ day: '2026-03-21', kind: 'photo', n: 1, first_at: '2026-03-21T05:00:00Z', last_at: '2026-03-21T20:00:00Z' },
      { day: '2026-03-20', kind: 'photo', n: 1, first_at: '2026-03-20T20:00:00Z', last_at: '2026-03-21T06:00:00Z' }];
    expect(photoDayAt(travelled, '2026-03-21T05:30:00Z')?.day).toBe('2026-03-20');
  });
});

describe('isPhotoOfDay', () => {
  const day = { date: '2026-03-02', photos: photoSpan(DAYS, '2026-03-02') };
  it('keeps the evening photo and drops the next day\'s', () => {
    expect(isPhotoOfDay({ taken_at: '2026-03-03T06:30:00.5+00:00' }, day)).toBe(true);
    expect(isPhotoOfDay({ taken_at: '2026-03-03T19:00:00Z' }, day)).toBe(false);
  });
  it('puts a photo without a time on the day it arrived, and shows no dated photo on a day with none', () => {
    expect(isPhotoOfDay({ taken_at: null, created_at: '2026-03-02T23:00:00Z' }, day)).toBe(true);
    expect(isPhotoOfDay({ created_at: '2026-03-03T01:00:00Z' }, day)).toBe(false);
    expect(isPhotoOfDay({ taken_at: '2026-03-04T12:00:00Z' }, { date: '2026-03-04', photos: null })).toBe(false);
  });
});

describe('placePhotoRows', () => {
  it('leaves what is not a photo row alone, on any day', () => {
    const rows = [{ event_type: 'repair', event_date: '2026-03-03' }, { event_type: null, event_date: '2026-05-05' }];
    expect(placePhotoRows(rows, DAYS)).toEqual(rows);
  });
  it('never draws a row that only says how many photos landed', () => {
    expect(placePhotoRows([{ event_type: 'pending_analysis', event_date: '2026-03-02' }], DAYS)).toEqual([]);
  });
  it('keeps a set on a day with photos, with the count of that day', () => {
    const set = { event_type: 'photo_session', event_date: '2026-03-02', title: 'Harness', metadata: { image_count: 11, session_type_label: 'harness' } };
    expect(placePhotoRows([set], DAYS)).toEqual([{ ...set, metadata: { image_count: 3, session_type_label: 'harness' } }]);
    expect(set.metadata.image_count).toBe(11);
  });
  it('puts a set that knows when it started on the photo day of that moment', () => {
    const set = { event_type: 'photo_session', event_date: '2026-03-03T00:00:00+00:00', metadata: { session_start: '2026-03-03T02:00:00Z' } };
    expect(placePhotoRows([set], DAYS)).toEqual([{ ...set, event_date: '2026-03-02', metadata: { session_start: '2026-03-03T02:00:00Z', image_count: 3 } }]);
    const elsewhere = { ...set, metadata: { session_start: '2026-05-01T02:00:00Z' } }; // its photos are not on this car any more
    expect(placePhotoRows([elsewhere], DAYS).map(e => e.event_date)).toEqual(['2026-03-03']);
  });
  it('drops a photo row on a day without photos', () => {
    expect(placePhotoRows([{ event_type: 'photo_session', event_date: '2026-03-04' }, { event_type: 'batch_image_upload', event_date: null }], DAYS)).toEqual([]);
    expect(placePhotoRows([{ event_type: 'photo_session', event_date: '2026-03-02' }], [])).toEqual([]);
  });
  it('knows the photo rows by type', () => {
    expect(['pending_analysis', ' Photo_Session ', 'batch_image_upload'].every(isPhotoRow)).toBe(true);
    expect(['photo_added', 'work_session', '', null].some(isPhotoRow)).toBe(false);
  });
});

describe('workSessionEvents', () => {
  const session = { id: 's', session_date: '2026-03-04', title: 'Exhaust', work_type: 'repair', image_count: 12, duration_minutes: 240,
    total_parts_cost: 5, total_labor_cost: 160, total_job_cost: 165, work_description: 'Hung it', status: 'derived' };
  it('is on its local day, whole', () => {
    const [event, ...more] = workSessionEvents('v', { ...session, days: ['2026-03-03'] });
    expect(more).toEqual([]);
    expect(event).toMatchObject({ id: 's', vehicle_id: 'v', event_date: '2026-03-03', event_type: 'work_session', cost_amount: 165,
      metadata: { image_count: 12, duration_minutes: 240, total_labor_cost: 160, source: 'work_sessions' } });
  });
  it('over midnight is on both days, and counts its minutes and money once, on the last', () => {
    const [first, last] = workSessionEvents('v', { ...session, days: ['2026-03-03', '2026-03-04'] });
    expect([first.event_date, first.cost_amount, first.metadata.duration_minutes, first.metadata.total_parts_cost, first.metadata.image_count]).toEqual(['2026-03-03', null, null, null, null]);
    expect([last.event_date, last.cost_amount, last.metadata.duration_minutes, last.metadata.total_parts_cost, last.metadata.image_count]).toEqual(['2026-03-04', 165, 240, 5, null]);
    expect(first.metadata.work_description).toBe('Hung it');
  });
  it('falls back to its key while the payload has no days', () => {
    expect([workSessionDays({ session_date: null }), workSessionDays({ days: null, session_date: '2026-03-04' })]).toEqual([[], ['2026-03-04']]);
    expect(workSessionEvents('v', session).map(e => e.event_date)).toEqual(['2026-03-04']);
    expect(workSessionEvents('v', { ...session, days: [] }).map(e => e.event_date)).toEqual(['2026-03-04']);
  });
});
