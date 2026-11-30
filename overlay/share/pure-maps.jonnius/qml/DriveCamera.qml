/* -*- coding: utf-8-unix -*-
 *
 * LibreMaps: smooth driving view, like Waze.
 *
 * The GPS gives one position a second. Shown as is, the car and the map jump
 * once a second and the map turns in steps. While following the position
 * this item instead, about 30 times a second:
 *  - puts the car on the route line when it is close to it (snapping),
 *  - moves it ahead along the route at the current speed between fixes
 *    (at most MAX_AHEAD seconds, in case fixes stop),
 *  - when a new fix disagrees with where the car was drawn, glides there
 *    over about OFFSET_TAU seconds instead of jumping,
 *  - turns the map smoothly towards the way the road goes just ahead.
 * It stops redrawing when the car stands still and everything has settled,
 * to spare the battery.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import QtQuick 2.0
import QtPositioning 5.4

Item {
    id: cam

    readonly property bool active: map.ready && gps.coordinateValid &&
                                   (app.mode === modes.navigate || app.mode === modes.followMe ||
                                    app.mode === modes.navigatePost)
    property real bearing: 0            // the bearing shown
    property bool snapped: false        // the car is drawn on the route line

    readonly property real maxAhead: 1.5    // s of prediction without a new fix
    readonly property real offsetTau: 0.6   // s to glide onto a new fix
    readonly property real bearingTau: 0.45 // s to turn towards the road ahead
    readonly property real lookAhead: 25    // m ahead on the route for the bearing

    // the route, flattened for speed
    property var  _lat: []
    property var  _lon: []
    property var  _cum: []      // metres along the route at each point
    property int  _hint: 0      // route point near the last match

    // the last fix
    property real _fixTime: 0
    property real _speed: 0
    property real _along: -1    // metres along the route, when snapped
    property real _fixLat: 0
    property real _fixLon: 0
    property real _fixDir: -1

    // what is drawn = the prediction + an offset that fades away
    property real _offLat: 0
    property real _offLon: 0
    property real _shownLat: 0
    property real _shownLon: 0
    property bool _hasShown: false
    property real _lastTick: 0
    property real _arrowBearing: -1000
    property real _markerAt: 0

    Connections {
        target: navigator
        onRouteChanged: cam.loadRoute()
    }

    Connections {
        target: gps
        onPositionUpdated: cam.fix()
    }

    onActiveChanged: {
        cam._hasShown = false;
        if (cam.active) {
            cam.bearing = map.bearing;
            cam.fix();
        } else {
            ticker.stop();
        }
    }

    Component.onCompleted: loadRoute()

    Timer {
        id: ticker
        interval: 33
        repeat: true
        onTriggered: cam.tick()
    }

    function loadRoute() {
        var r = navigator.route || [];
        var lat = [], lon = [], cum = [], d = 0;
        for (var i = 0; i < r.length; i++) {
            lat.push(r[i].latitude);
            lon.push(r[i].longitude);
            if (i > 0) d += _dist(lat[i-1], lon[i-1], lat[i], lon[i]);
            cum.push(d);
        }
        _lat = lat; _lon = lon; _cum = cum; _hint = 0; _along = -1;
    }

    // --------------------------------------------------------- geometry

    function _dist(la1, lo1, la2, lo2) {
        var k = Math.cos((la1 + la2) * Math.PI / 360);
        var dy = (la2 - la1) * 111320, dx = (lo2 - lo1) * 111320 * k;
        return Math.sqrt(dx*dx + dy*dy);
    }

    function _azimuth(la1, lo1, la2, lo2) {
        var k = Math.cos((la1 + la2) * Math.PI / 360);
        var a = Math.atan2((lo2 - lo1) * k, la2 - la1) * 180 / Math.PI;
        return (a + 360) % 360;
    }

    // nearest point on the route to (la, lo), searched near the last match
    // first: {along, dist, seg}, or null
    function _project(la, lo) {
        var n = _lat.length;
        if (n < 2) return null;
        var best = null;
        var ranges = [[Math.max(0, _hint - 30), Math.min(n - 1, _hint + 300)], [0, n - 1]];
        for (var pass = 0; pass < 2; pass++) {
            var from = ranges[pass][0], to = ranges[pass][1];
            for (var i = from; i < to; i++) {
                var k = Math.cos(_lat[i] * Math.PI / 180) * 111320;
                var ax = _lon[i] * k, ay = _lat[i] * 111320;
                var bx = _lon[i+1] * k - ax, by = _lat[i+1] * 111320 - ay;
                var px = lo * k - ax, py = la * 111320 - ay;
                var len2 = bx*bx + by*by;
                var t = len2 > 0 ? Math.max(0, Math.min(1, (px*bx + py*by) / len2)) : 0;
                var dx = px - t*bx, dy = py - t*by;
                var dd = Math.sqrt(dx*dx + dy*dy);
                if (!best || dd < best.dist)
                    best = {dist: dd, seg: i, along: _cum[i] + t * (_cum[i+1] - _cum[i])};
            }
            if (best && best.dist < 60) break;
        }
        if (best) _hint = best.seg;
        return best;
    }

    // the point `along` metres along the route: [lat, lon, segment]
    function _pointAt(along) {
        var n = _lat.length;
        if (along <= 0) return [_lat[0], _lon[0], 0];
        if (along >= _cum[n-1]) return [_lat[n-1], _lon[n-1], n - 2];
        var i = Math.max(0, Math.min(_hint, n - 2));
        while (i > 0 && _cum[i] > along) i--;
        while (i < n - 2 && _cum[i+1] < along) i++;
        var seg = _cum[i+1] - _cum[i];
        var t = seg > 0 ? (along - _cum[i]) / seg : 0;
        return [_lat[i] + t * (_lat[i+1] - _lat[i]), _lon[i] + t * (_lon[i+1] - _lon[i]), i];
    }

    function _angleDiff(a, b) {
        return ((b - a + 540) % 360) - 180;
    }

    // ------------------------------------------------------------ updates

    function fix() {
        if (!cam.active) return;
        var c = gps.coordinate;
        var now = Date.now();
        // where the car would be drawn right now, before taking this fix
        var before = cam._hasShown ? [cam._shownLat, cam._shownLon] : null;
        var gap = (now - cam._fixTime) / 1000;
        var moved = cam._fixTime > 0 ? _dist(cam._fixLat, cam._fixLon, c.latitude, c.longitude) : 0;
        cam._fixLat = c.latitude;
        cam._fixLon = c.longitude;
        if (gps.speed > 0 && gps.speed < 90)
            cam._speed = gps.speed;
        else if (gap > 0.3 && gap < 3 && moved / gap < 90)
            // no speed in the fix: from the distance since the last one
            cam._speed = moved / gap > 0.5 ? moved / gap : 0;
        else
            cam._speed = 0;
        cam._fixDir = gps.directionValid ? gps.direction : -1;
        cam._fixTime = now;
        cam._along = -1;
        cam.snapped = false;
        if (app.mode === modes.navigate && _lat.length > 1) {
            var p = _project(c.latitude, c.longitude);
            var acc = gps.horizontalAccuracyValid ? gps.horizontalAccuracy : 20;
            if (p && p.dist <= Math.max(25, Math.min(acc * 1.5, 50))) {
                // drawn on the line, unless the car heads the other way
                var dir = cam._fixDir;
                var road = _azimuth(_lat[p.seg], _lon[p.seg], _lat[p.seg+1], _lon[p.seg+1]);
                if (dir < 0 || cam._speed < 2 || Math.abs(_angleDiff(dir, road)) < 60) {
                    cam._along = p.along;
                    cam.snapped = true;
                }
            }
        }
        var target = cam._predict(0);
        if (before) {
            // glide from where the car was drawn
            cam._offLat = before[0] - target[0];
            cam._offLon = before[1] - target[1];
            // a jump of more than ~150 m (a GPS reset): just go there
            if (_dist(before[0], before[1], target[0], target[1]) > 150)
                cam._offLat = cam._offLon = 0;
        } else {
            cam._offLat = cam._offLon = 0;
        }
        // nobody sees the map (screen off, another app in front): no glide,
        // no 30/s redraws, the map just jumps to each fix
        if (!app.running) cam._offLat = cam._offLon = 0;
        positionMarker.updateUncertainty();
        if (app.running && !ticker.running) {
            cam._lastTick = now;
            ticker.start();
        }
        cam.tick();
    }

    // [lat, lon, bearing or -1] predicted dt seconds after the fix
    function _predict(dt) {
        var ahead = cam._speed * Math.min(dt, cam.maxAhead);
        if (cam._along >= 0) {
            var a = Math.min(cam._along + ahead, _cum[_cum.length-1]);
            var p = _pointAt(a);
            var q = _pointAt(a + cam.lookAhead);
            var b = (p[0] === q[0] && p[1] === q[1]) ? -1 : _azimuth(p[0], p[1], q[0], q[1]);
            return [p[0], p[1], b];
        }
        if (ahead > 0 && cam._fixDir >= 0) {
            var r = cam._fixDir * Math.PI / 180;
            var k = Math.cos(cam._fixLat * Math.PI / 180);
            return [cam._fixLat + ahead * Math.cos(r) / 111320,
                    cam._fixLon + ahead * Math.sin(r) / (111320 * k),
                    cam._fixDir];
        }
        return [cam._fixLat, cam._fixLon, cam._fixDir];
    }

    function tick() {
        if (!cam.active) { ticker.stop(); return; }
        var now = Date.now();
        var frame = Math.max(0.001, Math.min(0.2, (now - cam._lastTick) / 1000));
        cam._lastTick = now;
        var t = cam._predict((now - cam._fixTime) / 1000);
        var fade = Math.exp(-frame / cam.offsetTau);
        cam._offLat *= fade;
        cam._offLon *= fade;
        var la = t[0] + cam._offLat, lo = t[1] + cam._offLon;
        cam._shownLat = la;
        cam._shownLon = lo;
        cam._hasShown = true;

        // bearing: the road just ahead, else the navigator's or GPS course
        var want = t[2] >= 0 ? t[2] : (map.direction !== undefined ? map.direction : -1);
        var turning = false;
        if (want >= 0) {
            var d = _angleDiff(cam.bearing, want);
            // ignore jitter while standing
            if (cam._speed > 0.5 || Math.abs(d) > 20 || cam.snapped) {
                var k = app.running ? 1 - Math.exp(-frame / cam.bearingTau) : 1;
                cam.bearing = (cam.bearing + d * k + 360) % 360;
                turning = Math.abs(d) > 0.5;
            }
        }

        var c = QtPositioning.coordinate(la, lo);
        if (map.autoCenter) {
            map.center = c;
            positionMarker.positionShown = c;
        } else if (now - cam._markerAt > 900) {
            // looking around: the map's own marker, moved once a second, since
            // MapLibre fades a symbol in again after each move
            cam._markerAt = now;
            positionMarker.positionShown = c;
        }
        if (map.autoRotate) map.bearing = cam.bearing;
        if (positionMarker.directionVisible && Math.abs(_angleDiff(cam._arrowBearing, cam.bearing)) > 0.8) {
            cam._arrowBearing = cam.bearing;
            map.setLayoutProperty(positionMarker.layers.moving, "icon-rotate", cam.bearing);
        }

        // not visible: one update per fix is enough (see fix())
        if (!app.running) ticker.stop();
        // settled and not moving: stop redrawing until the next fix
        var gliding = Math.abs(cam._offLat) > 2e-7 || Math.abs(cam._offLon) > 2e-7;
        if (cam._speed < 0.3 && !gliding && !turning)
            ticker.stop();
        // no fix for a while: the prediction stopped moving anyway
        else if (now - cam._fixTime > cam.maxAhead * 1000 + 1000 && !gliding && !turning)
            ticker.stop();
    }
}
