"""Offline behavior checks. No external tools, database, network or credentials."""
from pathlib import Path
import importlib.util
import unittest
from unittest.mock import call, patch

spec=importlib.util.spec_from_file_location('book',Path(__file__).with_name('purpose-book.py'))
book=importlib.util.module_from_spec(spec)
spec.loader.exec_module(book)


def fixture():
    d={'captured_at':'2026-01-01','version':'17','relations':[],'fields':[],
       'constraints':[],'routines':[],'types':[],'dependencies':[],'paths':[],
       'policies':[],'indexes':[],'triggers':[],'owners':[],'atlas':[]}
    for i,ns,name,kind,child in [(1,'public','car','r',False),(2,'island','car','r',False),
                                  (3,'public','backup_car','r',False),(4,'public','lot','v',False),
                                  (5,'public','child','r',True)]:
        d['relations'].append(dict(oid=i,ns=ns,name=name,kind=kind,child=child,doc=None))
        for pos in range(5):
            d['fields'].append(dict(oid=i,name='key'+str(pos),type='integer',doc=None,pos=pos+1))
    d['constraints']=[dict(oid=1,kind='f',name='x',cols=['key2','key1'],target=2,
                           refs=['key0','key3'],valid=False)]
    d['dependencies']=[dict(reader=4,source=1,cols=['key2'])]
    d['owners']=[dict(table_name='car',column_name='key1'),dict(table_name='car',column_name='deleted')]
    d['paths']=[dict(stack_id='S4',version=2,name='Decision',status='measured',question='Ready?',
                     who_cares=None,source='test',pass_rule=None,vein_id=None,vein_version=None,
                     layer='key',kind='column',object='car.key1',relation='car')]
    d.update(expected_relations=5,expected_fields=25)
    return d


def compile_book(d,traces=(),proposals=()):
    return book.build(book.read_snapshot([d]),traces,proposals,book.REPO,pointers=False)


class Tests(unittest.TestCase):
    def test_namespace_and_partition(self):
        b=compile_book(fixture())
        self.assertEqual((b['coverage']['all']['tables'],b['coverage']['public']['columns']),(3,10))
        self.assertEqual(b['objects']['island.car']['owners'],[])
        self.assertEqual(len(b['unmatched_owners']),1)

    def test_composite_fk_and_view(self):
        b=compile_book(fixture())
        f=book.packet(b,'public.car.key2')
        self.assertEqual(f['view_readers'],['public.lot'])
        self.assertEqual(f['constraints'][0]['refs'],['key0','key3'])
        self.assertFalse(f['constraints'][0]['valid'])
        self.assertEqual(b['objects']['island.car']['incoming'][0]['source'],'public.car')

    def test_related_evidence_is_separate_from_declared_needs(self):
        ref=dict(stack_id='S4',version=2,question='Ready?')
        trace=dict(schema='island',table='car',columns={},sources=['AGENTS.md:1'],
                   related_to=ref,**{k:'test' for k in book.TRACE})
        b=compile_book(fixture(),[trace])
        q=book.packet(b,'S4')['question']
        self.assertEqual(q['related_evidence'],['island.car'])
        self.assertEqual(book.packet(b,'island.car')['related_question'],'S4')
        self.assertEqual(b['objects']['island.car']['questions'],[])
        self.assertEqual(q['needs'],compile_book(fixture())['questions']['S4']['needs'])
        self.assertEqual(b['coverage']['all']['linked'],1)
        for drift in (dict(version=3),dict(question='Different?'),dict(stack_id='S9')):
            b=compile_book(fixture(),[dict(trace,related_to={**ref,**drift})])
            self.assertNotIn('related_evidence',b['questions']['S4'])
            self.assertIsNone(book.packet(b,'island.car')['related_question'])

    def test_partial_capture(self):
        d=fixture()
        d['fields'].pop()
        with self.assertRaises(ValueError): compile_book(d)
        with self.assertRaises(ValueError): book.read_snapshot({'error':'denied'})

    def test_unknown_stays_unknown(self):
        b=compile_book(fixture())
        self.assertIsNone(book.packet(b,'public.car')['proposed_trace'])
        self.assertEqual(b['objects']['public.backup_car']['analogue'],'public.car')
        self.assertIsNone(b['objects']['public.backup_car']['doc'])
        self.assertEqual(b['objects']['public.backup_car']['questions'],[])

    def test_missing_field_blocks_link(self):
        d=fixture()
        d['paths'][0]['object']='car.deleted'
        b=compile_book(d)
        self.assertEqual(b['objects']['public.car']['questions'],[])
        self.assertFalse(b['questions']['S4']['needs'][0]['present'])

    def test_proposal_is_not_a_pass(self):
        row=['S4','2','Ready?','Owner','Decide','Try a private vehicle']
        b=compile_book(fixture(),proposals=[row])
        self.assertEqual((b['coverage']['proposed'],b['coverage']['tests'],b['coverage']['beneficiaries']),(1,0,0))
        for stale in (['S4','1','Ready?'],['S4','2','Revised']):
            with self.assertRaises(ValueError): compile_book(fixture(),proposals=[stale+row[3:]])

    def test_receipt_work_citations_point_to_the_operations_they_explain(self):
        # A line can still exist after the operation has moved.
        import json
        traces=json.loads(Path(__file__).with_name('purpose-traces.json').read_text())
        trace,=[t for t in traces if (t['schema'],t['table'])==('public','receipt_items')]
        path='scripts/receipt-work/reconcile-receipt-work.mjs'
        lines=(book.REPO/path).read_text().splitlines()
        cited={int(ref.rsplit(':',1)[1]) for ref in trace['sources'] if ref.startswith(path+':')}
        for operation in ("await rpc('receipt_work_lines',", 'const ev = fromReceiptWorkLine(row,',
                          'await insertEvidence(ev)'):
            with self.subTest(operation=operation):
                self.assertTrue(any(0<n<=len(lines) and operation in lines[n-1] for n in cited),
                                f'Recheck receipt_items citations in {path} for {operation}')

    def test_stale_reference_or_field(self):
        with self.assertRaises(ValueError): book.compare_versions({'f':'old'},{'f':'new'})
        trace=dict(schema='public',table='car',columns={'deleted':'test'},sources=['AGENTS.md:1'],
                   **{k:'test' for k in book.TRACE})
        with self.assertRaisesRegex(ValueError,'Column drift'): compile_book(fixture(),[trace])
        trace['sources']=['AGENTS.md:999999']
        with self.assertRaisesRegex(ValueError,'Invalid source'): compile_book(fixture(),[trace])

    def test_reconciliation_failure(self):
        d=fixture()
        d['atlas']=[dict(table_name='car',n_cols=5,n_cols_described=4)]
        with self.assertRaisesRegex(ValueError,'disagree'): compile_book(d)


def reading():
    need=dict(layer='key',kind='column',object='car.key1')
    q=dict(stack_id='S4',version=2,question='Ready?',status='measured',needs=[need],
           who_cares=None,pass_rule=None,vein_id=None,vein_version=None)
    row=dict(stack_id='S4',version=2,n_needs=1,needs=[dict(**need,verdict='partial',reason='thin')])
    rank=dict(rank=1,measured_at='2026-01-03T00:25:00-04:00',kind='column',object='car.key1',waiting=['S4'],completes=['S4'])
    return dict(questions=[q],reading=[row],checked_at='now',measured_at='2026-01-03 04:25:00+00',within_day=True,
                writers=[dict(jobname='snapshot-stack-dominoes',active=True,health_status='unchecked',
                              last_status='succeeded',within_day=True)],
                ranked=[rank],changes=[dict(**need,stack_id='S4',version=2,change='lost',prior_measured_at='yesterday')])


class ReviewTests(unittest.TestCase):
    def setUp(self):
        self.book=compile_book(fixture(),proposals=[['S4','2','Ready?','Buyer','Read','Exclude guesses']])

    def test_documentation_progress_uses_live_fields_even_without_a_rank(self):
        d=reading()
        q=d['questions'][0]
        q['status']='building'
        d['reading']=[]
        gap=dict(step=2,relation='receipt_items',missing_description=False,missing_fields=['quantity'],missing_relation=False)
        d['history_work']=dict(stack_id=q['stack_id'],version=q['version'],role_active=True,tracked=True,
                               gaps=[dict(gap,step=3),gap,dict(gap,relation='receipt_vehicle_links',
                                     missing_fields=[],missing_description=True)],prompt_template='private')
        r=book.review([d])
        self.assertEqual(r['ranking'],'withheld')
        w=r['documentation_work']
        self.assertEqual((w['role'],w['state'],w['step']),('scribe','open',2))
        self.assertEqual(len(w['next_tables']),2)
        self.assertEqual(w['next_tables'][0]['fields'],['quantity'])
        self.assertTrue(w['next_tables'][1]['table_description_needed'])
        self.assertNotIn('private',str(w))
        d['history_work']['gaps']=[]
        self.assertEqual(book.review([d])['documentation_work']['state'],'descriptions_present')

    def test_review_changed_question_before_reusing_evidence_links(self):
        d=reading()
        q=d['questions'][0]
        q['status']='building'
        ref={k:q[k] for k in ('stack_id','version','question')}
        trace=dict(schema='public',table='shop',related_to=ref)
        revised=dict(trace,related_to=dict(ref,version=3))
        # A revision can leave the question text intact and change the needs.
        stale=book.review([d],traces=[revised])['documentation_work']
        self.assertEqual((stale['state'],stale['next_tables']),('review_question',[]))
        d['history_work']=dict(stack_id='S4',version=2,role_active=True,tracked=True,gaps=[])
        for other in (revised,dict(trace,related_to=dict(ref,question='Different?'))):
            self.assertEqual(book.review([d],traces=[trace,other])['documentation_work']['state'],'review_question')
        fresh=book.review([d],traces=[trace])['documentation_work']
        self.assertEqual(fresh['state'],'descriptions_present')
        q['status']='measured'
        self.assertIsNone(book.review([d],traces=[revised])['documentation_work'])

    def test_no_documentation_assignment_when_scope_or_ownership_changes(self):
        d=reading()
        q=d['questions'][0]
        work=dict(stack_id=q['stack_id'],version=q['version'],role_active=True,tracked=True,gaps=[])
        d['history_work']=work
        self.assertIsNone(book.review([d])['documentation_work'])
        q['status']='building'
        for change,state in [({'tracked':False},'tracking_unavailable'),({'role_active':False},'role_unavailable'),
                             ({'gaps':[dict(relation='absent',missing_relation=True)]},'review_schema')]:
            d['history_work']=dict(work,**change)
            w=book.review([d])['documentation_work']
            self.assertEqual((w['state'],w['next_tables']),(state,[]))
        d['history_work']=dict(work,version=99)
        self.assertIsNone(book.review([d])['documentation_work'])

    def test_completion_checks_are_separate_from_ranking_without_private_text(self):
        d=reading()
        d['writers'][0]['active']=False
        d['questions'][0]['status']='building'
        row=dict(key='after-zero',state='unverified',latest_failed=True,source_pr='#123',
                 counted_at=None,left_n=None,of_n=None,error='private details',count_sql='private query')
        d.update(monitored=3,unfinished=1,follow_up=[row])
        r=book.review([d])
        c=r['completion_checks']
        self.assertEqual((r['ranking'],r['focus']['stack_id'],c['monitored'],c['unfinished']),('withheld','S4',3,1))
        self.assertEqual(c['first'][0]['state'],'unverified')
        self.assertNotIn('private',str(c))
        d.update(monitored=0,unfinished=0,follow_up=[])
        self.assertEqual(book.review([d])['completion_checks']['first'],[])

    def test_paused_clock_keeps_the_current_question_and_reuse_evidence(self):
        d=reading()
        d['writers'][0].update(active=False,health_status='paused',budget_limit='db_share')
        d['questions'][0].update(status='building')
        for row in (d['questions'][0],d['reading'][0]):
            row['needs'][0].update(kind='abstract',object='shared key',declared_table=None)
        d['questions'][0]['needs'][0].update(nearest_table='car',nearest_lacks='key not yet linked',
                                              nearest_checked_on='2026-01-03',worked_out_in='docs/car.md')
        r=book.review([d])
        self.assertEqual((r['ranking'],r['open_needs'],r['mismatches']),('withheld',[],{}))
        self.assertEqual(r['coverage_writers'][0]['budget_limit'],'db_share')
        self.assertIn('paused',r['next_check'])
        self.assertEqual(r['focus']['needs'],d['questions'][0]['needs'])
        self.assertNotIn('verdict',r['focus']['needs'][0])

    def test_unseen_run_and_pause_point_to_different_evidence(self):
        import json
        traces=json.loads(Path(__file__).with_name('purpose-traces.json').read_text())
        d=reading()
        d['questions'][0].update(status='building')
        fresh=book.review([d],traces=traces)
        self.assertNotIn('clock_sources',fresh)
        job=d['writers'][0]
        job.update(last_status=None,last_run_at=None,within_day=None,health_status='unknown')
        r=book.review([d],traces=traces)
        self.assertIn('no visible run',r['clock_issue'])
        self.assertEqual(list(r['clock_sources']['by_table']),['job_registry'])
        self.assertEqual((r['ranking'],r['open_needs']),('withheld',[]))
        job.update(active=False,governor_action='paused')
        paused=book.review([d],traces=traces)
        self.assertIn('paused',paused['clock_issue'])
        lead=paused['clock_sources']['by_table']['job_governor_ledger']
        self.assertIn('job name and ID',lead['reader'])
        self.assertEqual(r['focus'],paused['focus'])
        self.assertNotIn('job_registry',r['focus']['source_leads']['by_table'])

    def test_clock_must_be_unique_current_and_successful(self):
        d=reading()
        job=d['writers'][0]
        for writers in (None,[],[job,job],[dict(job,last_status='failed')],[dict(job,within_day=False)],
                        [dict(job,health_status='failed')],[dict(job,active=None)]):
            r=book.review([dict(d,writers=writers)])
            self.assertTrue(r['clock_issue'])
            self.assertEqual(r['ranking'],'withheld')
        job.update(jobname='snapshot-stack-coverage',health_status='passed')
        self.assertEqual(book.review([d])['ranking'],'comparable')

    def test_handoff_during_pause_keeps_reader_and_counterexample_separate_from_verdict(self):
        d=reading()
        d['writers'][0]['active']=False
        d['questions'][0]['status']='building'
        trace=dict(schema='public',table='car',reader='Only the worker',negative_case='Other account',
                   sources=['AGENTS.md:1','AGENTS.md:2','AGENTS.md:3'])
        r=book.review([d],traces=[trace,dict(trace,schema='other',reader='Wrong scope')])
        self.assertEqual(r['ranking'],'withheld')
        self.assertEqual(r['focus']['source_leads']['by_table'],{
            'car':dict(reader='Only the worker',counterexample='Other account',start_here=trace['sources'][:2])})
        self.assertNotIn('verdict',r['focus']['needs'][0])
        needs=[dict(kind='abstract',object='shared',declared_table=None,nearest_table='car'),
               dict(kind='function',object='car'),dict(kind='intake',object='other.clock')]
        self.assertEqual(book.source_leads(needs,[trace])['by_table'],{})
        self.assertEqual(book.source_leads(needs,[trace])['without_trace'],['other'])
        needs[0]['declared_table']='car'
        self.assertIn('car',book.source_leads(needs,[trace])['by_table'])
        for bad in ([trace,trace],[dict(trace,sources=[])],[dict(trace,sources=['AGENTS.md:999999'])]):
            with self.assertRaises(ValueError): book.source_leads(needs,bad)

    def test_partial_reading_does_not_use_catalog_presence(self):
        r=book.review([reading()],book=self.book)
        self.assertEqual(r['ranking'],'comparable')
        q=r['focus']
        self.assertTrue(self.book['questions']['S4']['needs'][0]['present'])
        self.assertEqual((q['needs'][0]['verdict'],q['needs'][0]['change']),('partial','lost'))
        self.assertEqual(q['proposal_under_review']['negative_case'],'Exclude guesses')
        self.assertEqual(q['missing_definition'],['who_cares','pass_rule'])

    def test_changed_version_hides_rank_and_old_proposal(self):
        d=reading()
        d['questions'][0].update(version=3,needs=[dict(layer='key',kind='column',object='car.key2')])
        r=book.review([d],book=self.book)
        self.assertEqual(r['ranking'],'withheld')
        self.assertEqual(r['open_needs'],[])
        self.assertEqual(r['focus']['needs'][0]['object'],'car.key2')
        self.assertNotIn('verdict',r['focus']['needs'][0])
        self.assertNotIn('proposal_under_review',r['focus'])

    def test_changed_definition_or_question_requires_review(self):
        for changed in [dict(pass_rule='new'),dict(question='Different?'),dict(who_cares='user')]:
            d=reading()
            d['questions'][0].update(changed)
            self.assertNotIn('proposal_under_review',book.review([d],'S4',self.book)['focus'])

    def test_one_missing_duplicate_or_retired_stack_invalidates_global_rank(self):
        for mode in ('missing','retired','duplicate'):
            d=reading()
            if mode=='missing': d['questions'].append(dict(d['questions'][0],stack_id='S5'))
            else: d['reading'].append(dict(d['reading'][0],stack_id='S5' if mode=='retired' else 'S4'))
            self.assertEqual(book.review([d])['ranking'],'withheld')

    def test_changed_key_or_verdict_or_age(self):
        for field in ('kind','layer','object','verdict','age'):
            d=reading()
            if field=='age': d['within_day']=False
            else: d['reading'][0]['needs'][0][field]='other'
            self.assertEqual(book.review([d])['ranking'],'withheld')

    def test_direct_evidence_and_same_version_changes_only(self):
        d=reading()
        dep=dict(layer='use',kind='stack',object='S4')
        d['questions'].append(dict(d['questions'][0],stack_id='S1',needs=[dep]))
        d['reading'].append(dict(d['reading'][0],stack_id='S1',needs=[dict(**dep,verdict='missing',reason=None)]))
        d['ranked'][0].update(completes=['S1'],waiting=['S1','S4'])
        d['changes'][0]['version']=1
        q=book.review([d])['focus']
        self.assertEqual(q['stack_id'],'S4')
        self.assertIsNone(q['needs'][0]['change'])
        self.assertEqual(book.review([d],'S1')['focus']['stack_id'],'S1')

    def test_changed_implementing_table_even_with_same_question_version(self):
        d=reading()
        for row in (d['questions'][0],d['reading'][0]):
            row['needs'][0].update(kind='abstract',object='shared key',declared_table=None)
        d['ranked'][0].update(kind='abstract',object='shared key')
        self.book['questions']['S4']['needs'][0].update(kind='abstract',name='shared key',relation=None)
        d['questions'][0]['needs'][0]['declared_table']='car'
        result=book.review([d],book=self.book)
        self.assertEqual(result['ranking'],'withheld')
        self.assertFalse(result['focus']['book_matches'])
        d['reading'][0]['needs'][0]['declared_table']='car'
        self.assertEqual(book.review([d])['ranking'],'comparable')

    def test_current_product_survives_missing_nightly_reading(self):
        d=reading()
        d['questions'].append(dict(d['questions'][0],stack_id='S5',status='building'))
        r=book.review([d])
        self.assertEqual(r['ranking'],'withheld')
        self.assertEqual(r['focus']['stack_id'],'S5')
        self.assertEqual(book.review([d],'S4')['focus']['stack_id'],'S4')

    def test_interrupted_review_keeps_only_live_registry_and_source_leads(self):
        q=dict(reading()['questions'][0],checked_at='now',status='building')
        trace=dict(schema='public',table='car',reader='Only the worker',negative_case='Other account',
                   sources=['AGENTS.md:1','AGENTS.md:2'])
        for failure in ({'message':'private'}, [], [{'error':'private'}], TimeoutError(), book.subprocess.TimeoutExpired('q',70),
                        book.subprocess.CalledProcessError(1,'q'), book.json.JSONDecodeError('bad','',0)):
            with self.subTest(failure=failure), patch.object(book,'query',side_effect=[failure,[q]]) as read:
                r=book.live_review(None,self.book,[trace])
                self.assertEqual(read.call_args_list,[call('purpose-review.sql'),call('purpose-pickup.sql')])
                self.assertEqual((r['ranking'],r['source'],r['checked_at']),('unknown','registry_only','now'))
                self.assertEqual((r['open_needs'],r['completion_checks']),([],None))
                self.assertNotIn('private',str(r))
                self.assertNotIn('proposal_under_review',r['focus'])
                self.assertNotIn('verdict',r['focus']['needs'][0])
                self.assertEqual(r['focus']['source_leads']['by_table']['car']['counterexample'],'Other account')

    def test_registry_recovery_never_guesses_or_substitutes_a_book(self):
        q=dict(reading()['questions'][0],checked_at='now',status='building')
        rows=[q,dict(q,stack_id='S5')]
        for focus in (None,'S5','unknown'):
            with patch.object(book,'query',side_effect=[[],rows]):
                if focus=='unknown':
                    with self.assertRaises(ValueError): book.live_review(focus,self.book,[])
                elif focus:
                    self.assertEqual(book.live_review(focus,self.book,[])['focus']['stack_id'],focus)
                else:
                    self.assertNotIn('focus',book.live_review(focus,self.book,[]))
        with patch.object(book,'query',side_effect=[[],[]]):
            r=book.live_review(None,self.book,[])
            self.assertEqual((r['source'],r['checked_at']),('unavailable',None))
            self.assertNotIn('focus',r)
        with patch.object(book,'query',side_effect=[[reading()]]) as read:
            self.assertEqual(book.live_review(None,None,[])['ranking'],'comparable')
            read.assert_called_once_with('purpose-review.sql')
        d=reading()
        d['ranked'][0]['rank']=7
        with patch.object(book,'query',side_effect=[[d]]) as read:
            with self.assertRaisesRegex(ValueError,'Rank'): book.live_review(None,None,[])
            read.assert_called_once_with('purpose-review.sql')

    def test_absence_does_not_imply_success(self):
        d=reading()
        d.update(reading=[],ranked=[],measured_at=None,within_day=None)
        self.assertEqual(book.review([d])['ranking'],'withheld')
        for bad in ([],{},[{}],{'error':'timeout'}):
            with self.assertRaises(ValueError): book.review(bad)
        with self.assertRaises(ValueError): book.review([reading()],'S99')
        for change in (dict(measured_at='2026-01-02T04:25:00+00:00'),dict(object='something.else'),dict(waiting=['S5'])):
            d=reading()
            d['ranked'][0].update(change)
            with self.assertRaises(ValueError): book.review([d])


if __name__=='__main__': unittest.main()
