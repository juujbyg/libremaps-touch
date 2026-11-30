/* -*- coding: utf-8-unix -*-
 *
 * LibreMaps: search right on the map, like Google Maps.
 *
 * Tapping the search bar doesn't open a new page: the bar itself becomes the
 * text field, in the same place, and the results slide down under it. Back
 * (the arrow in the bar, or the system Back) closes it.
 *
 * Suggestions are asked for once typing pauses (DEBOUNCE ms), not on a
 * once-a-second timer, and a reply for older text is dropped. Picking a place
 * does what the old search page did: it becomes a pin, its card opens and the
 * map moves there.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import QtQuick 2.9
import QtPositioning 5.4
import QtGraphicalEffects 1.0
import "platform"

Item {
    id: search
    anchors.fill: parent
    visible: shown > 0.001
    z: 950

    property bool open: false
    property real shown: open ? 1 : 0       // 0 closed .. 1 open, animated
    Behavior on shown { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

    readonly property int debounce: 300
    property string query: ""
    property bool   pending: false          // waiting for suggestions or results
    property bool   resultsShown: false     // the list holds full results, not suggestions
    property string error: ""
    property var    details: ({})           // row key -> place
    property var    lastResults: []
    property int    _ask: 0                 // drops replies for older text
    property string _stateId: ""

    // ------------------------------------------------------------ opening

    function show(text) {
        if (open) return;
        open = true;
        field.text = text || "";
        query = field.text.trim();
        refill();
        field.forceActiveFocus();
        Qt.inputMethod.show();
    }

    function close() {
        if (!open) return;
        open = false;
        typing.stop();
        _ask++;
        pending = false;
        field.focus = false;
        Qt.inputMethod.hide();
    }

    Connections {
        target: app
        onModeChanged: if (app.mode !== modes.explore) search.close()
    }

    // ------------------------------------------------------------ look

    // the page behind the results; taps on it don't reach the map
    Rectangle {
        anchors.fill: parent
        color: styler.cream
        opacity: search.shown
        MouseArea {
            anchors.fill: parent
            onClicked: Qt.inputMethod.hide()
        }
    }

    // the bar, in exactly the place of the map's search bar
    Item {
        id: bar
        anchors.left: parent.left
        anchors.leftMargin: styler.themePaddingLarge
        anchors.right: parent.right
        anchors.rightMargin: styler.themePaddingLarge
        anchors.top: parent.top
        anchors.topMargin: styler.themePaddingLarge
        height: styler.themeItemSizeSmall * 1.2
        opacity: Math.min(1, search.shown * 3)

        Rectangle {
            anchors.fill: parent
            border.color: field.activeFocus ? styler.amber : styler.border
            border.width: field.activeFocus ? 2 : 1
            color: styler.surface
            radius: styler.radiusLg
            Behavior on border.color { ColorAnimation { duration: 150 } }
            layer.enabled: true
            layer.effect: DropShadow {
                color: styler.shadowColor
                opacity: styler.shadowOpacity
                radius: styler.shadowRadius
                samples: 1 + radius * 2
                verticalOffset: 2
            }
        }

        // back, where the map bar has its menu button
        Item {
            id: backArea
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: bar.height
            Rectangle {
                anchors.centerIn: parent
                color: backMouse.pressed ? styler.subtle : "transparent"
                height: bar.height - 2 * styler.themePaddingMedium
                radius: styler.radiusMd
                width: height
            }
            Image {
                anchors.centerIn: parent
                height: bar.height * 0.42
                rotation: (1 - search.shown) * -90
                smooth: true
                source: styler.icon("chevron-left")
                sourceSize.height: height * 2
                sourceSize.width: height * 2
                width: height
            }
            MouseArea {
                id: backMouse
                anchors.fill: parent
                onClicked: search.close()
            }
        }

        TextInput {
            id: field
            anchors.left: backArea.right
            anchors.right: clearArea.left
            anchors.verticalCenter: parent.verticalCenter
            clip: true
            color: styler.ink
            font.family: styler.themeFontFamily
            font.pixelSize: styler.themeFontSizeMedium
            inputMethodHints: Qt.ImhNoPredictiveText
            selectByMouse: true
            selectionColor: styler.amber
            selectedTextColor: styler.primaryText
            onAccepted: search.findResults()
            onTextChanged: {
                var q = text.trim();
                if (q === search.query) return;
                search.query = q;
                search.resultsShown = false;
                search.error = "";
                search._ask++;
                search.pending = false;
                search.refill();
                if (q.length >= 2 && app.conf.autoCompleteGeo) typing.restart();
                else typing.stop();
            }

            LabelPL {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                color: styler.muted
                elide: Text.ElideRight
                font.pixelSize: styler.themeFontSizeMedium
                text: app.tr("Search places")
                visible: !field.text && !field.inputMethodComposing
            }
        }

        // clear, where the map bar has its directions button
        Item {
            id: clearArea
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            opacity: field.text ? 1 : 0
            visible: opacity > 0
            width: bar.height
            Behavior on opacity { NumberAnimation { duration: 120 } }
            Rectangle {
                anchors.centerIn: parent
                color: clearMouse.pressed ? styler.subtle : "transparent"
                height: bar.height - 2 * styler.themePaddingMedium
                radius: height / 2
                width: height
            }
            Image {
                anchors.centerIn: parent
                height: bar.height * 0.36
                smooth: true
                source: styler.icon("x", "muted")
                sourceSize.height: height * 2
                sourceSize.width: height * 2
                width: height
            }
            MouseArea {
                id: clearMouse
                anchors.fill: parent
                onClicked: {
                    field.text = "";
                    field.forceActiveFocus();
                    Qt.inputMethod.show();
                }
            }
        }

        // busy: a thin amber line sweeping along the bar's bottom edge
        Item {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.leftMargin: styler.radiusLg
            anchors.right: parent.right
            anchors.rightMargin: styler.radiusLg
            clip: true
            height: 2
            opacity: search.pending ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 150 } }
            Rectangle {
                id: sweep
                color: styler.amber
                height: parent.height
                radius: 1
                width: parent.width * 0.3
                NumberAnimation on x {
                    from: -sweep.width
                    to: sweep.parent.width
                    duration: 900
                    easing.type: Easing.InOutQuad
                    loops: Animation.Infinite
                    running: search.pending && search.visible
                }
            }
        }
    }

    // ------------------------------------------------------------ list

    ListView {
        id: list
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Qt.inputMethod.visible ? Qt.inputMethod.keyboardRectangle.height : 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: bar.bottom
        anchors.topMargin: styler.themePaddingMedium
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        model: rows
        opacity: search.shown
        // the list slides down under the bar as it opens
        transform: Translate { y: (1 - search.shown) * -styler.themePaddingLarge * 2 }
        onMovingVerticallyChanged: if (movingVertically) Qt.inputMethod.hide()

        add: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 160; easing.type: Easing.OutQuad }
        }
        displaced: Transition {
            NumberAnimation { properties: "y"; duration: 160; easing.type: Easing.OutQuad }
        }

        delegate: Item {
            id: row
            height: model.kind === "header" ? head.height : tile.height + 2 * styler.themePaddingMedium
            width: list.width

            // section heading
            LabelPL {
                id: head
                anchors.left: parent.left
                anchors.leftMargin: styler.themeHorizontalPageMargin
                anchors.right: parent.right
                anchors.rightMargin: styler.themeHorizontalPageMargin
                color: styler.muted
                font.pixelSize: styler.themeFontSizeSmall
                font.weight: Font.Medium
                height: visible ? implicitHeight + styler.themePaddingLarge * 1.5 : 0
                text: model.title
                topPadding: styler.themePaddingLarge
                visible: model.kind === "header"
                wrapMode: Text.WordWrap
            }

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: styler.themePaddingMedium
                anchors.rightMargin: styler.themePaddingMedium
                color: rowMouse.pressed ? styler.subtle : "transparent"
                radius: styler.radiusMd
                visible: model.kind !== "header"
            }

            // icon tile
            Rectangle {
                id: tile
                anchors.left: parent.left
                anchors.leftMargin: styler.themeHorizontalPageMargin
                anchors.verticalCenter: parent.verticalCenter
                color: model.kind === "saved" ? styler.amberSoft : styler.subtle
                height: styler.themeItemSizeSmall * 0.72
                radius: styler.radiusMd
                visible: model.kind !== "header"
                width: height
                Image {
                    anchors.centerIn: parent
                    height: parent.height * 0.5
                    smooth: true
                    source: {
                        var k = model.kind;
                        if (k === "recent") return styler.icon("clock", "muted");
                        if (k === "saved") return styler.icon("bookmark", "amber");
                        if (k === "subquery") return styler.icon("search", "muted");
                        if (k === "error" || k === "empty") return styler.icon("info", "muted");
                        return styler.icon("map-pin");
                    }
                    sourceSize.height: height * 2
                    sourceSize.width: height * 2
                    width: height
                }
            }

            Column {
                anchors.left: tile.right
                anchors.leftMargin: styler.themePaddingLarge
                anchors.right: side.left
                anchors.rightMargin: styler.themePaddingMedium
                anchors.verticalCenter: parent.verticalCenter
                spacing: styler.themePaddingSmall / 2
                visible: model.kind !== "header"
                LabelPL {
                    color: styler.ink
                    elide: Text.ElideRight
                    font.pixelSize: styler.themeFontSizeMedium
                    font.weight: model.kind === "recent" ? Font.Normal : Font.Medium
                    maximumLineCount: model.kind === "error" ? 3 : 1
                    text: model.title
                    textFormat: Text.PlainText
                    width: parent.width
                    wrapMode: model.kind === "error" ? Text.WordWrap : Text.NoWrap
                }
                LabelPL {
                    color: styler.muted
                    elide: Text.ElideRight
                    font.pixelSize: styler.themeFontSizeSmall
                    text: model.subtitle
                    textFormat: Text.PlainText
                    visible: !!model.subtitle
                    width: parent.width
                }
            }

            // distance, or remove for a recent search
            Item {
                id: side
                anchors.right: parent.right
                anchors.rightMargin: styler.themeHorizontalPageMargin
                anchors.verticalCenter: parent.verticalCenter
                height: tile.height
                visible: model.kind !== "header"
                width: model.kind === "recent" ? tile.height : (model.distance ? dist.implicitWidth : 0)
                LabelPL {
                    id: dist
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    color: styler.muted
                    font.pixelSize: styler.themeFontSizeSmall
                    text: model.distance
                    visible: model.kind !== "recent" && !!model.distance
                }
                Image {
                    anchors.centerIn: parent
                    height: parent.height * 0.4
                    smooth: true
                    source: styler.icon("x", "muted")
                    sourceSize.height: height * 2
                    sourceSize.width: height * 2
                    visible: model.kind === "recent"
                    width: height
                }
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                enabled: model.kind !== "header" && model.kind !== "error" && model.kind !== "empty"
                onClicked: {
                    if (model.kind === "recent" && mouse.x > side.x - styler.themePaddingMedium)
                        search.forget(model.title);
                    else
                        search.pick(model.kind, model.key, model.title);
                }
            }
        }

        footer: Item {
            height: allButton.visible ? allButton.height + 3 * styler.themePaddingLarge : styler.themePaddingLarge
            width: list.width
            // all results on the map at once
            Rectangle {
                id: allButton
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: styler.themePaddingLarge
                border.color: styler.border
                border.width: 1
                color: allMouse.pressed ? styler.subtle : styler.surface
                height: styler.themeItemSizeSmall * 0.72
                radius: height / 2
                visible: search.resultsShown && search.lastResults.length > 1
                width: allRow.width + 2 * styler.themePaddingLarge * 1.5
                Row {
                    id: allRow
                    anchors.centerIn: parent
                    spacing: styler.themePaddingSmall
                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        height: allLabel.font.pixelSize * 1.15
                        smooth: true
                        source: styler.icon("map-pin")
                        sourceSize.height: height * 2
                        sourceSize.width: height * 2
                        width: height
                    }
                    LabelPL {
                        id: allLabel
                        anchors.verticalCenter: parent.verticalCenter
                        color: styler.ink
                        font.pixelSize: styler.themeFontSizeSmall
                        font.weight: Font.Medium
                        text: app.tr("Map")
                    }
                }
                MouseArea {
                    id: allMouse
                    anchors.fill: parent
                    onClicked: search.showAll()
                }
            }
        }
    }

    ListModel { id: rows }

    Timer {
        id: typing
        interval: search.debounce
        onTriggered: search.findSuggestions()
    }

    // ------------------------------------------------------------ data

    function _where(q) {
        return gps.coordinateValid ?
                    [q, gps.coordinate.longitude, gps.coordinate.latitude,
                     map.center.longitude, map.center.latitude, map.zoomLevel] :
                    [q, 0, 0, map.center.longitude, map.center.latitude, map.zoomLevel];
    }

    function _row(kind, title, subtitle, distance, key) {
        return {"kind": kind, "title": title || "", "subtitle": subtitle || "",
                "distance": distance || "", "key": key || ""};
    }

    function _put(items) {
        // replace the rows; the list's add transition fades the new ones in
        rows.clear();
        for (var i = 0; i < items.length; i++) rows.append(items[i]);
        list.positionViewAtBeginning();
    }

    // saved places that match the text (all of them when it's empty, up to 5)
    function _saved(out, d) {
        var q = query.toLowerCase();
        var saved = app.pois.pois.filter(function (p) {
            if (!p.bookmarked) return false;
            if (!q) return true;
            return ((p.title || "") + " " + (p.address || "") + " " + (p.text || ""))
                .toLowerCase().indexOf(q) >= 0;
        }).slice(0, 5);
        if (!saved.length) return;
        out.push(_row("header", app.tr("Points of Interest (%1)").arg(saved.length)));
        saved.forEach(function (p) {
            var k = "saved-" + p.poiId;
            d[k] = p;
            out.push(_row("saved", p.title || app.tr("Unnamed point"), p.address, "", k));
        });
    }

    function _recent(out) {
        var q = query.toLowerCase();
        var all = py.evaluate("poor.app.history.places") || [];
        var f = all.filter(function (t) { return !q || t.toLowerCase().indexOf(q) >= 0; }).slice(0, 6);
        if (!f.length) return;
        out.push(_row("header", app.tr("Recent searches (%1)").arg(f.length)));
        f.forEach(function (t) { out.push(_row("recent", t)); });
    }

    // the list for the current text, without asking the network
    function refill() {
        var out = [], d = {};
        if (!query) {
            _recent(out);
            _saved(out, d);
        } else {
            _saved(out, d);
            _recent(out);
        }
        details = d;
        _put(out);
    }

    function findSuggestions() {
        if (!query || query.length < 2 || !app.conf.autoCompleteGeo) return;
        var ask = ++_ask, q = query;
        pending = true;
        py.call("poor.app.geocoder.autocomplete", _where(q), function (found) {
            if (ask !== search._ask || !search.open) return;
            search.pending = false;
            search._showPlaces(found || [], false);
        });
    }

    function findResults(sub, subTitle) {
        var q = sub ? sub : query;
        if (!q) return;
        typing.stop();
        var ask = ++_ask;
        pending = true;
        if (!sub) py.call_sync("poor.app.history.add_place", [query]);
        py.call("poor.app.geocoder.geocode", _where(q), function (found) {
            if (ask !== search._ask || !search.open) return;
            search.pending = false;
            if (found && found.error && found.message) {
                search.error = found.message;
                search._put([search._row("header", app.tr("Error while fetching results")),
                             search._row("error", found.message)]);
                return;
            }
            search._showPlaces(found || [], true);
        });
    }

    function _showPlaces(found, full) {
        var out = [], d = {};
        var places = found.slice(0, full ? 50 : 10).map(function (p) {
            var n = app.pois.convertFromPython(p);
            n.label = p.label;
            n.description = p.description;
            n.distance = p.distance;
            return n;
        });
        if (full) {
            resultsShown = true;
            lastResults = places;
            _stateId = "Search: " + query + " " + Date.now();
            app.stateId = _stateId;
            app.pois.addList(places, _stateId);
        }
        if (!places.length) {
            out.push(_row("empty", app.tr("No results")));
        } else {
            out.push(_row("header", full ? app.tr("Results (%1)").arg(places.length) :
                                           app.tr("Suggestions (%1)").arg(places.length)));
            places.forEach(function (p, i) {
                var k = (full ? "result-" : "suggestion-") + i;
                d[k] = p;
                var sub = p.poiType === "PM:Query";
                // suggestions come as one "Name, Town" label: split it for two lines
                var title = p.title || p.label || "", subtitle = p.description || p.address || "";
                if (!full && p.label && p.label.indexOf(", ") > 0) {
                    title = p.label.slice(0, p.label.indexOf(", "));
                    subtitle = p.label.slice(p.label.indexOf(", ") + 2);
                }
                out.push(_row(sub ? "subquery" : "place", title, subtitle, full ? _short(p.distance) : "", k));
            });
        }
        if (!full) _saved(out, d);
        details = d;
        _put(out);
    }

    // "740 m east" -> "740 m": the direction doesn't fit at the row's end
    function _short(distance) {
        if (!distance) return "";
        var m = /^([0-9.,]+\s*\S+)/.exec(distance);
        return m ? m[1] : distance;
    }

    function forget(text) {
        py.call_sync("poor.app.history.remove_place", [text]);
        refill();
    }

    function pick(kind, key, title) {
        if (kind === "recent") {
            field.text = title;
            findResults();
            return;
        }
        var p = details[key];
        if (!p) return;
        if (kind === "subquery") {
            field.text = title;
            findResults(p.query);
            return;
        }
        var poi = JSON.parse(JSON.stringify(p));
        if (!poi.coordinate) poi.coordinate = QtPositioning.coordinate(poi.y, poi.x);
        else poi.coordinate = QtPositioning.coordinate(p.coordinate.latitude, p.coordinate.longitude);
        if (kind !== "saved") {
            if (query) py.call_sync("poor.app.history.add_place", [query]);
            var have = app.pois.has(poi);
            if (have && !have.bookmarked) {
                poi = have;
            } else {
                var added = app.pois.add(poi, _stateId || ("Search: " + query));
                if (added) poi = added;
            }
        }
        close();
        app.pois.show(poi, true);
        map.autoCenter = false;
        map.setCenter(poi.coordinate.longitude, poi.coordinate.latitude);
    }

    function showAll() {
        var pois = lastResults.filter(function (p) { return p.poiType !== "PM:Query"; });
        close();
        map.fitViewToPois(pois);
    }
}
