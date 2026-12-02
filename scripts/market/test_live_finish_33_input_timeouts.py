import copy
from contextlib import redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from uuid import UUID

import pandas as pd

path = Path(__file__).with_name('live-finish-33.py')
spec = importlib.util.spec_from_file_location('live_finish_33', path)
finish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(finish)
AS_OF = '2026-11-28T18:00:00Z'


def request(i):
    return {'vehicle_id': str(UUID(int=1000 + i)), 'listing_url': f'https://bringatrailer.com/listing/example-{i}'}


def timeout(status=500, code='57014'):
    return finish.RestError('POST', 'rpc/live_finish_33_episode_inputs', status, json.dumps({'code': code}).encode())


def response(requests):
    accepted = [{**r, 'auction_event_id': r.get('auction_event_id', str(UUID(int=100000 + n)))}
                for n, r in enumerate(requests)]
    return {'as_of': AS_OF, 'source_basis': 'canonical_episode_and_recording_cutoff',
            'lot_columns': finish.LOT_COLUMNS, 'comment_columns': finish.COMMENT_COLUMNS,
            'lots': [[r['vehicle_id'], None, None, None, None, 'Example'] for r in requests],
            'comments': [[r['vehicle_id'], '2026-11-28T17:59:00Z', 'bid', 'hash', False, False, 3100, 1]
                         for r in requests], 'accepted': accepted, 'prior': [], 'withheld_count': 0}


class InputTimeoutTests(unittest.TestCase):
    def read_with_limit(self, count, limit):
        requests = [request(i) for i in range(count)]
        calls = []

        def read(path, key, method, body):
            self.assertEqual(path, 'rpc/live_finish_33_episode_inputs')
            self.assertEqual(body['p_as_of'], AS_OF)
            batch = body['p_lots']
            calls.append(batch)
            if len(batch) > limit:
                raise timeout()
            return response(batch)

        with patch.object(finish, 'rest', side_effect=read), patch.object(finish, 'log'):
            lots, comments, accepted, prior = finish.read_inputs('service', requests, AS_OF)
        ids = [r['vehicle_id'] for r in requests]
        self.assertEqual(list(lots), ids)
        self.assertEqual(list(comments), ids)
        self.assertEqual(list(accepted), ids)
        self.assertEqual(prior, {})
        self.assertTrue(all(comments[i][0]['bid_amount'] == 3100 for i in ids))
        return [len(batch) for batch in calls]

    def test_normal_chunks_and_single_split_preserve_all_rows(self):
        self.assertEqual(self.read_with_limit(112, 100), [100, 12])
        self.assertEqual(self.read_with_limit(100, 50), [100, 50, 50])

    def test_nested_split_is_ordered_and_bounded(self):
        self.assertEqual(self.read_with_limit(100, 25), [100, 50, 25, 25, 50, 25, 25])
        self.assertEqual(self.read_with_limit(51, 26), [51, 25, 26])

    def test_non_timeout_and_small_timeout_fail_without_retry(self):
        cases = [(100, timeout(503, '57014')), (100, timeout(500, '42501')),
                 (49, timeout()), (25, timeout()), (100, RuntimeError('connection lost'))]
        for count, error in cases:
            with self.subTest(count=count, error=error), patch.object(finish, 'rest', side_effect=error) as read:
                with self.assertRaises(type(error)) as raised:
                    finish.read_inputs('service', [request(i) for i in range(count)], AS_OF)
                self.assertIs(raised.exception, error)
                self.assertEqual(read.call_count, 1)

    def test_http_error_extracts_code_only_from_structured_response(self):
        cases = [(500, b'{"code":"57014","message":"canceling statement"}', '57014'),
                 (503, b'{"code":"57014"}', '57014'), (500, b'not-json', None),
                 (500, b'["57014"]', None), (500, b'\xff', None)]
        for status, body, code in cases:
            error = HTTPError('https://example.test/rest/v1/rpc/example', status, 'error', {}, io.BytesIO(body))
            with self.subTest(status=status, body=body), patch.dict(os.environ, {'VITE_SUPABASE_URL': 'https://example.test'}), \
                 patch.object(finish.urllib.request, 'urlopen', side_effect=error):
                with self.assertRaises(finish.RestError) as raised:
                    finish.rest('rpc/example', 'key', 'POST', {})
                self.assertIsInstance(raised.exception, RuntimeError)
                self.assertEqual((raised.exception.status, raised.exception.pg_code), (status, code))

    def test_failed_later_chunk_never_scores_or_writes_partial_inputs(self):
        requests = [request(i) for i in range(100)]
        ids = [r['vehicle_id'] for r in requests]
        board = pd.DataFrame({'vehicle_id': ids, 'ends_at': ['2026-11-29T00:00:00Z'] * len(ids)})
        candidates = {r['vehicle_id']: {'request': r, 'binding': None} for r in requests}
        calls = []

        def read(path, key, method, body, **kwargs):
            batch = body['p_lots']
            calls.append((path, len(batch)))
            if len(batch) == 50 and batch[0] == requests[0]:
                return response(batch)
            raise timeout()

        env = {'VITE_SUPABASE_URL': 'https://example.test', 'VITE_SUPABASE_ANON_KEY': 'anon',
               'SUPABASE_SERVICE_ROLE_KEY': 'service'}
        with patch.dict(os.environ, env), patch.object(finish, 'load_artifacts', return_value={}), \
             patch.object(finish, 'board', return_value=(board, AS_OF, {})), \
             patch.object(finish, 'board_episode_requests', return_value=candidates), \
             patch.object(finish, 'read_kinds', return_value={}), \
             patch.object(finish, 'prepare', side_effect=lambda lots, *_: (lots, [])), \
             patch.object(finish, 'rest', side_effect=read), patch.object(finish, 'score') as score, \
             patch.object(finish, 'log'):
            with self.assertRaises(finish.RestError):
                finish.run(SimpleNamespace(out=None, dry_run=False))
        self.assertEqual(calls, [('rpc/live_finish_33_episode_inputs', 100), ('rpc/live_finish_33_episode_inputs', 50),
                                 ('rpc/live_finish_33_episode_inputs', 50), ('rpc/live_finish_33_episode_inputs', 25)])
        score.assert_not_called()

    def test_inconsistent_receipts_never_reach_scoring(self):
        requests = [request(1)]
        cases = []
        for edit in [lambda d: d.update(as_of='2026-11-28T17:00:00Z'),
                     lambda d: d.update(source_basis='vehicle_only'),
                     lambda d: d['accepted'][0].update(listing_url='https://bringatrailer.com/listing/other'),
                     lambda d: d['accepted'][0].update(auction_event_id='not-a-uuid'),
                     lambda d: d['comments'][0].__setitem__(0, str(UUID(int=9))),
                     lambda d: d['comments'][0].__setitem__(1, '2026-11-28T18:01:00Z'),
                     lambda d: d['lots'].append(d['lots'][0]),
                     lambda d: d['prior'].append({'vehicle_id': str(UUID(int=9)), 'estimated_at': AS_OF, 'bid_at_estimate': 1}),
                     lambda d: d['prior'].append({'vehicle_id': requests[0]['vehicle_id'], 'estimated_at': AS_OF, 'bid_at_estimate': -1}),
                     lambda d: d.update(withheld_count=1)]:
            doc = copy.deepcopy(response(requests)); edit(doc); cases.append(doc)
        for doc in cases:
            with self.subTest(doc=doc), patch.object(finish, 'rest', return_value=doc), patch.object(finish, 'log'):
                with self.assertRaises(RuntimeError):
                    finish.read_inputs('service', requests, AS_OF)

    def test_withheld_lot_is_not_returned_as_an_empty_room(self):
        requests = [request(1), request(2)]
        doc = response(requests[:1]); doc['withheld_count'] = 1
        with patch.object(finish, 'rest', return_value=doc), patch.object(finish, 'log'):
            lots, comments, accepted, prior = finish.read_inputs('service', requests, AS_OF)
        self.assertEqual(set(lots), {requests[0]['vehicle_id']})
        self.assertEqual(set(comments), set(lots))
        self.assertEqual(set(accepted), set(lots))
        self.assertEqual(prior, {})

    def test_only_a_source_qualified_previous_prediction_can_defer_a_lot(self):
        first, second = request(1), request(2)
        doc = response([first, second])
        doc['prior'] = [{'vehicle_id': first['vehicle_id'], 'estimated_at': AS_OF, 'bid_at_estimate': 3100}]
        with patch.object(finish, 'rest', return_value=doc), patch.object(finish, 'log'):
            _, _, _, prior = finish.read_inputs('service', [first, second], AS_OF)
        now = finish.epoch(AS_OF)
        lots = pd.DataFrame([{'vehicle_id': x['vehicle_id'], 'current_bid': 3100, 'ends': now + 7200, 'hours_left': 2}
                             for x in (first, second)])
        self.assertEqual(finish.due(lots, prior), [second['vehicle_id']])


class BoardSourceTests(unittest.TestCase):
    def test_unbound_pair_can_be_resolved_by_the_database(self):
        row = request(1)
        self.assertEqual(finish.board_episode_requests(pd.DataFrame([row]), {}),
                         {row['vehicle_id']: {'request': row, 'binding': None}})

    def test_duplicate_or_invalid_presentations_are_withheld(self):
        a, b = request(1), request(2)
        for rows in ([a, a], [a, {**b, 'listing_url': a['listing_url']}],
                     [{**a, 'listing_url': 'https://bringatrailer.com/listing/x?unsafe=1'}]):
            with self.subTest(rows=rows):
                self.assertEqual(finish.board_episode_requests(pd.DataFrame(rows), {}), {})

    def test_refused_link_and_conflicting_native_state_do_not_fall_back(self):
        row = request(1); vehicle, url = row['vehicle_id'], row['listing_url']
        native = {vehicle: {'basis': 'canonical_native_fold', 'auction_event_id': str(UUID(int=88)),
                            'source_listing_claims': {'source_url': url}}}
        for link in (None, {'applied': False}):
            self.assertEqual(finish.board_episode_requests(pd.DataFrame([row]),
                             {'identity_links': {url: link}, 'native_state': native}), {})
        native[vehicle]['source_listing_claims']['source_url'] = url + '-other'
        self.assertEqual(finish.board_episode_requests(pd.DataFrame([row]), {'native_state': native}), {})

    def test_verified_native_event_is_required_to_agree_in_the_database(self):
        row = request(1); vehicle, url = row['vehicle_id'], row['listing_url']; event = str(UUID(int=88))
        native = {vehicle: {'basis': 'canonical_native_fold', 'auction_event_id': event,
                            'source_listing_claims': {'source_url': url}}}
        result = finish.board_episode_requests(pd.DataFrame([row]), {'native_state': native})
        self.assertEqual(result[vehicle]['request']['auction_event_id'], event)
        doc = response([result[vehicle]['request']]); doc['accepted'][0]['auction_event_id'] = str(UUID(int=89))
        with patch.object(finish, 'rest', return_value=doc), patch.object(finish, 'log'):
            with self.assertRaises(RuntimeError):
                finish.read_inputs('service', [result[vehicle]['request']], AS_OF)


class WriterSourceTests(unittest.TestCase):
    def test_missing_or_invalid_bid_capture_is_not_an_empty_room(self):
        self.assertFalse(finish.has_retained_bid([]))
        self.assertFalse(finish.has_retained_bid([{'comment_type': 'question', 'bid_amount': 3100}]))
        for amount in (None, True, -1, 'nan', 'inf', 'bad'):
            self.assertFalse(finish.has_retained_bid([{'comment_type': 'bid', 'bid_amount': amount}]))
        self.assertTrue(finish.has_retained_bid([{'comment_type': 'bid', 'bid_amount': '3100'}]))

    def run_with_response(self, doc, fake_score, out=None):
        row = request(1); board = pd.DataFrame([{**row, 'current_bid': 3100, 'ends_at': '2026-11-28T20:00:00Z'}])
        env = {'VITE_SUPABASE_URL': 'https://example.test', 'VITE_SUPABASE_ANON_KEY': 'anon',
               'SUPABASE_SERVICE_ROLE_KEY': 'service'}
        with patch.dict(os.environ, env), patch.object(finish, 'load_artifacts', return_value={}), \
             patch.object(finish, 'board', return_value=(board, AS_OF, {})), \
             patch.object(finish, 'read_kinds', return_value={}), \
             patch.object(finish, 'prepare', side_effect=lambda lots, *_: (lots, [])), \
             patch.object(finish, 'rest', return_value=doc) as rest, \
             patch.object(finish, 'score', side_effect=fake_score), patch.object(finish, 'log'), \
             redirect_stdout(io.StringIO()):
            finish.run(SimpleNamespace(out=out, dry_run=True))
        self.assertEqual(rest.call_count, 1)
        self.assertEqual(rest.call_args.args[0], 'rpc/live_finish_33_episode_inputs')

    def test_missing_capture_skips_scoring_the_lot(self):
        doc = response([request(1)]); doc['comments'] = []
        def score(lots, *_):
            self.assertTrue(lots.empty)
            return [], []
        with tempfile.TemporaryDirectory() as directory:
            out = str(Path(directory) / 'result.json')
            self.run_with_response(doc, score, out)
            result = json.loads(Path(out).read_text())
        self.assertEqual(result['rows'], [])
        self.assertEqual(result['skipped'][0]['reason'], 'no retained bid for current listing')

    def test_accepted_event_receipt_and_partial_room_basis_reach_prediction(self):
        doc = response([request(1)])
        def score(lots, facts, comments, _):
            vehicle = request(1)['vehicle_id']
            self.assertEqual(lots.vehicle_id.tolist(), [vehicle])
            self.assertEqual(comments[vehicle][0]['bid_amount'], 3100)
            return [{'vehicle_id': vehicle, 'notes': '{}'}], []
        with tempfile.TemporaryDirectory() as directory:
            out = str(Path(directory) / 'result.json')
            self.run_with_response(doc, score, out)
            result = json.loads(Path(out).read_text())
        notes = json.loads(result['rows'][0]['notes'])
        self.assertEqual(notes['source_event_id'], doc['accepted'][0]['auction_event_id'])
        self.assertEqual(notes['source_listing_url'], request(1)['listing_url'])
        self.assertEqual(notes['source_identity_basis'], 'canonical_event_url_match')
        self.assertEqual(notes['room_input_basis'], 'partial_keyed_episode_rows_posted_and_recorded_by_board_clock')


if __name__ == '__main__':
    unittest.main()
