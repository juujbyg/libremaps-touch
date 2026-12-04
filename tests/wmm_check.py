"""The bundled World Magnetic Model must be WMM2025 and reproduce NOAA's official test values.
Fixture: NOAA NCEI WMM2025_TEST_VALUES.txt (US Government work)."""
import datetime, os, sys
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(here)
share = os.path.join("share", "pure-maps.jonnius", "poor")
# the geomag code comes from the stock package (orig/, not in git); the data file is our overlay copy
sys.path.insert(0, os.path.join(root, "orig", share))
from geomag import WorldMagneticModel

cof = os.path.join(root, "overlay", share, "geomag", "model_data", "WMM.COF")
head = open(cof).readline().split()
fails = 0
if head[:2] != ["2025.0", "WMM-2025"]:
    print("FAIL header", head); fails += 1
m = WorldMagneticModel(cof)
rows = [l.split() for l in open(os.path.join(here, "fixtures", "WMM2025_TEST_VALUES.txt"))
        if l.strip() and not l.startswith("#")]
worst = 0.0
for r in rows:
    y, alt, lat, lon, decl = float(r[0]), float(r[1]), float(r[2]), float(r[3]), float(r[10])
    yr = int(y)
    d = datetime.date(yr, 1, 1) + datetime.timedelta(days=round((y - yr) * 365))
    worst = max(worst, abs(m.calc_mag_field(lat, lon, alt, d, "km").declination - decl))
if worst > 0.05:
    print("FAIL declination differs from NOAA by", worst); fails += 1
print("wmm: %d NOAA test points, max declination diff %.3f deg, %s" % (len(rows), worst, "FAIL" if fails else "ok"))
sys.exit(1 if fails else 0)
