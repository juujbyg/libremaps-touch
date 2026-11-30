/* -*- coding: utf-8-unix -*-
 *
 * Road watch: open-data helpers for driving, from OpenStreetMap via Overpass.
 *  - the speed limit of the road you are on, from Valhalla (feeds the speed
 *    bubble and sign; only where OpenStreetMap has a maxspeed tag)
 *  - fixed speed cameras along the planned route, or around you when
 *    driving without one (poor/cameras.py; Alerts.qml shows them on the
 *    map and warns before each one)
 *
 * The current position (to Valhalla, for the limit) and the route outline
 * (to Overpass, for cameras, by quarter-degree area; none for Spain's
 * shipped list until it is a month old) are sent to public OpenStreetMap servers, only
 * while navigating or following. Switch off in Preferences ("Road alerts").
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import QtQuick 2.0

Item {
    id: watch

    // limit of the road under us, m/s; 0 when unknown
    property real limit: 0
    property var  cameras: []          // [{lat, lon, maxspeed}], maxspeed in km/h or 0
    property string valhalla: "https://valhalla1.openstreetmap.de/trace_attributes"

    property bool _driving: app.conf.roadAlerts && gps.coordinateValid &&
                            (app.mode === modes.navigate || app.mode === modes.followMe)
    property real _lastLat: 0
    property real _lastLon: 0
    property string _routeKey: ""

    // --- speed limit of the current road ---
    Timer {
        interval: 9000
        repeat: true
        running: watch._driving
        triggeredOnStart: true
        onTriggered: watch.fetchLimit()
    }
    on_DrivingChanged: if (!_driving) { limit = 0; _lastLat = 0; }

    function fetchLimit() {
        var lat = gps.coordinate.latitude, lon = gps.coordinate.longitude;
        if (!lat && !lon) return;
        if (!_lastLat) { _lastLat = lat; _lastLon = lon; return; }
        if (dist(lat, lon, _lastLat, _lastLon) < 12) return;
        var body = {
            "shape": [{"lat": _lastLat, "lon": _lastLon}, {"lat": lat, "lon": lon}],
            "costing": "auto",
            "shape_match": "map_snap",
            "filters": {"attributes": ["edge.speed_limit"], "action": "include"}
        };
        _lastLat = lat; _lastLon = lon;
        var x = new XMLHttpRequest();
        x.timeout = 8000;
        x.onreadystatechange = function() {
            if (x.readyState !== XMLHttpRequest.DONE) return;
            if (x.status !== 200) return;       // keep the previous value on a failed snap
            try {
                var edges = JSON.parse(x.responseText).edges || [];
                var v = edges.length ? edges[edges.length - 1].speed_limit : null;
                watch.limit = (v && v > 0 && v < 200) ? v / 3.6 : 0;
            } catch (e) { console.log("RoadWatch: limit parse: " + e); }
        };
        x.open("POST", valhalla);
        x.setRequestHeader("Content-Type", "application/json");
        x.send(JSON.stringify(body));
    }

    // --- speed cameras: along the route, or around us when driving without one ---
    // poor/cameras.py keeps them on the phone (and ships Spain's), so they
    // show even when the public Overpass servers fail
    Connections {
        target: app.navigator
        onRouteChanged: routeDelay.restart()
    }
    Timer { id: routeDelay; interval: 1500; onTriggered: watch.fetchCameras() }

    Component.onCompleted: {
        py.setHandler("cameras.ready", function(key, list) {
            if (key !== watch._routeKey) return;   // an older request
            watch.setCameras(list || []);
        });
    }

    // following without a route: cameras within a few km, again after moving on
    Timer {
        interval: 20000
        repeat: true
        triggeredOnStart: true
        running: watch._driving && !(app.navigator.route && app.navigator.route.length > 1)
        onTriggered: {
            var c = gps.coordinate;
            if (watch._camLat && watch.dist(c.latitude, c.longitude, watch._camLat, watch._camLon) < 3000) return;
            watch._camLat = c.latitude;
            watch._camLon = c.longitude;
            var d = 0.05;
            watch._routeKey = "around:" + c.latitude.toFixed(3) + "," + c.longitude.toFixed(3);
            py.call("poor.cameras.request", [watch._routeKey,
                [[c.longitude, c.latitude], [c.longitude - d, c.latitude - d], [c.longitude + d, c.latitude + d],
                 [c.longitude - d, c.latitude + d], [c.longitude + d, c.latitude - d]]], null);
        }
    }
    property real _camLat: 0
    property real _camLon: 0
    property bool _onRoute: false
    property var  _routeBox: [0, 0, 0, 0]

    function fetchCameras() {
        var r = app.navigator.route;
        if (!app.conf.roadAlerts || !r || r.length < 2) {
            cameras = []; _routeKey = ""; _camLat = 0; _onRoute = false;
            return;
        }
        // a point every ~300 m along the route (cells are padded around each)
        var pts = [[r[0].longitude, r[0].latitude]], last = 0, along = 0;
        var bb = [r[0].latitude, r[0].longitude, r[0].latitude, r[0].longitude];
        for (var i = 1; i < r.length; ++i) {
            bb = [Math.min(bb[0], r[i].latitude), Math.min(bb[1], r[i].longitude),
                  Math.max(bb[2], r[i].latitude), Math.max(bb[3], r[i].longitude)];
            along += dist(r[i-1].latitude, r[i-1].longitude, r[i].latitude, r[i].longitude);
            if (along - last >= 300 || i === r.length - 1) {
                pts.push([r[i].longitude, r[i].latitude]);
                last = along;
            }
        }
        var key = "route:" + pts.length + ":" + pts[0][0].toFixed(4) + "," + pts[pts.length-1][1].toFixed(4);
        if (key === _routeKey) return;
        _routeKey = key;
        _onRoute = true;
        _routeBox = [bb[0] - 0.001, bb[1] - 0.001, bb[2] + 0.001, bb[3] + 0.001];
        py.call("poor.cameras.request", [key, pts], null);
    }

    function setCameras(list) {
        var found = [], route = _onRoute;
        for (var i = 0; i < list.length; ++i) {
            var c = list[i];
            if (route && (c[0] < _routeBox[0] || c[1] < _routeBox[1] ||
                          c[0] > _routeBox[2] || c[1] > _routeBox[3])) continue;
            if (route && distanceToRoute(c[0], c[1]) >= 40) continue;
            var dup = false;
            for (var j = 0; j < found.length; ++j)
                if (dist(c[0], c[1], found[j].lat, found[j].lon) < 25) { dup = true; break; }
            if (!dup) found.push({lat: c[0], lon: c[1], maxspeed: c[2] || 0});
        }
        var before = cameras.length;
        cameras = found;
        if (route && found.length > 0 && found.length !== before)
            app.notification.flash(app.tr("%1 speed cameras on this route").arg(found.length), "cams", 6);
    }

    function distanceToRoute(lat, lon) {
        var r = app.navigator.route, best = 1e9;
        for (var i = 0; i < r.length; ++i) {
            var d = dist(lat, lon, r[i].latitude, r[i].longitude);
            if (d < best) best = d;
        }
        return best;
    }

    function dist(lat1, lon1, lat2, lon2) {
        var R = 6371000, p = Math.PI / 180;
        var dLat = (lat2 - lat1) * p, dLon = (lon2 - lon1) * p;
        var a = Math.sin(dLat / 2) * Math.sin(dLat / 2) +
                Math.cos(lat1 * p) * Math.cos(lat2 * p) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
        return 2 * R * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
    }
}
