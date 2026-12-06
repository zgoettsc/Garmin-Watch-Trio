using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.WatchUi;

// "Meal": size, speed and when on one screen.
//
//   UP / DOWN   change the row with the outline
//   START       accept the row and go to the next; on the last row, send
//   BACK        back one row; from the first row, leave with nothing saved
//   touch       tap a box to pick it
//
// Sending saves the label in Trio and asks what it offers for the meal. Nothing is
// entered or dosed here: that takes the confirmation on the next screen.
class MealView extends WatchUi.View {
    var row = 0;
    // Always opens on medium, normal, eaten now.
    var pick = [1, 1, 0];
    // "Change the meal": the plan of the offer this meal takes the place of, so Trio removes that label.
    var replaces = null;

    var NAMES = [["Small", "Medium", "Large"], ["Fast", "Normal", "Slow"], ["Now", "15", "30", "45", "60"]];
    var TITLES = ["Size", "Speed", "Eaten, minutes ago"];
    // Top and bottom of each row of boxes, as parts of the screen height.
    var TOPS = [0.18, 0.43, 0.68];
    var BOTTOMS = [0.31, 0.56, 0.80];
    // A starred meal preset from Trio ([id, name, what it enters]) in place of size and speed.
    var meal = null;

    function initialize() {
        View.initialize();
    }

    // Two rows for a preset: today's portion (opens on Usual) and when it was eaten.
    function usePreset(one) as Void {
        meal = one;
        NAMES = [["Smaller", "Usual", "Bigger"], ["Now", "15", "30", "45", "60"]];
        TITLES = ["Portion today", "Eaten, minutes ago"];
        TOPS = [0.34, 0.60];
        BOTTOMS = [0.47, 0.72];
        pick = [1, 0];
        row = 0;
    }

    function lastRow() as Lang.Number {
        return NAMES.size() - 1;
    }

    function change(by as Lang.Number) as Void {
        var n = NAMES[row].size();
        var v = pick[row] + by;
        pick[row] = v < 0 ? 0 : (v >= n ? n - 1 : v);
        WatchUi.requestUpdate();
    }

    // Left edge and width of box i in row r.
    function box(r as Lang.Number, i as Lang.Number, w as Lang.Number) as Lang.Array {
        var n = NAMES[r].size();
        var left = w * 0.12;
        var gap = 4;
        var each = (w * 0.76 - gap * (n - 1)) / n;
        return [(left + i * (each + gap)).toNumber(), each.toNumber()];
    }

    // The box under a touch, as [row, index], or null.
    function hit(x as Lang.Number, y as Lang.Number, w as Lang.Number, h as Lang.Number) {
        for (var r = 0; r < NAMES.size(); r++) {
            if (y >= h * TOPS[r] - 6 && y <= h * BOTTOMS[r] + 6) {
                for (var i = 0; i < NAMES[r].size(); i++) {
                    var b = box(r, i, w);
                    if (x >= b[0] && x <= b[0] + b[1]) { return [r, i]; }
                }
            }
        }
        return null;
    }

    function message() as Lang.Dictionary {
        if (meal != null) {
            var portions = ["smaller", "usual", "bigger"];
            var pm = { "type" => "ateMeal", "meal" => meal[0].toString(), "portion" => portions[pick[0]], "ago" => pick[1] * 15 };
            if (replaces != null) { pm["replaces"] = replaces; }
            return pm;
        }
        var sizes = ["small", "medium", "large"];
        var speeds = ["fast", "normal", "slow"];
        var m = { "type" => "ate", "size" => sizes[pick[0]], "speed" => speeds[pick[1]], "ago" => pick[2] * 15 };
        if (replaces != null) { m["replaces"] = replaces; }
        return m;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var VC = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        if (meal != null) {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h * 0.15, Graphics.FONT_TINY, meal[1].toString(), VC);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h * 0.23, Graphics.FONT_XTINY, meal[2].toString(), VC);
        }
        for (var r = 0; r < NAMES.size(); r++) {
            var top = (h * TOPS[r]).toNumber();
            var high = (h * (BOTTOMS[r] - TOPS[r])).toNumber();
            dc.setColor(r == row ? Graphics.COLOR_WHITE : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, top - (h * 0.045).toNumber(), Graphics.FONT_XTINY, TITLES[r], VC);
            for (var i = 0; i < NAMES[r].size(); i++) {
                var b = box(r, i, w);
                dc.setColor(i == pick[r] ? Graphics.COLOR_BLUE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(b[0], top, b[1], high, 8);
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(b[0] + b[1] / 2, top + high / 2, Graphics.FONT_XTINY, NAMES[r][i], VC);
            }
            if (r == row) {
                // The outline around the row being set.
                var first = box(r, 0, w);
                var last = box(r, NAMES[r].size() - 1, w);
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(2);
                dc.drawRoundedRectangle(first[0] - 4, top - 4, last[0] + last[1] - first[0] + 8, high + 8, 11);
                dc.setPenWidth(1);
            }
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 0.89, Graphics.FONT_XTINY, row < lastRow() ? "START next" : "START send", VC);
    }
}

class MealDelegate extends WatchUi.InputDelegate {
    private var _view;
    function initialize(view) {
        InputDelegate.initialize();
        _view = view;
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var k = evt.getKey();
        // UP is more (bigger, slower, longer ago: the box to the right), DOWN is less.
        if (k == WatchUi.KEY_UP) {
            _view.change(1);
        } else if (k == WatchUi.KEY_DOWN) {
            _view.change(-1);
        } else if (k == WatchUi.KEY_ENTER) {
            if (_view.row < _view.lastRow()) {
                _view.row = _view.row + 1;
                WatchUi.requestUpdate();
            } else {
                // One menu (the main menu, or "Did you eat?") is open underneath.
                getApp().sendLog(_view.message(), "Asking Trio...", 1, true);
            }
        } else if (k == WatchUi.KEY_ESC) {
            if (_view.row > 0) {
                _view.row = _view.row - 1;
                WatchUi.requestUpdate();
            } else {
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
            }
        }
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var xy = evt.getCoordinates();
        var s = System.getDeviceSettings();
        var at = _view.hit(xy[0], xy[1], s.screenWidth, s.screenHeight);
        if (at != null) {
            _view.row = at[0];
            _view.pick[at[0]] = at[1];
            WatchUi.requestUpdate();
        }
        return true;
    }
}
