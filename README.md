# LibreMaps for Ubuntu Touch

Private maps and navigation for Ubuntu Touch: walking, cycling, driving, buses and metro.
There's no account, no ads and no analytics, and it needs no API keys.

LibreMaps is a fork of [Pure Maps](https://github.com/rinigus/pure-maps) 3.5.0 by Rinigus,
Osmo Salomaa and contributors, and of its Ubuntu Touch port by Jonatan Hatakeyama
(`pure-maps.jonnius`). Get it from the [OpenStore](https://open-store.io/app/libremaps.juujbyg).

## What it adds

- OpenStreetMap-style day and night maps built from OpenFreeMap (`build_styles.py`)
- One search bar with shortcut chips (food, coffee, fuel, pharmacy, parking)
- One router for every mode: Valhalla for walk, bike, car, scooter and taxi, and
  Transitous for public transport (`routers/libremaps.py`)
- A keyless "nearby" guide that uses Overpass, with Photon as a fallback (`guides/libremaps.py`)
- Offline maps anywhere: save the area on screen (`poor/offline.py`, `qml/OfflinePage.qml`,
  `qml/OfflinePicker.qml`), then search (`poor/offline_search.py`) and get car, bike and walking
  routes (`poor/offline_route.py`) without a connection, from indexes built on the phone
  (`poor/offline_index.py`)
- Alternative routes with their arrival times, a Waze-style driving screen, place cards with
  opening hours and fuel prices (`poor/placeinfo.py`, `poor/fuelprices.py`), and Light, Dark and
  Auto themes. Fuel prices come from each country's open data: Spain, France, Italy, Portugal,
  Austria, Slovenia and Mexico so far
- Smooth driving like Waze (`qml/DriveCamera.qml`): about 30 times a second the car is moved
  along the route between GPS fixes, kept on the route line, and the map turns with the road;
  it stops redrawing when the car stands still. While navigating the roads turn plain and the
  route as wide as a road, and shops and bus stops are hidden (`qml/DriveStyle.qml`)
- Clearer turn instructions (`poor/routefix.py`): Valhalla names a turn after the first piece of
  road it enters, so a 40 m stretch in the middle of a junction could make a straight road read
  "Bear left onto Glorieta de Emilio Castelar". Each instruction is now named after the road
  actually driven, bends at a real fork get a fork arrow, and bends where there is nothing else
  to take are dropped
- Speed limits and fixed speed cameras from OpenStreetMap (`qml/RoadWatch.qml`,
  `poor/cameras.py`). Cameras are kept on the phone for a month and Spain's ship with the app, so
  they work when Overpass is down and with no connection. A chime comes before each spoken
  warning, and a beep when going over the limit or nearing a camera too fast (`poor/chimes.py`)
- Traffic alerts: official incidents from Spain (DGT), France (Bison Futé) and Germany (Autobahn
  API), and police, accidents, hazards,
  closed roads, jams and mobile cameras reported by other drivers through Nostr relays
  (`poor/alerts.py`, `poor/nostr.py`, `qml/Alerts.qml`). Reports are anonymous: each one is
  signed with a fresh one-use key and carries only the spot, the direction and the time.
  They expire on their own (30 minutes to 3 hours), and drivers passing by can confirm or
  dismiss them.
- An approximate position until the first GPS fix, so routing works right away (`qml/ApproxLocation.qml`)

## Outside services

These are contacted only when you use the feature that needs them:
OpenFreeMap (map tiles and offline downloads), Photon (search and places nearby),
Nominatim at openstreetmap.org (place details, names of saved areas, and places nearby when Photon
finds nothing), Valhalla at openstreetmap.de (routes, the roads along them for clearer
instructions, and speed limits), Transitous (public transport), Overpass (speed cameras by area
of about 25 km, at most once a month per area and never for Spain until the shipped list is a
month old; places nearby and opening hours), Spain's Ministry for
Ecological Transition (fuel prices, one province at a time), ipwho.is (rough position before the
first GPS fix), the DGT's open data feed at nap.dgt.es (official traffic incidents in Spain) and the
Nostr relays relay.damus.io, nos.lol, relay.primal.net and offchain.pub (drivers' reports, read by
area and published when you report).

Fuel prices and official incidents in other countries, each from the country's own open data:
prix-carburants at data.economie.gouv.fr (France, asked about a ~10 km area around the station),
Bison Futé at tipi.bison-fute.gouv.fr (France, incidents, whole feed), the Autobahn API at
verkehr.autobahn.de (Germany, asked only about the motorways near the route), MIMIT at
mimit.gov.it (Italy, whole country), DGEG at precoscombustiveis.dgeg.gov.pt (Portugal, whole
country), E-Control at api.e-control.at (Austria, ~1 km area; it only publishes the cheaper
stations), goriva.si (Slovenia, ~5 km area) and Mexico's Comisión Nacional de Energía at
publicacionexterna.azurewebsites.net (whole country). The app's About page lists them too.

### Adding a country

If your country publishes fuel prices or traffic incidents as open data with no key, it can be
added. Fuel: one fetch function in `poor/fuelprices.py` plus a line in `COUNTRIES`, and a sample
reply in `tests/fuelprices_check.py`. Incidents: a reader in `poor/alerts.py` (DATEX II feeds can
reuse `_parse_datex`) and a sample in `tests/official_alerts_check.py`. Open an issue with a link
to the data, or a pull request.

## API keys

LibreMaps ships no API keys (`poor/apikeys.py` is empty). Providers that need a key, such as
HERE, Mapbox, MapTiler or Foursquare, show "API key missing" until you enter your own key in
Preferences.

## How it's built

LibreMaps changes only QML, Python and data files. It reuses the native parts of the stock
package, which is built from the unmodified Pure Maps 3.5.0 sources:

1. Copy the installed stock package (`/opt/click.ubuntu.com/pure-maps.jonnius/current/`,
   version 3.5.0) to `orig/`.
2. Run `./build.sh <version>`. It copies `orig/` and lays `overlay/` over it. Then it renames the
   data folder, and in the `pure-maps` binary it replaces the string `pure-maps.jonnius` with
   `libremaps.juujbyg`. Both names are the same length, so this works on the compiled file.
3. Package `build/pkg` with `click build build/pkg`. On a phone, `click` is already installed.

`./build.sh --dev <version>` adds `devhook/DevHook.qml`, which runs a script from the app's
config folder so the app can be tested without touching the screen. Don't install dev builds
for normal use.

## Translations

LibreMaps follows the phone's language. It ships every language Pure Maps has: Czech, Chinese
(Simplified), Dutch, Estonian, Finnish, French, German, Greek, Hungarian, Italian, Norwegian
Bokmål, Polish, Portuguese (Brazil), Russian, Slovak, Slovenian, Spanish and Swedish. Each one
also covers LibreMaps' own strings. Friulian has Pure Maps' strings only.

- `i18n/strings.json` lists LibreMaps' own strings. Regenerate it with
  `python3 -I i18n/extract.py` after adding text to the QML.
- `i18n/tr/<language>.json` maps each of those strings to its translation. Corrections from
  native speakers are very welcome.
- `i18n/build.py` merges Pure Maps' translations, the same entries with the app name changed,
  and `i18n/tr/`. It writes `overlay/.../translations/libremaps.juujbyg-<locale>.qm` and the
  Python catalogues in `overlay/.../locale/`. It needs `pyside6-lrelease`. Its output is
  committed, so building the app doesn't need PySide6.

LibreMaps' own strings were translated with the help of an AI model and haven't been reviewed by
native speakers yet.

## License

GNU General Public License, version 3 or later. See `LICENSE`. The native code is Pure Maps
3.5.0 (GPL-3.0) and [MapLibre Native Qt](https://github.com/maplibre/maplibre-native-qt) (BSD-2-Clause).
`NOTICE` lists every bundled component (Pure Maps, mapbox-gl-qml, MapLibre, gpxpy, Inter,
Lucide, the OSM Bright map style) with its licence; it also ships inside the app.
