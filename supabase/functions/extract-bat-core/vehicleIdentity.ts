import { writeFieldEvidence } from '../_shared/observationWriter.ts';
import { deletedTargetMessage, lotTarget, reportDeletedTarget, vinBlocker } from '../_shared/vinHolder.ts';

const WRITER = 'extract-bat-core';

/**
 * The vehicle a lot may be written to, once its URL or VIN found one. The URL lookups read deleted and merged rows too:
 * a merged row answers with its live keeper; a deleted one gives way to another live row of the same lot or VIN, and with
 * none the lot is refused and filed. A VIN-only match on a deleted car (`byVinOnly`: a merged row whose keeper is deleted)
 * is no match at all: this lot has its own car. `vin` is the identity-grade VIN only: a short chassis is shared between makes.
 */
export async function liveBatVehicle(db: any, lot: { foundId: string | null; byVinOnly?: boolean; urls: string[]; url: string; vin: string | null }): Promise<string | null> {
  if (!lot.foundId) return null;
  const target = await lotTarget(db, { found: [lot.foundId], urls: lot.urls, vin: lot.vin });
  if (target.id) return target.id;
  if (target.deleted && lot.byVinOnly) return null;
  if (!target.deleted) return lot.foundId; // no such row: resolveBatVehicleIdentity or the write decides, as before
  await reportDeletedTarget(db, { url: lot.url, raised_by: WRITER, vehicle_id: target.deleted });
  throw Error(deletedTargetMessage(lot.url));
}

/** A board locator is a presentation, not authority over an exact source VIN. */
export async function resolveBatVehicleIdentity(db: any, input: {
  vehicleId: string | null; vin: unknown; sourceUrl: string; comments: any[];
}): Promise<{ vehicleId: string | null; redirectedFrom: string | null }> {
  const unchanged = { vehicleId: input.vehicleId, redirectedFrom: null };
  const vin = String(input.vin ?? '').trim().toUpperCase();
  // Preserve existing chassis/no-VIN behavior. The caller has already rejected
  // modern VINs with a failing check digit before reaching this guard.
  if (!input.vehicleId || !/^[A-HJ-NPR-Z0-9]{17}$/.test(vin)) return unchanged;
  const { data: selected, error } = await db.from('vehicles')
    .select('id,vin,listing_url,origin_metadata,deleted_at,status,merged_into_vehicle_id').eq('id', input.vehicleId).maybeSingle();
  if (error || !selected || selected.id !== input.vehicleId || selected.deleted_at || selected.merged_into_vehicle_id || selected.status === 'merged')
    throw Error('BaT selected vehicle identity unavailable');
  const selectedVin = String(selected.vin ?? '').trim().toUpperCase();
  if (selectedVin === vin) return unchanged;
  if (selectedVin) throw Error('BaT source VIN contradicts selected vehicle');
  // Exact equality uses the existing idx_vehicles_vin. Do not call the legacy
  // regexp-normalized uniqueness overload, which scans the vehicle inventory.
  const { data: owners, error: ownerError } = await db.from('vehicles')
    .select('id,vin,deleted_at,status,merged_into_vehicle_id').eq('vin', vin).not('vin', 'is', null)
    .is('deleted_at', null).is('merged_into_vehicle_id', null).or('status.is.null,status.neq.merged').limit(2);
  if (ownerError || !Array.isArray(owners)) throw Error('BaT exact VIN ownership unavailable');
  if (!owners.length) return unchanged;
  if (owners.length !== 1 || !/^[0-9a-f-]{36}$/i.test(String(owners[0].id ?? ''))
    || owners[0].vin !== vin || owners[0].deleted_at || owners[0].merged_into_vehicle_id || owners[0].status === 'merged')
    throw Error('BaT exact VIN ownership ambiguous');
  const canonical = (raw: unknown) => {
    try {
      const u = new URL(String(raw));
      if (u.protocol !== 'https:' || u.hostname !== 'bringatrailer.com' || u.username || u.password || u.port
        || u.search || u.hash || !/^\/listing\/[^/]+\/?$/.test(u.pathname)) return null;
      return u.origin + u.pathname.replace(/\/$/, '');
    } catch { return null; }
  };
  const sourceUrl = canonical(input.sourceUrl);
  const post = String(selected.origin_metadata?.external_id ?? '');
  if (!sourceUrl || canonical(selected.listing_url) !== sourceUrl
    || selected.origin_metadata?.source !== 'bat_auctions_page'
    || selected.origin_metadata?.platform !== 'bringatrailer'
    || !/^[1-9][0-9]{3,}$/.test(post) || !input.comments.length
    || input.comments.some(c => String(c?.post ?? '') !== post))
    throw Error('BaT VIN owner differs from unverified selected locator');
  return { vehicleId: String(owners[0].id), redirectedFrom: input.vehicleId };
}

/**
 * Say on the board's record of a relisted lot which VIN its page states. The lot itself is written to the car that has the VIN,
 * so this row is the only thing that ties the two records: its insert files the pair (field_evidence_files_held_vin_pair).
 * Files only while the database says a filed pair is safe (board_record_pair_ready): the fold waits for running lots, and the
 * close header reads a merged record. Until both are live it files nothing and returns false; the two records stay as they were.
 * It has one chance. This read puts the lot's URL in the car's bat_auction_url, and every later read goes straight to the car.
 * So a failed answer or write fails the read, before anything is written for the car, and the next read files it.
 */
export async function fileBoardRecord(db: any, lot: { boardId: string; vin: string; url: string }): Promise<boolean> {
  const { data: ready, error } = await db.rpc('board_record_pair_ready', {}, { get: true });
  if (error && error.code !== 'PGRST202') throw Error(`board_record_pair_ready failed: ${error.message}`);
  if (ready !== true) {
    console.warn(`[extract-bat-core] board record ${lot.boardId} not filed: board_record_pair_ready is not true`);
    return false;
  }
  await writeFieldEvidence(db, lot.boardId, { platform: 'bat', trustScore: 0.85, url: lot.url }, { vin: lot.vin.trim().toUpperCase() }, 'html_match');
  return true;
}

/**
 * Take the VIN out of a vehicles fill when another vehicle has the number, before the write. The lot's URL picked this car,
 * so it stays on it without the column. The refused write came back on every read of the lot, twice (the fill, then the
 * observation's gap-fill): 97 refused fills on 34 numbers in the 24 hours to 2026-12-25 03:00Z. Returns the vehicle that has the
 * number. A failed lookup leaves the fill as it was: the write itself still decides.
 */
export async function withholdTakenVin(db: any, vehicleId: string, fill: Record<string, unknown>, currentMake?: string | null): Promise<{ id: string; deleted: boolean } | null> {
  const vin = typeof fill.vin === 'string' ? fill.vin.trim() : '';
  if (!vin) return null;
  try {
    const holder = await vinBlocker(db, vehicleId, vin, (fill.make as string | undefined) ?? currentMake ?? null);
    if (holder) delete fill.vin;
    return holder;
  } catch (e) {
    console.warn(`vin holder lookup failed for ${vehicleId}: ${e instanceof Error ? e.message : String(e)}`);
    return null;
  }
}
