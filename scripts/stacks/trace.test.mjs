import assert from 'node:assert/strict';
import test from 'node:test';
import { summarize,trace } from './trace.mjs';

const steps=[{grain:'operation',routes:[['parts','workspace'],['vendor']]}];
const group=(subject,state,present,members,extra={})=>({
  step_no:1,subject,present,opposed:[],members,selected:state==='supported',
  verdict:{state,depends_on:['parts','workspace','vendor'],opens_with:[],relies_on:[],...extra},
});
const scope='permitted-source-v1/same-window';
const current={scope,as_of:'2026-03-05T00:00:00Z',records:[]};
test('explains changed support even when the head count did not change',()=>{
  const past=[
    group('A','supported',['vendor'],['q1']),
    group('B','unresolved',['parts'],['q2']),
    group('C','supported',['parts','workspace'],['q3']),
  ];
  const now=[
    group('A','supported',['parts','workspace'],['q4'],{relies_on:['parts','workspace']}),
    group('B','supported',['vendor'],['q2','q5'],{relies_on:['vendor']}),
    group('C','unresolved',['workspace'],['q3'],{opens_with:['parts','vendor']}),
  ];
  const [report]=summarize(steps,now,past);
  assert.equal(report.considered,3);
  assert.equal(report.supported,2);
  assert.deepEqual(report.changes.map(d=>d.change),['revised','opened','closed']);
  assert.deepEqual(report.changes[0].changed.map(x=>[x.key,x.to]),[
    ['parts','supported'],['workspace','supported'],['vendor','unresolved'],
  ]);
  assert.deepEqual(report.effects.find(r=>r.key==='parts'),{key:'parts',opens:['C'],required:['A']});
  assert.equal(report.changes[0].removed,1);
  assert.ok(!JSON.stringify(report).includes('q1'));
});
test('a disputed route, lost visibility and no change have distinct meanings',()=>{
  const same=group('held','supported',['vendor'],['current']);
  const now={...group('A','disputed',['vendor'],['r']),opposed:['vendor']};
  const [report]=summarize(steps,[now,same],[same,group('withdrawn','supported',['vendor'],['past']),
    group('A','supported',['vendor'],['r'])]);
  assert.equal(report.absent,1);
  assert.equal(report.absent_previously_supported,1);
  assert.equal(report.changes.length,1);
  assert.equal(report.changes[0].changed[0].to,'disputed');
  assert.ok(!JSON.stringify(report).includes('withdrawn'));
  assert.ok(!('changes' in summarize(steps,[same])[0]));
});
test('refuses different scopes or time reversal before requesting SQL',async()=>{
  const db={query:()=>assert.fail('should not query')};
  for (const previous of [{...current,scope:'elsewhere'},{...current,as_of:'2026-03-06T00:00:00Z'},
    {...current,as_of:'2026-03-05T05:03:22'}]) {
    await assert.rejects(trace(db,{steps,current,previous}),/scope|snapshot/);
  }
});
test('only normalized evidence and bound expressions reach the same read',async()=>{
  const db={query:async(sql,params)=>{
    assert.match(sql,/public.stack_match_cohorts\(\$1/);
    assert.deepEqual(JSON.parse(params[0]),steps);
    assert.deepEqual(JSON.parse(params[1]),[{id:'r',subjects:{operation:'one'},keys:['parts']}]);
    assert.equal(params[2],null);
    return {rows:[]};
  }};
  const result=await trace(db,{steps,current:{...current,records:[
    {id:'r',subjects:{operation:'one'},keys:['parts'],private_caption:'never forward'},
  ]}});
  assert.equal(result.stages[0].considered,0);
});
test('exposes why a group changed even when both its members and terms are identical',async()=>{
  const g=group('A','unresolved',['parts'],['a','b']);
  const db={query:async()=>({rows:['now','before'].map(period=>({...g,period,selected:true}))})};
  const reading=id=>({id,subjects:{operation:'A'},keys:[]});
  const snapshot=id=>({...current,records:['a','b'].map(k=>({...reading(k),keys:id===k?['parts','parts']:[]}))});
  const {stages:[stage]}=await trace(db,{steps:[{...steps[0],carry:'one_missing'}],
    current:snapshot('a'),previous:snapshot('b')});
  assert.equal(stage.selected,1);
  assert.equal(stage.supported,0);
  assert.equal(stage.changes[0].change,'revised');
  assert.equal(stage.changes[0].witnessesChanged,true);
  assert.deepEqual(stage.changes[0].changed,[]);
  assert.deepEqual(stage.groups[0].evidence[0],{key:'parts',present:['a'],opposed:[]});
});
