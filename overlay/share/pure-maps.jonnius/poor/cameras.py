# -*- coding: utf-8 -*-

# LibreMaps: fixed speed cameras from OpenStreetMap, kept on the phone.
#
# Cameras come from Overpass by quarter-degree cell and are cached for
# FRESH_DAYS. The public Overpass servers often fail from the phone, so a
# cell that can't be refreshed keeps its old copy, and Spain ships with a
# snapshot (cameras_es.json, made by maps/tools/camera_seed.py), so cameras
# there work at once and with no connection. OSM data, ODbL.
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.

"""Speed cameras around a list of points."""

import json
import math
import os
import threading
import time
import urllib.parse
import urllib.request

import poor
from poor import netlimit

__all__ = ("cells_for", "find", "request", "parse_overpass")

CELL = 0.25                  # degrees
FRESH_DAYS = 30
MAX_CELLS = 120              # per request; a 600 km route touches ~60
BATCH = 30                   # cells per Overpass query
REPLY_CAP = 8 << 20
USER_AGENT = "LibreMaps (open source maps for Ubuntu Touch)"
OVERPASS = ("https://overpass.kumi.systems/api/interpreter",
            "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
            "https://overpass-api.de/api/interpreter")
SEED = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cameras_es.json")

_lock = threading.Lock()
_seed = {}
_seed_loaded = [False]
_failed_at = [0.0]           # when Overpass last failed entirely
RETRY_AFTER = 600            # s before trying it again


def _dir():
    return os.path.join(poor.CACHE_HOME_DIR, "cameras")


def cell_of(lat, lon):
    return (int(math.floor(lat / CELL)), int(math.floor(lon / CELL)))


def cells_for(points, pad_m=300):
    """Cells covering [lon, lat] points, each padded by pad_m metres."""
    out = []
    seen = set()
    for p in points:
        lon, lat = float(p[0]), float(p[1])
        dlat = pad_m / 111320.0
        dlon = pad_m / (111320.0 * max(0.1, math.cos(math.radians(lat))))
        for a in (lat - dlat, lat + dlat):
            for o in (lon - dlon, lon + dlon):
                c = cell_of(a, o)
                if c not in seen:
                    seen.add(c)
                    out.append(c)
    return out


def _bbox(c):
    s, w = c[0] * CELL, c[1] * CELL
    return s, w, s + CELL, w + CELL


def _direction(tags):
    """Facing direction in degrees, or -1 (any)."""
    d = (tags.get("direction") or "").strip().lower()
    names = {"n": 0, "ne": 45, "e": 90, "se": 135, "s": 180, "sw": 225, "w": 270, "nw": 315}
    if d in names:
        return names[d]
    try:
        v = float(d)
        return int(v) % 360 if math.isfinite(v) else -1
    except ValueError:
        return -1


def _maxspeed(tags):
    try:
        v = int(str(tags.get("maxspeed", "")).split()[0])
        return v if 0 < v < 200 else 0
    except (ValueError, IndexError):
        return 0


def parse_overpass(data):
    """[[lat, lon, maxspeed, direction]] from an Overpass JSON reply."""
    out = []
    for e in (data or {}).get("elements") or []:
        if not isinstance(e, dict):
            continue
        lat, lon = e.get("lat"), e.get("lon")
        if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
            continue
        if not (-90 <= lat <= 90 and -180 <= lon <= 180):
            continue
        tags = e.get("tags") if isinstance(e.get("tags"), dict) else {}
        out.append([round(lat, 6), round(lon, 6), _maxspeed(tags), _direction(tags)])
    return out


def _load_seed():
    if _seed_loaded[0]:
        return
    _seed_loaded[0] = True
    try:
        with open(SEED, encoding="utf-8") as f:
            data = json.load(f)
        for cam in data.get("cameras") or []:
            _seed.setdefault(cell_of(cam[0], cam[1]), []).append(cam)
        _seed["covers"] = data.get("covers")  # [s, w, n, e]
        _seed["t"] = float(data.get("t", 0))
    except Exception as error:
        print("Cameras: no snapshot: %s" % error)


def _seed_covers(c):
    b = _seed.get("covers")
    if not b:
        return False
    s, w, n, e = _bbox(c)
    return s >= b[0] and w >= b[1] and n <= b[2] and e <= b[3]


def _path(c):
    return os.path.join(_dir(), "%d_%d.json" % c)


def _read_cell(c):
    """(cameras, fetched_at) from the cache, or (None, 0)."""
    try:
        with open(_path(c), encoding="utf-8") as f:
            d = json.load(f)
        return d["cams"], float(d["t"])
    except Exception:
        return None, 0


def _write_cell(c, cams):
    try:
        os.makedirs(_dir(), exist_ok=True)
        tmp = _path(c) + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"t": time.time(), "cams": cams}, f)
        os.replace(tmp, _path(c))
    except Exception as error:
        print("Cameras: can't save cell: %s" % error)


def _fetch(cells):
    """Cameras for these cells from Overpass: {cell: [...]}, or None."""
    parts = "".join('node["highway"="speed_camera"](%.4f,%.4f,%.4f,%.4f);' % _bbox(c) for c in cells)
    q = "[out:json][timeout:25];(%s);out;" % parts
    body = urllib.parse.urlencode({"data": q}).encode()
    for url in OVERPASS:
        try:
            req = urllib.request.Request(url, data=body, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=30) as r:
                data = netlimit.json_loads(netlimit.read_capped(r, REPLY_CAP))
            out = {c: [] for c in cells}
            for cam in parse_overpass(data):
                c = cell_of(cam[0], cam[1])
                if c in out:
                    out[c].append(cam)
            return out
        except Exception as error:
            print("Cameras: %s: %s" % (url, error))
            continue
    return None


def find(points, fetch=True, now=None):
    """Cameras near the given [lon, lat] points (a route or a position):
    [[lat, lon, maxspeed, direction]]. Uses the cache and the snapshot;
    refreshes old or missing cells from Overpass when `fetch`."""
    now = time.time() if now is None else now
    _load_seed()
    cells = cells_for(points)[:MAX_CELLS]
    result, stale = {}, []
    for c in cells:
        cams, t = _read_cell(c)
        if cams is not None:
            result[c] = cams
            if now - t > FRESH_DAYS * 86400:
                stale.append(c)
        elif _seed_covers(c):
            result[c] = _seed.get(c, [])
            if now - _seed.get("t", 0) > FRESH_DAYS * 86400:
                stale.append(c)   # an old snapshot: use it, but get a newer copy
        else:
            stale.append(c)
    if fetch and stale and now - _failed_at[0] > RETRY_AFTER:
        for i in range(0, len(stale), BATCH):
            got = _fetch(stale[i:i+BATCH])
            if got is None:
                _failed_at[0] = now
                break   # Overpass is down: keep what we have
            for c, cams in got.items():
                _write_cell(c, cams)
                result[c] = cams
    out = []
    for c in cells:
        out.extend(result.get(c, []))
    return out


def request(key, points):
    """find() on a thread, answered with a "cameras.ready" event: first
    with what is on the phone, then again if Overpass added anything."""
    def send(cams):
        try:
            import pyotherside
            pyotherside.send("cameras.ready", key, cams)
        except Exception:
            pass

    def work():
        try:
            local = find(points, fetch=False)
            send(local)
            with _lock:
                fresh = find(points, fetch=True)
            if fresh != local:
                send(fresh)
        except Exception as error:
            print("Cameras failed: %s" % error)
    threading.Thread(target=work, daemon=True).start()
