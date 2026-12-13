#!/usr/bin/env python3
"""Reconciler checks on synthetic numbers: python3 scripts/books/vehicle_evidence_test.py"""
import os, sys, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vehicle_evidence as ve

V = '00000000-0000-0000-0000-000000000001'


def agreement(price, date='2030-03-01'):
    return ve.cand(V, 'sale', price, date, 'Buyer', 'pdf_form', 'pdf:a.pdf', 0.8, 'claim')


def dep(amount, date, vid=V, ev='deposit', role='proof'):
    return ve.cand(vid, ev, amount, date, None, 'gl', f'gl:{amount}:{date}', 0.9, role, channel='bank')


def pool(amount, date, cls='customer'):
    return ve.cand(None, 'unattributed_deposit', amount, date, None, 'gl', f'pool:{amount}:{date}', 0.3, 'pool', cls=cls)


class T(unittest.TestCase):
    def test_receipts_beyond_the_claim_win_and_conflict_is_shown(self):
        c = [agreement(10000), dep(8000, '2030-03-02'), dep(500, '2030-03-01'), pool(900, '2030-03-10'), pool(700, '2030-03-20'), pool(300, '2030-03-11', 'cash'),
             pool(5000, '2030-03-12', 'own_transfer')]
        r = ve.reconcile(c, set(), {})[0]
        self.assertEqual((r['status'], r['value']), ('reconciled', 10100.0))
        self.assertTrue(any('differs from receipts' in x for x in r['conflicts']))
        self.assertTrue(any('not by memo' in x for x in r['conflicts']))
        self.assertLess(r['confidence'], 0.95)

    def test_memo_named_receipts_alone_are_high_confidence(self):
        r = ve.reconcile([agreement(9000), dep(9000, '2030-03-02')], set(), {})[0]
        self.assertEqual((r['status'], r['value'], r['confidence']), ('reconciled', 9000.0, 0.95))
        self.assertEqual(r['conflicts'], [])

    def test_ruled_out_deposit_is_not_inferred(self):
        c = [agreement(5000), dep(1000, '2030-03-02'), pool(4000, '2030-03-03')]
        r = ve.reconcile(c, {('2030-03-03', 4000.0)}, {})[0]
        self.assertEqual(r['status'], 'claim_partly_proven')
        self.assertFalse(any(x['basis'].startswith('inferred') for x in r['components']))

    def test_no_receipts_keeps_the_claim_at_low_confidence(self):
        r = ve.reconcile([agreement(7000)], set(), {})[0]
        self.assertEqual((r['status'], r['value'], r['confidence']), ('claim_only', 7000.0, 0.5))

    def test_books_mention_alone_is_insufficient(self):
        c = [ve.cand(V, 'sale', 3000, '2030-01-01', None, 'books_record', 'books:x', 0.5, 'claim')]
        self.assertEqual(ve.reconcile(c, set(), {})[0]['status'], 'insufficient_evidence')

    def test_profile_difference_is_a_conflict(self):
        r = ve.reconcile([agreement(9000), dep(9000, '2030-03-02')], set(), {V: {'sale_price': 8000}})[0]
        self.assertTrue(any('profile holds' in x for x in r['conflicts']))

    def test_dates(self):
        self.assertEqual(ve.parse_date('september 2 2022'), '2022-09-02')
        self.assertEqual(ve.parse_date('MAY 14 2022'), '2022-05-14')
        self.assertEqual(ve.money('(1,200.50)'), 1200.5)

    def test_agreement_whose_counterparty_is_not_the_payer_is_void(self):
        a = ve.cand(V, 'sale', 24000, '2030-03-01', 'Alpha Failed', 'pdf_form', 'pdf:a.pdf', 0.8, 'claim')
        r1 = ve.cand(V, 'deposit', 20000, '2030-03-05', 'Bravo Paid', 'gl', 'gl:1', 0.9, 'proof', channel='bank')
        r2 = ve.cand(V, 'deposit', 500, '2030-03-02', 'Bravo Paid', 'gl', 'gl:2', 0.9, 'proof', channel='bank')
        r = ve.reconcile([a, r1, r2], set(), {})[0]
        self.assertEqual((r['status'], r['value']), ('receipts_only', 20500.0))
        self.assertEqual(a['role'], 'void')
        self.assertFalse(any('disagree' in x or 'differs' in x for x in r['conflicts']))

    def test_owner_statement_voids_a_matching_agreement(self):
        a = ve.cand(V, 'sale', 24000, '2030-03-01', 'Alpha Failed', 'pdf_form', 'pdf:a.pdf', 0.8, 'claim')
        r1 = ve.cand(V, 'deposit', 9000, '2030-03-05', None, 'gl', 'gl:1', 0.9, 'proof', channel='bank')
        facts = [dict(vehicle_id=V, event='sale', counterparty_tokens=ve._name_tokens('Alpha Failed'), stated='test')]
        r = ve.reconcile([a, r1], set(), {}, facts)[0]
        self.assertEqual((r['status'], r['value']), ('receipts_only', 9000.0))

    def test_agreement_paid_by_its_counterparty_stays(self):
        a = ve.cand(V, 'sale', 9000, '2030-03-01', 'Bravo Paid', 'pdf_form', 'pdf:a.pdf', 0.8, 'claim')
        r1 = ve.cand(V, 'deposit', 9000, '2030-03-05', 'Bravo Paid', 'gl', 'gl:1', 0.9, 'proof', channel='bank')
        r = ve.reconcile([a, r1], set(), {})[0]
        self.assertEqual(r['status'], 'reconciled')


class KeyTest(unittest.TestCase):
    def test_same_cells_after_another_revision_get_a_new_key(self):
        a = [dict(field_key='vehicle_candidate_1', value_raw='sale 9000 2030-03-01')]
        b = [dict(field_key='vehicle_candidate_2', value_raw='sale 9500 2030-03-02')]
        ka, kb = ve.base_key(V, a), ve.base_key(V, b)
        self.assertNotEqual(ka, kb)
        # A lands first (nothing to supersede), B supersedes A, then the cells are A's again
        kb_rev = ve.revision_key(kb, '11111111-0000-0000-0000-000000000000')
        ka_again = ve.revision_key(ka, '22222222-0000-0000-0000-000000000000')
        self.assertNotEqual(ka_again, ka)          # not A's first key: the payload now names B's run
        self.assertFalse(ve.same_cells(kb_rev, ka))  # B is current: A's cells are a change
        self.assertTrue(ve.same_cells(ka_again, ka))  # once landed, the next run sees no change
        self.assertTrue(ve.same_cells(ka, ka))
        # a retry of the same revision keeps its key
        self.assertEqual(ka_again, ve.revision_key(ka, '22222222-0000-0000-0000-000000000000'))


if __name__ == '__main__':
    unittest.main()
