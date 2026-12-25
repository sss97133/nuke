import { useEffect, useState } from 'react';
import { VehicleIdentity, type ModelIdentityArtwork, type PresentationArtwork, type IdentityArtworkRole } from '../../components/common/MakeIdentity';
import type { VehicleIdentityToken } from '../../utils/vehicleIdentity';
import { supabase } from '../../lib/supabase';

const normalized = (value: string) => value.trim().toLowerCase().replace(/\s+/g, ' ');
const object = (value: unknown): Record<string, any> | null => value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, any> : null;
const uuid = (value: unknown) => typeof value === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value);
type IdentityInput = { make: string; model: string; year?: number | string | null };
/** PostgreSQL selects the revision. A malformed/conflicting/stale managed answer
 * remains managed with no artwork; it cannot restore the old local catalogue. */
export function presentationIdentityArtwork(value: unknown, vehicleId: string, identity: IdentityInput): {
  managed: boolean; artwork: Partial<Record<IdentityArtworkRole, PresentationArtwork>>;
} | null {
  const data = object(value), presentation = object(data?.presentation);
  if (data?.vehicle_id !== vehicleId || presentation?.version !== 1 || typeof presentation.managed !== 'boolean') return null;
  const result = { managed: presentation.managed, artwork: {} as Partial<Record<IdentityArtworkRole, PresentationArtwork>> };
  const snapshot = object(presentation.identity_snapshot);
  const year = /^\d{4}$/.test(String(identity.year)) ? Number(identity.year) : null;
  const matches = snapshot?.year === year && typeof snapshot.make === 'string' && typeof snapshot.model === 'string'
    && normalized(snapshot.make) === normalized(identity.make) && normalized(snapshot.model) === normalized(identity.model);
  if (!matches || !Array.isArray(presentation.roles)) return result.managed ? result : null;
  if (!result.managed) return result;
  for (const role of ['year','make','model'] as const) {
    const slots = presentation.roles.filter((slot: any) => slot?.role === role);
    if (slots.length !== 1) continue;
    const slot = slots[0], selected = object(slot.selected), asset = object(selected?.asset), original = object(selected?.original);
    const catalogue = object(selected?.catalogue);
    const kind = role === 'year' ? 'year_wordmark' : role === 'make' ? 'marque_emblem' : 'model_wordmark';
    const expected = role === 'year' ? String(year) : identity[role];
    if (slot.status !== 'selected' || slot.eligible_bindings !== 1 || !selected || !asset || !original || !catalogue
      || !uuid(selected.binding_id) || !Array.isArray(slot.binding_ids) || slot.binding_ids.length !== 1 || slot.binding_ids[0] !== selected.binding_id
      || typeof selected.label !== 'string' || normalized(selected.label) !== normalized(expected)
      || selected.basis?.kind !== 'catalogue_reference' || typeof selected.basis.note !== 'string' || !selected.basis.note.trim()
      || !uuid(catalogue.id) || catalogue.id !== asset.identity_mark_id || catalogue.id !== selected.basis.reference_id
      || catalogue.source_asset_id !== original.id || selected.basis.source_asset_id !== original.id
      || catalogue.public_reference !== true || catalogue.vetted !== false || catalogue.reference_state !== 'reference' || catalogue.mark_kind !== kind
      || !uuid(snapshot?.canonical_make_id) || catalogue.canonical_make_id !== snapshot?.canonical_make_id
      || typeof catalogue.brand !== 'string' || normalized(catalogue.brand) !== normalized(identity.make)
      || typeof catalogue.family !== 'string' || normalized(catalogue.family) !== normalized(identity.model)
      || typeof catalogue.display_label !== 'string' || normalized(catalogue.display_label) !== normalized(expected)
      || year === null || !Number.isInteger(catalogue.year_start) || !Number.isInteger(catalogue.year_end) || year < catalogue.year_start || year > catalogue.year_end
      || !uuid(asset.id) || !uuid(original.id) || asset.source_asset_id !== original.id || original.asset_kind !== 'source'
      || !['reference','usable'].includes(original.review_state) || asset.review_state !== 'usable'
      || !['raster','vector'].includes(asset.asset_kind)
      || (asset.asset_kind === 'vector' ? asset.mime_type !== 'image/svg+xml' : !['image/png','image/jpeg','image/webp'].includes(asset.mime_type))
      || typeof asset.asset_path !== 'string' || !/^\/stacks\/makes\/(emblems\/)?[a-z0-9][a-z0-9._-]+$/.test(asset.asset_path)
      || typeof asset.sha256_base64 !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(asset.sha256_base64)
      || !Number.isInteger(asset.width) || asset.width < 1 || asset.width > 20000 || !Number.isInteger(asset.height) || asset.height < 1 || asset.height > 20000
      || typeof asset.source_context !== 'string') continue;
    const render = object(asset.method_parameters?.presentation);
    const capHeight = render?.cap_height ?? 1, baseline = render?.baseline ?? 0, tone = render?.tone ?? 'color';
    if (!Number.isFinite(capHeight) || capHeight <= 0 || capHeight > 1 || !Number.isFinite(baseline) || baseline < 0 || baseline > 1
      || !['monochrome','chrome','color'].includes(tone)) continue;
    result.artwork[role] = { revisionId: asset.id, sha256: asset.sha256_base64, path: asset.asset_path,
      width: asset.width, height: asset.height, description: `${asset.source_context} ${selected.basis.note}`, capHeight, baseline, tone };
  }
  return result;
}
/** The existing public reader owns applicability. Only its exact model mark and
 * original-backed usable derivative may replace the model's text. */
export function modelIdentityArtwork(value: unknown, vehicleId: string, model: string): ModelIdentityArtwork | null {
  if (!value || typeof value !== 'object') return null;
  const data = value as Record<string, any>;
  if (data.vehicle_id !== vehicleId || !Array.isArray(data.marks)) return null;
  const matches = data.marks.filter((mark: any) => mark?.kind === 'model_wordmark'
    && typeof mark.label === 'string' && normalized(mark.label) === normalized(model));
  if (matches.length !== 1 || !Array.isArray(matches[0].assets)) return null;
  const assets = matches[0].assets;
  const vectors = assets.filter((asset: any) => asset?.asset_kind === 'vector' && asset.review_state === 'usable'
    && asset.identity_mark_id === matches[0].identity_mark_id
    && typeof asset.applicability_evidence === 'string' && asset.applicability_evidence.trim()
    && typeof asset.asset_path === 'string' && /^\/stacks\/makes\/emblems\/[a-z0-9][a-z0-9.-]*\.svg$/.test(asset.asset_path)
    && Number.isInteger(asset.width) && asset.width > 0 && Number.isInteger(asset.height) && asset.height > 0
    && typeof asset.source_context === 'string'
    && assets.some((source: any) => source?.id === asset.source_asset_id && source.asset_kind === 'source'
      && source.review_state === 'usable' && source.identity_mark_id === asset.identity_mark_id));
  if (vectors.length !== 1) return null;
  const asset = vectors[0];
  return { path: asset.asset_path, width: asset.width, height: asset.height, description: asset.source_context };
}

/** Profile-only read. Managed subjects use database selection including explicit
 * missing/conflict states; unmigrated subjects retain the existing catalogue. */
export default function ProfileIdentity({ vehicleId, ...identity }: {
  vehicleId: string; make: string; model: string; year?: number | string | null;
  variants?: VehicleIdentityToken[]; compact?: boolean; onExplore?: (field: string, value: string) => void;
}) {
  const subject = JSON.stringify([vehicleId, identity.make, identity.model, identity.year]);
  const [answer, setAnswer] = useState<{ subject: string; data: unknown } | null>(null);
  useEffect(() => {
    if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(vehicleId)) return;
    let cancelled = false;
    let sequence = 0;
    let failed = false;
    setAnswer(null);
    const refresh = async () => {
      const request = ++sequence;
      try {
        const { data, error } = await supabase.rpc('vehicle_identity_artwork', { p_vehicle_id: vehicleId });
        if (!cancelled && request === sequence) { failed = !!error; setAnswer({ subject, data: error ? null : data }); }
      } catch { if (!cancelled && request === sequence) { failed = true; setAnswer({ subject, data: null }); } }
    };
    const foreground = () => { if (document.visibilityState !== 'hidden') void refresh(); };
    void refresh();
    window.addEventListener('focus', foreground);
    document.addEventListener('visibilitychange', foreground);
    // Artwork barely changes: returning to the tab rereads it, the clock only retries a failed read.
    const timer = window.setInterval(() => { if (failed) foreground(); }, 60_000);
    return () => {
      cancelled = true;
      window.clearInterval(timer);
      window.removeEventListener('focus', foreground);
      document.removeEventListener('visibilitychange', foreground);
    };
  }, [vehicleId, subject]);
  const current = answer?.subject === subject ? answer.data : null;
  const presentation = presentationIdentityArtwork(current, vehicleId, identity);
  const legacy = object(current);
  const legacyAnswer = legacy?.vehicle_id === vehicleId && Array.isArray(legacy.marks) && !Object.hasOwn(legacy, 'presentation');
  const artwork = current ? modelIdentityArtwork(current, vehicleId, identity.model) : null;
  const selected = presentation?.managed ? presentation.artwork : presentation?.managed === false || legacyAnswer ? undefined : null;
  return <VehicleIdentity {...identity} vehicleId={vehicleId} modelArtwork={artwork} presentationArtwork={selected} />;
}
