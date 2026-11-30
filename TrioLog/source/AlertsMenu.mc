using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.WatchUi;

// Alerts page: shows whether a high or a low is alerting or snoozed, and lets
// the wearer acknowledge, snooze or change the alert settings. Everything here
// is a request to Trio on the phone, which holds the alert state. Nothing here
// doses insulin.
//
//   watch -> phone   {type:"alerts"}                                 ask for status + settings
//                    {type:"alertAck", kind, id}                     acknowledge
//                    {type:"alertSnooze", kind:"high", minutes, id}  quiet highs (0 = cancel)
//                    {type:"alertSnooze", kind:"low", minutes, id}   acknowledge + hold (max 30)
//                    {type:"alertSettings", highStepOn, highStep, highTimeOn, highHours,
//                                           lowStep, lowHold, id}
//   phone -> watch   {alerts:{high:{status,until,last,snoozed}, low:{status,level,until,bg},
//                             settings:{...}}, ack, ok, text}
module AlertsMenu {

    function get(section as Lang.String, key as Lang.String) {
        var a = getApp().alerts;
        if (a instanceof Lang.Dictionary) {
            var s = a[section];
            if (s instanceof Lang.Dictionary) {
                return s[key];
            }
        }
        return null;
    }

    function clock(until) as Lang.String {
        if (until == null || (until instanceof Lang.String) || until.toNumber() <= 0) { return ""; }
        var info = Gregorian.info(new Time.Moment(until.toNumber()), Time.FORMAT_SHORT);
        var h = info.hour;
        if (!System.getDeviceSettings().is24Hour) {
            if (h > 12) { h = h - 12; }
            if (h == 0) { h = 12; }
        }
        return h.toString() + ":" + info.min.format("%02d");
    }

    function highLine() as Lang.String {
        var st = get("high", "status");
        if (st == null) { return "asking Trio..."; }
        var until = clock(get("high", "until"));
        if (st.equals("active")) { return "high, may alert"; }
        if (st.equals("quiet")) { return "high, quiet until " + until; }
        if (st.equals("snoozed")) { return "snoozed until " + until; }
        return "nothing active";
    }

    function lowLine() as Lang.String {
        var st = get("low", "status");
        if (st == null) { return "asking Trio..."; }
        var lvl = get("low", "level");
        var l = (lvl != null) ? ("level " + lvl.toString()) : "";
        if (st.equals("alerting")) { return l + ", alerting"; }
        if (st.equals("acknowledged")) {
            var until = clock(get("low", "until"));
            return l + (until.equals("") ? ", acknowledged" : (", quiet until " + until));
        }
        return "nothing active";
    }

    function open() as Void {
        var m = new WatchUi.Menu2({ :title => "Alerts" });
        m.addItem(new WatchUi.MenuItem("High", highLine(), :high, null));
        m.addItem(new WatchUi.MenuItem("Low", lowLine(), :low, null));
        m.addItem(new WatchUi.MenuItem("Settings", "steps and times", :settings, null));
        getApp().alertsMenu = m;
        WatchUi.pushView(m, new AlertsMenuDelegate(), WatchUi.SLIDE_LEFT);
        getApp().requestAlerts();
    }

    // Called when fresh status arrives while the menu is open.
    function refresh(m) as Void {
        try {
            var hi = m.getItem(0);
            var lo = m.getItem(1);
            if (hi != null) { hi.setSubLabel(highLine()); }
            if (lo != null) { lo.setSubLabel(lowLine()); }
            WatchUi.requestUpdate();
        } catch (e) {
        }
    }

    function setting(key as Lang.String, fallback) {
        var v = get("settings", key);
        return (v != null) ? v : fallback;
    }
}

class AlertsMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onBack() as Void {
        getApp().alertsMenu = null;
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :high) {
            var m = new WatchUi.Menu2({ :title => "High alerts" });
            for (var h = 1; h <= 8; h++) {
                m.addItem(new WatchUi.MenuItem("Quiet " + h.toString() + " h", null, h * 60, null));
            }
            m.addItem(new WatchUi.MenuItem("Cancel snooze", "alert again as usual", 0, null));
            WatchUi.pushView(m, new AlertSnoozeDelegate("high", 3), WatchUi.SLIDE_LEFT);
        } else if (id == :low) {
            var m2 = new WatchUi.Menu2({ :title => "Low alerts" });
            m2.addItem(new WatchUi.MenuItem("Acknowledge", "hold-off from settings", -1, null));
            m2.addItem(new WatchUi.MenuItem("Quiet 10 min", null, 10, null));
            m2.addItem(new WatchUi.MenuItem("Quiet 15 min", null, 15, null));
            m2.addItem(new WatchUi.MenuItem("Quiet 20 min", null, 20, null));
            m2.addItem(new WatchUi.MenuItem("Quiet 30 min", "longest allowed", 30, null));
            WatchUi.pushView(m2, new AlertSnoozeDelegate("low", 3), WatchUi.SLIDE_LEFT);
        } else if (id == :settings) {
            var hs = AlertsMenu.setting("highStepOn", true) == true
                ? (AlertsMenu.setting("highStep", 50).toString() + " mg/dL") : "off";
            var ht = AlertsMenu.setting("highTimeOn", true) == true
                ? (AlertsMenu.setting("highHours", 2).toString() + " h") : "off";
            var m3 = new WatchUi.Menu2({ :title => "Alert settings" });
            m3.addItem(new WatchUi.MenuItem("High step", hs, :highStep, null));
            m3.addItem(new WatchUi.MenuItem("High repeat", ht, :highHours, null));
            m3.addItem(new WatchUi.MenuItem("Low step", AlertsMenu.setting("lowStep", 10).toString() + " mg/dL", :lowStep, null));
            m3.addItem(new WatchUi.MenuItem("Low hold-off", AlertsMenu.setting("lowHold", 20).toString() + " min", :lowHold, null));
            WatchUi.pushView(m3, new AlertSettingsDelegate(), WatchUi.SLIDE_LEFT);
        }
    }
}

// Snooze choices for one kind of alert. Menus under the result: main, alerts, this one.
class AlertSnoozeDelegate extends WatchUi.Menu2InputDelegate {
    private var _kind;
    private var _menus;
    // menus = how many menus are open including this one (3 from the Alerts
    // page, 1 when opened straight from an alert).
    function initialize(kind, menus) {
        Menu2InputDelegate.initialize();
        _kind = kind;
        _menus = menus;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var minutes = item.getId();
        var app = getApp();
        app.alertsMenu = null;
        if (minutes == -1) {
            app.sendLog({ "type" => "alertAck", "kind" => _kind }, "Sending...", _menus, false);
        } else {
            if (_kind.equals("high")) { app.highHandled = (minutes != 0); }
            app.sendLog({ "type" => "alertSnooze", "kind" => _kind, "minutes" => minutes }, "Sending...", _menus, false);
        }
    }
}

class AlertSettingsDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var m;
        if (id == :highStep) {
            m = new WatchUi.Menu2({ :title => "High step" });
            m.addItem(new WatchUi.MenuItem("Off", "no step alerts", 0, null));
            m.addItem(new WatchUi.MenuItem("25 mg/dL", null, 25, null));
            m.addItem(new WatchUi.MenuItem("50 mg/dL", null, 50, null));
            m.addItem(new WatchUi.MenuItem("75 mg/dL", null, 75, null));
            m.addItem(new WatchUi.MenuItem("100 mg/dL", null, 100, null));
        } else if (id == :highHours) {
            m = new WatchUi.Menu2({ :title => "High repeat" });
            m.addItem(new WatchUi.MenuItem("Off", "no time repeat", 0, null));
            for (var h = 1; h <= 8; h++) {
                m.addItem(new WatchUi.MenuItem(h.toString() + " h", null, h, null));
            }
        } else if (id == :lowStep) {
            m = new WatchUi.Menu2({ :title => "Low step" });
            m.addItem(new WatchUi.MenuItem("5 mg/dL", null, 5, null));
            m.addItem(new WatchUi.MenuItem("10 mg/dL", null, 10, null));
            m.addItem(new WatchUi.MenuItem("15 mg/dL", null, 15, null));
            m.addItem(new WatchUi.MenuItem("20 mg/dL", null, 20, null));
        } else {
            m = new WatchUi.Menu2({ :title => "Low hold-off" });
            m.addItem(new WatchUi.MenuItem("10 min", null, 10, null));
            m.addItem(new WatchUi.MenuItem("15 min", null, 15, null));
            m.addItem(new WatchUi.MenuItem("20 min", null, 20, null));
            m.addItem(new WatchUi.MenuItem("25 min", null, 25, null));
            m.addItem(new WatchUi.MenuItem("30 min", null, 30, null));
        }
        WatchUi.pushView(m, new AlertSettingValueDelegate(id), WatchUi.SLIDE_LEFT);
    }
}

// Menus under the result: main, alerts, settings, this one.
class AlertSettingValueDelegate extends WatchUi.Menu2InputDelegate {
    private var _which;
    function initialize(which) {
        Menu2InputDelegate.initialize();
        _which = which;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var v = item.getId();
        var msg = { "type" => "alertSettings" };
        if (_which == :highStep) {
            msg["highStepOn"] = (v != 0);
            if (v != 0) { msg["highStep"] = v; }
        } else if (_which == :highHours) {
            msg["highTimeOn"] = (v != 0);
            if (v != 0) { msg["highHours"] = v; }
        } else if (_which == :lowStep) {
            msg["lowStep"] = v;
        } else {
            msg["lowHold"] = v;
        }
        var app = getApp();
        app.alertsMenu = null;
        app.sendLog(msg, "Saving...", 4, false);
    }
}
