# -*- coding: utf-8 -*-

# LibreMaps: make Valhalla's turn instructions read like a driver would say them.
#
# Valhalla names a maneuver after the first edge it enters, so a 39 m stretch
# that OpenStreetMap calls "Glorieta de Emilio Castelar" in the middle of the
# Castellana became "Bear left onto Glorieta de Emilio Castelar", shown as a
# turn into the roundabout although the route goes straight on. Here, with
# the edges from Valhalla's trace_attributes for the same shape:
#  - each maneuver is named after the first road it really follows (a run of
#    at least RUN_M metres), and the old name is replaced in its texts;
#  - a slight turn where another drivable road leaves nearby is a fork, so it
#    gets a fork arrow instead of a turn arrow;
#  - a slight turn with no other drivable road to take, staying on the same
#    road, is no choice at all, so it is dropped.
#
# Stdlib only; tests in tests/routefix_check.py.

RUN_M = 100            # a name must last this long to count as "the road"
SLIGHT_DEG = 35        # bigger turns are always kept as they are
FORK_DEG = 60          # another road within this of ours makes it a fork

# Valhalla maneuver types: 8 continue, 9 slight right, 16 slight left,
# 17 becomes (name change), 22 stay straight, 23 stay right, 24 stay left
SLIGHT_TYPES = {8, 9, 16, 17, 22, 23, 24}
FORK_ICON = {"left": "fork-slight-left", "right": "fork-slight-right", "straight": "fork-straight"}
TEXT_KEYS = ("instruction", "verbal_transition_alert_instruction",
             "verbal_pre_transition_instruction", "verbal_succinct_transition_instruction")


def turn(before, after):
    """Signed turn in degrees, -180..180, right positive."""
    return ((after - before + 540) % 360) - 180


def _runs(edges, begin, end):
    """[(name, metres)] of consecutive same-named edges inside shape [begin, end)."""
    runs = []
    for e in edges:
        b, x = e.get("begin_shape_index", -1), e.get("end_shape_index", -1)
        if b < begin or b >= end:
            continue
        names = e.get("names") or []
        name = names[0] if names else ""
        metres = float(e.get("length", 0) or 0) * 1000
        if runs and runs[-1][0] == name:
            runs[-1][1] += metres
        else:
            runs.append([name, metres])
    return runs


def main_name(edges, begin, end):
    """The first named road followed for RUN_M metres, else "" (no clear road:
    keep Valhalla's name, which is at least the street turned into)."""
    for name, metres in _runs(edges, begin, end):
        if name and metres >= RUN_M:
            return name
    return ""


def _edge_into(edges, index):
    """The edge that ends at shape point `index` (where a maneuver begins)."""
    for e in edges:
        if e.get("end_shape_index") == index:
            return e
    return None


def other_way_near(edges, index, heading, limit=FORK_DEG):
    """True if a drivable road other than ours leaves the node at `index`
    within `limit` degrees of the direction we were going."""
    e = _edge_into(edges, index)
    if e is None:
        return True  # unknown: assume a real choice, keep the maneuver
    for x in (e.get("end_node") or {}).get("intersecting_edges") or []:
        if x.get("driveability") not in ("forward", "both"):
            continue
        h = x.get("begin_heading")
        if h is None:
            continue
        if abs(turn(heading, h)) <= limit:
            return True
    return False


def _rename(m, old, new):
    for k in TEXT_KEYS:
        if m.get(k) and old:
            m[k] = m[k].replace(old, new)
    m["street_names"] = [new]
    m.pop("begin_street_names", None)


def refine(maneuvers, edges):
    """Return a cleaned copy of one leg's Valhalla maneuvers (dicts).
    Dropped maneuvers add their time and length to the one before."""
    if not edges or not maneuvers:
        return list(maneuvers)
    out = []
    prev_name = ""
    for i, m in enumerate(maneuvers):
        m = dict(m)
        b, x = m.get("begin_shape_index", 0), m.get("end_shape_index", 0)
        first, last = i == 0, i == len(maneuvers) - 1
        name = main_name(edges, b, x) if not last else ""
        own = (m.get("street_names") or [""])[0]
        if name and own and name != own:
            own_run = sum(r[1] for r in _runs(edges, b, x) if r[0] == own)
            if own_run < RUN_M:
                _rename(m, own, name)
        t = m.get("type")
        bb, ba = m.get("bearing_before"), m.get("bearing_after")
        if (not first and not last and t in SLIGHT_TYPES and bb is not None
                and ba is not None and abs(turn(bb, ba)) < SLIGHT_DEG
                and not m.get("roundabout_exit_count") and not m.get("sign")):
            if not other_way_near(edges, b, bb):
                if out and (not name or name == prev_name):
                    # no other road to take and the same road: say nothing
                    p = out[-1]
                    p["time"] = float(p.get("time", 0)) + float(m.get("time", 0))
                    p["length"] = float(p.get("length", 0)) + float(m.get("length", 0))
                    p["end_shape_index"] = x
                    p.pop("verbal_post_transition_instruction", None)
                    continue
            elif t in (9, 16):
                # a real fork, worded by Valhalla as a bend: draw it as a fork
                d = turn(bb, ba)
                m["_icon"] = FORK_ICON["right" if d > 0 else "left"]
        out.append(m)
        if name:
            prev_name = name
    return out
