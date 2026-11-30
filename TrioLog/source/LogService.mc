using Toybox.Application;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;

// Runs for a moment when Trio sends a message while the app is closed.
//
// A background service cannot vibrate or draw. Two ways of getting the
// wearer's attention from here were tried on an Enduro 2 (Connect IQ 5.2)
// and neither worked: Background.requestApplicationWake() showed nothing,
// and Notifications.showNotification() ended the run without showing
// anything. So the buzz for a closed-app alert comes from the iPhone
// notification that Trio posts and the watch mirrors. This service only
// keeps the alert so the app can show it, with its level, when opened.
(:background)
class LogServiceDelegate extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function bump(key as Lang.String) as Void {
        try {
            var n = Application.Storage.getValue(key);
            Application.Storage.setValue(key, (n != null ? n : 0) + 1);
        } catch (e) {
        }
    }

    function onPhoneAppMessage(msg as Communications.PhoneAppMessage) as Void {
        bump("bgM");
        var d = msg.data;
        if (d instanceof Lang.Dictionary && "alert".equals(d["type"])) {
            Background.exit({ "alert" => d });
            return;
        }
        Background.exit(null);
    }
}
