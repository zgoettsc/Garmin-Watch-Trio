using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.WatchUi;

// Health log: medications and anything else worth recording that is not about
// glucose. The medications, their groups and reminder times are set up in
// Z-Score and copied to Trio; the other buttons are set in Trio. Every press is
// a record only: nothing here changes dosing, so there is no hold-to-confirm.
//
//   watch -> phone   {type:"meds"}                              ask for today's list
//                    {type:"medLog", items:[ids], group, id, ts} log doses (group only when answering a reminder)
//                    {type:"medSnooze", group, hour, id, ts}     ask again at that hour today
//                    {type:"healthLog", name, id, ts}            log one of the other buttons
//   phone -> watch   {meds:{groups:[{id,name,time,left,items:[{id,name,dose,taken}]}],
//                           singles:[{id,name,dose,taken}], hours:[..]}, logItems:[names]}
//                    {type:"alert", kind:"meds", text, group, items:[{id,name,dose}], hours:[..], id}
//                    {ack, ok, text}
module HealthLogMenu {

    function hourText(h) as Lang.String {
        var n = h.toNumber();
        var twelve = n % 12;
        if (twelve == 0) { twelve = 12; }
        return twelve.toString() + (n < 12 ? " am" : " pm");
    }

    function build() {
        var app = getApp();
        var m = new WatchUi.Menu2({ :title => "Health log" });
        var meds = app.meds;
        if (!(meds instanceof Lang.Dictionary) && !(app.logItems instanceof Lang.Array)) {
            m.addItem(new WatchUi.MenuItem("Asking Trio...", "open Trio if this stays", :none, null));
            return m;
        }
        var count = 0;
        if (meds instanceof Lang.Dictionary) {
            var groups = meds["groups"];
            if (groups instanceof Lang.Array) {
                for (var i = 0; i < groups.size(); i++) {
                    var g = groups[i];
                    if (!(g instanceof Lang.Dictionary) || g["name"] == null) { continue; }
                    var left = g["left"];
                    var n = (left != null && !(left instanceof Lang.String)) ? left.toNumber() : 0;
                    var time = (g["time"] != null) ? g["time"].toString() : "";
                    var sub = (n > 0) ? (n.toString() + " to take" + (time.equals("") ? "" : "  " + time)) : "all taken";
                    m.addItem(new WatchUi.MenuItem(g["name"].toString(), sub, "g" + i.toString(), null));
                    count++;
                }
            }
            var singles = meds["singles"];
            if (singles instanceof Lang.Array) {
                for (var j = 0; j < singles.size(); j++) {
                    var s = singles[j];
                    if (!(s instanceof Lang.Dictionary) || s["name"] == null) { continue; }
                    var taken = s["taken"];
                    var dose = (s["dose"] != null) ? s["dose"].toString() : "";
                    var sub2 = (taken != null) ? ("taken " + taken.toString()) : (dose.equals("") ? null : dose);
                    m.addItem(new WatchUi.MenuItem(s["name"].toString(), sub2, "s" + j.toString(), null));
                    count++;
                }
            }
        }
        var other = app.logItems;
        if (other instanceof Lang.Array) {
            for (var k = 0; k < other.size(); k++) {
                if (other[k] == null) { continue; }
                m.addItem(new WatchUi.MenuItem(other[k].toString(), null, "o" + k.toString(), null));
                count++;
            }
        }
        if (count == 0) {
            m.addItem(new WatchUi.MenuItem("Nothing set up", "medications: Z-Score", :none, null));
        }
        return m;
    }

    function open() as Void {
        var app = getApp();
        app.logMenuOpen = true;
        WatchUi.pushView(build(), new HealthLogDelegate(), WatchUi.SLIDE_LEFT);
        app.requestMeds();
    }

    // The list arrived while the menu is on top: show it.
    function rebuild() as Void {
        if (!getApp().logMenuOpen) { return; }
        WatchUi.switchToView(build(), new HealthLogDelegate(), WatchUi.SLIDE_IMMEDIATE);
    }

    // A tick list of the items of a group that are not logged yet, all ticked to start with.
    // `replace` puts it in place of the screen on top; `menus` is how many menus stay underneath.
    function choose(title as Lang.String, items, group, menus as Lang.Number, replace as Lang.Boolean) as Void {
        var m = new WatchUi.CheckboxMenu({ :title => title });
        var ids = [];
        if (items instanceof Lang.Array) {
            for (var i = 0; i < items.size(); i++) {
                var it = items[i];
                if (!(it instanceof Lang.Dictionary) || it["id"] == null || it["name"] == null || it["taken"] != null) { continue; }
                var dose = (it["dose"] != null) ? it["dose"].toString() : "";
                m.addItem(new WatchUi.CheckboxMenuItem(it["name"].toString(), dose.equals("") ? null : dose, it["id"].toString(), true, null));
                ids.add(it["id"].toString());
            }
        }
        var d = new MedChooseDelegate(m, ids, group, menus);
        if (replace) {
            WatchUi.switchToView(m, d, WatchUi.SLIDE_IMMEDIATE);
        } else {
            WatchUi.pushView(m, d, WatchUi.SLIDE_LEFT);
        }
    }

    // On-the-hour times left today, for snoozing a reminder.
    function snooze(group, hours) as Void {
        var m = new WatchUi.Menu2({ :title => "Ask again at" });
        if (hours instanceof Lang.Array) {
            for (var i = 0; i < hours.size(); i++) {
                var h = hours[i];
                if (h == null || h instanceof Lang.String) { continue; }
                m.addItem(new WatchUi.MenuItem(hourText(h), null, h.toNumber(), null));
            }
        }
        WatchUi.switchToView(m, new MedSnoozeDelegate(group), WatchUi.SLIDE_IMMEDIATE);
    }
}

class HealthLogDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onBack() as Void {
        getApp().logMenuOpen = false;
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var app = getApp();
        if (!(id instanceof Lang.String) || id.length() < 2) { return; }
        var kind = id.substring(0, 1);
        var index = id.substring(1, id.length()).toNumber();
        if (index == null) { return; }
        var meds = app.meds;
        if (kind.equals("o")) {
            var other = app.logItems;
            if (!(other instanceof Lang.Array) || index >= other.size()) { return; }
            app.logMenuOpen = false;
            app.sendLog({ "type" => "healthLog", "name" => other[index].toString() }, "Logging...", 2, false);
            return;
        }
        if (!(meds instanceof Lang.Dictionary)) { return; }
        if (kind.equals("s")) {
            var singles = meds["singles"];
            if (!(singles instanceof Lang.Array) || index >= singles.size()) { return; }
            var s = singles[index];
            if (s["taken"] != null) { return; }   // already logged today
            app.logMenuOpen = false;
            app.sendLog({ "type" => "medLog", "items" => [s["id"].toString()] }, "Logging...", 2, false);
        } else if (kind.equals("g")) {
            var groups = meds["groups"];
            if (!(groups instanceof Lang.Array) || index >= groups.size()) { return; }
            var g = groups[index];
            var left = g["left"];
            if (left == null || left instanceof Lang.String || left.toNumber() <= 0) { return; }
            // The tick list goes on top: a late list must not replace it.
            app.logMenuOpen = false;
            HealthLogMenu.choose(g["name"].toString(), g["items"], g["id"], 3, false);
        }
    }
}

// Tick list: Done logs whatever is ticked. Nothing ticked logs nothing.
class MedChooseDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu;
    private var _ids;
    private var _group;
    private var _menus;

    function initialize(menu, ids, group, menus) {
        Menu2InputDelegate.initialize();
        _menu = menu;
        _ids = ids;
        _group = group;
        _menus = menus;
    }

    function onSelect(item as WatchUi.MenuItem) as Void { }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }

    function onDone() as Void {
        var picked = [];
        for (var i = 0; i < _ids.size(); i++) {
            var item = _menu.getItem(i);
            if (item != null && item.isChecked()) { picked.add(_ids[i]); }
        }
        if (picked.size() == 0) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return;
        }
        var msg = { "type" => "medLog", "items" => picked };
        if (_group != null) { msg["group"] = _group.toString(); }
        getApp().sendLog(msg, "Logging...", _menus - 1, true);
    }
}

class MedSnoozeDelegate extends WatchUi.Menu2InputDelegate {
    private var _group;

    function initialize(group) {
        Menu2InputDelegate.initialize();
        _group = group;
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (!(id instanceof Lang.Number) || _group == null) { return; }
        getApp().sendLog({ "type" => "medSnooze", "group" => _group.toString(), "hour" => id }, "Snoozing...", 0, true);
    }
}

// The medication reminder: the group, how many are left, and what each button does.
//   START = took all    DOWN = choose which    UP = snooze to an hour    BACK = later
// BACK logs nothing; Trio asks once more after 30 minutes.
class MedPromptView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Graphics.Dc) as Void {
        var app = getApp();
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var VC = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(0x00AAFF, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(6);
        dc.drawCircle(cx, h / 2, w / 2 - 4);
        dc.setPenWidth(1);

        var p = app.medPrompt;
        var items = (p instanceof Lang.Dictionary) ? p["items"] : null;
        var n = (items instanceof Lang.Array) ? items.size() : 0;
        var names = "";
        for (var i = 0; i < n && i < 3; i++) {
            var it = items[i];
            if (it instanceof Lang.Dictionary && it["name"] != null) {
                names = names + (names.equals("") ? "" : ", ") + it["name"].toString();
            }
        }
        if (n > 3) { names = names + "..."; }

        var clock = System.getClockTime();
        var hr = clock.hour % 12;
        if (hr == 0) { hr = 12; }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.16, Graphics.FONT_XTINY, hr.toString() + ":" + clock.min.format("%02d"), VC);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.30, Graphics.FONT_MEDIUM, app.alertText, VC);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.43, Graphics.FONT_TINY, n.toString() + " to take", VC);
        if (dc.getTextWidthInPixels(names, Graphics.FONT_XTINY) < w * 0.78) {
            dc.drawText(cx, h * 0.53, Graphics.FONT_XTINY, names, VC);
        }
        dc.setColor(0x00AAFF, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(w * 0.2, h * 0.62, w * 0.6, h * 0.14, h * 0.07);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.69, Graphics.FONT_TINY, "START  took all", VC);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.83, Graphics.FONT_XTINY, "DOWN choose  UP snooze", VC);
    }
}

class MedPromptDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    private function ids() {
        var p = getApp().medPrompt;
        var out = [];
        var items = (p instanceof Lang.Dictionary) ? p["items"] : null;
        if (items instanceof Lang.Array) {
            for (var i = 0; i < items.size(); i++) {
                var it = items[i];
                if (it instanceof Lang.Dictionary && it["id"] != null) { out.add(it["id"].toString()); }
            }
        }
        return out;
    }

    // START: took all, after a 3-second hold.
    function onSelect() as Lang.Boolean {
        var app = getApp();
        app.alertShowing = false;
        var list = ids();
        if (list.size() == 0) { WatchUi.popView(WatchUi.SLIDE_IMMEDIATE); return true; }
        var msg = { "type" => "medLog", "items" => list };
        var p = app.medPrompt;
        if (p instanceof Lang.Dictionary && p["group"] != null) { msg["group"] = p["group"].toString(); }
        // A reminder appears by itself, so one press must not log anything: START has to be
        // held for 3 seconds on the next screen, as for a rescue.
        var v = new ConfirmView("Took all " + list.size().toString(), app.alertText, msg, "Logging...", 0);
        WatchUi.switchToView(v, new ConfirmDelegate(v), WatchUi.SLIDE_IMMEDIATE);
        return true;
    }

    // DOWN: choose which.
    function onNextPage() as Lang.Boolean {
        var app = getApp();
        var p = app.medPrompt;
        if (!(p instanceof Lang.Dictionary)) { return true; }
        app.alertShowing = false;
        HealthLogMenu.choose(app.alertText, p["items"], p["group"], 1, true);
        return true;
    }

    // UP: snooze to an hour.
    function onPreviousPage() as Lang.Boolean {
        var app = getApp();
        var p = app.medPrompt;
        if (!(p instanceof Lang.Dictionary) || !(p["hours"] instanceof Lang.Array) || p["hours"].size() == 0) { return true; }
        app.alertShowing = false;
        HealthLogMenu.snooze(p["group"], p["hours"]);
        return true;
    }

    // BACK: later. Nothing is logged.
    function onBack() as Lang.Boolean {
        getApp().alertShowing = false;
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        return true;
    }
}
