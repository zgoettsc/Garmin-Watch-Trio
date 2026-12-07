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
    var resultOk = false;        // true when Trio confirmed it
    var lastPingMs = -1;
    var linkNote = "";           // what happened to the last link check: "", "sent", "not sent"
    var regError = false;        // phone-message registration threw
    var pendingAlert = null;     // alert waiting to be shown (Dictionary)
    var uiReady = false;         // true once the status screen is up
    var alertLevel = 1;
    var alertText = "";
    var alertTime = 0;
    var alertKind = "";          // "high", "low", "rise", "pod", "meds", "override", "check" or "" (test)
    var alertId = "";
    var alertShowing = false;    // the alert screen is up
    var alerts = null;           // alert status and settings from Trio (Dictionary)
    var alertsTime = 0;          // when that status last arrived
    var alertsMenu = null;       // the open alerts menu, refreshed when status arrives
    var overrides = null;        // override presets from Trio (Array of Dictionary) or null
    var overrideName = "";       // the override running now, "" when none
    var overridesMenuOpen = false;
    var logItems = null;         // health log buttons from Trio (Array of String) or null
    var meds = null;             // today's medications from Trio (Dictionary) or null
    var medPrompt = null;        // the medication reminder on screen (Dictionary)
    var logMenuOpen = false;
    var history = null;          // last 3 h of glucose from Trio, 36 five-minute slots, oldest first
    var historyTime = 0;
    var localHist = [];          // readings seen while the app was open: [time, value]
    var lastGlucoseDate = null;
    var highHandled = false;     // a high alert was dismissed or snoozed here; cleared when the high ends
    var menusOpen = 0;           // menus under the result screen
    var pendingSlow = false;     // waiting on a bolus: the pump can take a while to answer
    var confirmCfg = null;       // how to confirm, from Trio: ["hold", tenths of a second] or ["tap", presses]
    var laterGrams = 0;          // slow-meal carbs still to come, from Trio
    var meals = [];              // starred meal presets from Trio: [id, name, what it enters]
    var rescues = [];            // starred rescue presets from Trio: [id, name, grams]
    var checkOffer = null;       // Trio's answer to a bolus check: plan, units, bg, iob, cob, why
    var mealOffer = null;        // Trio's offer after an Ate label: plan, carbs, later, units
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
        // How to confirm, as Trio last said; used until Trio answers again.
        try { confirmCfg = Application.Storage.getValue("confirm"); } catch (e) { }
        try {
            var saved = Application.Storage.getValue("meals");
            if (saved instanceof Lang.Array) { meals = saved; }
            saved = Application.Storage.getValue("rescues");
            if (saved instanceof Lang.Array) { rescues = saved; }
        } catch (e) { }
        // Let Trio reach the watch when this app is closed (alerts).
        try {
            Background.registerForPhoneAppMessageEvent();
        } catch (e) {
            regError = true;
        }
        // An earlier diagnostics build registered a 5-minute tick; remove it.
        try {
            Background.deleteTemporalEvent();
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
        // An alert kept while the app was closed is only worth showing if it is recent.
        var ts = a["ts"];
        if (ts != null && !(ts instanceof Lang.String) && Time.now().value() - ts.toNumber() > 600) {
            return;
        }
        var lvl = a["level"];
        alertLevel = (lvl != null && !(lvl instanceof Lang.String)) ? lvl.toNumber() : 1;
        var t = a["text"];
        alertText = (t != null) ? t.toString() : "Alert";
        alertTime = Time.now().value();
        // The reading the alert is about comes with it; the numbers on hand are from the
        // reading before. Show the alert's own.
        var sgv = a["sgv"];
        if (sgv != null && !(sgv instanceof Lang.String) && state instanceof Lang.Dictionary) {
            state["sgv"] = sgv.toNumber();
            var dl = a["delta"];
            state["delta"] = (dl != null && !(dl instanceof Lang.String)) ? dl.toNumber() : null;
            if (a["direction"] != null) { state["direction"] = a["direction"].toString(); }
            stateTime = Time.now().value();
        }
        var k = a["kind"];
        alertKind = (k != null) ? k.toString() : "";
        var id = a["id"];
        alertId = (id != null) ? id.toString() : "";
        Alerts.alert(alertLevel, a["vibe"]);
        // A repeat of an alert that is still on screen updates it instead of stacking screens.
        if (alertShowing) {
            WatchUi.requestUpdate();
        } else {
            alertShowing = true;
            if (alertKind.equals("meds")) {
                // The medication reminder has a screen of its own.
                medPrompt = a;
                WatchUi.pushView(new MedPromptView(), new MedPromptDelegate(), WatchUi.SLIDE_IMMEDIATE);
            } else {
                WatchUi.pushView(new AlertView(), new AlertDelegate(), WatchUi.SLIDE_IMMEDIATE);
            }
        }
        try {
            Communications.transmit({ "type" => "alertSeen", "id" => alertId, "how" => how },
                null, new QuietListener());
        } catch (e) {
        }
        if (alertKind.equals("high")) { highHandled = false; }
        requestAlerts();   // so the ring on the main screen follows at once
    }

    // Ring colour for the main screen. Green: alerts armed, nothing active.
    // Yellow / orange / red: an unacknowledged low at level 1 / 2 / 3. Purple: a
    // high in progress. Blue: a low or high is in progress but acknowledged or
    // snoozed. Grey: nothing heard from Trio for 10 minutes, so alerts cannot arrive.
    function ringColor() as Lang.Number {
        if (stateTime <= 0 || Time.now().value() - stateTime >= 600) {
            return 0x555555;
        }
        var low = AlertsMenu.get("low", "status");
        if (low != null && low.equals("alerting")) {
            var lvl = AlertsMenu.get("low", "level");
            var n = (lvl != null && !(lvl instanceof Lang.String)) ? lvl.toNumber() : 2;
            if (n >= 3) { return 0xFF0000; }
            if (n == 2) { return 0xFF5500; }
            return 0xFFFF00;
        }
        if (low != null && low.equals("acknowledged")) {
            return 0x00AAFF;
        }
        var high = AlertsMenu.get("high", "status");
        if (high != null && (high.equals("active") || high.equals("quiet"))) {
            var snoozed = AlertsMenu.get("high", "snoozed");
            if (highHandled || snoozed == true) { return 0x00AAFF; }
            return 0xAA00FF;
        }
        highHandled = false;
        return 0x00FF00;
    }

    // A button press on the alert screen: tell Trio the wearer has it.
    function ackAlert() as Void {
        alertShowing = false;
        if (alertKind.equals("")) { return; }
        if (alertKind.equals("high")) { highHandled = true; }
        // Trio answers with the new alert status, which updates the ring.
        try {
            Communications.transmit({ "type" => "alertAck", "kind" => alertKind, "id" => alertId },
                null, new QuietListener());
        } catch (e) {
        }
    }

    // Ask Trio for alert status and settings (answer arrives in onPhone).
    function requestAlerts() as Void {
        try {
            Communications.transmit({ "type" => "alerts" }, null, new QuietListener());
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

    function requestOverrides() as Void {
        try {
            Communications.transmit({ "type" => "overrides" }, null, new QuietListener());
        } catch (e) {
        }
    }

    function requestMeds() as Void {
        try {
            Communications.transmit({ "type" => "meds" }, null, new QuietListener());
        } catch (e) {
        }
    }

    function requestHistory() as Void {
        try {
            Communications.transmit({ "type" => "history" }, null, new QuietListener());
        } catch (e) {
        }
    }

    // Keep the readings seen while the app is open, so the graph has something
    // to show even when Trio does not send history.
    function noteReading() as Void {
        if (!(state instanceof Lang.Dictionary)) { return; }
        var gd = state["glucoseDate"];
        var sgv = state["sgv"];
        if (sgv == null || (sgv instanceof Lang.String)) { return; }
        var key = (gd != null) ? gd.toString() : sgv.toString();
        if (lastGlucoseDate != null && lastGlucoseDate.equals(key)) { return; }
        lastGlucoseDate = key;
        var now = Time.now().value();
        localHist.add([now, sgv.toNumber()]);
        while (localHist.size() > 0 && (now - localHist[0][0] > 10800 || localHist.size() > 40)) {
            localHist = localHist.slice(1, null);
        }
    }

    // Send a log message and show the result screen. With replace = true the
    // result takes the place of the screen on top (the hold-to-confirm screen).
    function sendLog(msg as Lang.Dictionary, waitingText as Lang.String, menus as Lang.Number, replace as Lang.Boolean) as Void {
        menusOpen = menus;
        var id = newId();
        msg["id"] = id;
        msg["ts"] = Time.now().value();
        pending = id;
        pendingSent = System.getTimer();
        pendingSlow = "mealBolus".equals(msg["type"]) || "checkBolus".equals(msg["type"]);
        resultText = waitingText;
        resultDone = false;
        resultOk = false;
        if (replace) {
            WatchUi.switchToView(new ResultView(), new ResultDelegate(), WatchUi.SLIDE_IMMEDIATE);
        } else {
            WatchUi.pushView(new ResultView(), new ResultDelegate(), WatchUi.SLIDE_LEFT);
        }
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
            noteReading();
        } else if (d instanceof Lang.Dictionary) {
            if (d.hasKey("override") && d["override"] != null) {
                overrideName = d["override"].toString();
            }
            if (d.hasKey("history") && d["history"] instanceof Lang.Array) {
                history = d["history"];
                historyTime = Time.now().value();
            }
            if (d.hasKey("overrides") && d["overrides"] instanceof Lang.Array) {
                overrides = d["overrides"];
                if (overridesMenuOpen) {
                    OverridesMenu.rebuild();
                }
            }
            if (d.hasKey("meds") && d["meds"] instanceof Lang.Dictionary) {
                meds = d["meds"];
            }
            if (d.hasKey("cfg") && d["cfg"] instanceof Lang.Dictionary) {
                var c = d["cfg"];
                if (c["confirm"] instanceof Lang.Array) {
                    confirmCfg = c["confirm"];
                    try { Application.Storage.setValue("confirm", confirmCfg); } catch (e) { }
                }
                var later = c["later"];
                laterGrams = (later != null && later has :toNumber) ? later.toNumber() : 0;
                if (c["meals"] instanceof Lang.Array) {
                    meals = c["meals"];
                    try { Application.Storage.setValue("meals", meals); } catch (e) { }
                }
                if (c["rescues"] instanceof Lang.Array) {
                    rescues = c["rescues"];
                    try { Application.Storage.setValue("rescues", rescues); } catch (e) { }
                }
            }
            if (d.hasKey("logItems") && d["logItems"] instanceof Lang.Array) {
                logItems = d["logItems"];
            }
            if ((d.hasKey("meds") || d.hasKey("logItems")) && logMenuOpen) {
                HealthLogMenu.rebuild();
            }
            if (d.hasKey("alerts") && d["alerts"] instanceof Lang.Dictionary) {
                alerts = d["alerts"];
                alertsTime = Time.now().value();
                if (alertsMenu != null) {
                    AlertsMenu.refresh(alertsMenu);
                }
            }
            if (d.hasKey("ack")) {
                var id = d["ack"];
                if (pending != null && id != null && pending.equals(id.toString())) {
                    pending = null;
                    var ok = d["ok"];
                    var text = d["text"];
                    resultText = (text != null) ? text.toString() : ((ok == true) ? "Logged" : "Not logged");
                    resultDone = true;
                    resultOk = (ok == true);
                    mealOffer = (ok == true && d.hasKey("meal") && d["meal"] instanceof Lang.Dictionary) ? d["meal"] : null;
                    checkOffer = (ok == true && d.hasKey("check") && d["check"] instanceof Lang.Dictionary) ? d["check"] : null;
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
                noteReading();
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

// transmit() listener for the link check: says whether the ping left the watch at all.
class LinkListener extends Communications.ConnectionListener {
    function initialize() { ConnectionListener.initialize(); }
    function onComplete() as Void {
        getApp().linkNote = "sent";
        WatchUi.requestUpdate();
    }
    function onError() as Void {
        var app = getApp();
        app.linkNote = "not sent";
        app.pending = null;
        WatchUi.requestUpdate();
    }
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
