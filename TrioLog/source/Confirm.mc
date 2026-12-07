using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

// Hold-to-confirm: anything to do with eating or dosing is sent only after
// START has been held for 3 seconds on this screen. Letting go early cancels
// and nothing is sent. BACK leaves without sending.
//
// If the watch does not report button down / up separately (never seen on
// this watch, but possible on others), two presses of START confirm instead.
//
// How the confirmation is given is set in Trio (hold for a number of seconds, or
// two or three presses of START) and arrives as cfg.confirm = [kind, value]:
// ["hold", tenths of a second] or ["tap", presses]. Without it: hold 3 seconds.
module Confirm {
    function cfg() {
        var c = getApp().confirmCfg;
        return (c instanceof Lang.Array && c.size() >= 2) ? c : null;
    }
    function taps() as Lang.Number {
        var c = cfg();
        if (c != null && "tap".equals(c[0].toString()) && c[1] has :toNumber) {
            var n = c[1].toNumber();
            return n < 2 ? 2 : (n > 3 ? 3 : n);
        }
        return 0;   // 0 = hold
    }
    function holdMs() as Lang.Number {
        var c = cfg();
        if (c != null && "hold".equals(c[0].toString()) && c[1] has :toNumber) {
            var t = c[1].toNumber() * 100;
            return t < 1000 ? 1000 : (t > 5000 ? 5000 : t);
        }
        return 3000;
    }
    function how() as Lang.String {
        var n = taps();
        if (n == 2) { return "Press START twice"; }
        if (n == 3) { return "Press START 3 times"; }
        var ms = holdMs();
        return "Hold START " + ((ms % 1000 == 0) ? (ms / 1000).toString() : (ms / 1000.0).format("%.1f")) + " s";
    }

    // The same screen with a second line of help and something for DOWN to open
    // (an object with an open() function), put in place of the screen showing now.
    function show(title as Lang.String, detail as Lang.String, msg as Lang.Dictionary,
                  waiting as Lang.String, menus as Lang.Number, hint as Lang.String, alt) as Void {
        var v = new ConfirmView(title, detail, msg, waiting, menus);
        v.hint = hint;
        v.alt = alt;
        if (msg["type"].equals("mealBolus")) {
            // Backing out of a meal offer removes the meal: nothing was entered for it.
            v.backMsg = { "type" => "ateUndo", "plan" => msg["plan"] };
            v.backMenus = menus;
        }
        WatchUi.switchToView(v, new ConfirmDelegate(v), WatchUi.SLIDE_IMMEDIATE);
    }

    // menus = how many menus are open underneath (the result screen needs it
    // to return to the main screen).
    function ask(title as Lang.String, detail as Lang.String, msg as Lang.Dictionary,
                 waiting as Lang.String, menus as Lang.Number) as Void {
        var v = new ConfirmView(title, detail, msg, waiting, menus);
        WatchUi.pushView(v, new ConfirmDelegate(v), WatchUi.SLIDE_LEFT);
    }
}

class ConfirmView extends WatchUi.View {
    var note = "";
    var hint = "";
    var alt = null;
    // Sent when BACK leaves this screen (the meal offer: take the label back). null = just leave.
    var backMsg = null;
    var backMenus = 0;
    private var _shown = 0;
    private var _taps = 0;
    private var _lastTap = 0;
    private var _title;
    private var _detail;
    private var _msg;
    private var _waiting;
    private var _menus;
    private var _timer = null;
    private var _start = 0;
    private var _holding = false;
    private var _progress = 0.0;
    private var _done = false;

    function initialize(title, detail, msg, waiting, menus) {
        View.initialize();
        _title = title;
        _detail = detail;
        _msg = msg;
        _waiting = waiting;
        _menus = menus;
    }

    function onShow() as Void {
        _shown = System.getTimer();
        _taps = 0;
    }

    function onHide() as Void {
        stopTimer();
    }

    // One press of START when presses confirm. The first second after the screen
    // appears does not count, so a press meant for the screen before cannot land here.
    function press() as Void {
        if (_done) { return; }
        var now = System.getTimer();
        if (now - _shown < 1000) { return; }
        _taps = (now - _lastTap <= 700) ? _taps + 1 : 1;
        _lastTap = now;
        if (_taps >= Confirm.taps()) {
            complete();
        } else {
            note = "again";
            WatchUi.requestUpdate();
        }
    }

    private function stopTimer() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    // START went down.
    function begin() as Void {
        if (_done || _holding) { return; }
        _holding = true;
        _progress = 0.0;
        note = "";
        _start = System.getTimer();
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 100, true);
        WatchUi.requestUpdate();
    }

    // START came up before the 3 seconds were over.
    function cancel() as Void {
        if (_done || !_holding) { return; }
        _holding = false;
        _progress = 0.0;
        stopTimer();
        note = "let go early: not sent";
        WatchUi.requestUpdate();
    }

    function tick() as Void {
        _progress = (System.getTimer() - _start).toFloat() / Confirm.holdMs();
        if (_progress >= 1.0) {
            complete();
        } else {
            WatchUi.requestUpdate();
        }
    }

    // Confirmed: send, and let the result screen take this screen's place.
    function complete() as Void {
        if (_done) { return; }
        _done = true;
        _holding = false;
        stopTimer();
        Alerts.buzz(1);
        getApp().sendLog(_msg, _waiting, _menus, true);
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var VC = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        // Ring that fills clockwise from the top while START is held.
        var pen = 9;
        var r = w / 2 - pen / 2 - 1;
        dc.setPenWidth(pen);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(cx, h / 2, r);
        var deg = (_progress * 360).toNumber();
        if (deg >= 360) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(cx, h / 2, r);
        } else if (deg > 0) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, h / 2, r, Graphics.ARC_CLOCKWISE, 90, 90 - deg);
        }
        dc.setPenWidth(1);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.27, Graphics.FONT_MEDIUM, _title, VC);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        // Two lines (a meal preset's name above its carbs) sit a little lower.
        dc.drawText(cx, h * (_detail.find("\n") != null ? 0.43 : 0.40), Graphics.FONT_XTINY, _detail, VC);

        if (_holding) {
            var total = (Confirm.holdMs() + 999) / 1000;
            var left = total - (_progress * total).toNumber();
            if (left < 1) { left = 1; }
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.60, Graphics.FONT_NUMBER_MILD, left.toString(), VC);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.78, Graphics.FONT_XTINY, "keep holding", VC);
        } else {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.57, Graphics.FONT_SMALL, Confirm.how(), VC);
            if (!note.equals("")) {
                dc.setColor(Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, h * 0.69, Graphics.FONT_XTINY, note, VC);
            }
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.80, Graphics.FONT_XTINY, hint.equals("") ? "BACK = cancel" : hint, VC);
        }
    }
}

class ConfirmDelegate extends WatchUi.InputDelegate {
    private var _view;
    private var _pressSeen = false;
    private var _armed = false;

    function initialize(view) {
        InputDelegate.initialize();
        _view = view;
    }

    function onKeyPressed(evt as WatchUi.KeyEvent) as Lang.Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            _pressSeen = true;
            if (Confirm.taps() == 0) { _view.begin(); }
            return true;
        }
        return false;
    }

    function onKeyReleased(evt as WatchUi.KeyEvent) as Lang.Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            _view.cancel();
            return true;
        }
        return false;
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var k = evt.getKey();
        if (k == WatchUi.KEY_ESC) {
            if (_view.backMsg != null) {
                getApp().sendLog(_view.backMsg, "Removing...", _view.backMenus, true);
            } else {
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
            }
            return true;
        }
        if (k == WatchUi.KEY_DOWN && _view.alt != null) {
            _view.alt.open();
            return true;
        }
        if (k == WatchUi.KEY_ENTER && Confirm.taps() > 0) {
            _view.press();
            return true;
        }
        if (k == WatchUi.KEY_ENTER) {
            // Only when the watch never reported the button going down: two presses confirm.
            if (!_pressSeen) {
                if (_armed) {
                    _view.complete();
                } else {
                    _armed = true;
                    _view.note = "press START again";
                    WatchUi.requestUpdate();
                }
            }
            return true;
        }
        return true;   // UP / DOWN do nothing here
    }
}
