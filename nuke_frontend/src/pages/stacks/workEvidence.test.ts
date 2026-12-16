import { describe,expect,it } from 'vitest';
import {
  changeQuestion,compareAnswers,compareLabels,compareSources,definition,parseAnswer,photoURL,recordAnswer,reopenStep,selectYear,withinMatches,
  type Question,type WorkAnswer,
} from './workEvidence';

const who='10000000-0000-0000-0000-000000000001';
const image='20000000-0000-0000-0000-000000000001';
const q:Question={zone:'UTC',from:'2022-10-01',to:'2025-03-01',include_endpoints:true,grain:'day',routes:[['photo:any']]};
const stamp='2024-12-19T10:00:00Z';
const match={subject:'2024-12-19',vehicle_id:null,first_at:stamp,last_at:stamp,latest:image,revision:'one',n:1};
const base:WorkAnswer={
  ...q,within:[],method:'work-conditions/1',person:who,as_of:stamp,stages:[],detail:null,
  years:[{year:2024,photos:1,labeled:1,matched:1,sessions:0}],
  coverage:{subjects:1,supported:1,unresolved:0,photos:1,labeled_photos:1,endpoint_only:0,
    readings:1,included_photos:1,unlinked:1,review:0,withdrawn:0,last_analysis:stamp},
  conditions:[{k:'photo:any',subjects:1,among_matches:1,opens:0,relies_on:1}],near:[],matches:[match],
};
describe('composing work evidence',()=>{
  it('can require keys together, add an alternative and remove the last condition',()=>{
    const a=changeQuestion(q,0,'skill:a');
    const b=changeQuestion(a,0,'activity:b');
    const c=changeQuestion(b,1,'session:end');
    expect(c.routes).toEqual([['skill:a','activity:b'],['session:end']]);
    expect(q.routes).toEqual([['photo:any']]);
    expect(changeQuestion(a,0,'skill:a')).toEqual(q);
    expect(changeQuestion(c,1,'session:end')).toEqual(b);
    expect(changeQuestion(q,2,'x')).toBe(q);
  });
  it('carries forward an expression and explicitly reopens a prior grain',()=>{
    const first=changeQuestion(q,0,'activity:a');
    const second=changeQuestion(withinMatches(first,'image'),0,'session:start');
    const last=withinMatches(second,'vehicle');
    expect(last.within).toEqual([{grain:'day',routes:[['activity:a']]},{grain:'image',routes:[['session:start']]}]);
    expect(definition(reopenStep(last,0))).toEqual(definition(first));
    expect(definition(reopenStep(last,1))).toEqual(definition(second));
    expect(definition(last)).not.toEqual(definition({...last,within:[]}));
    const full=withinMatches(withinMatches(last,'day'),'day');
    expect(withinMatches(full,'image')).toBe(full);
  });
  it('treats a gap as a separate population and retains its exact question on return',()=>{
    const first=changeQuestion(q,0,'photo:work');
    const missing=withinMatches(first,'day',true);
    const matching=withinMatches(first,'day');
    expect(missing.within?.[0].carry).toBe('one_missing');
    expect(definition(missing)).not.toEqual(definition(matching));
    expect(definition(reopenStep(missing,0))).toEqual(definition(first));
    const response={...base,...missing,stages:[{n:1,subjects:1,supported:0,selected:1,included:1,retained:1}]};
    expect(parseAnswer(response,base.person,missing)).toBe(response);
    expect(()=>parseAnswer(response,base.person,matching)).toThrow();
    expect(()=>parseAnswer({...response,stages:[{...response.stages[0],supported:1}]},base.person,missing)).toThrow();
  });
  it('narrows calendar years without extending a partial year',()=>{
    expect(selectYear(q,2022)).toMatchObject({from:q.from,to:'2022-12-31'});
    expect(selectYear(q,2025)).toMatchObject({from:'2025-01-01',to:q.to});
    expect(selectYear(q,2021)).toBe(q);
  });
  it('only treats new membership in the identical question as an evidence change',()=>{
    const now={...base,matches:[{...match,revision:'changed'},{...match,subject:'new'}]};
    const reference=recordAnswer({...base,matches:[match,{...match,subject:'withdrawn'}]});
    expect(reference.matches[0]).toEqual({subject:match.subject,revision:match.revision});
    expect(compareAnswers(reference,now)).toEqual({entered:['new'],revised:[match.subject],left:1});
    for(const different of [{person:'other'},{as_of:'2024-12-18T10:00:00Z'},{include_endpoints:false},
      {grain:'vehicle' as const},{to:'2025-04-04'},{zone:'America/Los_Angeles'},{vehicle_id:'other'},
      {routes:[['skill:x']]},{within:[{grain:q.grain,routes:q.routes}]}]){
      expect(compareAnswers(reference,{...now,...different})).toBeNull();
    }
  });
  it('compares matches with the complement and keeps both denominators',()=>{
    const rows=compareLabels({...base,routes:[['skill:a']],coverage:{...base.coverage,supported:3,subjects:13},
      conditions:[{k:'skill:a',subjects:3,among_matches:3,opens:10,relies_on:3},
        {k:'activity:b',subjects:4,among_matches:2,opens:0,relies_on:0}]});
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({key:'activity:b',inside:2,total:3,rest:2,other:10});
    expect(compareLabels(base)).toEqual([]);
  });
  it('distinguishes changing one evidence source from changing the calendar or a new arrival',()=>{
    const ref=recordAnswer(base);
    const other={...base,include_endpoints:false,matches:[{...match,revision:'different'}]};
    expect(compareAnswers(ref,other)).toBeNull();
    expect(compareSources(ref,other)).toMatchObject({from_count:1,from_photos:1,entered:[],revised:[match.subject]});
    expect(compareSources(ref,{...other,zone:'America/Los_Angeles'})).toBeNull();
  });
  it('rejects a different person, grain, hidden scope, broken totals and unexpected detail',()=>{
    expect(parseAnswer(base,who,q)).toBe(base);
    for(const wrong of [{person:'wrong'},{grain:'image'},{matches:[]},{within:[{grain:'day',routes:[['photo:any']]}]},
      {years:[]},{stages:[{n:1}]},{coverage:{...base.coverage,endpoint_only:1}},{detail:{subject:'2024-03-12'}}]){
      expect(()=>parseAnswer({...base,...wrong},who,q)).toThrow();
    }
  });
  it('accepts a pointer without a reading only when it links to the same photo and no skill is invented',()=>{
    const car='30000000-0000-0000-0000-000000000001';
    const focus={subject:match.subject,offset:0};
    const source={image_id:image,witness_id:'link:'+image,reading_id:null,ordinal:0,taken_at:stamp,vehicle_id:car,
      dimensions:{day:match.subject,image,vehicle:car,vehicle_day:match.subject+'@'+car},keys:['photo:any','session:start'],
      sessions:[{id:'40000000-0000-0000-0000-000000000001',kind:'session:start',date:'2024-12-18'}]};
    const answer={...base,coverage:{...base.coverage,endpoint_only:1,labeled_photos:0,unlinked:0},
      years:[{year:2024,labeled:0,photos:1,matched:1,sessions:1}],matches:[{...match,vehicle_id:car}],
      detail:{...focus,readings:1,sources:[source],proof:[{k:'photo:any',photos:1,position:0,witness_id:source.witness_id}],
        verdict:{state:'supported',routes:[{n:1,met:['photo:any'],missing:[]}]}}};
    expect(parseAnswer(answer,who,q,focus)).toBe(answer);
    for(const wrong of [{keys:[...source.keys,'skill:a']},{sessions:[]},{witness_id:'another'},
      {dimensions:{...source.dimensions,day:'other'}}]){
      expect(()=>parseAnswer({...answer,detail:{...answer.detail,sources:[{...source,...wrong}]}},who,q,focus)).toThrow();
    }
  });
  it('keeps links to https originals only',()=>{
    expect(photoURL('https://example.test/one.jpeg')).toEqual('https://example.test/one.jpeg');
    for (const x of ['http://example.test','data:,test','file://path','not an image',null])expect(photoURL(x)).toBeUndefined();
  });
});
