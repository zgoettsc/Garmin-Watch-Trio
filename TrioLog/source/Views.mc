using Toybox.Application;
using Toybox.Attention;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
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

// ── Main screen: the same layout as the Trio watch face ───────────────────
// Kept identical to TrioWatchFace/source/TrioWatchFaceView.mc (same fonts,
// positions and colours) so the app can be left open in place of the face.
class StatusView extends WatchUi.View {
    private var _timer = null;
    private var _ticks = 0;

    // BG colour thresholds (mg/dL), as on the watch face
    private const BG_URGENT_LOW  = 55;
    private const BG_LOW         = 70;
    private const BG_HIGH        = 180;
    private const BG_URGENT_HIGH = 250;

    // Data is stale after 10 minutes
    private const DATA_STALE_SEC = 600;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        _ticks = 0;
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 15000, true);
        var app = getApp();
        app.uiReady = true;
        app.requestStatus();
        app.requestAlerts();
        if (app.pendingAlert != null) {
            app.showPendingAlert("prompt");
        }
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    // Redraw every 15 s so the clock is never more than that behind;
    // ask Trio for fresh numbers once a minute.
    function tick() as Void {
        _ticks = _ticks + 1;
        if (_ticks % 4 == 0) {
            getApp().requestStatus();
        }
        if (_ticks % 4 == 2) {
            getApp().requestAlerts();   // keeps the ring current
        }
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var width = dc.getWidth();
        var cx = width / 2;

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var s = app.state;

        // ── Ring: marks this as the app (the watch face has none) and shows the
        // alert state by colour. Open across the bottom third so it clears the
        // link dot, the battery and the data-age line. Level 3 is drawn thicker.
        var ring = app.ringColor();
        var pen = (ring == 0xFF0000) ? 8 : 5;
        dc.setColor(ring, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pen);
        dc.drawArc(cx, dc.getHeight() / 2, width / 2 - pen / 2 - 1, Graphics.ARC_COUNTER_CLOCKWISE, 332, 208);
        dc.setPenWidth(1);

        // ── Zone 1: Date ──
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var dateStr = info.day_of_week + " " + info.month + " " + info.day;
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 40, Graphics.FONT_XTINY, dateStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // ── Zone 2: Time ──
        var clock = System.getClockTime();
        var hours = clock.hour;
        if (!System.getDeviceSettings().is24Hour) {
            if (hours > 12) { hours = hours - 12; }
            if (hours == 0) { hours = 12; }
        }
        var timeStr = hours.toString() + ":" + clock.min.format("%02d");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 82, Graphics.FONT_NUMBER_HOT, timeStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // ── Zone 3: BG + trend arrow ──
        var sgv = (s != null) ? s["sgv"] : null;
        var bgText = (sgv != null) ? sgv.toString() : "--";
        var bgColor = bgColorFor(sgv);
        dc.setColor(bgColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 145, Graphics.FONT_LARGE, bgText,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var bgHalf = dc.getTextWidthInPixels(bgText, Graphics.FONT_LARGE) / 2;
        var dir = (s != null) ? s["direction"] : null;
        drawTrendArrow(dc, cx + bgHalf + 16, 145, (dir != null) ? dir.toString() : null, bgColor);

        // ── Zone 4: Delta ──
        var dText = "--";
        var delta = (s != null) ? s["delta"] : null;
        if (delta != null && !(delta instanceof Lang.String)) {
            var n = delta.toNumber();
            dText = (n >= 0 ? "+" : "") + n.toString();
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 185, Graphics.FONT_SMALL, dText,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // ── Zone 5: IOB / COB ──
        var iob = (s != null) ? s["iob"] : null;
        var cob = (s != null) ? s["cob"] : null;
        var iobText = (iob != null && !(iob instanceof Lang.String)) ? (iob.toFloat().format("%.1f") + "u") : "--";
        var cobText = (cob != null && !(cob instanceof Lang.String)) ? (cob.toFloat().format("%.1f") + "g") : "--";
        var spacing = width / 5;
        dc.setColor(0x00FFFF, Graphics.COLOR_TRANSPARENT);  // cyan
        dc.drawText(cx - spacing, 222, Graphics.FONT_TINY, iobText,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(0xFF5500, Graphics.COLOR_TRANSPARENT);  // orange
        dc.drawText(cx + spacing, 222, Graphics.FONT_TINY, cobText,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // ── Zone 6: link indicator + battery ──
        var sp = width / 4;
        var age = -1;
        if (app.stateTime > 0) {
            age = Time.now().value() - app.stateTime;
            if (age < 0) { age = 0; }
        }
        if (age >= 0 && age < DATA_STALE_SEC) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx - sp, 250, 5);
        } else {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx - sp, 250, Graphics.FONT_XTINY, "X",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        var battStr = System.getSystemStats().battery.toNumber().toString() + "%";
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + sp, 250, Graphics.FONT_XTINY, battStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // ── Zone 7: time since the last data from Trio ──
        var readAgeStr = "--";
        if (age >= 0) {
            readAgeStr = (age / 60).toString() + "m ago T";
        }
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 272, Graphics.FONT_XTINY, readAgeStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function bgColorFor(sgv) {
        if (sgv == null || (sgv instanceof Lang.String)) {
            return Graphics.COLOR_WHITE;
        }
        var bg = sgv.toFloat();
        if (bg < BG_URGENT_LOW || bg > BG_URGENT_HIGH) {
            return Graphics.COLOR_RED;
        }
        if (bg < BG_LOW || bg > BG_HIGH) {
            return Graphics.COLOR_YELLOW;
        }
        return Graphics.COLOR_GREEN;
    }

    private function drawTrendArrow(dc, x, y, trendRaw, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);

        if (trendRaw == null || trendRaw.equals("--")) {
            dc.drawText(x, y, Graphics.FONT_MEDIUM, "-",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        dc.setPenWidth(3);
        var len = 12;
        var hs  = 7;

        if (trendRaw.equals("DoubleUp")) {
            drawArrowUp(dc, x, y - 9, 8, hs);
            drawArrowUp(dc, x, y + 9, 8, hs);
        } else if (trendRaw.equals("SingleUp")) {
            drawArrowUp(dc, x, y, len, hs);
        } else if (trendRaw.equals("FortyFiveUp")) {
            var d = 9;
            dc.drawLine(x - d, y + d, x + d, y - d);
            dc.drawLine(x + d, y - d, x + d - hs, y - d);
            dc.drawLine(x + d, y - d, x + d, y - d + hs);
        } else if (trendRaw.equals("Flat")) {
            dc.drawLine(x - len, y, x + len, y);
            dc.drawLine(x + len, y, x + len - hs, y - hs);
            dc.drawLine(x + len, y, x + len - hs, y + hs);
        } else if (trendRaw.equals("FortyFiveDown")) {
            var d2 = 9;
            dc.drawLine(x - d2, y - d2, x + d2, y + d2);
            dc.drawLine(x + d2, y + d2, x + d2 - hs, y + d2);
            dc.drawLine(x + d2, y + d2, x + d2, y + d2 - hs);
        } else if (trendRaw.equals("SingleDown")) {
            drawArrowDown(dc, x, y, len, hs);
        } else if (trendRaw.equals("DoubleDown")) {
            drawArrowDown(dc, x, y - 9, 8, hs);
            drawArrowDown(dc, x, y + 9, 8, hs);
        } else {
            dc.drawText(x, y, Graphics.FONT_MEDIUM, "-",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        dc.setPenWidth(1);
    }

    private function drawArrowUp(dc, x, y, len, hs) {
        dc.drawLine(x, y + len, x, y - len);
        dc.drawLine(x, y - len, x - hs, y - len + hs);
        dc.drawLine(x, y - len, x + hs, y - len + hs);
    }

    private function drawArrowDown(dc, x, y, len, hs) {
        dc.drawLine(x, y - len, x, y + len);
        dc.drawLine(x, y + len, x - hs, y + len - hs);
        dc.drawLine(x, y + len, x + hs, y + len - hs);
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
        m.addItem(new WatchUi.MenuItem("Alerts", "status, snooze, settings", :alerts, null));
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
        } else if (id == :alerts) {
            AlertsMenu.open();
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
    private var _doneTicks = 0;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        _ticks = 0;
        _doneTicks = 0;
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
        // Confirmed by Trio: show it for 3 seconds, then return to the main screen
        // (this screen plus the menus underneath it). A failure stays up until BACK.
        if (app.resultDone && app.resultOk) {
            _doneTicks = _doneTicks + 1;
            if (_doneTicks >= 3) {
                if (_timer != null) { _timer.stop(); _timer = null; }
                var n = app.menusOpen + 1;
                for (var i = 0; i < n; i++) {
                    WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
                }
                return;
            }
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
        dc.drawText(cx, h * 0.70, Graphics.FONT_XTINY, app.resultDone ? (app.resultOk ? "" : "BACK = done") : "waiting for Trio",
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
        //   m  background runs for a message from Trio
        //   d  alerts handed back to the app
        var v = System.getDeviceSettings().monkeyVersion;
        var nM = null; var nD = null;
        var reg = "R?";
        try {
            nM = Application.Storage.getValue("bgM");
            nD = Application.Storage.getValue("bgCount");
            reg = app.regError ? "R!" : (Background.getPhoneAppMessageEventRegistered() ? "R+" : "R-");
        } catch (e) {
        }
        var diag = v[0].toString() + "." + v[1].toString()
            + " " + reg
            + " m" + ((nM != null) ? nM.toString() : "0")
            + " d" + ((nD != null) ? nD.toString() : "0");
        dc.drawText(cx, h * 0.78, Graphics.FONT_XTINY, diag,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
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
        var head = "LEVEL " + app.alertLevel.toString();
        if (app.alertKind.equals("high")) { head = "HIGH"; }
        if (app.alertKind.equals("low")) { head = "LOW  " + head; }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.28, Graphics.FONT_MEDIUM, head,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        // Trio sends "Level 2: low, eat": the level is already in the heading.
        var text = app.alertText;
        var colon = text.find(": ");
        if (colon != null && text.length() > 7 && text.substring(0, 5).equals("Level")) {
            text = text.substring(colon + 2, text.length());
        }
        dc.drawText(cx, h * 0.50, Graphics.FONT_SMALL, text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.74, Graphics.FONT_XTINY, "any button = got it",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

// Any button acknowledges the alert (Trio stops repeating a low) and closes it.
class AlertDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() as Lang.Boolean {
        getApp().ackAlert();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        return true;
    }
    function onBack() as Lang.Boolean { return onSelect(); }
    function onNextPage() as Lang.Boolean { return onSelect(); }
    function onPreviousPage() as Lang.Boolean { return onSelect(); }
}
