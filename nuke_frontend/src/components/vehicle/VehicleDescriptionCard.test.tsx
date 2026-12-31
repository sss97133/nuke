// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach,beforeEach,describe,expect,it,vi } from 'vitest';
vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
const fixture=vi.hoisted(()=>({ rpc:vi.fn(),from:vi.fn(),invoke:vi.fn(),single:vi.fn(),update:vi.fn() }));
// The summary comes from vehicle_descriptions_read (fixture.single); every other call goes to fixture.rpc.
vi.mock('../../lib/supabase',()=>({supabase:{rpc:async(name:string,args:any)=>{
 if(name!=='vehicle_descriptions_read')return fixture.rpc(name,args);
 const {data,error}=await fixture.single();
 return {data:data?[{vehicle_id:args.p_vehicle_ids[0],...data}]:data,error};
},from:fixture.from,functions:{invoke:fixture.invoke}}}));
vi.mock('../ui/CollapsibleWidget',()=>({CollapsibleWidget:({children,title,action}:any)=><section><h2>{title}</h2>{action}{children}</section>}));
import VehicleDescriptionCard from './VehicleDescriptionCard';
import { listingDescriptionsFromSpecs, listingDescriptionText } from './listingDescriptions';
const id='00000000-0000-4000-8000-000000000001';
const sourceId='00000000-0000-4000-8000-000000000002';
const text='Preserved full seller text. '.repeat(90)+'The trunk floor needs replacement. Literal <script>text</script>.';
const entry={source_observation_id:sourceId,source_url:'https://source.invalid/listing',text,status:'preserved',reader_truncated:false,
 source_completeness:'unknown',source_event_time_status:'unknown',recorded_observed_at:'2020-01-01T00:00:00Z',
 source_captured_at:null,ingested_at:'2022-01-01T00:00:00Z',extraction_method:'fixture_parser',confidence:.6};
function specs(e:any=entry){return[{field:'description',value:'Manual summary',source_descriptions:[e]}];}
let container:HTMLDivElement,root:Root;
beforeEach(()=>{
 fixture.rpc.mockReset().mockResolvedValue({data:specs(),error:null});fixture.invoke.mockReset();fixture.update.mockReset();
 fixture.single.mockReset().mockResolvedValue({data:{description:'Manual summary',description_source:'user_input'},error:null});
 const query:any={select:()=>query,eq:()=>query,single:fixture.single,update:(body:any)=>{fixture.update(body);return query;},then:(resolve:any)=>Promise.resolve({error:null}).then(resolve)};
 fixture.from.mockReset().mockImplementation((table:string)=>{expect(table).toBe('vehicles');return query;});
 container=document.createElement('div');document.body.append(container);root=createRoot(container);
});
afterEach(async()=>{await act(async()=>root.unmount());container.remove();});
async function render(editable=false,hash='',offer?: React.ComponentProps<typeof VehicleDescriptionCard>['offer'],waitingForAd=false){
 await act(async()=>root.render(<MemoryRouter initialEntries={['/vehicle/'+id+hash]}>
  <VehicleDescriptionCard vehicleId={id} isEditable={editable} offer={offer} waitingForAd={waitingForAd}/>
 </MemoryRouter>));
}

it('keeps the seller report when the summary cannot be read',async()=>{
 fixture.single.mockResolvedValue({data:null,error:{message:'denied'}});await render();
 expect(container.textContent).toContain(text);
});

it('opens and focuses only the cited listing when the vehicle has multiple reports',async()=>{
 const previous={...entry,source_observation_id:'00000000-0000-4000-8000-000000000003',text:'Earlier listing. '.repeat(15)};
 fixture.rpc.mockResolvedValue({data:[{field:'description',source_descriptions:[previous,entry]}],error:null});
 await render(false,'#listing-'+sourceId);
 const target=container.querySelector<HTMLDetailsElement>('#listing-'+sourceId);
 expect(target?.open).toBe(true);
 expect(document.activeElement).toBe(target?.querySelector('summary'));
 expect(target?.textContent).toContain(text);
 expect(container.querySelector<HTMLDetailsElement>('#listing-'+previous.source_observation_id)?.open).toBe(false);
 expect(fixture.rpc).toHaveBeenCalledTimes(1);
});

it.each([true,false])('explains an unavailable citation without opening another ad (denied=%s)',async denied=>{
 if(denied)fixture.rpc.mockResolvedValue({data:null,error:{message:'unpublished detail'}});
 await render(false,'#listing-00000000-0000-4000-8000-000000000003');
 expect(container.textContent).toContain('The cited listing text is unavailable');
 expect(container.textContent).not.toContain('unpublished detail');
 expect(container.querySelector('details[open]')).toBeNull();
 expect(container.textContent).toContain('Manual summary');
});

it('leaves normal disclosure and focus alone for an unrelated or malformed fragment',async()=>{
 await render(false,'#listing-'+sourceId+'?extra');
 expect(container.textContent).not.toContain('cited listing');
 expect(container.querySelector('details')?.open).toBe(true);
 expect(document.activeElement).toBe(document.body);
});

it('reads HTML entities in parsed plain lines as text while leaving manual text untouched',async()=>{
 const quoted = 'Barn-kept &amp; stored dry. &lt;script&gt;no code&lt;/script&gt;. '.repeat(3);
 fixture.rpc.mockResolvedValue({data:specs({...entry,text:quoted,extraction_method:'html_parse'}),error:null});
 fixture.single.mockResolvedValue({data:{description:'My notes say A &amp; B.',description_source:'user_input'},error:null});
 await render(false,'#listing-'+sourceId);
 expect(container.textContent).toContain('Barn-kept & stored dry. <script>no code</script>.');
 expect(container.querySelector('script')).toBeNull();
 expect(container.textContent).toContain('My notes say A &amp; B.');
});
describe('existing public profile description card',()=>{
 it('renders full tail and separate summary with exact citation and clock unknowns',async()=>{
  await render();expect(container.textContent).toContain(text);expect(container.textContent).toContain('Manual summary');
  expect(container.querySelector('a[href="https://source.invalid/listing"]')).not.toBeNull();
  expect(container.querySelector(`a[href="/vehicle/${id}/observation/${sourceId}"]`)).not.toBeNull();
  expect(container.textContent).toContain('2020-01-01T00:00:00Z');expect(container.textContent).toContain('2022-01-01T00:00:00Z');
  expect(container.textContent).toContain('Captured: Date unknown');expect(container.textContent).toContain('Original listing event date unknown');
  expect(container.textContent).toContain('Original source completeness unknown');expect(container.textContent).toContain('Model self-score (not corroboration): 0.6');
  expect(container.querySelector('script')).toBeNull();expect(fixture.invoke).not.toHaveBeenCalled();expect(fixture.update).not.toHaveBeenCalled();
  expect(fixture.rpc).toHaveBeenCalledWith('get_vehicle_specs',{p_vehicle_id:id});
 });
 it('shows existing listing prose even when the canonical description is empty',async()=>{
  fixture.single.mockResolvedValue({data:{description:null},error:null});await render();expect(container.textContent).toContain(text);
  expect(container.textContent).not.toContain('No description yet');
 });
 it('shows identical canonical and preserved text once while keeping its source link',async()=>{
  fixture.single.mockResolvedValue({data:{description:text,description_source:'external_import'},error:null});
  await render();
  expect(container.textContent?.split(text)).toHaveLength(2);
  expect(container.querySelector('a[href="https://source.invalid/listing"]')).not.toBeNull();
  const record=Array.from(container.querySelectorAll('details')).find(d=>d.querySelector('summary')?.textContent==='Source record');
  expect(record?.open).toBe(false);
 });
 it('failed/denied optional reader hides source prose and preserves manual text',async()=>{
  fixture.rpc.mockResolvedValue({data:null,error:{message:'denied'}});await render();expect(container.textContent).toContain('Manual summary');
  expect(container.textContent).not.toContain(text);expect(container.querySelector('a')).toBeNull();
 });
 it('editing changes only the manual vehicle summary and preserves source testimony',async()=>{
  await render(true);const edit=Array.from(container.querySelectorAll('button')).find(b=>b.textContent==='Edit')!;
  await act(async()=>edit.click());const textarea=container.querySelector('textarea')!;expect(textarea.value).toBe('Manual summary');
  const save=Array.from(container.querySelectorAll('button')).find(b=>b.textContent==='Save')!;await act(async()=>save.click());
  expect(fixture.update).toHaveBeenCalledWith(expect.objectContaining({description:'Manual summary',description_source:'user_input'}));
  expect(container.textContent).toContain(text);expect(fixture.invoke).not.toHaveBeenCalled();
 });
 it('rejects unsafe links, unknown qualifications and oversized artifacts instead of implying full delivery',()=>{
  for(const changed of [{source_url:'javascript:alert(1)'},{text:'x'.repeat(32001)},{reader_truncated:true},
    {source_event_time_status:'known'},{source_completeness:'complete'},{status:'oversized'},{source_observation_id:'not-a-uuid'}])
   expect(listingDescriptionsFromSpecs(specs({...entry,...changed}))).toEqual([]);
  expect(listingDescriptionsFromSpecs(null)).toEqual([]);
 });
});

it.each([false,true])('renders retained HTML safely and deduplicates a matching raw/plain summary (raw=%s)', async(raw)=>{
 const html='<b>Pickup truck</b><br/><ul><li>Miles: 107,180 on odometer</li><li>VIN: 1GT19LE74NF216181</li></ul><b>Engine</b><ul><li>Displacement: 6.6L</li><li>Gas &amp; oil</li></ul><img src="https://untrusted.invalid/x" onerror="alert(1)"><script>alert(1)</script><em>Texas title</em>';
 const retained={...entry,text:html};
 fixture.rpc.mockResolvedValue({data:specs(retained),error:null});
 fixture.single.mockResolvedValue({data:{description:raw ? html : listingDescriptionText(html),description_source:'external_import'},error:null});
 await render();
 expect(container.textContent).toContain('Engine\nDisplacement: 6.6L');
 expect(container.textContent).toContain('Gas & oil');
 expect(container.textContent).toContain('Texas title');
 expect(container.textContent).not.toContain('<li>');
 expect(container.querySelector('script,img')).toBeNull();
 expect(container.textContent?.split('VIN: 1GT19LE74NF216181')).toHaveLength(2);
 expect(container.querySelector(`a[href="/vehicle/${id}/observation/${sourceId}"]`)).not.toBeNull();
 expect(retained.text).toBe(html);
 expect(fixture.update).not.toHaveBeenCalled();
 expect(listingDescriptionText('Odometer < 5000; literal <script>text</script>.')).toBe('Odometer < 5000; literal <script>text</script>.');
});

const pageStyles = '@font-face { font-family: "Market Sans"; src: url(https://ir.ebaystatic.com/font.woff) } ' +
  '@media print { .gallery { margin: 0 } }\n';
const gallery = 'Visit eBay Store\n\n123456789101112of12\n\nFull size photosVideo\n\nFull size photosVideo\n\n';
const copy = '1970 coupe\n\nA tribute built from a different model.\n\nSeller notes {repaired in 1986}.';

it('opens a listing on the car, with the original layout separately readable and the full edit value intact', async () => {
  const raw = pageStyles + gallery + copy;
  fixture.single.mockResolvedValue({ data: { description: raw, description_source: null }, error: null });
  fixture.rpc.mockResolvedValue({ data: [], error: null });
  await render(true);
  const layout = container.querySelector('details');
  expect(layout?.open).toBe(false);
  expect(layout?.querySelector('textarea')?.value).toBe(pageStyles + gallery);
  expect(layout?.previousSibling?.textContent).toBe(copy);
  const edit = Array.from(container.querySelectorAll('button')).find(b => b.textContent === 'Edit')!;
  await act(async () => edit.click());
  expect(container.querySelector('textarea')?.value).toBe(raw);
  expect(fixture.update).not.toHaveBeenCalled();
});

it.each([
  ['[contact through Nuke][contact through Nuke]\n' + gallery],
  ['[contact through Nuke]\n' + gallery.replace('123456789101112of12', '1234of4')],
  ['(702) 555-0148(702) 555-0148\n' + gallery.replaceAll('photosVideo', 'photos')],
])('hides the eBay store menu with a masked or plain phone line and any photo count (%#)', async menu => {
  fixture.single.mockResolvedValue({ data: { description: pageStyles + menu + copy, description_source: null }, error: null });
  fixture.rpc.mockResolvedValue({ data: [], error: null });
  await render();
  const layout = container.querySelector('details');
  expect(layout?.querySelector('textarea')?.value).toBe(pageStyles + menu);
  expect(layout?.previousSibling?.textContent).toBe(copy);
});

it('keeps the complete description, original observation and literal seller markup for a retained source', async () => {
  const styles = '.ebay-description,.name h1{ font-family:helvetica; font-weight:100 } .name{ margin:0 }\n';
  const prose = copy + ' Literal <script>example</script> and every final word.';
  const raw = styles + prose;
  const retained = { ...entry, text: raw };
  fixture.single.mockResolvedValue({ data: { description: raw, description_source: 'external_import' }, error: null });
  fixture.rpc.mockResolvedValue({ data: specs(retained), error: null });
  await render();
  const layout = container.querySelector('details textarea')!;
  expect((layout as HTMLTextAreaElement).value).toBe(styles);
  expect(layout.closest('details')?.previousSibling?.textContent).toBe(prose);
  expect(container.querySelector('script,style')).toBeNull();
  expect(container.querySelectorAll('textarea')).toHaveLength(1);
  expect(container.querySelector('a[href*="/observation/"]')?.getAttribute('href')).toBe('/vehicle/' + id + '/observation/' + sourceId);
  expect(retained.text).toBe(raw);
  expect(fixture.update).not.toHaveBeenCalled();
});

it.each([
  [pageStyles + copy, 'user_input'],
  [pageStyles, null],
  [pageStyles.replace('https://ir.ebaystatic.com/font.woff', 'https://other.example/ir.ebaystatic.com/font.woff') + copy, null],
  [pageStyles.replace('https://ir.ebaystatic.com/font.woff', 'missing') + copy, null],
  ['@font-face { font-family: an example; }\n' + copy, null],
  ['Seller wrote ' + pageStyles + copy, null],
  [pageStyles.trim() + ' The owner wrote this on the first line.\n' + copy, null],
])('leaves manual or ambiguous text intact (%#)', async (description, source) => {
  fixture.single.mockResolvedValue({ data: { description, description_source: source }, error: null });
  fixture.rpc.mockResolvedValue({ data: [], error: null });
  await render();
  expect(container.querySelector('details')).toBeNull();
  expect(container.textContent).toContain(description);
});

describe('Craigslist text attached to the observed ask', () => {
  const priorId = '00000000-0000-4000-8000-000000000003';
  const url = 'https://www.craigslist.org/view/d/heading/ABcdEf123';
  const offer = { removed: false, url, post: '8123456', checked: '2026-12-23T00:00:00+00:00', reports: [
    { id: sourceId, at: '2026-12-22T08:13:00+00:00', amount: 4000, unitObservation: null },
    { id: priorId, at: '2026-12-12T08:13:00+00:00', amount: 6500, unitObservation: null },
  ] };
  const latest = { ...entry, source_url: url, recorded_observed_at: offer.reports[0].at, extraction_method: 'html_parse',
    source_text_field: 'content_text', text: 'Hardtop $4,000. ' + 'Recent repairs. '.repeat(8) + 'Asking $6,500.' };
  const prior = { ...latest, source_observation_id: priorId, recorded_observed_at: offer.reports[1].at,
    text: 'Older description. '.repeat(10) };
  const field = { ...entry, source_url: url, source_observation_id: '00000000-0000-4000-8000-000000000004',
    extraction_method: 'retained_listing_property_projection_v1' };
  const summary = '$8,500 FIRM';
  const open = () => container.querySelectorAll<HTMLDetailsElement>('.vp-listing-report[open]');
  beforeEach(() => {
    fixture.single.mockResolvedValue({ data: { description: summary, description_source: null }, error: null });
    fixture.rpc.mockResolvedValue({ data: [{ field: 'description', source_descriptions: [field, prior, latest] }], error: null });
  });
  it('leads with the matching report, keeping conflicting words, earlier records and the separate summary', async () => {
    await render(false, '', offer);
    const all = container.querySelectorAll<HTMLDetailsElement>('.vp-listing-report');
    expect(open()).toHaveLength(1);
    expect(open()[0]).toBe(all[0]);
    expect(all[0].id).toBe('listing-' + sourceId);
    expect(all[0].querySelector('summary')?.textContent).toContain('Ask 4,000');
    expect(all[0].querySelector('time')?.dateTime).toBe(offer.reports[0].at);
    expect(all[0].textContent).toContain(latest.text);
    expect(all[0].querySelector('a')?.href).toBe(url);
    expect(all[1].querySelector('summary')?.textContent).toContain('Earlier ad text');
    expect(all[1].textContent).toContain(prior.text);
    expect(all[2].querySelector('summary')?.textContent).toContain('Recorded field');
    expect(all[3].textContent).toContain(summary);
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
    expect(fixture.update).not.toHaveBeenCalled();
  });
  it('uses the unit of the matching text version without changing the quoted words', async () => {
    const [current, previous] = offer.reports;
    await render(false, '', { ...offer, reports: [
      { ...current, unitObservation: '00000000-0000-4000-8000-000000000005' }, previous,
    ] });
    const all = container.querySelectorAll('.vp-listing-report');
    expect(all[0].querySelector('summary')?.textContent).toContain('Ask $4,000');
    expect(all[1].querySelector('summary')?.textContent).toContain('Ask 6,500');
    expect(all[0].textContent).toContain(latest.text);
  });
  it('gives an explicit citation priority over the header price', async () => {
    await render(false, '#listing-' + priorId, offer);
    expect(open()).toHaveLength(1);
    expect(open()[0].id).toBe('listing-' + priorId);
    expect(document.activeElement).toBe(open()[0].querySelector('summary'));
  });
  it('focuses a cited version when the reports load before the ad header', async () => {
    await render(false, '#listing-' + priorId, undefined, true);
    expect(open()).toHaveLength(0);
    await render(false, '#listing-' + priorId, offer);
    expect(open()).toHaveLength(1);
    expect(document.activeElement).toBe(open()[0].querySelector('summary'));
  });
  it('labels the text before removal, leaves a manual description editable and preserves the original link', async () => {
    fixture.single.mockResolvedValue({ data: { description: 'Owner notes', description_source: 'user_input' }, error: null });
    await render(true, '', { ...offer, removed: true });
    expect(open()[0].querySelector('summary')?.textContent).toContain('Ad before removal');
    expect(open()[0].querySelector('a')?.href).toBe(url);
    expect(container.textContent).toContain('Owner notes');
    expect(container.textContent).toContain('Edit');
    expect(container.textContent).not.toContain('Other vehicle description');
  });
  it.each([{ source_url: url + '2' }, { source_observation_id: field.source_observation_id },
    { recorded_observed_at: prior.recorded_observed_at }, { extraction_method: field.extraction_method },
    { source_text_field: 'structured_data.description' }, { reader_truncated: true }])(
    'does not promote a mismatched report %o', async change => {
      fixture.rpc.mockResolvedValue({ data: specs({ ...latest, ...change }), error: null });
      await render(false, '', offer);
      expect(open()).toHaveLength(0);
      expect(container.textContent).not.toContain('Ask 4,000');
      expect(container.textContent).toContain(summary);
    });
  it('waits for the ad header before showing the visitor an unversioned summary', async () => {
    await render(false, '', undefined, true);
    expect(container.textContent).not.toContain(summary);
  });
});
