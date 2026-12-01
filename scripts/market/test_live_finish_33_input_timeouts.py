import importlib.util
import io
import json
import os
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

import pandas as pd

path = Path(__file__).with_name('live-finish-33.py')
spec = importlib.util.spec_from_file_location('live_finish_33', path)
finish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(finish)


def timeout(status=500, code='57014'):
    return finish.RestError('POST', 'rpc/live_finish_33_inputs', status, json.dumps({'code': code}).encode())


def response(ids):
    return {'lot_columns': ['vehicle_id', 'title'], 'comment_columns': ['vehicle_id', 'n'],
            'lots': [[i, f'lot {i}'] for i in ids], 'comments': [[i, 1] for i in ids]}


class InputTimeoutTests(unittest.TestCase):
    def read_with_limit(self, count, limit):
        ids = [f'lot-{i:03}' for i in range(count)]
        calls = []

        def read(path, key, method, body):
            self.assertEqual(path, 'rpc/live_finish_33_inputs')
            batch = body['p_vehicle_ids']
            calls.append(batch)
            if len(batch) > limit:
                raise timeout()
            return response(batch)

        with patch.object(finish, 'rest', side_effect=read), patch.object(finish, 'log'):
            lots, comments = finish.read_inputs('service', ids)
        self.assertEqual(list(lots), ids)
        self.assertEqual(list(comments), ids)
        self.assertTrue(all(comments[i] == [{'vehicle_id': i, 'n': 1}] for i in ids))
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
                    finish.read_inputs('service', list(range(count)))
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
        ids = [f'lot-{i:03}' for i in range(100)]
        board = pd.DataFrame({'vehicle_id': ids, 'ends_at': ['2026-11-29T00:00:00Z'] * len(ids)})
        calls = []

        def read(path, key, method, body, **kwargs):
            calls.append((path, len(body['p_vehicle_ids'])))
            if len(body['p_vehicle_ids']) == 50 and body['p_vehicle_ids'][0] == ids[0]:
                return response(body['p_vehicle_ids'])
            raise timeout()

        env = {'VITE_SUPABASE_URL': 'https://example.test', 'VITE_SUPABASE_ANON_KEY': 'anon',
               'SUPABASE_SERVICE_ROLE_KEY': 'service'}
        with patch.dict(os.environ, env), patch.object(finish, 'load_artifacts', return_value={}), \
             patch.object(finish, 'board', return_value=(board, '2026-11-28T00:00:00Z')), \
             patch.object(finish, 'read_kinds', return_value={}), \
             patch.object(finish, 'prepare', side_effect=lambda lots, *_: (lots, [])), \
             patch.object(finish, 'latest_rows', return_value={}), patch.object(finish, 'due', return_value=ids), \
             patch.object(finish, 'rest', side_effect=read), patch.object(finish, 'score') as score, \
             patch.object(finish, 'log'):
            with self.assertRaises(finish.RestError):
                finish.run(SimpleNamespace(out=None, dry_run=False))
        self.assertEqual(calls, [('rpc/live_finish_33_inputs', 100), ('rpc/live_finish_33_inputs', 50),
                                 ('rpc/live_finish_33_inputs', 50), ('rpc/live_finish_33_inputs', 25)])
        score.assert_not_called()


if __name__ == '__main__':
    unittest.main()
