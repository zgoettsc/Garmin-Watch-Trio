using Toybox.Application;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.WatchUi;

// Trio Log: logging and labels only. Nothing in this app doses insulin.
//
// Talks to Trio on the phone over the Connect IQ link:
//   watch -> phone   "status"                              ask for current numbers
//                    {type:"rescue", grams, id, ts}        rescue carbs (not counted, not dosed)
//                    {type:"ate", size, speed, id, ts}     label only
//                    {type:"noteat", id, ts}               label only
//                    {type:"ping", id}                     link check
//   phone -> watch   [ {sgv, delta, direction, iob, cob, glucoseDate, ...} ]   current numbers
//                    {ack:id, ok:true|false, text:"..."}   result of a log
//                    {pong:id}                             link check reply
(:background)
class TrioLogApp extends Application.AppBase {

    var state = null;            // latest numbers from Trio (Dictionary) or null
    var stateTime = 0;           // when they arrived (Unix seconds)
    var pending = null;          // id of the message we are waiting on
    var pendingSent = 0;         // System.getTimer() when it was sent
    var resultText = "";         // what the result screen shows
    var resultDone = false;      // true once acked or failed
    var lastPingMs = -1;
    var regError = false;        // phone-message registration threw
    var pendingAlert = null;     // alert waiting to be shown (Dictionary)
    var uiReady = false;         // true once the status screen is up
    var alertLevel = 1;
    var alertText = "";
    var alertTime = 0;
    var menusOpen = 0;           // menus under the result screen
    private var counter = 0;

    function initialize() {
        AppBase.initialize();
    }

    // onStart() also runs when the background service wakes for an alert,
    // so nothing that needs the screen or the live phone link goes here.
    function onStart(st) {
    }

    function onStop(st) {
    }

    // Runs only when the app itself is opened.
    function getInitialView() {
        Communications.registerForPhoneAppMessages(method(:onPhone));
        // Let Trio reach the watch when this app is closed (alerts).
        try {
            Background.registerForPhoneAppMessageEvent();
        } catch (e) {
            regError = true;
        }
        // Diagnostics: a 5-minute tick to prove the background service runs.
        try {
            Background.registerForTemporalEvent(new Time.Duration(300));
        } catch (e) {
        }
        requestStatus();
        return [ new StatusView(), new StatusDelegate() ];
    }

    // Background service: receives Trio's messages while the app is closed.
    function getServiceDelegate() {
        return [ new LogServiceDelegate() ];
    }

    // An alert that arrived while the app was closed is handed over here
    // when the app is opened (for example from the wake prompt).
    function onBackgroundData(data) {
        if (data instanceof Lang.Dictionary && data.hasKey("alert")) {
            try {
                var n = Application.Storage.getValue("bgCount");
                Application.Storage.setValue("bgCount", (n != null ? n : 0) + 1);
            } catch (e) {
            }
            pendingAlert = data["alert"];
            if (uiReady) {
                showPendingAlert("prompt");
            }
        }
    }

    // Show the waiting alert, vibrate by its level, and tell Trio it was seen.
    function showPendingAlert(how as Lang.String) as Void {
        var a = pendingAlert;
        if (!(a instanceof Lang.Dictionary)) { return; }
        pendingAlert = null;
        var lvl = a["level"];
        alertLevel = (lvl != null && !(lvl instanceof Lang.String)) ? lvl.toNumber() : 1;
        var t = a["text"];
        alertText = (t != null) ? t.toString() : "Alert";
        alertTime = Time.now().value();
        Alerts.buzz(alertLevel);
        WatchUi.pushView(new AlertView(), new AlertDelegate(), WatchUi.SLIDE_IMMEDIATE);
        var id = a["id"];
        try {
            Communications.transmit({ "type" => "alertSeen", "id" => (id != null ? id.toString() : ""), "how" => how },
                null, new QuietListener());
        } catch (e) {
        }
    }

    function newId() as Lang.String {
        counter = counter + 1;
        return Time.now().value().toString() + "-" + counter.toString();
    }

    function requestStatus() as Void {
        try {
            Communications.transmit("status", null, new QuietListener());
        } catch (e) {
        }
    }

    // Send a log message and show the result screen.
    function sendLog(msg as Lang.Dictionary, waitingText as Lang.String, menus as Lang.Number) as Void {
        menusOpen = menus;
        var id = newId();
        msg["id"] = id;
        msg["ts"] = Time.now().value();
        pending = id;
        pendingSent = System.getTimer();
        resultText = waitingText;
        resultDone = false;
        WatchUi.pushView(new ResultView(), new ResultDelegate(), WatchUi.SLIDE_LEFT);
        try {
            Communications.transmit(msg, null, new LogListener(id));
        } catch (e) {
            fail(id, "Could not send");
        }
    }

    function fail(id as Lang.String, text as Lang.String) as Void {
        if (pending != null && pending.equals(id)) {
            pending = null;
            resultText = text;
            resultDone = true;
            Alerts.buzz(3);
            WatchUi.requestUpdate();
        }
    }

    function onPhone(msg as Communications.PhoneAppMessage) as Void {
        var d = msg.data;
        if (d instanceof Lang.Dictionary && "alert".equals(d["type"])) {
            // App is open: show it straight away.
            pendingAlert = d;
            showPendingAlert("open");
            return;
        }
        if (d instanceof Lang.Array && d.size() > 0 && d[0] instanceof Lang.Dictionary) {
            state = d[0];
            stateTime = Time.now().value();
        } else if (d instanceof Lang.Dictionary) {
            if (d.hasKey("ack")) {
                var id = d["ack"];
                if (pending != null && id != null && pending.equals(id.toString())) {
                    pending = null;
                    var ok = d["ok"];
                    var text = d["text"];
                    resultText = (text != null) ? text.toString() : ((ok == true) ? "Logged" : "Not logged");
                    resultDone = true;
                    Alerts.buzz((ok == true) ? 1 : 3);
                }
            } else if (d.hasKey("pong")) {
                var pid = d["pong"];
                if (pending != null && pid != null && pending.equals(pid.toString())) {
                    pending = null;
                    lastPingMs = System.getTimer() - pendingSent;
                }
            } else if (d.hasKey("sgv")) {
                state = d;
                stateTime = Time.now().value();
            }
        }
        WatchUi.requestUpdate();
    }
}

function getApp() as TrioLogApp {
    return Application.getApp() as TrioLogApp;
}

// transmit() listener for messages whose failure needs no screen.
class QuietListener extends Communications.ConnectionListener {
    function initialize() { ConnectionListener.initialize(); }
    function onComplete() as Void { }
    function onError() as Void { }
}

// transmit() listener for a log: a send error ends the wait at once.
class LogListener extends Communications.ConnectionListener {
    private var _id;
    function initialize(id as Lang.String) {
        ConnectionListener.initialize();
        _id = id;
    }
    function onComplete() as Void {
        // Delivered to the phone. The result screen waits for Trio's ack.
    }
    function onError() as Void {
        getApp().fail(_id, "Phone not reached");
    }
}
