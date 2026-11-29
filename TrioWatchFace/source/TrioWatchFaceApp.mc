using Toybox.Application;
using Toybox.Application.Storage;
using Toybox.Background;
using Toybox.Lang;
using Toybox.Time;
using Toybox.WatchUi;

(:background)
class TrioWatchFaceApp extends Application.AppBase {

    // Trio data dictionary — populated by background service,
    // persisted to Storage so it survives between updates.
    var trioData = {};

    // Garmin epoch seconds when data was last received from Trio.
    // Used by the view to display data freshness on-screen.
    var lastReceiveTime = 0;

    // Result of the most recent poll: 0 = ok, otherwise the HTTP status
    // or Connect IQ error code.  Shown next to the data age when non-zero.
    // True only in the background-service copy of this class.  The
    // watch face and the background service each run their own instance.
    var isBackground = false;

    var lastError = 0;

    // When the last poll came back (success or failure), and how many
    // polls in a row have failed.  Shown on the face while failing.
    var lastAttemptTime = 0;
    var failCount = 0;

    // Storage keys
    private const STORAGE_KEY = "trioData";
    private const RECEIVE_TIME_KEY = "lastRx";

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        // Restore last-known data from Storage
        var stored = Storage.getValue(STORAGE_KEY);
        if (stored != null) {
            trioData = stored;
        }
        var rxTime = Storage.getValue(RECEIVE_TIME_KEY);
        if (rxTime != null) {
            lastReceiveTime = rxTime;
        }

        // The 5-minute poll is NOT registered here: onStart() also runs
        // each time the background service starts.  It is registered in
        // getInitialView(), which only the watch face itself runs.
    }

    // (Re-)arm the 5-minute Nightscout poll.  Safe to call repeatedly:
    // registering again with the same interval replaces the existing
    // registration.  Never let an exception here take the face down.
    function armPoll() {
        try {
            Background.registerForTemporalEvent(new Time.Duration(300));
        } catch (e) {
        }
    }

    function onStop(state) {
        // onStop() runs both when the watch face closes and every time the
        // background service finishes a poll.  Deleting the poll from the
        // background copy cancels the next poll (the original bug), so
        // only the watch face itself may delete it.  Deleting it when the
        // face closes means the next time the face opens and registers,
        // a poll runs straight away if the last one was over 5 minutes ago.
        if (!isBackground) {
            try {
                Background.deleteTemporalEvent();
            } catch (e) {
            }
        }
    }

    function getInitialView() {
        // Runs only for the watch face, never for the background service.
        armPoll();
        // Also wake the background service when Trio sends a message.
        try {
            Background.registerForPhoneAppMessageEvent();
        } catch (e) {
        }
        return [ new TrioWatchFaceView() ];
    }

    // Return the background service delegate
    function getServiceDelegate() {
        isBackground = true;
        return [ new TrioServiceDelegate() ];
    }

    // Called when the background service hands back data via Background.exit()
    function onBackgroundData(data) {
        // Re-register the temporal event every time, regardless of whether
        // this request succeeded.  Garmin devices can silently revoke the
        // registration (slow response, transient error, firmware quirk).
        // Re-arming here guarantees the next poll fires in 5 minutes.
        armPoll();

        if (data instanceof Lang.Dictionary && data.hasKey("err")) {
            // Failed poll: keep showing the last good reading (its age is
            // on screen) and remember why the poll failed.
            lastError = data["err"];
            lastAttemptTime = Time.now().value();
            failCount = failCount + 1;
            WatchUi.requestUpdate();
        } else if (data != null) {
            var nowSec = Time.now().value();
            if (data instanceof Lang.Dictionary && "T".equals(data["src"])) {
                // Remember when Trio last reached us, so the Nightscout
                // fetch stands down while the direct route is working.
                Storage.setValue("lastTrioRx", nowSec);
            }
            // Never replace a reading with an older one (the two routes
            // can arrive out of order).
            var newer = true;
            if (data instanceof Lang.Dictionary && trioData instanceof Lang.Dictionary) {
                var newGd = data["glucoseDate"];
                var oldGd = trioData["glucoseDate"];
                if (newGd != null && oldGd != null && newGd < oldGd) {
                    newer = false;
                }
            }
            lastError = 0;
            failCount = 0;
            lastAttemptTime = nowSec;
            if (newer) {
                trioData = data;
                lastReceiveTime = nowSec;

                // Persist so the data is available immediately on next app start
                Storage.setValue(STORAGE_KEY, data);
                Storage.setValue(RECEIVE_TIME_KEY, lastReceiveTime);
            }

            WatchUi.requestUpdate();
        }
    }
}
