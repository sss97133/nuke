"""Offline behavior checks. No external tools, database, network or credentials."""
from pathlib import Path
import importlib.util
import unittest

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


if __name__=='__main__': unittest.main()
