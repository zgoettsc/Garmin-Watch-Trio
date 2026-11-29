using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.Notifications;
using Toybox.System;

// Runs for a moment when Trio sends a message while the app is closed.
// A background service cannot vibrate or draw, so for an alert it posts a
// watch notification (Connect IQ 5.1 and later), which is what gets the
// wearer's attention. On older firmware it falls back to the "open the
// app?" prompt. Either way the alert is kept for the app to show when it
// opens, together with a note of which route was tried and how it went.
(:background)
class LogServiceDelegate extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onPhoneAppMessage(msg as Communications.PhoneAppMessage) as Void {
        var d = msg.data;
        if (d instanceof Lang.Dictionary && "alert".equals(d["type"])) {
            var text = d["text"];
            var s = (text != null) ? text.toString() : "Trio alert";
            var lvl = d["level"];
            var title = "Trio level " + ((lvl != null) ? lvl.toString() : "?");
            var how = "none";
            if (Toybox has :Notifications) {
                try {
                    Notifications.showNotification(title, s, { :dismissPrevious => true });
                    how = "notif ok";
                } catch (e) {
                    how = "notif err";
                }
            }
            if (!how.equals("notif ok")) {
                try {
                    Background.requestApplicationWake(s);
                    how = how + " wake ok";
                } catch (e) {
                    how = how + " wake err";
                }
            }
            Background.exit({ "alert" => d, "how" => how });
            return;
        }
        Background.exit(null);
    }
}
