using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;

// Runs for a moment when Trio sends a message while the app is closed.
// For an alert it asks the watch to show its "open the app?" prompt, which
// is what gets the wearer's attention, and keeps the alert for the app to
// show when it opens. A background service cannot vibrate or draw.
(:background)
class LogServiceDelegate extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onPhoneAppMessage(msg as Communications.PhoneAppMessage) as Void {
        var d = msg.data;
        if (d instanceof Lang.Dictionary && "alert".equals(d["type"])) {
            var text = d["text"];
            try {
                Background.requestApplicationWake((text != null) ? text.toString() : "Trio alert");
            } catch (e) {
            }
            Background.exit({ "alert" => d });
            return;
        }
        Background.exit(null);
    }
}
