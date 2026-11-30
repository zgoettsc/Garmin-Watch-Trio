using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.Timer;
using Toybox.WatchUi;

// Graph page (UP or DOWN from the main screen): the last 3 hours of glucose
// with the 70-180 range shaded and the low line dashed. Uses the history Trio
// sends when it can; otherwise the readings this app has seen while open.
class GraphView extends WatchUi.View {
    private var _timer = null;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        getApp().requestHistory();
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 60000, true);
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function tick() as Void {
        getApp().requestStatus();
        getApp().requestHistory();
        WatchUi.requestUpdate();
    }

    // 36 five-minute slots, oldest first, 0 where there is no reading.
    private function slots() as Lang.Array {
        var app = getApp();
        var now = Time.now().value();
        if (app.history instanceof Lang.Array && app.history.size() == 36 && now - app.historyTime < 400) {
            return app.history;
        }
        var out = new [36];
        for (var i = 0; i < 36; i++) { out[i] = 0; }
        var h = app.localHist;
        for (var j = 0; j < h.size(); j++) {
            var idx = 35 - ((now - h[j][0] + 150) / 300);
            if (idx >= 0 && idx < 36) { out[idx] = h[j][1]; }
        }
        return out;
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
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        // Same status ring as the main screen.
        var ring = app.ringColor();
        var pen = (ring == 0xFF0000) ? 9 : 6;
        dc.setColor(ring, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pen);
        dc.drawCircle(cx, h / 2, w / 2 - pen / 2 - 1);
        dc.setPenWidth(1);

        // Clock
        var clock = System.getClockTime();
        var hours = clock.hour;
        if (!System.getDeviceSettings().is24Hour) {
            if (hours > 12) { hours = hours - 12; }
            if (hours == 0) { hours = 12; }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.17, Graphics.FONT_NUMBER_MILD, hours.toString() + ":" + clock.min.format("%02d"), VC);

        // Plot area
        var x0 = w * 0.15;
        var x1 = w * 0.85;
        var yTop = h * 0.33;
        var yBot = h * 0.63;
        var data = slots();
        var lo = 40;
        var hi = 260;
        var any = false;
        for (var i = 0; i < 36; i++) {
            if (data[i] != null && data[i] > 0) {
                any = true;
                if (data[i] > hi) { hi = 400; }
            }
        }
        var span = (hi - lo).toFloat();
        var y180 = yBot - (180 - lo) / span * (yBot - yTop);
        var y70 = yBot - (70 - lo) / span * (yBot - yTop);
        dc.setColor(0x005500, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x0, y180, x1 - x0, y70 - y180);
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        for (var dx = x0; dx < x1; dx += 8) {
            dc.drawLine(dx, y70, dx + 4, y70);
        }

        if (!any) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, (yTop + yBot) / 2, Graphics.FONT_XTINY, "collecting readings", VC);
        }
        var last = -1;
        for (var k = 0; k < 36; k++) {
            var v = data[k];
            if (v == null || v <= 0) { continue; }
            var c = v;
            if (c < lo) { c = lo; }
            if (c > hi) { c = hi; }
            var px = x0 + (x1 - x0) * k / 35.0;
            var py = yBot - (c - lo) / span * (yBot - yTop);
            dc.setColor(colorFor(v), Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(px, py, 2);
            last = k;
        }
        if (last >= 0) {
            var lv = data[last];
            var lc = lv;
            if (lc < lo) { lc = lo; }
            if (lc > hi) { lc = hi; }
            dc.setColor(colorFor(lv), Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x0 + (x1 - x0) * last / 35.0, yBot - (lc - lo) / span * (yBot - yTop), 4);
        }
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0, yBot + 10, Graphics.FONT_XTINY, "3h", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(x1, yBot + 10, Graphics.FONT_XTINY, "now", Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Current glucose and change
        var s = app.state;
        var sgv = (s != null) ? s["sgv"] : null;
        var bgText = (sgv != null) ? sgv.toString() : "--";
        var bgFont = (sgv != null) ? Graphics.FONT_NUMBER_MILD : Graphics.FONT_LARGE;
        var dText = "";
        var delta = (s != null) ? s["delta"] : null;
        if (delta != null && !(delta instanceof Lang.String)) {
            var n = delta.toNumber();
            dText = (n >= 0 ? "+" : "") + n.toString();
        }
        var wBg = dc.getTextWidthInPixels(bgText, bgFont);
        var wD = dc.getTextWidthInPixels(dText, Graphics.FONT_SMALL);
        var gx = cx - (wBg + 10 + wD) / 2;
        var bgColor = Graphics.COLOR_WHITE;
        if (sgv != null && !(sgv instanceof Lang.String)) { bgColor = colorFor(sgv.toNumber()); }
        dc.setColor(bgColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(gx, h * 0.81, bgFont, bgText, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(gx + wBg + 10, h * 0.81, Graphics.FONT_SMALL, dText, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

// Any of UP, DOWN or BACK returns to the main screen; START does nothing here.
class GraphDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onBack() as Lang.Boolean { WatchUi.popView(WatchUi.SLIDE_DOWN); return true; }
    function onNextPage() as Lang.Boolean { return onBack(); }
    function onPreviousPage() as Lang.Boolean { return onBack(); }
    function onSelect() as Lang.Boolean { return true; }
}
