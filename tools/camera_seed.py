"""Build poor/cameras_es.json: Spain's fixed speed cameras from OpenStreetMap
(ODbL), so LibreMaps warns about them at once and with no connection.

Usage: python3 -I tools/camera_seed.py [overpass-reply.json]
Without a file it asks overpass-api.de once (one query, about 0.5 MB).
"""
import calendar, json, os, sys, time, types, urllib.parse, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.join(os.path.dirname(HERE), "overlay", "share", "pure-maps.jonnius")
poor = types.ModuleType("poor"); poor.__path__ = [os.path.join(PKG, "poor")]
sys.modules["poor"] = poor
from poor import cameras  # noqa: E402

QUERY = ('[out:json][timeout:180];area["ISO3166-1"="ES"][admin_level=2]->.es;'
         'node["highway"="speed_camera"](area.es);out;')
# mainland, Balearics, Canaries, Ceuta and Melilla
COVERS = [27.5, -18.5, 44.0, 4.5]

if len(sys.argv) > 1:
    with open(sys.argv[1], encoding="utf-8") as f:
        data = json.load(f)
else:
    req = urllib.request.Request("https://overpass-api.de/api/interpreter",
                                 data=urllib.parse.urlencode({"data": QUERY}).encode(),
                                 headers={"User-Agent": cameras.USER_AGENT})
    with urllib.request.urlopen(req, timeout=240) as r:
        data = json.loads(r.read().decode("utf-8"))

cams = cameras.parse_overpass(data)
cams = [[round(c[0], 5), round(c[1], 5), c[2], c[3]] for c in cams]
cams.sort()
stamp = (data.get("osm3s") or {}).get("timestamp_osm_base", "")
try:
    t = calendar.timegm(time.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ"))
except ValueError:
    t = time.time()
out = os.path.join(PKG, "poor", "cameras_es.json")
with open(out, "w", encoding="utf-8") as f:
    json.dump({"source": "OpenStreetMap contributors, ODbL", "osm_base": stamp, "t": int(t),
               "covers": COVERS, "cameras": cams}, f, separators=(",", ":"))
print("%d cameras, OSM data of %s, %d bytes -> %s" % (len(cams), stamp, os.path.getsize(out), out))
