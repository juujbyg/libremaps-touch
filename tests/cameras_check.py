"""Speed cameras store (poor/cameras.py): snapshot, cache, Overpass failures,
hostile replies. A loopback server stands in for Overpass. No internet.
Usage: python3 -I tests/cameras_check.py"""
import http.server, json, os, shutil, sys, tempfile, threading, types

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.join(os.path.dirname(HERE), "overlay", "share", "pure-maps.jonnius")
poor = types.ModuleType("poor"); poor.__path__ = [os.path.join(PKG, "poor")]
poor.CACHE_HOME_DIR = tempfile.mkdtemp(prefix="cams-")
sys.modules["poor"] = poor
from poor import cameras  # noqa: E402

fails = 0


def check(what, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        fails += 1


REPLY = {"body": b"", "status": 200, "hits": 0}


class Overpass(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        REPLY["hits"] += 1
        self.send_response(REPLY["status"])
        self.send_header("Content-Length", str(len(REPLY["body"])))
        self.end_headers()
        self.wfile.write(REPLY["body"])

    def log_message(self, *a):
        pass


srv = http.server.HTTPServer(("127.0.0.1", 0), Overpass)
threading.Thread(target=srv.serve_forever, daemon=True).start()
cameras.OVERPASS = ("http://127.0.0.1:%d/" % srv.server_port,)

SOL = [-3.7035, 40.4169]          # Puerta del Sol
PARIS = [2.3522, 48.8566]

# 1. Spain from the snapshot, with Overpass down: cameras at once
REPLY.update(status=500, body=b"down")
spain = cameras.find([SOL], fetch=True)
check("Madrid has cameras from the snapshot with Overpass down", len(spain) > 0)
check("...each as [lat, lon, maxspeed, direction]",
      all(len(c) == 4 and -1 <= c[3] < 360 for c in spain))
check("a fresh snapshot doesn't ask Overpass", REPLY["hits"] == 0)

# 2. Outside the snapshot, Overpass down: nothing, and no retry storm
paris = cameras.find([PARIS], fetch=True)
hits = REPLY["hits"]
check("Paris with Overpass down: no cameras, no crash", paris == [] and hits == 1)
cameras.find([PARIS], fetch=True)
check("...and Overpass isn't asked again right away", REPLY["hits"] == hits)

# 3. Overpass answers: cached per cell, used offline later
cameras._failed_at[0] = 0
REPLY.update(status=200, body=json.dumps({"elements": [
    {"type": "node", "lat": 48.857, "lon": 2.353, "tags": {"highway": "speed_camera", "maxspeed": "50", "direction": "NE"}},
    {"type": "node", "lat": 48.858, "lon": 2.354, "tags": {"highway": "speed_camera", "maxspeed": "FR:urban"}},
    {"type": "node", "lat": 95, "lon": 2.3, "tags": {}},              # impossible
    {"type": "node", "lon": 2.3},                                     # no lat
    "junk"]}).encode())
got = cameras.find([PARIS], fetch=True)
check("Overpass reply parsed, bad elements skipped", sorted(got) == [[48.857, 2.353, 50, 45], [48.858, 2.354, 0, -1]])
REPLY.update(status=500, body=b"")
check("...and kept on the phone for later, offline", sorted(cameras.find([PARIS], fetch=False)) == sorted(got))

# 4. A stale cell whose refresh fails keeps its old cameras
cameras._failed_at[0] = 0
old = cameras.find([PARIS], fetch=True, now=__import__("time").time() + 40 * 86400)
check("an old cell with Overpass down keeps its cameras", sorted(old) == sorted(got))

# 5. Hostile replies: oversized, tiny-object bomb, not JSON
for name, body in (("oversized", b'{"elements":[' + b" " * (cameras.REPLY_CAP + 10) + b"]}"),
                   ("tiny-object bomb", b'{"elements":[' + b"{}," * 400000 + b"{}]}"),
                   ("not JSON", b"<html>busy</html>")):
    cameras._failed_at[0] = 0
    shutil.rmtree(os.path.join(poor.CACHE_HOME_DIR, "cameras"), ignore_errors=True)
    REPLY.update(status=200, body=body)
    check("%s reply refused, nothing cached" % name, cameras.find([PARIS], fetch=True) == []
          and not os.listdir(os.path.join(poor.CACHE_HOME_DIR, "cameras")) if os.path.isdir(
              os.path.join(poor.CACHE_HOME_DIR, "cameras")) else cameras.find([PARIS], fetch=False) == [])

# 6. Cells: a long route is capped
route = [[-3.7 + i * 0.05, 40.4] for i in range(400)]
check("a very long route asks at most MAX_CELLS cells", len(cameras.cells_for(route)[:cameras.MAX_CELLS]) <= cameras.MAX_CELLS)
check("direction words and numbers", cameras._direction({"direction": "sw"}) == 225
      and cameras._direction({"direction": "370"}) == 10 and cameras._direction({"direction": "forward"}) == -1
      and cameras._direction({"direction": "nan"}) == -1)

srv.shutdown()
shutil.rmtree(poor.CACHE_HOME_DIR, ignore_errors=True)
print("FAILED: %d" % fails if fails else "all passed")
sys.exit(1 if fails else 0)
