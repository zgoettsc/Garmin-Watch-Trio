using Toybox.Application;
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

    // Diagnostics: count each kind of background run where the Link check
    // screen can show it. Written straight to storage so the count survives
    // even if the run dies before it can hand anything back.
    function bump(key as Lang.String) as Void {
        try {
            var n = Application.Storage.getValue(key);
            Application.Storage.setValue(key, (n != null ? n : 0) + 1);
        } catch (e) {
        }
    }

    function note(s as Lang.String) as Void {
        try {
            Application.Storage.setValue("bgHow", s);
        } catch (e) {
        }
    }

    // Every 5 minutes: proves the background service runs at all.
    function onTemporalEvent() as Void {
        bump("bgT");
        Background.exit(null);
    }

    function onPhoneAppMessage(msg as Communications.PhoneAppMessage) as Void {
        bump("bgM");
        var d = msg.data;
        if (d instanceof Lang.Dictionary && "alert".equals(d["type"])) {
            var text = d["text"];
            var s = (text != null) ? text.toString() : "Trio alert";
            var lvl = d["level"];
            var title = "Trio level " + ((lvl != null) ? lvl.toString() : "?");
            var how = "none";
            note("started");
            if (Toybox has :Notifications) {
                note("notif call");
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
            note(how);
            Background.exit({ "alert" => d, "how" => how });
            return;
        }
        Background.exit(null);
    }
}
