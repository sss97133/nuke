import { supabase } from '../../lib/supabase';
import type { AskRow } from './useAskBoard';

type Subject = Pick<AskRow, 'source' | 'url' | 'vehicle_id' | 'event_id' | 'image'>;
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;

// The source inventory publishes vehicles.primary_image_url. Some Marketplace
// imports retain that portrait with the public object as its own source URL,
// outside the gallery. Never use a portrait by vehicle ID alone, or treat
// it as a new board cover. Both IDs must match the published object.
export async function readMarketplacePortrait(row: Subject, signal: AbortSignal): Promise<string | null> {
  const item = row.url?.match(/^https:\/\/www\.facebook\.com\/marketplace\/item\/(\d+)\/?$/)?.[1];
  if (!item || row.image || row.source !== 'facebook_marketplace' ||
      !uuid.test(row.vehicle_id) || !uuid.test(row.event_id)) return null;
  const link = 'https://www.facebook.com/marketplace/item/' + item;
  const path = row.vehicle_id + '/facebook_marketplace/' + item + '.jpg';
  const image = supabase.storage.from('vehicle-images').getPublicUrl(path).data.publicUrl;
  const deadline = AbortSignal.any([signal, AbortSignal.timeout(5500)]);
  const { data, error } = await supabase.from('vehicle_images_public')
    .select('id,vehicle:vehicles!inner(id,ad:vehicle_events!inner(id))')
    .eq('vehicle_id', row.vehicle_id).eq('source', row.source).eq('is_primary', true)
    .eq('image_url', image).eq('source_url', image).eq('storage_path', 'vehicle-images/' + path)
    .eq('vehicle.is_public', true).is('vehicle.deleted_at', null)
    .or('listing_kind.is.null,listing_kind.neq.non_vehicle_item', { referencedTable: 'vehicle' })
    .eq('vehicle.primary_image_url', image).in('vehicle.listing_url', [link, link + '/'])
    .eq('vehicle.ad.id', row.event_id).eq('vehicle.ad.source_platform', row.source)
    .eq('vehicle.ad.source_listing_id', item).in('vehicle.ad.source_url', [link, link + '/'])
    .is('user_id', null).is('is_external', false).is('is_sensitive', false)
    .not('is_document', 'is', true).not('doc_flag', 'is', true)
    .not('is_superseded', 'is', true).not('is_duplicate', 'is', true)
    .eq('is_approved', true).eq('verification_status', 'approved')
    .in('approval_status', ['pending', 'approved', 'auto_approved']).eq('redaction_level', 'none')
    .in('vision_gate_status', ['pending', 'approved'])
    .or('image_vehicle_match_status.is.null,image_vehicle_match_status.not.in.(mismatch,unrelated)')
    .limit(2).abortSignal(deadline).maybeSingle();
  if (error) throw error;
  if (!data?.id) return null;

  const privacy = await supabase.rpc('vehicle_image_privacy_withheld', { p_image_id: data.id }).abortSignal(deadline);
  if (privacy.error) throw privacy.error;
  return privacy.data === false ? image : null;
}
