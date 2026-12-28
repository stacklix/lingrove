"""Serve unpacked debug resources without HTTP caching or compression."""
import argparse
import json
import ipaddress
import socket
import re
import io
from urllib.parse import urlsplit, urlunsplit
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

def local_addresses():
    addresses = []
    # UDP connect selects the outbound interface without sending any packets.
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.connect(('8.8.8.8', 80))
            addresses.append(probe.getsockname()[0])
    except OSError:
        pass
    try:
        addresses.extend(info[4][0] for info in socket.getaddrinfo(
            socket.gethostname(), None, socket.AF_INET, socket.SOCK_STREAM))
    except OSError:
        pass
    return [address for address in dict.fromkeys(addresses)
            if not (ipaddress.ip_address(address).is_loopback
                    or ipaddress.ip_address(address).is_unspecified)]


class DebugHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, directory=None, snapshot_cache=None, **kwargs):
        if snapshot_cache is not None:
            directory = str(active_snapshot(snapshot_cache))
        super().__init__(*args, directory=directory, **kwargs)

    def send_head(self):
        # Each server root supplies the catalog shape understood by the host.
        # Both modes share one completed snapshot, including its HTML and ZIPs.
        url = urlsplit(self.path)
        zipped = url.path == '/zip' or url.path.startswith('/zip/')
        if url.path == '/zip':
            self.send_response(301)
            self.send_header('Location', urlunsplit(('', '', '/zip/', url.query, '')))
            self.send_header('Content-Length', '0')
            self.end_headers()
            return None
        if zipped:
            self.path = urlunsplit(('', '', url.path[len('/zip'):], url.query, ''))
        if urlsplit(self.path).path == '/snapshot/catalog.snapshot.json':
            try:
                catalog = json.loads(Path(self.translate_path(self.path)).read_text(encoding='utf-8'))
                if zipped:
                    if any(not module.get('downloadUrl') for module in catalog['modules']):
                        self.send_error(503, 'ZIP resources unavailable; run npm run build')
                        return None
                else:
                    for module in catalog['modules']:
                        for field in ('downloadUrl', 'size', 'sha256'):
                            module.pop(field, None)
                data = json.dumps(catalog, ensure_ascii=False).encode('utf-8')
            except (OSError, ValueError, KeyError, TypeError):
                self.send_error(503, 'Debug catalog unavailable')
                return None
            self.send_response(200)
            self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            return io.BytesIO(data)
        return super().send_head()

    def list_directory(self, path):
        self.send_error(403, 'Directory listing is disabled')
        return None

    def end_headers(self):
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Lingrove-Debug-Auth', 'none')
        super().end_headers()

def active_snapshot(cache):
    name = (cache / 'current').read_text(encoding='utf-8')
    if not re.fullmatch(r'site-[a-zA-Z0-9]{6}', name):
        raise ValueError('Invalid debug snapshot pointer')
    return cache / name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', type=int, default=8000)
    parser.add_argument('--host', help='Bind to one local address; defaults to the primary LAN address')
    args = parser.parse_args()
    project = Path(__file__).resolve().parent.parent
    cache = project / 'build/debug-site'
    try:
        root = active_snapshot(cache)
        modules = [module['id'] for module in json.loads(
            (root / 'snapshot/catalog.snapshot.json').read_text(encoding='utf-8'))['modules']]
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.error(f'Cannot load debug snapshot: {error}. Run npm run build first')
    if (not isinstance(modules, list) or not modules
            or any(not isinstance(name, str) or not re.fullmatch(r'[a-z0-9][a-z0-9-]{0,63}', name) for name in modules)
            or len(set(modules)) != len(modules)):
        parser.error('modules.json must contain unique module directory names')
    missing = [name for name in modules if not (root / 'snapshot/app' / name / 'index.html').is_file()]
    if missing:
        parser.error(f'Missing built resources for {", ".join(missing)}. Run npm run build first')
    addresses = local_addresses()
    host = args.host or next(iter(addresses), '127.0.0.1')
    with ThreadingHTTPServer((host, args.port), partial(DebugHandler, snapshot_cache=cache)) as server:
        port = server.server_port
        print(f'Serving {root}', flush=True)
        print(f'  本机访问：http://{host}:{port}', flush=True)
        print('  调试服务不校验 Token。', flush=True)
        for address in ([host] if host not in ('0.0.0.0', '::') else addresses):
            print(f'  HTML 调试地址：http://{address}:{port}', flush=True)
            print(f'  ZIP 调试地址：http://{address}:{port}/zip/', flush=True)
        if addresses:
            print('将局域网地址填入 Lingrove 的调试服务器地址，设备需处于同一网络。', flush=True)
        else:
            print(f'未能自动获取局域网 IP，请在网络设置中查看并填写 http://<本机 IP>:{port}。', flush=True)
        for name in modules:
            print(f'  /snapshot/app/{name}/index.html', flush=True)
        server.serve_forever()


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        print('\n调试服务器已停止。', flush=True)
