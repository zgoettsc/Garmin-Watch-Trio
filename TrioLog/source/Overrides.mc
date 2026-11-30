using Toybox.Lang;
using Toybox.WatchUi;

// Overrides from the watch: start one of the presets that already exist in
// Trio, or cancel the one that is running. An override changes how much
// insulin Trio delivers, so each request goes through the 3-second hold and
// nothing is treated as changed until Trio answers.
//
//   watch -> phone   {type:"overrides"}                 ask for the presets
//                    {type:"overrideOn", name, id}      start a preset
//                    {type:"overrideOff", id}           cancel the running override
//   phone -> watch   {overrides:[{name, pct, target, minutes, on}], override:"name or empty",
//                     ack, ok, text}
module OverridesMenu {

    function detail(p) as Lang.String {
        var s = "";
        var pct = p["pct"];
        if (pct != null) { s = pct.toString() + "%"; }
        var tgt = p["target"];
        if (tgt != null) { s = s + "  target " + tgt.toString(); }
        var min = p["minutes"];
        if (min != null && !(min instanceof Lang.String)) {
            s = s + ((min.toNumber() > 0) ? ("  " + min.toString() + " min") : "  until cancelled");
        }
        return s;
    }

    function build() {
        var app = getApp();
        var m = new WatchUi.Menu2({ :title => "Overrides" });
        if (!(app.overrides instanceof Lang.Array)) {
            m.addItem(new WatchUi.MenuItem("Asking Trio...", "needs the new Trio build", :none, null));
            return m;
        }
        if (!app.overrideName.equals("")) {
            m.addItem(new WatchUi.MenuItem("Cancel override", app.overrideName + " is running", :cancel, null));
        }
        var list = app.overrides;
        for (var i = 0; i < list.size(); i++) {
            var p = list[i];
            if (!(p instanceof Lang.Dictionary)) { continue; }
            var name = p["name"];
            if (name == null) { continue; }
            var sub = detail(p);
            if (p["on"] == true) { sub = "RUNNING  " + sub; }
            m.addItem(new WatchUi.MenuItem(name.toString(), sub, i, null));
        }
        if (list.size() == 0) {
            m.addItem(new WatchUi.MenuItem("No presets in Trio", null, :none, null));
        }
        return m;
    }

    function open() as Void {
        var app = getApp();
        app.overridesMenuOpen = true;
        WatchUi.pushView(build(), new OverridesDelegate(), WatchUi.SLIDE_LEFT);
        app.requestOverrides();
    }

    // Fresh list arrived while the menu is on top: show it.
    function rebuild() as Void {
        if (!getApp().overridesMenuOpen) { return; }
        WatchUi.switchToView(build(), new OverridesDelegate(), WatchUi.SLIDE_IMMEDIATE);
    }
}

class OverridesDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onBack() as Void {
        getApp().overridesMenuOpen = false;
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var app = getApp();
        if (id == :none) { return; }
        // The confirm screen goes on top: a late list must not replace it.
        app.overridesMenuOpen = false;
        if (id == :cancel) {
            Confirm.ask("Cancel override", app.overrideName, { "type" => "overrideOff" }, "Stopping...", 2);
            return;
        }
        var list = app.overrides;
        if (!(list instanceof Lang.Array) || !(id instanceof Lang.Number) || id < 0 || id >= list.size()) { return; }
        var p = list[id];
        var name = p["name"].toString();
        Confirm.ask("Start override", name + "  " + OverridesMenu.detail(p),
            { "type" => "overrideOn", "name" => name }, "Starting...", 2);
    }
}
