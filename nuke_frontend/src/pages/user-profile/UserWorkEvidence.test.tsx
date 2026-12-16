// @vitest-environment jsdom
import React,{ act } from 'react';
import { createRoot,type Root } from 'react-dom/client';
import { QueryClient,QueryClientProvider } from '@tanstack/react-query';
import { afterEach,beforeEach,expect,it,vi } from 'vitest';
import UserWorkEvidence from './UserWorkEvidence';

const reader=vi.hoisted(()=>({readWorkEvidence:vi.fn(),readPictures:vi.fn()}));
vi.mock('../stacks/workEvidenceReader',()=>reader);
vi.mock('../../components/PrefetchLink',()=>({default:()=>null}));
let host:HTMLDivElement,root:Root,client:QueryClient;
const render=async(owner:string,self=true)=>act(async()=>{
  root.render(<QueryClientProvider client={client}><UserWorkEvidence userId={owner} isOwnProfile={self}/></QueryClientProvider>);
});
const click=async(selector:string)=>act(async()=>{
  const button=host.querySelector<HTMLButtonElement>(selector);
  expect(button).toBeTruthy();
  button?.click();
});
beforeEach(()=>{
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  HTMLDialogElement.prototype.showModal=function(){this.open=true;};
  HTMLDialogElement.prototype.close=function(){this.open=false;};
  host=document.createElement('div');document.body.appendChild(host);
  client=new QueryClient();root=createRoot(host);
  reader.readWorkEvidence.mockReset();
  reader.readPictures.mockReset();
  reader.readWorkEvidence.mockImplementation((person,q)=>Promise.resolve({
    ...q,person,method:'work-conditions/1',as_of:'2026-07-12T15:00:00Z',within:[],
    coverage:{subjects:0,supported:0,unresolved:0,photos:0,readings:0,included_photos:0,unlinked:0,labeled_photos:0,endpoint_only:0,review:0,withdrawn:0,last_analysis:null},
    years:[],matches:[],near:[],stages:[],conditions:[],detail:null,
  }));
});
afterEach(()=>{
  act(()=>root.unmount());client.clear();host.remove();vi.unstubAllGlobals();
  Reflect.deleteProperty(HTMLDialogElement.prototype,'showModal');
  Reflect.deleteProperty(HTMLDialogElement.prototype,'close');
});
async function settled(){
  await act(async()=>{ await new Promise(resolve=>setTimeout(resolve,30)); });
}
it('has no entry or query for visitors and reads only on an explicit owner open',async()=>{
  await render('someone',false);
  expect(host.querySelector('button')).toBeNull();
  await render('self');
  expect(reader.readWorkEvidence).not.toHaveBeenCalled();
  await click('.we-trigger');await settled();
  expect(reader.readWorkEvidence).toHaveBeenCalledWith('self',expect.objectContaining({grain:'day'}),undefined,expect.any(AbortSignal));
  expect(host.textContent).toContain('No eligible');
  expect(reader.readPictures).not.toHaveBeenCalled();
});
it('keeps an explicit question inside the profile and drops it on account change',async()=>{
  await render('first');await click('.we-trigger');await settled();
  await click('.we-summary button');
  await click('.we-head button:last-child');
  expect(host.textContent).toContain('Resume work');
  await click('.we-trigger');await settled();
  expect(host.textContent).toContain('0 new');
  await render('second');await settled();
  expect(host.textContent).not.toContain('Resume work');
  expect(host.querySelector('dialog')).toBeNull();
  expect(reader.readWorkEvidence).toHaveBeenCalledTimes(2);
  expect(client.getQueryCache().getAll()).toHaveLength(0);
});
it('never represents an unavailable or oversized read as an empty result',async()=>{
  reader.readWorkEvidence.mockRejectedValueOnce({code:'54000'});
  await render('self');await click('.we-trigger');await settled();
  expect(host.textContent).toContain('Choose a shorter period');
  expect(host.querySelector('.we-numbers')).toBeNull();
  expect(reader.readPictures).not.toHaveBeenCalled();
});
