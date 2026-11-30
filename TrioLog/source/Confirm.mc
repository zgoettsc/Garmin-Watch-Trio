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
module Confirm {
    const HOLD_MS = 3000;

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

    function onHide() as Void {
        stopTimer();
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
        _progress = (System.getTimer() - _start).toFloat() / Confirm.HOLD_MS;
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
        dc.drawText(cx, h * 0.40, Graphics.FONT_XTINY, _detail, VC);

        if (_holding) {
            var left = 3 - (_progress * 3).toNumber();
            if (left < 1) { left = 1; }
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.60, Graphics.FONT_NUMBER_MILD, left.toString(), VC);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.78, Graphics.FONT_XTINY, "keep holding", VC);
        } else {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.57, Graphics.FONT_SMALL, "Hold START 3 s", VC);
            if (!note.equals("")) {
                dc.setColor(Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, h * 0.69, Graphics.FONT_XTINY, note, VC);
            }
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.80, Graphics.FONT_XTINY, "BACK = cancel", VC);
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
            _view.begin();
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
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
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
