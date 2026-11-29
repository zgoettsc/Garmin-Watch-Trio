using Toybox.Application;
using Toybox.Attention;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.Timer;
using Toybox.WatchUi;

// Vibration patterns: 1 = light (logged / heads-up), 2 = medium, 3 = strong.
module Alerts {
    function buzz(level as Lang.Number) as Void {
        if (!(Attention has :vibrate)) { return; }
        var p;
        if (level <= 1) {
            p = [ new Attention.VibeProfile(50, 200) ];
        } else if (level == 2) {
            p = [ new Attention.VibeProfile(75, 400), new Attention.VibeProfile(0, 200),
                  new Attention.VibeProfile(75, 400) ];
        } else {
            p = [ new Attention.VibeProfile(100, 600), new Attention.VibeProfile(0, 200),
                  new Attention.VibeProfile(100, 600), new Attention.VibeProfile(0, 200),
                  new Attention.VibeProfile(100, 800) ];
        }
        Attention.vibrate(p);
    }
}

// ── Status screen ──────────────────────────────────────────────────────────
class StatusView extends WatchUi.View {
    private var _timer = null;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 15000, true);
        var app = getApp();
        app.uiReady = true;
        if (app.pendingAlert != null) {
            app.showPendingAlert("prompt");
        }
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function tick() as Void {
        getApp().requestStatus();
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var s = app.state;
        var bg = "--";
        var line2 = "waiting for Trio";
        var line3 = "";
        if (s != null) {
            var sgv = s["sgv"];
            if (sgv != null) { bg = sgv.toString(); }
            var delta = s["delta"];
            var dtxt = "";
            if (delta != null && !(delta instanceof Lang.String)) {
                var n = delta.toNumber();
                dtxt = (n >= 0 ? "+" : "") + n.toString();
            }
            var dir = s["direction"];
            line2 = dtxt + "  " + arrow(dir);
            var iob = s["iob"];
            var cob = s["cob"];
            line3 = "IOB " + ((iob != null && !(iob instanceof Lang.String)) ? iob.toFloat().format("%.1f") : "--")
                + "   COB " + ((cob != null && !(cob instanceof Lang.String)) ? cob.toFloat().format("%.0f") : "--");
        }

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        // Number fonts only hold digits, so the placeholder uses a text font.
        dc.drawText(cx, h * 0.32, (s != null) ? Graphics.FONT_NUMBER_HOT : Graphics.FONT_LARGE, bg,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(cx, h * 0.52, Graphics.FONT_SMALL, line2,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.64, Graphics.FONT_TINY, line3,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var age = "no data yet";
        if (app.stateTime > 0) {
            var a = (Time.now().value() - app.stateTime) / 60;
            if (a < 0) { a = 0; }
            age = a.toString() + "m ago";
        }
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.76, Graphics.FONT_XTINY, age,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.12, Graphics.FONT_XTINY, "START = log",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function arrow(dir) as Lang.String {
        if (dir == null) { return ""; }
        var d = dir.toString();
        if (d.equals("Flat")) { return "steady"; }
        if (d.equals("FortyFiveUp")) { return "rising"; }
        if (d.equals("SingleUp")) { return "rising fast"; }
        if (d.equals("DoubleUp") || d.equals("TripleUp")) { return "rising very fast"; }
        if (d.equals("FortyFiveDown")) { return "falling"; }
        if (d.equals("SingleDown")) { return "falling fast"; }
        if (d.equals("DoubleDown") || d.equals("TripleDown")) { return "falling very fast"; }
        return "";
    }
}

class StatusDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    // START / top-right button
    function onSelect() as Lang.Boolean {
        var m = new WatchUi.Menu2({ :title => "Log" });
        m.addItem(new WatchUi.MenuItem("Rescue carbs", "not counted or dosed", :rescue, null));
        m.addItem(new WatchUi.MenuItem("Ate", "label only", :ate, null));
        m.addItem(new WatchUi.MenuItem("Didn't eat", "label only", :noteat, null));
        m.addItem(new WatchUi.MenuItem("Link check", null, :link, null));
        WatchUi.pushView(m, new MainMenuDelegate(), WatchUi.SLIDE_UP);
        return true;
    }
}

// ── Menus ──────────────────────────────────────────────────────────────────
class MainMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :rescue) {
            var m = new WatchUi.Menu2({ :title => "Rescue carbs" });
            m.addItem(new WatchUi.MenuItem("10 g", null, 10, null));
            m.addItem(new WatchUi.MenuItem("15 g", null, 15, null));
            m.addItem(new WatchUi.MenuItem("20 g", null, 20, null));
            m.addItem(new WatchUi.MenuItem("30 g", null, 30, null));
            WatchUi.pushView(m, new RescueMenuDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :ate) {
            var m2 = new WatchUi.Menu2({ :title => "Ate: size" });
            m2.addItem(new WatchUi.MenuItem("Small", null, "small", null));
            m2.addItem(new WatchUi.MenuItem("Medium", null, "medium", null));
            m2.addItem(new WatchUi.MenuItem("Large", null, "large", null));
            WatchUi.pushView(m2, new SizeMenuDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :noteat) {
            getApp().sendLog({ "type" => "noteat" }, "Sending...", 1);
        } else if (id == :link) {
            WatchUi.pushView(new LinkView(), new LinkDelegate(), WatchUi.SLIDE_LEFT);
        }
    }
}

class RescueMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var grams = item.getId();
        getApp().sendLog({ "type" => "rescue", "grams" => grams }, "Sending " + grams.toString() + " g...", 2);
    }
}

class SizeMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var size = item.getId();
        var m = new WatchUi.Menu2({ :title => "Ate: speed" });
        m.addItem(new WatchUi.MenuItem("Fast", "simple carbs, candy", "fast", null));
        m.addItem(new WatchUi.MenuItem("Normal", null, "normal", null));
        m.addItem(new WatchUi.MenuItem("Slow", "pizza, Indian, sub", "slow", null));
        WatchUi.pushView(m, new SpeedMenuDelegate(size), WatchUi.SLIDE_LEFT);
    }
}

class SpeedMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _size;
    function initialize(size) {
        Menu2InputDelegate.initialize();
        _size = size;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        getApp().sendLog({ "type" => "ate", "size" => _size, "speed" => item.getId() }, "Sending...", 3);
    }
}

// ── Result screen: waits for Trio's answer ─────────────────────────────────
class ResultView extends WatchUi.View {
    private var _timer = null;
    private var _ticks = 0;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        _ticks = 0;
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 1000, true);
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function tick() as Void {
        _ticks = _ticks + 1;
        var app = getApp();
        // No answer from Trio after 20 seconds: say so plainly.
        if (!app.resultDone && _ticks >= 20 && app.pending != null) {
            app.fail(app.pending, "No answer from Trio");
        }
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var cx = dc.getWidth() / 2;
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.45, Graphics.FONT_SMALL, app.resultText,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.70, Graphics.FONT_XTINY, app.resultDone ? "BACK = done" : "waiting for Trio",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class ResultDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    // BACK returns all the way to the status screen: the result screen
    // plus however many menus were open underneath it.
    function onBack() as Lang.Boolean {
        var n = getApp().menusOpen + 1;
        for (var i = 0; i < n; i++) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
        return true;
    }
    function onSelect() as Lang.Boolean {
        return onBack();
    }
}

// ── Link check: round-trip time and vibration patterns ─────────────────────
class LinkView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var cx = dc.getWidth() / 2;
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var t = "press START";
        if (app.pending != null) {
            t = "pinging...";
        } else if (app.lastPingMs >= 0) {
            t = "round trip " + app.lastPingMs.toString() + " ms";
        }
        dc.drawText(cx, h * 0.40, Graphics.FONT_SMALL, t,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.58, Graphics.FONT_XTINY, "START = ping Trio",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(cx, h * 0.68, Graphics.FONT_XTINY, "UP / DOWN = vibration 1-3",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        // Diagnostics for alerts received while the app was closed.
        //   R+/R-/R!  phone-message wake registered / not / registration failed
        //   t  background runs on the 5-minute tick
        //   m  background runs for a message from Trio
        //   d  alerts handed back to the app
        var v = System.getDeviceSettings().monkeyVersion;
        var nT = null; var nM = null; var nD = null; var how = null;
        var reg = "R?";
        try {
            nT = Application.Storage.getValue("bgT");
            nM = Application.Storage.getValue("bgM");
            nD = Application.Storage.getValue("bgCount");
            how = Application.Storage.getValue("bgHow");
            reg = app.regError ? "R!" : (Background.getPhoneAppMessageEventRegistered() ? "R+" : "R-");
        } catch (e) {
        }
        var diag = v[0].toString() + "." + v[1].toString()
            + ((Toybox has :Notifications) ? " N+ " : " N- ") + reg
            + " t" + ((nT != null) ? nT.toString() : "0")
            + " m" + ((nM != null) ? nM.toString() : "0")
            + " d" + ((nD != null) ? nD.toString() : "0");
        dc.drawText(cx, h * 0.78, Graphics.FONT_XTINY, diag,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (how != null) {
            dc.drawText(cx, h * 0.86, Graphics.FONT_XTINY, how.toString(),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }
}

class LinkDelegate extends WatchUi.BehaviorDelegate {
    private var _level = 0;
    function initialize() { BehaviorDelegate.initialize(); }

    function onSelect() as Lang.Boolean {
        var app = getApp();
        var id = app.newId();
        app.pending = id;
        app.pendingSent = System.getTimer();
        app.lastPingMs = -1;
        try {
            Communications.transmit({ "type" => "ping", "id" => id }, null, new QuietListener());
        } catch (e) {
            app.pending = null;
        }
        WatchUi.requestUpdate();
        return true;
    }

    function onNextPage() as Lang.Boolean {
        _level = (_level % 3) + 1;
        Alerts.buzz(_level);
        return true;
    }

    function onPreviousPage() as Lang.Boolean {
        return onNextPage();
    }
}

// ── Alert screen ───────────────────────────────────────────────────────────
class AlertView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var cx = dc.getWidth() / 2;
        var h = dc.getHeight();
        var color = Graphics.COLOR_YELLOW;
        if (app.alertLevel == 2) { color = Graphics.COLOR_ORANGE; }
        if (app.alertLevel >= 3) { color = Graphics.COLOR_RED; }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.28, Graphics.FONT_MEDIUM, "LEVEL " + app.alertLevel.toString(),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.50, Graphics.FONT_SMALL, app.alertText,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.74, Graphics.FONT_XTINY, "any button = dismiss",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class AlertDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() as Lang.Boolean { WatchUi.popView(WatchUi.SLIDE_IMMEDIATE); return true; }
    function onBack() as Lang.Boolean { WatchUi.popView(WatchUi.SLIDE_IMMEDIATE); return true; }
    function onNextPage() as Lang.Boolean { return onSelect(); }
    function onPreviousPage() as Lang.Boolean { return onSelect(); }
}
