# Gate HTTP server: SimpleHTTPServer (python 2.6) + byte-range support, so the progressive
# media loader's HTTP-range path (moov/cues at the end of a file, seeking past the downloaded
# window) can be exercised. Plain python -m SimpleHTTPServer ignores Range headers; this
# subclass answers a single "bytes=N-" / "bytes=N-M" request for an existing file with 206 +
# Content-Range and advertises "Accept-Ranges: bytes" on every response. Everything else
# (no Range header, unknown/odd Range, missing file, HEAD, directories) is the stock behaviour.
# A "?slow" query throttles the body (200 or 206) to ~256 KB/s so a download is still running when the page seeks.
import os, re, sys
from SimpleHTTPServer import SimpleHTTPRequestHandler

RANGE_RE = re.compile(r'^bytes=(\d*)-(\d*)$')

class RangeRequestHandler(SimpleHTTPRequestHandler):
    range = None   # (start, endInclusive) for the one request being served, else None

    def end_headers(self):
        # Advertise range support on every response (the loader keys off this on the initial 200).
        self.send_header('Accept-Ranges', 'bytes')
        SimpleHTTPRequestHandler.end_headers(self)

    def do_GET(self):
        rng = RANGE_RE.match(self.headers.get('Range', ''))
        path = self.translate_path(self.path.split('?', 1)[0])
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
                    self.copy_slice(f, last - first + 1)
                    f.close()
                    self.range = None
                    return
        if self.is_slow() and os.path.isfile(path):
            # Throttled whole-file answer (200) so pages can exercise "the download is still in progress".
            total = os.path.getsize(path)
            f = open(path, 'rb')
            self.send_response(200)
            self.send_header('Content-Type', self.guess_type(path))
            self.send_header('Content-Length', str(total))
            self.end_headers()
            self.copy_slice(f, total)
            f.close()
            return
        SimpleHTTPRequestHandler.do_GET(self)

    def is_slow(self):
        # "?slow" on the URL throttles the body to ~256 KB/s (64 KB every 0.25 s).
        return '?' in self.path and 'slow' in self.path.split('?', 1)[1]

    def copy_slice(self, f, remaining):
        import time
        slow = self.is_slow()
        try:
            while remaining > 0:
                chunk = f.read(min(65536, remaining))
                if not chunk: break
                self.wfile.write(chunk); remaining -= len(chunk)
                if slow: time.sleep(0.25)
        except Exception:
            pass   # client dropped the request (the loader cancels superseded range windows)

if __name__ == '__main__':
    import SocketServer
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8642
    SocketServer.ThreadingTCPServer.allow_reuse_address = True
    SocketServer.ThreadingTCPServer(('', port), RangeRequestHandler).serve_forever()
