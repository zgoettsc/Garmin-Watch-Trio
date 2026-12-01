using Toybox.Lang;
using Toybox.WatchUi;

// Health log: things worth recording that are not about glucose (alcohol,
// feeling ill, a dose of a medication). The buttons are set in Trio. A press
// is a record only: nothing here changes dosing, so there is no hold-to-confirm.
//
//   watch -> phone   {type:"logItems"}                    ask for the buttons
//                    {type:"healthLog", name, id, ts}     log one
//                    {type:"healthLog", med:true, id, ts} log the medication (from the reminder)
//   phone -> watch   {logItems:["Took ...", "Alcohol", ...]}
//                    {ack, ok, text}
module HealthLogMenu {

    function build() {
        var app = getApp();
        var m = new WatchUi.Menu2({ :title => "Health log" });
        if (!(app.logItems instanceof Lang.Array)) {
            m.addItem(new WatchUi.MenuItem("Asking Trio...", "needs the new Trio build", :none, null));
            return m;
        }
        var list = app.logItems;
        for (var i = 0; i < list.size(); i++) {
            var name = list[i];
            if (name == null) { continue; }
            m.addItem(new WatchUi.MenuItem(name.toString(), null, i, null));
        }
        if (list.size() == 0) {
            m.addItem(new WatchUi.MenuItem("No buttons set", "add them in Trio", :none, null));
        }
        return m;
    }

    function open() as Void {
        var app = getApp();
        app.logMenuOpen = true;
        WatchUi.pushView(build(), new HealthLogDelegate(), WatchUi.SLIDE_LEFT);
        app.requestLogItems();
    }

    // The list arrived while the menu is on top: show it.
    function rebuild() as Void {
        if (!getApp().logMenuOpen) { return; }
        WatchUi.switchToView(build(), new HealthLogDelegate(), WatchUi.SLIDE_IMMEDIATE);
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
        if (id == :none) { return; }
        var list = app.logItems;
        if (!(list instanceof Lang.Array) || !(id instanceof Lang.Number) || id < 0 || id >= list.size()) { return; }
        // The result screen goes on top: a late list must not replace it.
        app.logMenuOpen = false;
        app.sendLog({ "type" => "healthLog", "name" => list[id].toString() }, "Logging...", 2, false);
    }
}
