import { supabase } from '../../lib/supabase';
import { parseAnswer, type Focus, type Photo, type Question } from './workEvidence';

export async function readWorkEvidence(owner: string, q: Question, focus: Focus | undefined, signal: AbortSignal) {
  const { from, to, ...query } = q;
  const { data, error } = await supabase.rpc('photo_work_proof_read', {
    p_person: owner, p_from: from, p_to: to, p_query: { ...query, ...focus },
  }).abortSignal(signal);
  if (error) throw error;
  return parseAnswer(data, owner, q, focus);
}

// Resolve only the page the person opens, under the current viewer's row policies.
// The SQL expression never includes a URL. An inaccessible witness stays missing.
export async function readPictures(owner: string, ids: string[], signal: AbortSignal) {
  const { data, error } = await supabase.from('vehicle_images')
    .select('id,user_id,vehicle_id,vision_gate_status,image_vehicle_match_status,thumbnail_url,image_url,vehicles!vehicle_images_vehicle_id_fkey(year,make,model)')
    .eq('user_id', owner).in('id', ids)
    .not('is_sensitive','is',true).not('is_document','is',true).not('doc_flag','is',true)
    .not('is_duplicate','is',true).not('is_video','is',true).is('duplicate_of',null)
    .not('is_superseded','is',true).is('superseded_by',null).is('superseded_at',null)
    .or('vision_gate_status.is.null,vision_gate_status.neq.rejected_personal').abortSignal(signal);
  if (error) throw error;
  type Row=Photo & {vision_gate_status:string|null;image_vehicle_match_status:string|null};
  const pictures=new Map<string,Photo>();
  for (const row of data as unknown as Row[]) {
    const {vision_gate_status:gate,image_vehicle_match_status:match,...photo}=row;
    if (photo.user_id!==owner || !ids.includes(photo.id) || gate==='rejected_personal' || match==='unrelated') continue;
    const linked=(gate===null || gate==='approved') && match!=='mismatch';
    pictures.set(photo.id,linked ? photo : {...photo,vehicle_id:null,vehicles:null});
  }
  return pictures;
}
