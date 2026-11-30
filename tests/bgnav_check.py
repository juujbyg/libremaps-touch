"""Navigation keeps its GPS on in the background (screen off, another app in front).
Pure Maps turned positioning off as soon as the app left the front, so on Ubuntu Touch
directions froze until the app came back. LibreMaps keeps it on while navigating
("Prevent sleep" = "When navigating"), and switches older saved "Never" values once.
No internet, no phone. Usage: python3 -I tests/bgnav_check.py"""
import os, re, sys, types

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.join(os.path.dirname(HERE), "overlay", "share", "pure-maps.jonnius")

# config.py needs the poor package and pyotherside; stub just what it touches at import
poor = types.ModuleType("poor"); poor.__path__ = [os.path.join(PKG, "poor")]
poor.AttrDict = dict
sys.modules["poor"] = poor
sys.modules["pyotherside"] = types.ModuleType("pyotherside")
from poor import config  # noqa: E402

fails = 0
def check(name, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    if not ok: fails += 1

check("new installs default to When navigating",
      config.DEFAULTS["keep_alive_background"] == "navigating")

m = config.ConfigurationStore._migrate
old = {"version": "2.0", "keep_alive_background": "never"}
new = m(None, old)
check("saved Never from before becomes When navigating",
      new["keep_alive_background"] == "navigating")
check("the switch is recorded", new.get("libremaps_bg_nav") is True)
check("the saved file itself isn't changed in place", old["keep_alive_background"] == "never")

again = m(None, {"version": "2.0", "keep_alive_background": "never", "libremaps_bg_nav": True})
check("a Never chosen after the switch is kept", again["keep_alive_background"] == "never")
always = m(None, {"version": "2.0", "keep_alive_background": "always"})
check("Always is kept", always["keep_alive_background"] == "always")
check("the marker is saved with the other options", "libremaps_bg_nav" in config.DEFAULTS)

qml = open(os.path.join(PKG, "qml", "PositionSource.qml"), encoding="utf-8").read()
active = re.search(r"^\s*active:\s*(.+)$", qml, re.M).group(1)
check("GPS stays on in the background when Prevent sleep applies",
      "app.keepAliveBackground" in active and "app.running" in active)

# Lomiri's position plugin (lomiri-location-service, core_geo_position_info_source.cpp)
# stops updates itself when the app goes Inactive; startUpdates() isn't blocked, so the
# app has to ask again after leaving the front
check("GPS updates are asked for again after leaving the front",
      "!_restart" in active and "_restart = true" in qml and "Qt.application" in qml)

# with the screen off the 30/s car animation is wasted work (15% of a core measured
# on the phone): one jump per fix instead
cam = open(os.path.join(PKG, "qml", "DriveCamera.qml"), encoding="utf-8").read()
check("the car animation stops while the app isn't visible",
      "if (!app.running) ticker.stop();" in cam and "app.running && !ticker.running" in cam)

print("all passed" if not fails else "%d failure(s)" % fails)
sys.exit(1 if fails else 0)
