# Gate HTTP server: SimpleHTTPServer (python 2.6) + byte-range support, so the progressive
# media loader's HTTP-range path (moov/cues at the end of a file, seeking past the downloaded
# window) can be exercised. Plain python -m SimpleHTTPServer ignores Range headers; this
# subclass answers a single "bytes=N-" / "bytes=N-M" request for an existing file with 206 +
# Content-Range and advertises "Accept-Ranges: bytes" on every response. Everything else
# (no Range header, unknown/odd Range, missing file, HEAD, directories) is the stock behaviour.
# A "?slow" query throttles the body (200 or 206) to ~256 KB/s so a download is still running when the page seeks.
# A "?name=X" query (combinable: "file.mp4?slow&name=X") makes the server append every request for X to an in-memory
# log: {"range": Range header or "", "status": 200/206, "sent": bytes written, "len": body length, "done": whether the
# whole body was written}. "done" is false when the client dropped the connection (the loader suspending a download).
# "/__log?name=X" answers the log as JSON, "/__reset" clears every log (page 99).
# A "?trunc1" query answers the FIRST request for that file with the full Content-Length but only 1 body byte, then
# closes the connection (what Akamai does to Apple HLS segments now and then); later requests are served normally.
# "/__reset" re-arms it (page 112). "?hang1" is the same, except that the connection is then held open, silent, for
# 25 s (headers and one byte, then nothing: page 113).
import os, re, sys, json, threading, time
from SimpleHTTPServer import SimpleHTTPRequestHandler
from urlparse import urlparse, parse_qs

RANGE_RE = re.compile(r'^bytes=(\d*)-(\d*)$')
LOGS = {}
TRUNCATED = set()
LOG_LOCK = threading.Lock()

def query_name(path):
    qs = parse_qs(urlparse(path).query)
    values = qs.get('name', [])
    return values[0] if values else None

class RangeRequestHandler(SimpleHTTPRequestHandler):
    range = None   # (start, endInclusive) for the one request being served, else None

    def log_entry(self, name):
        entry = {'range': self.headers.get('Range', '') or '', 'status': None, 'sent': 0, 'len': 0, 'done': False}
        with LOG_LOCK:
            LOGS.setdefault(name, []).append(entry)
        return entry

    def end_headers(self):
        # Advertise range support on every response (the loader keys off this on the initial 200).
        self.send_header('Accept-Ranges', 'bytes')
        # "?cache" marks the response cacheable like a CDN does (NYT vp.nyt.com), to catch a cached 206 body being
        # handed back for a later Range request of the same URL (page 104).
        if '?' in self.path and 'cache' in self.path.split('?', 1)[1]:
            self.send_header('Cache-Control', 'public, max-age=3600')
        SimpleHTTPRequestHandler.end_headers(self)

    def do_GET(self):
        rng = RANGE_RE.match(self.headers.get('Range', ''))
        path = self.translate_path(self.path.split('?', 1)[0])
        route = self.path.lstrip('/')
        if route.startswith('__log'):
            qs = parse_qs(urlparse(self.path).query)
            key = qs.get('name', [''])[0]
            with LOG_LOCK:
                body = json.dumps(LOGS.get(key, []))
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            self.wfile.write(body)
            return
        if route.startswith('__reset'):
            with LOG_LOCK:
                LOGS.clear()
                TRUNCATED.clear()
            self.send_response(200)
            self.send_header('Content-Type', 'text/plain')
            self.send_header('Content-Length', '2')
            self.end_headers()
            self.wfile.write('ok')
            return
        name = query_name(self.path)
        entry = None
        if name and os.path.isfile(path):
            entry = self.log_entry(name)
        if rng and os.path.isfile(path):
            total = os.path.getsize(path)
            start, end = rng.group(1), rng.group(2)
            if start:   # "N-" or "N-M": suffix "(-N)" form is left to the stock 200 path
                first = int(start)
                last = min(int(end), total - 1) if end else total - 1
                if first < total and first <= last:
                    self.range = (first, last)
                    f = open(path, 'rb'); f.seek(first)
                    self.send_response(206)
                    self.send_header('Content-Type', self.guess_type(path))
                    self.send_header('Content-Range', 'bytes %d-%d/%d' % (first, last, total))
                    self.send_header('Content-Length', str(last - first + 1))
                    self.end_headers()
                    self.copy_slice(f, last - first + 1, entry)
                    f.close()
                    self.range = None
                    return
        if (self.is_trunc1() or self.is_hang1()) and os.path.isfile(path):
            with LOG_LOCK:
                first_time = path not in TRUNCATED
                TRUNCATED.add(path)
            if first_time:
                f = open(path, 'rb')
                self.send_response(200)
                self.send_header('Content-Type', self.guess_type(path))
                self.send_header('Content-Length', str(os.path.getsize(path)))
                self.end_headers()
                self.wfile.write(f.read(1)); self.wfile.flush()
                f.close()
                if self.is_hang1():
                    time.sleep(25)
                self.close_connection = 1
                return
        if (self.is_slow() or entry is not None) and os.path.isfile(path):
            # Throttled whole-file answer (200) so pages can exercise "the download is still in progress".
            # Named requests (page 99) take this path too so that the request log sees the bytes actually written.
            total = os.path.getsize(path)
            f = open(path, 'rb')
            self.send_response(200)
            self.send_header('Content-Type', self.guess_type(path))
            self.send_header('Content-Length', str(total))
            self.end_headers()
            self.copy_slice(f, total, entry)
            f.close()
            return
        SimpleHTTPRequestHandler.do_GET(self)

    def is_hang1(self):
        return '?' in self.path and 'hang1' in self.path.split('?', 1)[1]

    def is_trunc1(self):
        return '?' in self.path and 'trunc1' in self.path.split('?', 1)[1]

    def is_slow(self):
        # "?slow" on the URL throttles the body to ~256 KB/s (64 KB every 0.25 s).
        return '?' in self.path and 'slow' in self.path.split('?', 1)[1]

    def copy_slice(self, f, remaining, entry):
        # entry (page 99 request log) is updated in place: status/len at start, sent/done as the body goes out.
        slow = self.is_slow()
        if entry is not None:
            entry['status'] = 206 if self.range else 200
            entry['len'] = remaining
        try:
            while remaining > 0:
                chunk = f.read(min(65536, remaining))
                if not chunk: break
                self.wfile.write(chunk); remaining -= len(chunk)
                if entry is not None:
                    entry['sent'] = entry['len'] - remaining
                if slow: time.sleep(0.25)
            if entry is not None and remaining <= 0:
                entry['done'] = True
        except Exception:
            pass   # client dropped the request (the loader cancels superseded range windows): entry stays done=false

if __name__ == '__main__':
    import SocketServer
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8642
    SocketServer.ThreadingTCPServer.allow_reuse_address = True
    SocketServer.ThreadingTCPServer(('', port), RangeRequestHandler).serve_forever()
