"""Turn instructions cleanup (poor/routefix.py). No internet.
Fixture: Valhalla's real reply for Puerta del Sol to Chamartin (route plus
trace_attributes), where a 39 m edge named "Glorieta de Emilio Castelar"
made the app show a turn into the roundabout on a straight road.
Usage: python3 -I tests/routefix_check.py"""
import json, os, sys, types

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.join(os.path.dirname(HERE), "overlay", "share", "pure-maps.jonnius")
poor = types.ModuleType("poor"); poor.__path__ = [os.path.join(PKG, "poor")]
sys.modules["poor"] = poor
from poor import routefix  # noqa: E402

fails = 0


def check(what, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        fails += 1


with open(os.path.join(HERE, "fixtures", "valhalla_sol_chamartin.json"), encoding="utf-8") as f:
    fx = json.load(f)
raw, edges = fx["maneuvers"], fx["edges"]
out = routefix.refine(raw, edges)
texts = [m["instruction"] for m in out]

check("no instruction names the roundabout", not any("Emilio Castelar" in t for t in texts))
check("the plaza edge no longer names the long drive up Recoletos",
      any(t == "Turn left onto Paseo de Recoletos." for t in texts))
bear = [m for m in out if m["type"] == 16]
check("the bend at the roundabout is still there (it is a real fork)", len(bear) == 1)
check("...drawn as a fork, not a turn", bear and bear[0].get("_icon") == "fork-slight-left")
check("...and names the Castellana", bear and bear[0]["street_names"] == ["Paseo de la Castellana"])
check("...in every spoken text too",
      bear and not any("Emilio" in bear[0][k] for k in routefix.TEXT_KEYS if bear[0].get(k))
      and "Castellana" in bear[0]["verbal_pre_transition_instruction"])
check("the keep right onto the central lanes stays (real fork)",
      any(t == "Keep right to take Paseo de la Castellana." for t in texts))
check("total time is kept", abs(sum(m["time"] for m in out) - sum(m["time"] for m in raw)) < 1e-6)
check("first and last maneuver untouched", out[0] == raw[0] and out[-1]["type"] == raw[-1]["type"])
check("input not modified", raw[6]["street_names"] == ["Glorieta de Emilio Castelar"])
check("no edges: unchanged", routefix.refine(raw, []) == raw)

# A made-up bend with no other road to take, on the same road: dropped.
road = lambda b, x, name, metres, inter=None: dict(
    begin_shape_index=b, end_shape_index=x, names=[name], length=metres / 1000,
    end_node={"intersecting_edges": inter or []})
e2 = [road(0, 5, "Calle Mayor", 300), road(5, 6, "Calle Mayor", 40, [
          {"driveability": "forward", "begin_heading": 90}]),       # a side street at 90 deg
      road(6, 10, "Calle Mayor", 400), road(10, 12, "Calle Mayor", 100)]
m2 = [dict(type=1, instruction="Drive north on Calle Mayor.", street_names=["Calle Mayor"],
           begin_shape_index=0, end_shape_index=6, time=30, length=0.34),
      dict(type=16, instruction="Bear left onto Calle Mayor.", street_names=["Calle Mayor"],
           bearing_before=0, bearing_after=345, begin_shape_index=6, end_shape_index=10,
           time=40, length=0.4),
      dict(type=4, instruction="You have arrived.", begin_shape_index=12, end_shape_index=12,
           time=0, length=0)]
o2 = routefix.refine(m2, e2)
check("a bend with no choice on the same road is dropped", [m["type"] for m in o2] == [1, 4])
check("...and its time goes to the maneuver before", o2[0]["time"] == 70)

# Same bend, but a drivable road also leaves 20 deg to the right: a fork, kept.
e3 = [dict(e) for e in e2]
e3[1] = road(5, 6, "Calle Mayor", 40, [{"driveability": "forward", "begin_heading": 20}])
o3 = routefix.refine(m2, e3)
check("a bend with another road close by is kept as a fork",
      [m["type"] for m in o3] == [1, 16, 4] and o3[1]["_icon"] == "fork-slight-left")

# A one-way road leaving nearby that can't be entered doesn't make a fork.
e4 = [dict(e) for e in e2]
e4[1] = road(5, 6, "Calle Mayor", 40, [{"driveability": "backward", "begin_heading": 20}])
check("a road we can't drive into is no choice", [m["type"] for m in routefix.refine(m2, e4)] == [1, 4])

# A real turn (60 deg) is never dropped, even with no other road.
m5 = [dict(m) for m in m2]
m5[1] = dict(m2[1], type=15, bearing_after=300, instruction="Turn left onto Calle Mayor.")
check("a real turn is kept", [m["type"] for m in routefix.refine(m5, e2)] == [1, 15, 4])

# A short street, then unnamed road, then a short other street (seen at
# Chamartin): no road lasts RUN_M, so Valhalla's name stays.
e6 = [road(0, 5, "Calle Mayor", 300), road(5, 6, "Calle Corta", 16),
      dict(begin_shape_index=6, end_shape_index=8, names=[], length=0.151),
      road(8, 10, "Calle Otra", 62)]
m6 = [m2[0], dict(type=10, instruction="Turn right onto Calle Corta.", street_names=["Calle Corta"],
                  bearing_before=0, bearing_after=90, begin_shape_index=5, end_shape_index=10,
                  time=40, length=0.229), m2[2]]
check("no long road in the maneuver: name kept",
      routefix.refine(m6, e6)[1]["instruction"] == "Turn right onto Calle Corta.")

print("FAILED: %d" % fails if fails else "all passed")
sys.exit(1 if fails else 0)
