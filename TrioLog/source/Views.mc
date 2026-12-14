using Toybox.Application;
using Toybox.Attention;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Graphics;
using Toybox.Lang;
using Toybox.Math;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.Timer;
using Toybox.WatchUi;

// Vibration. buzz() is the light feedback after an action (1 = done, 3 = failed).
// alert() is for alerts: the same number of buzzes at every level, each buzz longer as the
// level goes up (short, medium, long). Trio can send its own numbers with the alert.
module Alerts {
    var left = 0;
    var strength = 100;
    var length = 200;
    var timer = null;
    const GAP = 200;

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

    function clamp(v, low as Lang.Number, high as Lang.Number, fallback as Lang.Number) as Lang.Number {
        if (v == null || v instanceof Lang.String || !(v has :toNumber)) { return fallback; }
        var n = v.toNumber();
        if (n == null) { return fallback; }
        return n < low ? low : (n > high ? high : n);
    }

    // vibe: [count, strength %, milliseconds per buzz] from Trio, or null for the defaults.
    function alert(level as Lang.Number, vibe) as Void {
        if (!(Attention has :vibrate)) { return; }
        var count = 5;
        strength = 100;
        length = level <= 1 ? 200 : (level == 2 ? 500 : 900);
        if (vibe instanceof Lang.Array && vibe.size() >= 3) {
            count = clamp(vibe[0], 1, 10, count);
            strength = clamp(vibe[1], 10, 100, strength);
            length = clamp(vibe[2], 100, 1500, length);
        }
        if (timer != null) { timer.stop(); timer = null; }
        left = count;
        play();
    }

    // The watch takes at most 8 steps per pattern, so a long pattern is played in parts of
    // four buzzes, each part started when the one before has finished.
    function play() as Void {
        timer = null;
        if (left <= 0) { return; }
        var n = left > 4 ? 4 : left;
        var p = [];
        for (var i = 0; i < n; i++) {
            p.add(new Attention.VibeProfile(strength, length));
            if (i < n - 1) { p.add(new Attention.VibeProfile(0, GAP)); }
        }
        left -= n;
        Attention.vibrate(p);
        if (left > 0) {
            timer = new Timer.Timer();
            timer.start(new Lang.Method(Alerts, :play), n * (length + GAP), false);
        }
    }
}

// ── Main screen ────────────────────────────────────────────────────────────
// "Time over glucose" (design A, chosen 2026-11-29): large clock, a glucose
// line, IOB / COB, and a status ring. Colours and the trend arrows follow the
// Trio watch face so the two read the same way.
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
        app.requestOverrides();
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

    // Layout "time over glucose": a large clock, then one line with glucose,
    // arrow and change, then IOB / COB, then link, data age and battery.
    // Positions are fractions of the screen so other round sizes work too;
    // the clock takes the largest number font that fits the width.
    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var width = dc.getWidth();
        var h = dc.getHeight();
        var cx = width / 2;
        var VC = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var VL = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var s = app.state;

        // ── Ring: marks this as the app (the watch face has none) and shows the
        // alert state by colour. Level 3 is drawn thicker.
        var ring = app.ringColor();
        var pen = (ring == 0xFF0000) ? 9 : 6;
        dc.setColor(ring, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pen);
        dc.drawCircle(cx, h / 2, width / 2 - pen / 2 - 1);
        dc.setPenWidth(1);

        // ── Date ──
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var dateStr = info.day_of_week + " " + info.month + " " + info.day;
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.15, Graphics.FONT_XTINY, dateStr, VC);

        // ── Time: the largest element ──
        var clock = System.getClockTime();
        var hours = clock.hour;
        if (!System.getDeviceSettings().is24Hour) {
            if (hours > 12) { hours = hours - 12; }
            if (hours == 0) { hours = 12; }
        }
        var timeStr = hours.toString() + ":" + clock.min.format("%02d");
        var timeFont = Graphics.FONT_NUMBER_THAI_HOT;
        var room = width - 44;   // keeps the digits inside the ring
        if (dc.getTextWidthInPixels(timeStr, timeFont) > room) { timeFont = Graphics.FONT_NUMBER_HOT; }
        if (dc.getTextWidthInPixels(timeStr, timeFont) > room) { timeFont = Graphics.FONT_NUMBER_MEDIUM; }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.35, timeFont, timeStr, VC);

        // ── Divider, or status words in its place: "POD" in red when the pod must be
        // changed before tonight, and the name of a running override in blue. ──
        var podDue = (s != null) && (s["podChange"] == true);
        var ovr = app.overrideName;
        if (ovr.length() > 14) { ovr = ovr.substring(0, 14); }
        if (!podDue && ovr.equals("")) {
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(width * 0.22, h * 0.535, width * 0.78, h * 0.535);
        } else {
            var wPod = podDue ? dc.getTextWidthInPixels("POD", Graphics.FONT_XTINY) : 0;
            var wOvr = ovr.equals("") ? 0 : dc.getTextWidthInPixels(ovr, Graphics.FONT_XTINY);
            var sep = (podDue && wOvr > 0) ? 10 : 0;
            var sx = cx - (wPod + sep + wOvr) / 2;
            if (podDue) {
                dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
                dc.drawText(sx, h * 0.535, Graphics.FONT_XTINY, "POD", VL);
            }
            if (wOvr > 0) {
                dc.setColor(0x00AAFF, Graphics.COLOR_TRANSPARENT);
                dc.drawText(sx + wPod + sep, h * 0.535, Graphics.FONT_XTINY, ovr, VL);
            }
        }

        // ── Glucose line: number, arrow, change, centred as one group ──
        var sgv = (s != null) ? s["sgv"] : null;
        var bgText = (sgv != null) ? sgv.toString() : "--";
        // Number fonts only hold digits, so the placeholder uses a text font.
        var bgFont = (sgv != null) ? Graphics.FONT_NUMBER_MILD : Graphics.FONT_LARGE;
        var bgColor = bgColorFor(sgv);
        var dText = "--";
        var delta = (s != null) ? s["delta"] : null;
        if (delta != null && !(delta instanceof Lang.String)) {
            var n = delta.toNumber();
            dText = (n >= 0 ? "+" : "") + n.toString();
        }
        var dir = (s != null) ? s["direction"] : null;
        var wBg = dc.getTextWidthInPixels(bgText, bgFont);
        var wDelta = dc.getTextWidthInPixels(dText, Graphics.FONT_SMALL);
        var arrowW = 28;
        var gap = 8;
        var rowY = h * 0.655;
        var x = cx - (wBg + gap + arrowW + gap + wDelta) / 2;
        dc.setColor(bgColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, rowY, bgFont, bgText, VL);
        drawTrendArrow(dc, x + wBg + gap + arrowW / 2, rowY, (dir != null) ? dir.toString() : null, bgColor);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + wBg + gap + arrowW + gap, rowY, Graphics.FONT_SMALL, dText, VL);

        // ── IOB / COB ──
        var iob = (s != null) ? s["iob"] : null;
        var cob = (s != null) ? s["cob"] : null;
        var iobText = (iob != null && !(iob instanceof Lang.String)) ? (iob.toFloat().format("%.1f") + "u") : "--";
        var cobText = (cob != null && !(cob instanceof Lang.String)) ? (cob.toFloat().format("%.1f") + "g") : "--";
        dc.setColor(0x00FFFF, Graphics.COLOR_TRANSPARENT);  // cyan
        dc.drawText(cx - width * 0.14, h * 0.805, Graphics.FONT_TINY, iobText, VC);
        dc.setColor(0xFF5500, Graphics.COLOR_TRANSPARENT);  // orange
        dc.drawText(cx + width * 0.14, h * 0.805, Graphics.FONT_TINY, cobText, VC);

        // ── Bottom row: link, data age, battery ──
        var age = -1;
        if (app.stateTime > 0) {
            age = Time.now().value() - app.stateTime;
            if (age < 0) { age = 0; }
        }
        var by = h * 0.905;
        if (age >= 0 && age < DATA_STALE_SEC) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx - width * 0.14, by, 4);
        } else {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx - width * 0.14, by, Graphics.FONT_XTINY, "X", VC);
        }
        var ageStr = "--";
        if (age >= 0) {
            ageStr = (age < 60) ? "now" : ((age / 60).toString() + "m");
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx - width * 0.045, by, Graphics.FONT_XTINY, ageStr, VC);
        var battStr = System.getSystemStats().battery.toNumber().toString() + "%";
        dc.drawText(cx + width * 0.11, by, Graphics.FONT_XTINY, battStr, VC);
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

    // UP / DOWN: the 3-hour graph page.
    function onNextPage() as Lang.Boolean {
        WatchUi.pushView(new GraphView(), new GraphDelegate(), WatchUi.SLIDE_UP);
        return true;
    }

    function onPreviousPage() as Lang.Boolean {
        return onNextPage();
    }

    // START / top-right button
    function onSelect() as Lang.Boolean {
        var m = new WatchUi.Menu2({ :title => "Trio" });
        var later = getApp().laterGrams;
        if (later > 0) {
            m.addItem(new WatchUi.MenuItem("Cancel later carbs", later.toString() + " g still to come", :mealCancel, null));
        }
        m.addItem(new WatchUi.MenuItem("Ate", "a saved meal, or a new one", :ate, null));
        m.addItem(new WatchUi.MenuItem("Bolus check", "is a bolus recommended?", :bolusCheck, null));
        m.addItem(new WatchUi.MenuItem("Rescue carbs", "not counted or dosed", :rescue, null));
        m.addItem(new WatchUi.MenuItem("Health log", "medications, alcohol...", :health, null));
        m.addItem(new WatchUi.MenuItem("More", "overrides, alerts, link", :more, null));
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
            LogMenus.pushRescue();
        } else if (id == :ate) {
            LogMenus.pushSize();
        } else if (id == :more) {
            var m = new WatchUi.Menu2({ :title => "More" });
            m.addItem(new WatchUi.MenuItem("Overrides", "start or cancel", :overrides, null));
            m.addItem(new WatchUi.MenuItem("Alerts", "status, snooze, settings", :alerts, null));
            m.addItem(new WatchUi.MenuItem("Didn't eat", "label only", :noteat, null));
            m.addItem(new WatchUi.MenuItem("Cancel later carbs", "slow meal portions", :mealCancel, null));
            m.addItem(new WatchUi.MenuItem("Link check", null, :link, null));
            WatchUi.pushView(m, new MoreMenuDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :health) {
            HealthLogMenu.open();
        } else if (id == :bolusCheck) {
            getApp().sendLog({ "type" => "bolusCheck" }, "Asking Trio...", 1, false);
        } else if (id == :mealCancel) {
            // Cancelling only ever means fewer carbs, so one press is enough.
            getApp().sendLog({ "type" => "mealCancel" }, "Sending...", 1, false);
        }
    }
}

// "More": the things used now and then. Each one takes the place of this menu,
// so everything underneath is as deep as when it was opened from the main menu.
class MoreMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        if (id == :overrides) {
            OverridesMenu.open();
        } else if (id == :alerts) {
            AlertsMenu.open();
        } else if (id == :noteat) {
            getApp().sendLog({ "type" => "noteat" }, "Sending...", 1, false);
        } else if (id == :mealCancel) {
            getApp().sendLog({ "type" => "mealCancel" }, "Sending...", 1, false);
        } else if (id == :link) {
            WatchUi.pushView(new LinkView(), new LinkDelegate(), WatchUi.SLIDE_LEFT);
        }
    }
}

// The rescue and "Ate" menus, shared by the main menu and the "Did you eat?" menu.
module LogMenus {
    function pushRescue() as Void {
        WatchUi.pushView(rescueMenu(), new RescueMenuDelegate(2), WatchUi.SLIDE_LEFT);
    }

    // One rescue list everywhere: starred rescue foods from Trio, then the plain amounts.
    function rescueMenu() {
        var m = new WatchUi.Menu2({ :title => "Rescue" });
        // Starred rescue presets from Trio first (their ids are 100 and up), then plain amounts.
        // Under 80 mg/dL the fast foods (juice, tabs) come first; at 80 or above the others do.
        // With no glucose reading, or no food marked fast, the order is Trio's.
        var rescues = getApp().rescues;
        if (rescues != null) {
            var st = getApp().state;
            var sgv = (st != null) ? st["sgv"] : null;
            var low = (sgv != null && !(sgv instanceof Lang.String) && sgv.toNumber() > 0 && sgv.toNumber() < 80);
            for (var pass = 0; pass < 2; pass++) {
                for (var i = 0; i < rescues.size(); i++) {
                    var one = rescues[i];
                    if (!(one instanceof Lang.Array) || one.size() < 3) { continue; }
                    var fast = (one.size() >= 4 && one[3].toString().equals("fast"));
                    if ((fast == low) != (pass == 0)) { continue; }
                    var sub = one[2].toString() + (fast ? ", fast" : "");
                    m.addItem(new WatchUi.MenuItem(one[1].toString(), sub, 100 + i, null));
                }
            }
        }
        // One item per food since 2026-12-14 (taken as half to double): the plain amounts only
        // when Trio has sent no starred rescue foods.
        if (rescues == null || rescues.size() == 0) {
            m.addItem(new WatchUi.MenuItem("10 g", null, 10, null));
            m.addItem(new WatchUi.MenuItem("15 g", null, 15, null));
            m.addItem(new WatchUi.MenuItem("20 g", null, 20, null));
            m.addItem(new WatchUi.MenuItem("30 g", null, 30, null));
        }
        return m;
    }

    // How much of one rescue food: half, one, one and a half or two of it. Starts on one.
    function rescueAmountMenu(one as Lang.Array) {
        var name = one[1].toString();
        var grams = one[2].toString();
        var space = grams.find(" ");
        if (space != null) { grams = grams.substring(0, space); }
        var each = grams.toFloat();
        var m = new WatchUi.Menu2({ :title => name });
        var labels = ["1/2", "1", "1 1/2", "2"];
        for (var h = 1; h <= 4; h++) {
            var g = (each == null) ? "" : ((each * h / 2.0) + 0.5).toNumber().toString() + " g";
            m.addItem(new WatchUi.MenuItem(labels[h - 1], g, h, null));
        }
        m.setFocus(1);
        return m;
    }

    // "Meal": size, speed and when on one screen (Meal.mc).
    function pushSize() as Void {
        pushMeal(null);
    }

    // replaces: the plan of an offer this meal takes the place of, or null.
    // With starred meal presets from Trio, a list of them comes first, then "Other meal".
    function pushMeal(replaces) as Void {
        var meals = getApp().meals;
        if (meals == null || meals.size() == 0) {
            var v = new MealView();
            v.replaces = replaces;
            WatchUi.pushView(v, new MealDelegate(v), WatchUi.SLIDE_LEFT);
            return;
        }
        // Ate: saved meals, or a new one. Each choice takes this menu's place, so the
        // screens underneath count the same as without saved meals.
        var m = new WatchUi.Menu2({ :title => "Ate" });
        m.addItem(new WatchUi.MenuItem("Saved meals", "starred and recent", :saved, null));
        m.addItem(new WatchUi.MenuItem("New meal", "size, speed, when", :other, null));
        WatchUi.pushView(m, new MealPickDelegate(replaces), WatchUi.SLIDE_LEFT);
    }

    // Starred meals first, then the others eaten in the last 7 days (Trio sends them in that order).
    function savedMenu() {
        var meals = getApp().meals;
        var m = new WatchUi.Menu2({ :title => "Saved meals" });
        for (var i = 0; i < meals.size(); i++) {
            var one = meals[i];
            if (one instanceof Lang.Array && one.size() >= 3) {
                m.addItem(new WatchUi.MenuItem(one[1].toString(), one[2].toString(), i, null));
            }
        }
        return m;
    }

    // Low alert: shown in place of the alert screen when START is pressed on it.
    // Not every low needs more carbs (they may already be on board), so the
    // first choice acknowledges without logging any.
    function lowMenu() {
        var m = new WatchUi.Menu2({ :title => "Low" });
        m.addItem(new WatchUi.MenuItem("Got it, no carbs", "acknowledge only", :gotit, null));
        m.addItem(new WatchUi.MenuItem("Rescue", "not counted or dosed", :rescue, null));
        return m;
    }

    // High alert: quiet highs for whole hours, straight from the alert.
    function highMenu() {
        var m = new WatchUi.Menu2({ :title => "High: quiet for" });
        for (var h = 1; h <= 8; h++) {
            m.addItem(new WatchUi.MenuItem(h.toString() + " h", null, h * 60, null));
        }
        return m;
    }

    // "Did you eat?": shown in place of the alert screen when START is pressed on it.
    function riseMenu() {
        var m = new WatchUi.Menu2({ :title => "Did you eat?" });
        m.addItem(new WatchUi.MenuItem("Ate", "size, speed, when", :ate, null));
        m.addItem(new WatchUi.MenuItem("Didn't eat", "label only", :noteat, null));
        m.addItem(new WatchUi.MenuItem("Rescue carbs", "not counted or dosed", :rescue, null));
        return m;
    }
}

// Answers to a low alert. Logging a rescue acknowledges the low in Trio; so
// does "Got it, no carbs". Leaving with BACK does neither, and Trio repeats.
class LowMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :gotit) {
            getApp().sendLog({ "type" => "alertAck", "kind" => "low" }, "Sending...", 1, false);
        } else {
            // The rescue list takes this menu's place: still one screen above the alert.
            WatchUi.switchToView(LogMenus.rescueMenu(), new RescueMenuDelegate(1), WatchUi.SLIDE_LEFT);
        }
    }
}

// Same choices as the main menu's logging entries; one menu deep, like the main menu.
class RiseMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :ate) {
            LogMenus.pushSize();
        } else if (id == :rescue) {
            LogMenus.pushRescue();
        } else if (id == :noteat) {
            getApp().sendLog({ "type" => "noteat" }, "Sending...", 1, false);
        }
    }
}

class RescueMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _depth as Lang.Number;
    // depth: how many screens to leave once the rescue is sent.
    function initialize(depth as Lang.Number) {
        Menu2InputDelegate.initialize();
        _depth = depth;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var grams = item.getId() as Lang.Number;
        if (grams >= 100) {
            var rescues = getApp().rescues;
            if (rescues == null || grams - 100 >= rescues.size()) { return; }
            var one = rescues[grams - 100];
            // How much of it next; one more screen to leave once it is sent.
            WatchUi.pushView(LogMenus.rescueAmountMenu(one), new RescueAmountDelegate(one, _depth + 1), WatchUi.SLIDE_LEFT);
            return;
        }
        Confirm.ask("Rescue " + grams.toString() + " g", "not counted or dosed",
            { "type" => "rescue", "grams" => grams }, "Sending " + grams.toString() + " g...", _depth);
    }
}

// Half, one, one and a half or two of a rescue food; Trio works out the grams from its own item.
class RescueAmountDelegate extends WatchUi.Menu2InputDelegate {
    private var _one as Lang.Array;
    private var _depth as Lang.Number;
    function initialize(one as Lang.Array, depth as Lang.Number) {
        Menu2InputDelegate.initialize();
        _one = one;
        _depth = depth;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var halves = item.getId() as Lang.Number;
        var sub = item.getSubLabel();
        var labels = ["1/2", "1", "1 1/2", "2"];
        var title = "Rescue " + _one[1].toString() + (halves == 2 ? "" : " x" + labels[halves - 1]);
        Confirm.ask(title, sub != null ? sub.toString() : "",
            { "type" => "rescue", "preset" => _one[0].toString(), "halves" => halves }, "Sending...", _depth);
    }
}

// ── Bolus check: what Trio's calculator recommends right now, with no new carbs ──
// The amount is Trio's; the watch sends back only the id, after the 3-second hold.
module BolusCheck {
    function num(v, digits as Lang.Number) as Lang.String {
        if (v == null || v instanceof Lang.String || !(v has :toFloat)) { return "?"; }
        return v.toFloat().format(digits == 0 ? "%d" : "%.2f");
    }

    function show(c as Lang.Dictionary) as Void {
        var u = c["units"];
        var give = u != null && !(u instanceof Lang.String) && u.toFloat() > 0.0;
        var why = c["why"] != null ? c["why"].toString() : "Nothing recommended";
        if (give) {
            var plan = c["plan"] != null ? c["plan"].toString() : "";
            var info = "BG " + num(c["bg"], 0) + "  IOB " + num(c["iob"], 2) + "  COB " + num(c["cob"], 0);
            Confirm.show("Bolus " + MealOffer.units(u) + " U", info,
                { "type" => "checkBolus", "plan" => plan }, "Bolusing...", getApp().menusOpen, "BACK = not now", null);
            return;
        }
        var m = new WatchUi.Menu2({ :title => give ? "Bolus " + MealOffer.units(u) + " U?" : "No bolus" });
        if (give) {
            m.addItem(new WatchUi.MenuItem("Bolus " + MealOffer.units(u) + " U", "hold to give", :bolus, null));
        } else {
            m.addItem(new WatchUi.MenuItem(why, null, :none, null));
        }
        if (c["bg"] != null) {
            m.addItem(new WatchUi.MenuItem("Glucose " + num(c["bg"], 0), null, :none, null));
        }
        if (c["iob"] != null) {
            m.addItem(new WatchUi.MenuItem("IOB " + num(c["iob"], 2) + " U", "COB " + num(c["cob"], 0) + " g", :none, null));
        }
        m.addItem(new WatchUi.MenuItem(give ? "Not now" : "Close", null, :close, null));
        WatchUi.switchToView(m, new BolusCheckDelegate(c), WatchUi.SLIDE_IMMEDIATE);
    }
}

class BolusCheckDelegate extends WatchUi.Menu2InputDelegate {
    private var _check;
    function initialize(check) {
        Menu2InputDelegate.initialize();
        _check = check;
    }
    function close() as Void {
        var menus = getApp().menusOpen + 1;
        for (var i = 0; i < menus; i++) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :bolus) {
            var plan = _check["plan"] != null ? _check["plan"].toString() : "";
            Confirm.ask("Bolus " + MealOffer.units(_check["units"]) + " U", "bolus check",
                { "type" => "checkBolus", "plan" => plan }, "Bolusing...", getApp().menusOpen + 1);
        } else if (id == :close) {
            close();
        }
    }
    function onBack() as Void {
        close();
    }
}

// The list of starred meals. A choice takes this list's place with the meal screen, so
// the screens underneath count the same as without presets.
class MealPickDelegate extends WatchUi.Menu2InputDelegate {
    private var _replaces;
    function initialize(replaces) {
        Menu2InputDelegate.initialize();
        _replaces = replaces;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :saved) {
            WatchUi.switchToView(LogMenus.savedMenu(), new MealPickDelegate(_replaces), WatchUi.SLIDE_LEFT);
            return;
        }
        var v = new MealView();
        v.replaces = _replaces;
        if (id instanceof Lang.Number) {
            var meals = getApp().meals;
            if (id < meals.size()) { v.usePreset(meals[id]); }
        }
        WatchUi.switchToView(v, new MealDelegate(v), WatchUi.SLIDE_LEFT);
    }
}

// ── Meal offer: after an Ate label, when Trio has "offer carbs and a bolus" switched on ──
// Trio sends the carbs for the label and the bolus its calculator recommends. The amounts
// are Trio's; the watch sends back only the plan id, after the 3-second hold.
module MealOffer {
    function units(v) as Lang.String {
        if (v == null || v instanceof Lang.String || !(v has :toFloat)) { return "0"; }
        return v.toFloat().format("%.2f");
    }

    function show(offer as Lang.Dictionary) as Void {
        var carbs = offer["carbs"] != null ? offer["carbs"].toString() : "?";
        var later = offer["later"];
        var hasLater = later != null && !(later instanceof Lang.String) && later.toNumber() > 0;
        var u = offer["units"];
        var hasBolus = u != null && !(u instanceof Lang.String) && u.toFloat() > 0.0;
        var detail = carbs + " g now" + (hasLater ? ", " + later.toString() + " g later" : "");
        // A meal preset: when its later carbs begin, and whether it is still a draft.
        // (Two lines: the name, then the carbs.)
        if (offer["name"] != null) {
            if (hasLater && offer["from"] != null) { detail = carbs + " g now, " + later.toString() + " g from " + offer["from"].toString(); }
            detail = offer["name"].toString() + (offer["used"] != null ? " · " + offer["used"].toString() : "") + "\n" + detail;
        }
        var plan = offer["plan"] != null ? offer["plan"].toString() : "";
        if (hasBolus) {
            // The offer and its confirmation on one screen; DOWN opens the other choices.
            Confirm.show("Bolus " + units(u) + " U", detail, { "type" => "mealBolus", "plan" => plan },
                "Bolusing...", getApp().menusOpen, "DOWN other · BACK remove", new MealAlt(plan, detail, 2));
        } else {
            // Nothing to bolus: the other choices take the result screen's place.
            WatchUi.switchToView(MealAlt.menu("No bolus"), new MealAltDelegate(plan, detail, 1), WatchUi.SLIDE_IMMEDIATE);
        }
    }
}

// The choices beside the bolus: carbs only, label only, or change the meal.
// under = how many screens lie between this menu and the main screen, this menu not counted.
class MealAlt {
    private var _plan;
    private var _detail;
    private var _under;
    function initialize(plan, detail, under) {
        _plan = plan;
        _detail = detail;
        _under = under;
    }
    function open() as Void {
        WatchUi.pushView(MealAlt.menu("Instead"), new MealAltDelegate(_plan, _detail, _under), WatchUi.SLIDE_UP);
    }
    static function menu(title as Lang.String) {
        var m = new WatchUi.Menu2({ :title => title });
        m.addItem(new WatchUi.MenuItem("Carbs only", "no bolus", :carbs, null));
        m.addItem(new WatchUi.MenuItem("Label only", "nothing entered", :label, null));
        m.addItem(new WatchUi.MenuItem("Change the meal", "size, speed, when", :change, null));
        return m;
    }
}

class MealAltDelegate extends WatchUi.Menu2InputDelegate {
    private var _plan;
    private var _detail;
    private var _under;
    function initialize(plan, detail, under) {
        Menu2InputDelegate.initialize();
        _plan = plan;
        _detail = detail;
        _under = under;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :carbs) {
            Confirm.ask("Carbs only", _detail + ", no bolus", { "type" => "mealCarbs", "plan" => _plan }, "Sending...", _under + 1);
        } else if (id == :label) {
            for (var i = 0; i < _under + 1; i++) {
                WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            }
        } else if (id == :change) {
            // Back to the main menu, then the meal screen again. Trio takes back the label
            // saved for the first choice when the new one arrives.
            for (var j = 0; j < _under; j++) {
                WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            }
            LogMenus.pushMeal(_plan);
        }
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
        // A bolus gets a minute: the pump has to answer first. If nothing comes back, the bolus
        // may still have been given, so the message says to look before trying again.
        if (!app.resultDone && _ticks >= (app.pendingSlow ? 60 : 20) && app.pending != null) {
            app.fail(app.pending, app.pendingSlow ? "No answer. Check Trio before bolusing again" : "No answer from Trio");
        }
        // Confirmed by Trio: show it for 3 seconds, then return to the main screen
        // (this screen plus the menus underneath it). A failure stays up until BACK.
        // Trio offered carbs and a bolus for the meal just labelled: show the choice in place of
        // this screen. Nothing is entered or given until the hold on the next screen.
        if (app.resultDone && app.resultOk && app.checkOffer != null) {
            var check = app.checkOffer;
            app.checkOffer = null;
            if (_timer != null) { _timer.stop(); _timer = null; }
            BolusCheck.show(check);
            return;
        }
        if (app.resultDone && app.resultOk && app.mealOffer != null) {
            var offer = app.mealOffer;
            app.mealOffer = null;
            if (_timer != null) { _timer.stop(); _timer = null; }
            MealOffer.show(offer);
            return;
        }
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
        // Letting go of START after a hold-to-confirm arrives here as a press: ignore
        // input for the first moment so the result is not closed before it is seen.
        if (System.getTimer() - getApp().pendingSent < 1500) {
            return true;
        }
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
    private var _timer = null;

    function initialize() { View.initialize(); }

    // Redrawn every second so a ping that goes unanswered says so after 15 seconds.
    function onShow() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 1000, true);
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function tick() as Void {
        if (getApp().pending != null) { WatchUi.requestUpdate(); }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var cx = dc.getWidth() / 2;
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        // Says where a ping got to, so "nothing happens" can be told apart:
        //   not sent        the watch could not hand it to the phone (Bluetooth / Garmin Connect)
        //   sent, no answer the phone took it but Trio has not replied (Trio not open or not registered)
        var t = "press START";
        var sub = "";
        if (app.pending != null) {
            var waited = (System.getTimer() - app.pendingSent) / 1000;
            if (app.linkNote.equals("sent")) {
                t = (waited >= 15) ? "no answer from Trio" : "sent, waiting...";
                sub = (waited >= 15) ? "open Trio on the phone" : "";
            } else {
                t = (waited >= 15) ? "not leaving the watch" : "pinging...";
                sub = (waited >= 15) ? "check Garmin Connect" : "";
            }
        } else if (app.linkNote.equals("not sent")) {
            t = "could not send";
            sub = "check Garmin Connect";
        } else if (app.lastPingMs >= 0) {
            t = "round trip " + app.lastPingMs.toString() + " ms";
        }
        dc.drawText(cx, h * 0.38, Graphics.FONT_SMALL, t,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (!sub.equals("")) {
            dc.setColor(Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.48, Graphics.FONT_XTINY, sub,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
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
            app.linkNote = "";
            Communications.transmit({ "type" => "ping", "id" => id }, null, new LinkListener());
        } catch (e) {
            app.pending = null;
            app.linkNote = "not sent";
        }
        WatchUi.requestUpdate();
        return true;
    }

    function onNextPage() as Lang.Boolean {
        _level = (_level % 3) + 1;
        Alerts.alert(_level, null);
        return true;
    }

    function onPreviousPage() as Lang.Boolean {
        return onNextPage();
    }
}

// ── Alert screen ───────────────────────────────────────────────────────────
// Shows what the alert is, the live glucose with arrow and change, and the
// last hour against the limit that matters, all updated while it is up.
//
// It stays until answered or until the reason has passed:
//   low    Trio reports that no low level applies any more (or, with a Trio
//          that does not say, glucose is above the limit and has risen twice)
//   high   back under the high limit (or fallen twice)
//   rise   no longer rising, or 15 minutes
//   any    handled elsewhere (acknowledged or snoozed on the phone)
// Closing this way is not an acknowledgement: Trio alerts again if needed.
class AlertView extends WatchUi.View {
    private var _timer = null;
    private var _ticks = 0;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        _ticks = 0;
        getApp().requestHistory();
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 15000, true);
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function tick() as Void {
        var app = getApp();
        _ticks = _ticks + 1;
        if (_ticks % 4 == 0) {
            app.requestStatus();
            app.requestHistory();
        }
        if (_ticks % 4 == 2) {
            app.requestAlerts();
        }
        if (app.alertShowing && reasonPassed()) {
            app.alertShowing = false;
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            return;
        }
        WatchUi.requestUpdate();
    }

    // The last hour in 13 five-minute slots, oldest first, 0 where missing.
    private function hour() as Lang.Array {
        var app = getApp();
        var now = Time.now().value();
        var out = new [13];
        for (var i = 0; i < 13; i++) { out[i] = 0; }
        if (app.history instanceof Lang.Array && app.history.size() == 36 && now - app.historyTime < 400) {
            for (var k = 0; k < 13; k++) {
                var v = app.history[23 + k];
                out[k] = (v != null) ? v : 0;
            }
        } else {
            var h = app.localHist;
            for (var j = 0; j < h.size(); j++) {
                var idx = 12 - ((now - h[j][0] + 150) / 300);
                if (idx >= 0 && idx < 13) { out[idx] = h[j][1]; }
            }
        }
        var s = app.state;
        var sgv = (s != null) ? s["sgv"] : null;
        if (out[12] == 0 && sgv != null && !(sgv instanceof Lang.String)) { out[12] = sgv.toNumber(); }
        return out;
    }

    private function limit(key, fallback) {
        var v = AlertsMenu.get("settings", key);
        return (v != null && !(v instanceof Lang.String)) ? v.toNumber() : fallback;
    }

    private function reasonPassed() as Lang.Boolean {
        var app = getApp();
        var now = Time.now().value();
        var kind = app.alertKind;
        var d = hour();
        var fresh = app.alertsTime > app.alertTime + 20;   // status newer than the alert
        var have3 = d[12] > 0 && d[11] > 0 && d[10] > 0;
        if (kind.equals("low")) {
            var st = AlertsMenu.get("low", "status");
            if (fresh && st != null && st.equals("acknowledged")) { return true; }
            var lvl = AlertsMenu.get("low", "now");
            if (fresh && lvl != null && !(lvl instanceof Lang.String)) {
                return lvl.toNumber() == 0;
            }
            return have3 && d[12] > limit("lowLine", 70) && d[12] > d[11] && d[11] > d[10];
        }
        if (kind.equals("high")) {
            if (fresh && AlertsMenu.get("high", "snoozed") == true) { return true; }
            var hi = AlertsMenu.get("high", "now");
            if (fresh && hi != null) { return hi == false; }
            return have3 && d[12] < d[11] && d[11] < d[10];
        }
        if (kind.equals("rise")) {
            if (now - app.alertTime > 900) { return true; }
            return now - app.alertTime > 300 && d[12] > 0 && d[11] > 0 && d[12] <= d[11];
        }
        return false;
    }

    private function colorFor(v) {
        if (v < 55 || v > 250) { return Graphics.COLOR_RED; }
        if (v < 70 || v > 180) { return Graphics.COLOR_YELLOW; }
        return Graphics.COLOR_GREEN;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var VC = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var VL = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        var kind = app.alertKind;
        var isLow = kind.equals("low");
        var isHigh = kind.equals("high");
        var isRise = kind.equals("rise");

        // Colour and heading by kind and level.
        var color = 0xFFFF00;
        if (app.alertLevel == 2) { color = 0xFF5500; }
        if (app.alertLevel >= 3) { color = 0xFF0000; }
        var head = "LEVEL " + app.alertLevel.toString();
        if (isLow) { head = "LOW  " + head; }
        if (isHigh) { head = "HIGH"; color = 0xAA00FF; }
        if (isRise) { head = "RISING"; color = 0x00AAFF; }
        if (kind.equals("pod")) { head = "POD"; color = 0xFF5500; }
        if (kind.equals("override")) { head = "START = TURN OFF"; color = 0x00AAFF; }
        if (kind.equals("check")) { head = "CHECK"; color = 0xAA00FF; }
        if (kind.equals("meal")) { head = "MEAL"; color = 0x00AA00; }

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var pen = (color == 0xFF0000) ? 9 : 6;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pen);
        dc.drawCircle(cx, h / 2, w / 2 - pen / 2 - 1);
        dc.setPenWidth(1);

        dc.drawText(cx, h * 0.13, Graphics.FONT_XTINY, head, VC);

        // Live glucose, arrow and change, centred as one group.
        var s = app.state;
        var sgv = (s != null) ? s["sgv"] : null;
        var bgText = (sgv != null) ? sgv.toString() : "--";
        var bgFont = (sgv != null) ? Graphics.FONT_NUMBER_MEDIUM : Graphics.FONT_LARGE;
        var bgColor = Graphics.COLOR_WHITE;
        if (sgv != null && !(sgv instanceof Lang.String)) { bgColor = colorFor(sgv.toNumber()); }
        var dText = "";
        var delta = (s != null) ? s["delta"] : null;
        if (delta != null && !(delta instanceof Lang.String)) {
            var n = delta.toNumber();
            dText = (n >= 0 ? "+" : "") + n.toString();
        }
        var dir = (s != null) ? s["direction"] : null;
        var wBg = dc.getTextWidthInPixels(bgText, bgFont);
        var wD = dc.getTextWidthInPixels(dText, Graphics.FONT_SMALL);
        var rowY = h * 0.28;
        var x = cx - (wBg + 8 + 28 + 8 + wD) / 2;
        dc.setColor(bgColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, rowY, bgFont, bgText, VL);
        TrendArrow.draw(dc, x + wBg + 8 + 14, rowY, (dir != null) ? dir.toString() : null, bgColor);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + wBg + 8 + 28 + 8, rowY, Graphics.FONT_SMALL, dText, VL);

        // Reason: Trio's text without its "Level 2: " or "High 284: " lead-in.
        var text = app.alertText;
        var colon = text.find(": ");
        if (colon != null && text.length() > colon + 2) {
            text = text.substring(colon + 2, text.length());
        }
        var data = hour();
        var lowLine = limit("lowLine", 70);
        var highLine = limit("highLine", 180);
        if (isLow && data[12] > lowLine && data[11] > 0 && data[12] > data[11]) {
            text = "recovering";
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.415, Graphics.FONT_XTINY, text, VC);

        // Last hour against the limit that matters.
        var x0 = w * 0.17;
        var x1 = w * 0.83;
        var yTop = h * 0.475;
        var yBot = h * 0.675;
        var mn = 9999;
        var mx = 0;
        for (var i = 0; i < 13; i++) {
            if (data[i] > 0) {
                if (data[i] < mn) { mn = data[i]; }
                if (data[i] > mx) { mx = data[i]; }
            }
        }
        if (mx == 0) { mn = 80; mx = 120; }
        var line = isLow ? lowLine : highLine;
        var lo = mn - 8;
        var hi = mx + 8;
        if (isLow) {
            if (lo > 55) { lo = 55; }
            if (hi < 110) { hi = 110; }
        } else {
            if (lo > line - 40) { lo = line - 40; }
            if (hi < line + 20) { hi = line + 20; }
        }
        var span = (hi - lo).toFloat();
        var yLine = yBot - (line - lo) / span * (yBot - yTop);
        if (isLow) {
            // in range above the line, low below it
            dc.setColor(0x005500, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x0, yTop, x1 - x0, yLine - yTop);
            dc.setColor(0x550000, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x0, yLine, x1 - x0, yBot - yLine);
        } else {
            // high above the line, in range below it
            dc.setColor(0x555500, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x0, yTop, x1 - x0, yLine - yTop);
            dc.setColor(0x005500, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x0, yLine, x1 - x0, yBot - yLine);
        }
        dc.setColor(isLow ? Graphics.COLOR_RED : Graphics.COLOR_YELLOW, Graphics.COLOR_TRANSPARENT);
        for (var dx = x0; dx < x1; dx += 8) {
            dc.drawLine(dx, yLine, dx + 4, yLine);
        }
        var last = -1;
        for (var k = 0; k < 13; k++) {
            var v = data[k];
            if (v <= 0) { continue; }
            var px = x0 + 6 + (x1 - x0 - 12) * k / 12.0;
            var py = yBot - (v - lo) / span * (yBot - yTop);
            dc.setColor(colorFor(v), Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(px, py, 3);
            last = k;
        }
        if (last >= 0) {
            var lv = data[last];
            var lx = x0 + 6 + (x1 - x0 - 12) * last / 12.0;
            var ly = yBot - (lv - lo) / span * (yBot - yTop);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lx, ly, 6);
            dc.setColor(colorFor(lv), Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lx, ly, 4);
        }
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        // Insulin and carbs on board, in the main screen's colours.
        var iob = (s != null) ? s["iob"] : null;
        var cob = (s != null) ? s["cob"] : null;
        var iobText = (iob != null && !(iob instanceof Lang.String)) ? (iob.toFloat().format("%.1f") + "u") : "--";
        var cobText = (cob != null && !(cob instanceof Lang.String)) ? (cob.toFloat().format("%.1f") + "g") : "--";
        dc.setColor(0x00FFFF, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx - w * 0.13, h * 0.785, Graphics.FONT_XTINY, iobText, VC);
        dc.setColor(0xFF5500, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + w * 0.13, h * 0.785, Graphics.FONT_XTINY, cobText, VC);

        // How fresh the reading is, as on the main screen: a green dot and the age
        // while data is arriving from Trio, a red X once it is 10 minutes old.
        // (No button hints: START acts, BACK does not, on every alert.)
        var age = -1;
        if (app.stateTime > 0) {
            age = Time.now().value() - app.stateTime;
            if (age < 0) { age = 0; }
        }
        var fy = h * 0.875;
        var ageStr = "--";
        if (age >= 0) {
            ageStr = (age < 60) ? "now" : ((age / 60).toString() + "m");
        }
        var wAge = dc.getTextWidthInPixels(ageStr, Graphics.FONT_XTINY);
        var fx = cx - (10 + 6 + wAge) / 2;
        if (age >= 0 && age < 600) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(fx + 5, fy, 4);
        } else {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(fx + 5, fy, Graphics.FONT_XTINY, "X", VC);
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(fx + 16, fy, Graphics.FONT_XTINY, ageStr, VL);
    }
}

// Trend arrows, drawn the same way as on the main screen and the watch face.
module TrendArrow {
    function draw(dc, x, y, trendRaw, color) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        if (trendRaw == null || trendRaw.equals("--")) {
            dc.drawText(x, y, Graphics.FONT_MEDIUM, "-",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }
        dc.setPenWidth(3);
        var len = 12;
        var hs = 7;
        var d = 9;
        if (trendRaw.equals("DoubleUp")) {
            up(dc, x, y - 9, 8, hs);
            up(dc, x, y + 9, 8, hs);
        } else if (trendRaw.equals("SingleUp")) {
            up(dc, x, y, len, hs);
        } else if (trendRaw.equals("FortyFiveUp")) {
            dc.drawLine(x - d, y + d, x + d, y - d);
            dc.drawLine(x + d, y - d, x + d - hs, y - d);
            dc.drawLine(x + d, y - d, x + d, y - d + hs);
        } else if (trendRaw.equals("Flat")) {
            dc.drawLine(x - len, y, x + len, y);
            dc.drawLine(x + len, y, x + len - hs, y - hs);
            dc.drawLine(x + len, y, x + len - hs, y + hs);
        } else if (trendRaw.equals("FortyFiveDown")) {
            dc.drawLine(x - d, y - d, x + d, y + d);
            dc.drawLine(x + d, y + d, x + d - hs, y + d);
            dc.drawLine(x + d, y + d, x + d, y + d - hs);
        } else if (trendRaw.equals("SingleDown")) {
            down(dc, x, y, len, hs);
        } else if (trendRaw.equals("DoubleDown")) {
            down(dc, x, y - 9, 8, hs);
            down(dc, x, y + 9, 8, hs);
        } else {
            dc.drawText(x, y, Graphics.FONT_MEDIUM, "-",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        dc.setPenWidth(1);
    }

    function up(dc, x, y, len, hs) as Void {
        dc.drawLine(x, y + len, x, y - len);
        dc.drawLine(x, y - len, x - hs, y - len + hs);
        dc.drawLine(x, y - len, x + hs, y - len + hs);
    }

    function down(dc, x, y, len, hs) as Void {
        dc.drawLine(x, y - len, x, y + len);
        dc.drawLine(x, y + len, x - hs, y + len - hs);
        dc.drawLine(x, y + len, x + hs, y + len - hs);
    }
}

// Same pattern on every alert: START acts, BACK does not.
//   low    START = "Got it, no carbs" or a rescue amount (either acknowledges);
//          BACK = later: not acknowledged, Trio repeats on the next reading
//   high   START = quiet for 1-8 hours;  BACK = got it
//   rise   START = Ate / Didn't eat / Rescue;  BACK = skip (recorded as skipped)
//   meds   has its own screen (MedPromptView in HealthLog.mc)
//   override  START = hold 3 seconds to cancel the override;  BACK = keep it on
//   check  a question only: any button closes it
class AlertDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() as Lang.Boolean {
        var app = getApp();
        app.alertShowing = false;
        if (app.alertKind.equals("rise")) {
            WatchUi.switchToView(LogMenus.riseMenu(), new RiseMenuDelegate(), WatchUi.SLIDE_IMMEDIATE);
        } else if (app.alertKind.equals("low")) {
            WatchUi.switchToView(LogMenus.lowMenu(), new LowMenuDelegate(), WatchUi.SLIDE_IMMEDIATE);
        } else if (app.alertKind.equals("high")) {
            WatchUi.switchToView(LogMenus.highMenu(), new AlertSnoozeDelegate("high", 1), WatchUi.SLIDE_IMMEDIATE);
        } else if (app.alertKind.equals("override")) {
            // "Still on?": START goes to the usual 3-second hold before the override is cancelled.
            var v = new ConfirmView("Cancel override", app.overrideName.equals("") ? "the running override" : app.overrideName,
                { "type" => "overrideOff" }, "Stopping...", 0);
            WatchUi.switchToView(v, new ConfirmDelegate(v), WatchUi.SLIDE_IMMEDIATE);
        } else {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);   // test alert
        }
        return true;
    }
    function onBack() as Lang.Boolean {
        var app = getApp();
        app.alertShowing = false;
        if (app.alertKind.equals("rise")) {
            // Skipped: no label. Trio counts it and will not ask again for this rise.
            try {
                Communications.transmit({ "type" => "riseSkip", "id" => app.alertId }, null, new QuietListener());
            } catch (e) {
            }
        } else if (app.alertKind.equals("high")) {
            app.ackAlert();   // seen: the ring turns blue
        }
        // A low is left unacknowledged on purpose.
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        return true;
    }
    // Up and down act like START, except on the medication reminder, where only START logs.
    function onNextPage() as Lang.Boolean { return getApp().alertKind.equals("override") ? true : onSelect(); }
    function onPreviousPage() as Lang.Boolean { return onNextPage(); }
}
