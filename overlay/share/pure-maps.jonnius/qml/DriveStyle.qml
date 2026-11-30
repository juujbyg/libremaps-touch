/* -*- coding: utf-8-unix -*-
 *
 * LibreMaps: the map while navigating, Waze style.
 *
 * During navigation the roads turn plain (slate at night, white by day) so
 * the route is the one strong colour, the route is as wide as a road, and
 * shops, bus stops and neighbourhood names are hidden. When navigation ends
 * every layer gets back the value from the map's own style.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import QtQuick 2.0

QtObject {
    id: drive

    readonly property bool wanted: map.ready && app.mode === modes.navigate &&
                                   app.transportMode !== "foot" && app.transportMode !== "transit"
    property bool applied: false
    property var  _orig: ({})     // layer id -> {paint: {...}, layout: {...}}
    property var  _roads: []      // [[id, kind]]
    property var  _hide: []

    onWantedChanged: wanted ? apply() : restore()

    // after a style (re)load, which resets every layer
    function styleLoaded() {
        _orig = {};
        _roads = [];
        _hide = [];
        applied = false;
        if (wanted) apply();
    }

    function _scan() {
        if (_roads.length > 0 || !map.styleJson) return;
        var st;
        try { st = JSON.parse(map.styleJson); } catch (e) { return; }
        var layers = st.layers || [];
        var orig = {}, roads = [], hide = [];
        for (var i = 0; i < layers.length; i++) {
            var l = layers[i], id = l.id || "";
            if (l.type === "line" && /-(glow|shine)$/.test(id)) {
                // the night map's motorway glow and centre stripe: off while driving
                hide.push(id);
                orig[id] = {layout: {"visibility": (l.layout || {}).visibility || "visible"}};
            } else if (l.type === "line" && l["source-layer"] === "transportation" &&
                /^(highway|bridge|tunnel)-/.test(id) &&
                !/(path|track|railway|pier|ferry|cablecar|area)/.test(id)) {
                var kind = /casing/.test(id) ? "casing" :
                           /(motorway|trunk)/.test(id) ? "fast" :
                           /(minor|service)/.test(id) ? "minor" : "major";
                roads.push([id, kind]);
                orig[id] = {paint: {"line-color": (l.paint || {})["line-color"]}};
            } else if (l.type === "symbol" && (/^poi/.test(id) || id === "label_other")) {
                hide.push(id);
                orig[id] = {layout: {"visibility": (l.layout || {}).visibility || "visible"}};
            }
        }
        _orig = orig; _roads = roads; _hide = hide;
    }

    function _colour(kind) {
        if (styler.dark)
            return {"casing": "#0b1420", "fast": "#8a9bb8", "major": "#6d809f", "minor": "#45587a"}[kind];
        return {"casing": "#c3c9d2", "fast": "#ffffff", "major": "#ffffff", "minor": "#ffffff"}[kind];
    }

    function _value(v) {
        // MapboxMap takes arrays (expressions) only as JSON text
        return (v !== null && typeof v === "object") ? JSON.stringify(v) : v;
    }

    function apply() {
        _scan();
        for (var i = 0; i < _roads.length; i++)
            map.setPaintProperty(_roads[i][0], "line-color", _colour(_roads[i][1]));
        for (i = 0; i < _hide.length; i++)
            map.setLayoutProperty(_hide[i], "visibility", "none");
        // the route a bit wider than a main road at every zoom (the style's
        // highway-primary is 0.5 at z9 and 18 at z20, exponential 1.2), so it
        // covers the road it follows
        var w = JSON.stringify(["interpolate", ["exponential", 1.2], ["zoom"], 7, 1.5, 9, 2.5, 20, 24]);
        map.setPaintProperty(map.layers.route, "line-width", w);
        map.setPaintProperty(map.layers.routeOutline, "line-gap-width", w);
        applied = true;
    }

    function restore() {
        if (!applied) return;
        for (var id in _orig) {
            var o = _orig[id];
            if (o.paint && o.paint["line-color"] !== undefined)
                map.setPaintProperty(id, "line-color", _value(o.paint["line-color"]));
            if (o.layout)
                map.setLayoutProperty(id, "visibility", o.layout.visibility);
        }
        var r = map.mapToQtPixelRatio;
        map.setPaintProperty(map.layers.route, "line-width", 20 * r);
        map.setPaintProperty(map.layers.routeOutline, "line-gap-width", 20 * r);
        applied = false;
    }
}
