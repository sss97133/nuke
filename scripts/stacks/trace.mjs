#!/usr/bin/env node
// Compare an authored question on two permitted evidence snapshots. SQL evaluates
// both using the same definitions. No migration, refresh, model or write here.
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';
import pg from 'pg';

function checkSnapshot(s) {
  if (!s || typeof s.scope !== 'string' || !s.scope.trim() || typeof s.as_of !== 'string'
      || !/(Z|[+-]\d{2}:\d{2})$/.test(s.as_of) || !Number.isFinite(Date.parse(s.as_of))
      || !Array.isArray(s.records) || s.records.length > 8192) {
    throw Error('A snapshot requires its access and method scope, an as_of with zone and up to 8192 permitted records');
  }
  // Accept just the projection. Never send surrounding source contents to PostgreSQL.
  return s.records.map(({id, subjects, keys, opposed})=>({id, subjects, keys, opposed}));
}
const difference = (a,b) => {
  const already = new Set(b);
  return a.filter(k=>!already.has(k));
};
const supported = g => g?.verdict.state==='supported';
// The evaluator decides group membership. Retain the source of each requested
// key independently, so a change of witnesses survives unchanged totals.
function withEvidence(group, records) {
  const byKey = new Map(group.verdict.depends_on.map(key=>[key,{key,present:[],opposed:[]}]));
  for (const id of group.members) {
    const record = records.get(id);
    if (!record) throw Error('A returned witness is outside the supplied period');
    for (const key of new Set(record.keys)) byKey.get(key)?.present.push(id);
    for (const key of new Set(record.opposed)) byKey.get(key)?.opposed.push(id);
  }
  return {...group,evidence:[...byKey.values()]};
}
function classify(g) {
  const keys = g.verdict.depends_on;
  const yes = new Set(g.present);
  const no = new Set(g.opposed);
  return new Map(keys.map(k => [k, yes.has(k) ? (no.has(k) ? 'disputed' : 'supported') : no.has(k) ? 'opposed' : 'unresolved']));
}
const bySubject = rows=>new Map(rows.map(r=>[r.subject,r]));
function changes(before,current) {
  const prior=bySubject(before);
  const delta=[];
  for (const g of current) {
    const old=prior.get(g.subject);
    if (!old) {
      delta.push({subject:g.subject,change:'appeared',state:g.verdict.state});
      continue;
    }
    prior.delete(g.subject);
    const prev=classify(old);
    const changed=[...classify(g)].filter(([k,v])=>prev.get(k)!==v)
      .map(([key,to])=>({key,from:prev.get(key),to}));
    const added=difference(g.members,old.members);
    const removed=difference(old.members,g.members).length;
    const witnessesChanged=JSON.stringify(old.evidence)!==JSON.stringify(g.evidence);
    if (!changed.length && !added.length && !removed && !witnessesChanged) continue;
    const change=!supported(old) && supported(g) ? 'opened' :
      supported(old) && !supported(g) ? 'closed' : 'revised';
    delta.push({subject:g.subject,change,from:old.verdict.state,to:g.verdict.state,changed,added,removed,witnessesChanged});
  }
  // Lost visibility, a prior filter or a withdrawal can remove a group.
  // Never republish an absent subject or claim the requirement was disproved.
  return {changes:delta,absent:prior.size,absent_previously_supported:[...prior.values()].filter(supported).length};
}

export function summarize(steps,current,before) {
  return steps.map((step,i)=>{
    const groups=current.filter(g=>g.step_no===i+1);
    const keys=[...new Set(step.routes.flat())].sort();
    const effects=keys.map(key=>({
      key,
      opens:groups.filter(g=>g.verdict.opens_with.includes(key)).map(g=>g.subject),
      required:groups.filter(g=>g.verdict.relies_on.includes(key)).map(g=>g.subject),
    }));
    return {step:i+1, grain:step.grain, routes:step.routes, carry:step.carry??'supported',
      considered:groups.length, selected:groups.filter(g=>g.selected).length,
      supported:groups.filter(supported).length, effects, groups,
      ...(before ? changes(before.filter(g=>g.step_no===i+1),groups) : {})};
  });
}

export async function trace(db, {steps, current, previous}) {
  const now=checkSnapshot(current);
  const old=previous===undefined ? undefined : checkSnapshot(previous);
  if (old && (current.scope!==previous.scope || Date.parse(previous.as_of)>Date.parse(current.as_of))) {
    throw Error('Compare only chronological snapshots with the same scope and method');
  }
  const query=`SELECT s.period,t.* FROM (VALUES ('now',$2::jsonb),('before',$3::jsonb)) s(period,items)
    CROSS JOIN LATERAL public.stack_match_cohorts($1::jsonb,coalesce(s.items,'[]'::jsonb)) t
    WHERE s.items IS NOT NULL ORDER BY s.period,t.step_no,t.subject`;
  const {rows}=await db.query(query,[JSON.stringify(steps),JSON.stringify(now),old ? JSON.stringify(old) : null]);
  const pick=(period,records)=>{
    const index=new Map(records.map(r=>[r.id,r]));
    return rows.filter(r=>r.period===period).map(({period:_, ...g})=>withEvidence(g,index));
  };
  return {scope:current.scope,as_of:current.as_of,previous_as_of:previous?.as_of,
    records:now.length,stages:summarize(steps,pick('now',now),old ? pick('before',old) : undefined)};
}

async function main(){
  const {values}=parseArgs({options:{input:{type:'string'},socket:{type:'string'},database:{type:'string'}}});
  if (!values.socket?.startsWith('/') || !/^dm_[A-Za-z0-9_]+$/.test(values.database??'') || !values.input) {
    throw Error('Use --input <json file> --socket <local Unix socket folder> --database dm_<local database>');
  }
  const input=JSON.parse(await readFile(values.input,'utf8'));
  const client=new pg.Client({host:values.socket,database:values.database,ssl:false,
    options:'-c default_transaction_read_only=on -c statement_timeout=12s',connectionTimeoutMillis:5000});
  await client.connect();
  try { process.stdout.write(JSON.stringify(await trace(client,input))+'\n'); }
  finally {await client.end();}
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  main().catch(err=>{console.error(err.message);process.exitCode=1;});
}
