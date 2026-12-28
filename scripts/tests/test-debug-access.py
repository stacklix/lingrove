"""Exercise unauthenticated debug access through real HTTP requests."""
import http.client
import json
import hashlib
from functools import partial
from http.server import HTTPServer
from pathlib import Path
import runpy
import tempfile
import threading
import unittest


debug = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'serve-debug.py'))
class QuietHandler(debug['DebugHandler']):
    def log_message(self, *_args):
        pass


class SourceServer(HTTPServer):
    """Keep real HTTP handling while simulating the accepted TCP peer address."""
    peer = '192.168.1.20'

    def get_request(self):
        connection, address = super().get_request()
        return connection, (self.peer, address[1])


class DebugAccessTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory(prefix='lingrove-debug-access-')
        root = Path(cls.directory.name)
        assert root.resolve().parent == Path(tempfile.gettempdir()).resolve()
        (root / 'index.html').write_text('debug page', encoding='utf-8')
        (root / 'assets').mkdir()
        (root / 'assets/style.css').write_text('body {}', encoding='utf-8')
        snapshot = root / 'snapshot'
        (snapshot / 'app/example').mkdir(parents=True)
        (snapshot / 'app/example/index.html').write_text('example page', encoding='utf-8')
        (snapshot / 'packages').mkdir()
        archive = b'example archive'
        (snapshot / 'packages/example-20261127.zip').write_bytes(archive)
        cls.catalog = {'modules': [{
            'id': 'example', 'version': '20261127',
            'webUrl': 'https://example.com/snapshot/app/example/index.html',
            'downloadUrl': 'https://example.com/snapshot/packages/example-20261127.zip',
            'size': len(archive), 'sha256': hashlib.sha256(archive).hexdigest(),
        }]}
        cls.catalog_path = snapshot / 'catalog.snapshot.json'
        cls.catalog_path.write_text(json.dumps(cls.catalog), encoding='utf-8')
        cls.server = SourceServer(('127.0.0.1', 0), partial(QuietHandler, directory=str(root)))
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.thread.join(timeout=5)
        cls.server.server_close()
        cls.directory.cleanup()

    def request(self, peer, path='/', headers=None, method='GET'):
        self.server.peer = peer
        connection = http.client.HTTPConnection(*self.server.server_address, timeout=5)
        try:
            connection.request(method, path, headers=headers or {})
            response = connection.getresponse()
            return response.status, response.getheader('X-Lingrove-Debug-Auth'), response.read()
        finally:
            connection.close()

    def test_all_sources_and_forwarded_requests_need_no_token(self):
        for peer in ['192.168.1.20', '192.168.1.2', '127.0.0.1', '172.17.0.2', '8.8.8.8']:
            for headers in [{}, {'X-App-Token': 'wrong'}, {'X-Forwarded-For': '8.8.8.8'}, {'Forwarded': 'for=8.8.8.8'}]:
                for method in ['GET', 'HEAD']:
                    for path in ['/', '/assets/style.css']:
                        with self.subTest(peer=peer, headers=headers, method=method, path=path):
                            self.assertEqual(self.request(peer, path, headers, method)[:2], (200, 'none'))
        self.assertEqual(self.request('127.0.0.1', '/assets/')[0], 403)
        self.assertEqual(self.request('127.0.0.1', '/missing')[0], 404)

    def test_html_and_zip_roots_select_loading_mode_without_changing_snapshot(self):
        for method in ['GET', 'HEAD']:
            for prefix in ['', '/zip']:
                status, auth, body = self.request(
                    '127.0.0.1', prefix + '/snapshot/catalog.snapshot.json?refresh=1', method=method)
                self.assertEqual((status, auth), (200, 'none'))
                if method == 'HEAD':
                    self.assertEqual(body, b'')
                    continue
                module = json.loads(body)['modules'][0]
                self.assertEqual(module['webUrl'], self.catalog['modules'][0]['webUrl'])
                if prefix:
                    self.assertEqual(module, self.catalog['modules'][0])
                else:
                    for field in ['downloadUrl', 'size', 'sha256']:
                        self.assertNotIn(field, module)
        self.assertEqual(json.loads(self.catalog_path.read_text(encoding='utf-8')), self.catalog)
        for prefix in ['', '/zip']:
            self.assertEqual(self.request('127.0.0.1', prefix + '/snapshot/app/example/index.html')[2], b'example page')
            self.assertEqual(self.request('127.0.0.1', prefix + '/snapshot/packages/example-20261127.zip')[2], b'example archive')
            self.assertEqual(self.request('127.0.0.1', prefix + '/snapshot/app/')[0], 403)

    def test_zip_root_rejects_catalog_without_packages(self):
        try:
            self.catalog_path.write_text('{"modules":[{"id":"example"}]}', encoding='utf-8')
            self.assertEqual(self.request('127.0.0.1', '/zip/snapshot/catalog.snapshot.json')[0], 503)
            self.assertEqual(self.request('127.0.0.1', '/snapshot/catalog.snapshot.json')[0], 200)
        finally:
            self.catalog_path.write_text(json.dumps(self.catalog), encoding='utf-8')


if __name__ == '__main__':
    unittest.main()
