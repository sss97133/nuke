#!/usr/bin/env python3
"""Build a private, queryable book from one PG catalog reading. No service starts.

Run from the checkout with --out ~/nuke-logs/pg-purpose/<run> --refresh, or omit
--refresh to rebuild offline. Pass --lookup public.vehicles for one agent packet.
Optional *-trace.json arrays are sourced annotations under review. decisions.tsv
holds proposed roles/tests keyed by stack ID, version and exact question. Neither
input grants permissions, supplies observations, or establishes a passed test.
"""
import argparse
import collections
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
TABLES = {'r','p'}
BACKUP = re.compile(r'(^|_)(bak|backup)(_|$)')
AUDIT_FIELDS = {'backed_up_at','backup_at','backup_reason','run_id','backup_run_id'}
KIND = dict(r='table', p='partitioned table', v='view', m='materialized view',
            f='foreign table', S='sequence')
TRACE = ('purpose','writer','reader','decision','limits','negative_case')
JSON = dict(ensure_ascii=False, separators=(',',':'), allow_nan=False)


def save(path, text):
    with tempfile.NamedTemporaryFile(mode='w', encoding='utf8', dir=path.parent, delete=False) as out:
        out.write(text)
    os.replace(out.name, path)


def query(name='purpose-atlas.sql'):
    # Keep production's caller timeout. q.sh can return an HTTP error object at exit 0.
    sql = (HERE/name).read_text()
    raw = subprocess.run([str(Path.home()/'nuke/scripts/data/q.sh'),
                          'BEGIN READ ONLY; '+sql+'\nCOMMIT;'], capture_output=True, timeout=70, check=True)
    return json.loads(raw.stdout)


def read_snapshot(rows):
    if not isinstance(rows,list) or len(rows)!=1 or not isinstance(rows[0],dict):
        raise ValueError('Expected one complete private catalog, refusing to publish a partial read')
    d=rows[0]
    for key in ('relations','fields'):
        if not d[key] or len(d[key])!=d['expected_'+key]:
            raise ValueError('Incomplete '+key)
    return d


def scan(repo, names):
    # Discovery pointers only. Never copy function bodies, lines or customer values into the book.
    patterns = {
        'declaration': re.compile(r'\bCREATE\s+(?:(?:UNLOGGED|TEMPORARY)\s+)?TABLE\s+(?:IF NOT EXISTS\s+)?(?:"?(\w+)"?\.)?"?(\w+)"?',re.I),
        'write': re.compile(r'\b(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+(?:"?(\w+)"?\.)?"?(\w+)"?',re.I),
        'read': re.compile(r'\b(?:FROM|JOIN)\s+(?:"?(\w+)"?\.)?"?(\w+)"?',re.I),
        'client': re.compile(r'''\.from\(\s*["'](?:(\w+)\.)?(\w+)["']\s*\)''')
    }
    output=collections.defaultdict(lambda: collections.defaultdict(list))
    paths=subprocess.check_output(['git','ls-files','-z','supabase/migrations/*.sql',
        'nuke_frontend/src/**/*.ts','nuke_frontend/src/**/*.tsx','apps/nuke-capture-ios/Sources/**/*.swift',
        'supabase/functions/**/*.ts'],cwd=repo).decode().split('\0')
    for path in sorted(filter(None,paths),reverse=True):
        if re.search(r'(/(__tests__|fixtures|Debug)/|\.(test|spec)\.)',path,re.I):
            continue
        file=repo/path
        if not file.is_file() or file.is_symlink(): continue
        text=file.read_text(errors='replace')
        for role,pattern in patterns.items():
            if (role=='client')==path.endswith('.sql'): continue
            offset,line=0,1
            for m in pattern.finditer(text):
                k=(m[1] or 'public').lower()+'.'+m[2].lower()
                if k not in names: continue
                tag=role if role!='client' else ('ios' if path.endswith('.swift') else 'web' if path.startswith('nuke_frontend/') else 'edge')
                found=output[k][tag]
                if len(found)>=3 or (found and found[-1].startswith(path+':')): continue
                line+=text.count('\n',offset,m.start())
                offset=m.start()
                found.append(path+':'+str(line))
    return output


def reference_versions(traces,repo):
    # A citation can keep its line number after the meaning of the source changes.
    # Require explicit re-review before accepting new file contents.
    versions={}
    for x in traces:
        for ref in x['sources']:
            path=ref.rsplit(':',1)[0]
            if path in versions: continue
            file=(repo/path).resolve()
            if repo not in file.parents or not file.is_file(): raise ValueError('Missing source '+ref)
            versions[path]=hashlib.sha256(file.read_bytes()).hexdigest()
    return versions


def compare_versions(expected,actual):
    changed=[k for k in expected if expected[k]!=actual.get(k)]
    if changed: raise ValueError('Recheck changed evidence before rebuilding '+', '.join(changed[:3]))


def attach_traces(objects, traces, repo):
    seen={}
    for x in traces:
        key=x['schema']+'.'+x['table']
        if key not in objects or 'trace' in objects[key]:
            raise ValueError('Missing or duplicate table '+key)
        if not x['sources'] or any(not isinstance(x[k],str) or not x[k].strip() for k in TRACE):
            raise ValueError('Incomplete annotation '+key)
        for ref in x['sources']:
            path,line=ref.rsplit(':',1)
            file=(repo/path).resolve()
            if repo not in file.parents or not file.is_file(): raise ValueError('Missing source '+ref)
            if path not in seen: seen[path]=len(file.read_bytes().splitlines())
            if not 0<int(line)<=seen[path]: raise ValueError('Invalid source line '+ref)
        missing=set(x['columns'])-{f['name'] for f in objects[key]['fields']}
        if missing: raise ValueError('Column drift '+key+' '+str(missing))
        objects[key]['trace']=x


def align(objects):
    # Diagnostic only. A matching shape cannot identify an archive's origin.
    index=collections.defaultdict(set)
    for k,t in objects.items():
        if t['ns']=='public' and t['base'] and not t['backup']:
            for f in t['fields']: index[f['name'],f['type']].add(k)
    for k,t in objects.items():
        if not t['backup'] or t['ns']!='public' or not t['base']: continue
        cols=[index[f['name'],f['type']] for f in t['fields'] if f['name'] not in AUDIT_FIELDS]
        if len(cols)>=5:
            hit=set.intersection(*cols)
            if len(hit)==1: t['analogue']=hit.pop()


def link_paths(paths, objects, proposals):
    result={}
    for p in paths:
        key=p['stack_id']
        path=result.setdefault(key,{**{k:p[k] for k in ['version','name','status','question','who_cares',
                 'source','vein_id','vein_version','pass_rule']},'needs':[]})
        if path['version']!=p['version'] or path['question']!=p['question']:
            raise ValueError('Conflicting question versions '+key)
        rel='public.'+p['relation'] if p['relation'] else None
        ok=rel in objects
        if ok and p['kind'] in ('intake','column'):
            ok=p['object'].partition('.')[2] in {f['name'] for f in objects[rel]['fields']}
        if ok and key not in objects[rel]['questions']: objects[rel]['questions'].append(key)
        path['needs'].append(dict(layer=p['layer'],kind=p['kind'],name=p['object'],
                                  relation=rel,present=ok if rel else None))
    # A trace can help answer a question without becoming a declared need.
    # Hide the link in both directions until a changed question is reviewed.
    for relation, obj in objects.items():
        ref=obj.get('trace',{}).get('related_to')
        if not ref: continue
        key=ref['stack_id']
        path=result.get(key)
        if path and (path['version'],path['question'])==(ref['version'],ref['question']):
            path.setdefault('related_evidence',[]).append(relation)
            obj['related_question']=key
    for row in proposals:
        key,version,question,role,decision,negative=row
        if key not in result or (str(result[key]['version']),result[key]['question'])!=(version,question):
            raise ValueError('Recheck proposed test against current registry '+key)
        if 'proposal' in result[key] or not all((role,decision,negative)): raise ValueError('Invalid proposal '+key)
        result[key]['proposal']=dict(role=role,decision=decision,negative_case=negative)
    return result


def summarize(objects, questions):
    base=[o for o in objects.values() if o['base']]
    public=[o for o in base if o['ns']=='public']
    def tally(rows):
        cols=[c for r in rows for c in r['fields']]
        return dict(tables=len(rows),columns=len(cols),native_tables=sum(bool(r['doc']) for r in rows),
                    native_columns=sum(bool(f['doc']) for f in cols),traces=sum('trace' in r for r in rows),
                    linked=sum(bool(r['questions']) for r in rows),
                    source_pointers=sum(bool(r.get('pointers')) for r in rows),
                    notes=sum(len(r.get('trace',{}).get('columns',{})) for r in rows))
    return dict(all=tally(base),public=tally(public),backup_names=tally([t for t in public if t['backup']]),
                shape_only=tally([t for t in public if t.get('analogue')]),
                by_schema={ns:tally([r for r in base if r['ns']==ns]) for ns in sorted({o['ns'] for o in base})},
                questions=len(questions),beneficiaries=sum(bool(x['who_cares']) for x in questions.values()),
                tests=sum(bool(x['pass_rule']) for x in questions.values()),
                proposed=sum('proposal' in x for x in questions.values()))


def build(d, traces, proposals, repo, pointers=True):
    ids={r['oid']:r['ns']+'.'+r['name'] for r in d['relations']}
    objects={ids[x['oid']]:dict(**x,label=KIND[x['kind']],base=x['kind'] in TABLES and not x['child'],
        backup=bool(BACKUP.search(x['name'])),fields=[],constraints=[],incoming=[],views=[],uses=[],
        policies=[],indexes=[],triggers=[],owners=[],questions=[]) for x in d['relations']}
    if len(objects)!=len(d['relations']): raise ValueError('Ambiguous relation keys')
    functions={fn['oid']:fn for fn in d['routines']}
    for group in ('fields','constraints','policies','indexes','triggers'):
        for src in d[group] or []:
            x=src.copy()
            key=ids[x.pop('oid')]
            if group=='constraints' and x['kind']=='f':
                x['target']=ids[x['target']]
                objects[x['target']]['incoming'].append(dict(x,source=key))
            if group=='triggers' and x['fn'] in functions:
                fn=functions[x['fn']]
                x['routine']=fn['ns']+'.'+fn['name']
            objects[key][group].append(x)
    for dep in d['dependencies'] or []:
        source,reader=ids[dep['source']],ids[dep['reader']]
        objects[source]['views'].append(dict(key=reader,cols=dep['cols'] or []))
        objects[reader]['uses'].append(dict(key=source,cols=dep['cols'] or []))
    unmatched=[]
    for owner in d['owners'] or []:
        obj=objects.get('public.'+owner['table_name'])
        if obj and (not owner['column_name'] or any(f['name']==owner['column_name'] for f in obj['fields'])):
            obj['owners'].append(owner)
        else: unmatched.append(owner)
    for a in d['atlas'] or []:
        k='public.'+a['table_name']
        if k not in objects: continue
        t=objects[k]
        t['atlas']=a
        if a['n_cols']!=len(t['fields']) or a['n_cols_described']!=sum(bool(f['doc']) for f in t['fields']):
            raise ValueError('Atlas and catalog disagree on '+k)
    attach_traces(objects,traces,repo)
    questions=link_paths(d['paths'],objects,proposals)
    align(objects)
    if pointers:
        for key,refs in scan(repo,set(objects)).items(): objects[key]['pointers']=refs
    summary=summarize(objects,questions)
    return dict(at=d['captured_at'],postgres=d['version'],objects=objects,routines=d['routines'],
                types=d['types'],questions=questions,coverage=summary,unmatched_owners=unmatched)


def packet(book,key):
    if key in book['questions']:
        return dict(at=book['at'],question=book['questions'][key],proof='No runtime evidence collected by this query')
    parts=key.split('.')
    if len(parts)==3:
        key,column='.'.join(parts[:2]),parts[2]
        obj=book['objects'][key]
        field=next((x for x in obj['fields'] if x['name']==column),None)
        if field is None: raise KeyError(column)
        trace=obj.get('trace',{})
        return dict(at=book['at'],object=key,field=field,meaning_under_review=trace.get('columns',{}).get(column),
                    decision=trace.get('decision'),counterexample=trace.get('negative_case'),
                    constraints=[c for c in obj['constraints'] if column in c['cols']],
                    view_readers=[v['key'] for v in obj['views'] if column in v['cols']],
                    registered_writers=[w for w in obj['owners'] if w['column_name'] in (None,column)],
                    sources=trace.get('sources',[]),boundary='Verify the actual reader before changing this field.')
    obj=book['objects'][key]
    trace=obj.get('trace')
    return dict(at=book['at'],object=key,kind=obj['label'],native=obj['doc'],
        proposed_trace=trace,related_question=obj.get('related_question'),
        questions={k:book['questions'][k]['question'] for k in obj['questions']},
        keys=[x for x in obj['constraints'] if x['kind'] in ('p','f')],owners=obj['owners'],
        candidate_sources=obj.get('pointers'),observed_activity=obj.get('atlas'),
        next_check=trace['negative_case'] if trace else 'Verify a concrete reader and counterexample before assigning business purpose.',
        boundary='Metadata only. No user outcome, authorization or task completion follows from this packet.')


def need_key(n):
    return n['layer'], n['kind'], n['object']


def clock_issue(writers):
    if not writers: return 'No recognized nightly coverage writer.'
    if len(writers)!=1: return 'Multiple jobs still call the coverage writer.'
    job=writers[0]
    if job.get('active') is not True: return 'The nightly coverage writer is paused or inactive.'
    if job.get('last_run_at') is None and job.get('last_status') is None:
        return 'The nightly coverage writer is active with no visible run.'
    if job.get('last_status')!='succeeded' or job.get('within_day') is not True:
        return 'No successful latest nightly run within the past day.'
    # Unchecked means the run succeeded without a fresh independent assay.
    # We still compare its actual output against the whole current registry.
    if job.get('health_status') not in ('passed','unchecked'):
        return 'Inspect the coverage writer health check.'
    return None


def source_leads(needs, traces, repo=REPO):
    """Current checkout guidance, kept separate from PG readings and private proposals."""
    names=set()
    for n in needs:
        if n['kind']=='abstract':
            name=n.get('declared_table')
        elif n['kind'] in ('table','column','intake'):
            name=n['object'].partition('.')[0]
        else:
            continue
        if name: names.add(name)
    found={}
    for t in traces:
        name=t['table']
        if t['schema']!='public' or name not in names: continue
        if name in found: raise ValueError('Ambiguous shared trace '+name)
        refs=t['sources'][:2]
        if not refs: raise ValueError('Unsourced reader '+name)
        for ref in refs:
            path,line=ref.rsplit(':',1)
            file=(repo/path).resolve()
            if repo not in file.parents or not file.is_file() or not 0<int(line)<=len(file.read_bytes().splitlines()):
                raise ValueError('Invalid source '+ref)
        found[name]=dict(reader=t['reader'],counterexample=t['negative_case'],start_here=refs)
    return dict(by_table=found,without_trace=sorted(names-found.keys()),
                boundary='Repository leads for direct public tables. Check live permissions and the counterexample before relying on a result.')


def documentation_work(data, building, questions, traces=None):
    """Live catalog of a bounded path. A role is distinct from a worker receipt."""
    # The book hides links to an unreviewed revision. Tell the next worker why
    # the path disappeared, even if the versioned SQL returned no gaps row.
    if len(building)==1 and traces is not None:
        key=building[0]
        q=questions[key]
        links=[t['related_to'] for t in traces if t.get('related_to',{}).get('stack_id')==key]
        if any((ref['version'],ref['question'])!=(q['version'],q['question']) for ref in links):
            return dict(stack_id=key,version=q['version'],state='review_question',next_tables=[],
                        boundary='Recheck the evidence links and the review query against the current question and its needs before resuming.')
    if not data or building!=[data['stack_id']] or questions[building[0]]['version']!=data['version']:
        return None
    work=dict(stack_id=building[0],version=data['version'],role='scribe',next_tables=[],
              boundary='Only for an assigned documentation run. A role and gaps establish no worker claim or permission. '
                       'Verify the writer, viewer, source and counterexample. Reread the catalog after deployment.')
    gaps=data['gaps']
    if data['role_active'] is not True:
        work['state']='role_unavailable'
    elif data['tracked'] is not True:
        work['state']='tracking_unavailable'
    elif any(g['missing_relation'] for g in gaps):
        work['state']='review_schema'
        work['missing_tables']=[g['relation'] for g in gaps if g['missing_relation']]
    elif not gaps:
        work['state']='descriptions_present'
    else:
        step=min(g['step'] for g in gaps)
        work.update(state='open',step=step,
                    next_tables=[dict(table='public.'+g['relation'],table_description_needed=g['missing_description'],
                                      fields=g['missing_fields']) for g in gaps if g['step']==step])
    return work


def review(rows, focus=None, book=None, traces=None):
    """Compare one complete nightly cohort to the questions in force now."""
    if not isinstance(rows,list) or len(rows)!=1 or not isinstance(rows[0],dict):
        raise ValueError('Expected one registry and reading')
    d=rows[0]
    if not all(isinstance(d.get(k),list) for k in ('questions','reading','changes','ranked')) or not d['questions']:
        raise ValueError('Incomplete registry response')
    questions={q['stack_id']:q for q in d['questions']}
    if len(questions)!=len(d['questions']) or (focus and focus not in questions):
        raise ValueError('Ambiguous registry or unknown current question')
    readings=collections.defaultdict(list)
    for r in d['reading']: readings[r['stack_id']].append(r)
    issues={}
    for key in sorted(questions.keys() | readings.keys()):
        q=questions.get(key)
        if not q: issues[key]='absent from current registry'
        elif len(readings[key])!=1: issues[key]='ambiguous or missing reading'
        else:
            r=readings[key][0]
            if q['version']!=r['version']:
                issues[key]=f"measured v{r['version']}, current v{q['version']}"
            elif r['n_needs']!=len(r['needs']) or not q['needs'] or (
                    sorted(map(need_key,q['needs']))!=sorted(map(need_key,r['needs']))):
                issues[key]='need list differs or is empty'
            elif {need_key(n):n['declared_table'] for n in q['needs'] if n['kind']=='abstract'}!={
                    need_key(n):n['declared_table'] for n in r['needs'] if n['kind']=='abstract'}:
                issues[key]='implementing table changed'
            elif any(n['verdict'] not in ('present','partial','missing') for n in r['needs']):
                issues[key]='unknown verdict'
    # Rank and indirect waits use the whole latest cohort. A partial batch can
    # reorder even a question whose own row was measured at the right version.
    ranks=d['ranked']
    writers=d.get('writers') or []
    clock=clock_issue(writers)
    aligned=not clock and not issues and bool(d['measured_at']) and d['within_day'] is True
    if aligned:
        for i,row in enumerate(ranks,1):
            # The API serializes a timestamp differently inside a JSON array.
            if (row['rank']!=i or datetime.fromisoformat(row['measured_at'])!=datetime.fromisoformat(d['measured_at'])
                    or not row['waiting']
                    or not set(row['completes'])<=set(row['waiting'])<=questions.keys()):
                raise ValueError('Rank does not match the reading')
    building=[k for k,q in questions.items() if q['status']=='building']
    result=dict(building=building,checked_at=d['checked_at'],measured_at=d['measured_at'],within_day=d['within_day'],
                coverage_writers=writers,clock_issue=clock,
                registered=len(questions),measured=len(d['reading']),mismatches=issues,
                ranking='comparable' if aligned else 'withheld',
                open_needs=ranks if aligned else [],
                boundary='A rank describes dependencies at measurement time. It grants no permissions and proves no user outcome.')
    result['documentation_work']=documentation_work(d.get('history_work'),building,questions,traces)
    # These are observed obligations, never substitutes for the owner's
    # current question. Do not copy the query text, errors or private notes.
    if 'follow_up' in d:
        keys=('key','state','source_pr','latest_failed','counted_at','left_n','of_n')
        result['completion_checks']=dict(monitored=d['monitored'],unfinished=d['unfinished'],
            first=[{k:row[k] for k in keys} for row in d['follow_up']],
            source='v_done_checks',boundary='Investigate the originating work. A check grants no authority to act.')
    if not focus and len(building)==1:
        focus=building[0]
    if not focus and aligned and ranks:
        top=ranks[0]
        # An indirect waiter may have no observation of this object. Show
        # a direct witness and its own reason, never another stack's reason.
        focus=next((k for k in top['completes']+top['waiting']
                    if any((n['kind'],n['object'])==(top['kind'],top['object']) and n['verdict']!='present'
                           for n in readings[k][0]['needs'])),None)
        if not focus: raise ValueError('No direct witness for the ranked object')
    if not focus and issues:
        focus=next((k for k in issues if k in questions),None)
    if focus:
        q=questions[focus]
        need_rows=[]
        if aligned:
            observed={need_key(n):n for n in readings[focus][0]['needs']}
            changes={need_key(c):c for c in d['changes'] if (c['stack_id'],c['version'])==(focus,q['version'])}
            for n in q['needs']:
                item=observed[need_key(n)]
                change=changes.get(need_key(n))
                need_rows.append(dict(**n,verdict=item['verdict'],reason=item['reason'],
                                     change=change['change'] if change else None,
                                     prior_measured_at=change['prior_measured_at'] if change else None))
        detail=dict(q,needs=need_rows or q['needs'])
        detail['missing_definition']=[k for k in ('who_cares','pass_rule') if not q[k]]
        if book:
            old=book['questions'].get(focus)
            match=old and all(old[k]==q[k] for k in ('question','version','status','who_cares','pass_rule','vein_id','vein_version'))
            if match:
                match=sorted((n['layer'],n['kind'],n['name']) for n in old['needs'])==sorted(map(need_key,q['needs']))
            if match:
                tables={n['name']:n['relation'] for n in old['needs'] if n['kind']=='abstract'}
                match=all(tables[n['object']]==('public.'+n['declared_table'] if n['declared_table'] else None)
                          for n in q['needs'] if n['kind']=='abstract')
            detail['book_at']=book['at']
            detail['book_matches']=bool(match)
            if match and old.get('proposal'): detail['proposal_under_review']=old['proposal']
        if traces is not None:
            detail['source_leads']=source_leads(q['needs'],traces)
        result['focus']=detail
    if clock:
        # Keep operational evidence separate from the product's dependencies.
        if traces is not None:
            tables=['job_registry']
            if any(w.get('governor_action') or w.get('active') is False for w in writers):
                tables.append('job_governor_ledger')
            result['clock_sources']=source_leads([dict(kind='table',object=t) for t in tables],traces)
        result['next_check']=(clock+' Inspect v_job_health and the latest governor decision before changing any schedule. '
                              'Recheck the next successful snapshot against current questions. Use the current needs for investigation only.')
    elif not aligned:
        result['next_check']='Reconcile the dated reading with the current registry before choosing a repair. An empty list here is not evidence of completion.'
    elif not focus:
        result['next_check']='No ranked dependency was returned. Verify the actual action through the intended reader.'
    else:
        result['next_check']='Identify the beneficiary and pass rule where absent. Verify the action and a case that must stay separate through the permitted reader.'
    return result


def try_read(name):
    """Treat an API error body (even at exit 0) as a failed read. Never print it."""
    try:
        rows=query(name)
    except (OSError,subprocess.SubprocessError,json.JSONDecodeError,UnicodeDecodeError):
        return None
    if isinstance(rows,list) and rows and all(isinstance(row,dict) and "checked_at" in row for row in rows):
        return rows


def live_review(focus,book,traces):
    rows=try_read('purpose-review.sql')
    if rows:
        # Keep the existing strict checks. Contradictions in a returned
        # measurement must not be hidden by retrying a different query.
        return review(rows,focus,book,traces)
    result=dict(ranking='unknown',open_needs=[],completion_checks=None,checked_at=None,
                boundary='Full review failed. No measured priority, completion or authority is available.')
    current=try_read('purpose-pickup.sql')
    if not current:
        return dict(result,source='unavailable',next_check=(
            'Read docs/PRODUCT_BRIEF.md and the last verified handoff. Retry --review before relying on live state.'))
    questions={q['stack_id']:q for q in current}
    if len(questions)!=len(current) or (focus and focus not in questions):
        raise ValueError('Ambiguous registry or unknown current question')
    building=[k for k,q in questions.items() if q['status']=='building']
    result.update(source='registry_only',checked_at=current[0]['checked_at'],building=building,
                  next_check='Follow the current question and verify the reader. Retry --review for measurements and unfinished checks.')
    if not focus and len(building)==1:
        focus=building[0]
    if focus:
        q=questions[focus]
        result['focus']=dict(q,source_leads=source_leads(q['needs'],traces))
    return result


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path)
    parser.add_argument('--review',action='store_true',help='Check the live rank against current questions without rebuilding. Optional --lookup stack ID and --out private book.')
    parser.add_argument('--refresh',action='store_true')
    parser.add_argument('--lookup')
    args=parser.parse_args()
    if args.review and args.refresh: parser.error('Review and refresh are separate operations')
    if not args.out and not args.review: parser.error('--out is required for a private book')
    os.umask(0o077)
    if args.out:
        out=args.out.expanduser().resolve()
        if out==REPO or REPO in out.parents or any((p/'.git').exists() for p in (out,*out.parents)):
            parser.error('Choose a private location outside version control')
        if not args.review: out.mkdir(parents=True,exist_ok=True)
        if out.stat().st_mode & 0o077:
            parser.error('Use a private output directory (mode 0700)')
    if args.review:
        book=json.loads((out/'book.json').read_text()) if args.out else None
        traces=json.loads((HERE/'purpose-traces.json').read_text())
        result=live_review(args.lookup,book,traces)
        print(json.dumps(result,indent=2))
        if result.get('source')=='unavailable': raise SystemExit(1)
        return
    if args.lookup:
        print(json.dumps(packet(json.loads((out/'book.json').read_text()),args.lookup),indent=2))
        return
    rows=query() if args.refresh else json.loads((out/'catalog.json').read_text())
    d=read_snapshot(rows)
    traces=[x for p in sorted(out.glob('*-trace.json')) for x in json.loads(p.read_text())]
    supplied={(x['schema'],x['table']) for x in traces}
    seeds=json.loads((HERE/'purpose-traces.json').read_text())
    traces.extend(x for x in seeds if (x['schema'],x['table']) not in supplied)
    proposals=[line.split('\t') for line in (out/'decisions.tsv').read_text().splitlines()] if (out/'decisions.tsv').exists() else []
    pins=out/'source-versions.json'
    current=reference_versions(traces,REPO)
    if pins.exists(): compare_versions(json.loads(pins.read_text()),current)
    book=build(d,traces,proposals,REPO)
    book['source_versions']=current
    book['commit']=subprocess.check_output(['git','rev-parse','HEAD'],cwd=REPO,text=True).strip()
    payload=json.dumps(book,**JSON)
    page=(HERE/'purpose-book.html').read_text().replace('/*BOOK*/null',payload.replace('<','\\u003c'))
    if args.refresh: save(out/'catalog.json',json.dumps(rows,**JSON))
    save(pins,json.dumps(current,indent=2,sort_keys=True))
    save(out/'book.json',payload)
    save(out/'Nuke.html',page)
    save(out/'coverage.json',json.dumps(book['coverage'],indent=2))
    print(json.dumps({k:v for k,v in book['coverage'].items() if k!='by_schema'},indent=2))


if __name__=='__main__': main()
