import { beforeEach,expect,it,vi } from 'vitest';
import { readPictures,readWorkEvidence } from './workEvidenceReader';
import type {Question} from './workEvidence';

const network=vi.hoisted(()=>vi.fn());
vi.mock('../../lib/supabase',async()=>{
  const {PostgrestClient}=await import('@supabase/postgrest-js');
  return {supabase:new PostgrestClient('https://example.invalid/rest/v1',{fetch:network})};
});
const owner='10000000-0000-0000-0000-000000000001';
const vehicle='20000000-0000-0000-0000-000000000001';
const picture=(id:string,gate:string|null='approved',match:string|null=null)=>({
  id,user_id:owner,vehicle_id:vehicle,vision_gate_status:gate,image_vehicle_match_status:match,
  thumbnail_url:null,image_url:'https://example.invalid/one.jpg',vehicles:{year:1970,make:'Example',model:'One'},
});
const signal=new AbortController().signal;
const q:Question={zone:'UTC',from:'2020-03-01',to:'2020-04-01',grain:'image',routes:[['session:end']],
  include_endpoints:true,within:[{grain:'day',routes:[['skill:one','skill:two']]}]};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json'}});
beforeEach(()=>network.mockReset());

it('binds only the expression, focus and explicit owner to the four argument overload',async()=>{
  network.mockResolvedValueOnce(json({code:'42501',message:'owner only'},403));
  const focus={subject:'a',offset:40};
  await expect(readWorkEvidence(owner,q,focus,signal)).rejects.toMatchObject({code:'42501'});
  const [url,options]=network.mock.calls[0];
  expect(String(url)).toMatch(/rpc\/photo_work_proof_read$/);
  expect(options.method).toBe('POST');
  const {from,to,...spec}=q;
  expect(JSON.parse(options.body)).toEqual({p_from:from,p_to:to,p_person:owner,p_query:{...spec,...focus}});
});
it('keeps only the requested owner photos and never passes through a withdrawn or undecided link',async()=>{
  network.mockResolvedValueOnce(json([picture('a'),picture('b',null),picture('c','review_needed'),picture('d','rejected_misattributed'),
    picture('e','pending'),picture('f','approved','mismatch'),picture('g','rejected_personal'),picture('h','approved','unrelated'),
    {...picture('i'),user_id:'other'},picture('extra')]));
  const rows=await readPictures(owner,'abcdefghi'.split(''),signal);
  expect([...rows.keys()]).toEqual('abcdef'.split(''));
  for(const id of ['a','b']) expect(rows.get(id)?.vehicle_id).toBe(vehicle);
  for(const id of ['c','d','e','f'])expect(rows.get(id)).toMatchObject({vehicle_id:null,vehicles:null});
  const url=new URL(network.mock.calls[0][0]);
  expect(url.searchParams.get('user_id')).toBe('eq.'+owner);
  for(const key of ['is_sensitive','doc_flag','is_document','is_duplicate','is_superseded','is_video']){
    expect(url.searchParams.get(key)).toBe('not.is.true');
  }
  for(const key of ['duplicate_of','superseded_by','superseded_at'])expect(url.searchParams.get(key)).toBe('is.null');
  expect(url.searchParams.get('select')).not.toContain('ai_scan_metadata');
});
it('keeps failure distinct from an empty list',async()=>{
  network.mockResolvedValueOnce(json({code:'42501',message:'unavailable'},403));
  await expect(readPictures(owner,['a'],signal)).rejects.toMatchObject({code:'42501'});
});
