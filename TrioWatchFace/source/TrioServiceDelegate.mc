using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;
using Toybox.Application.Storage;
using Toybox.Time;

// Background service delegate — fetches Trio data from Nightscout.
//
// The site address and access token live in Secrets.mc, which is not
// committed (see Secrets.mc.example).
//
// Uses the /pebble endpoint which returns a single JSON object (not
// an array) containing glucose, trend, delta, IOB, and COB in one
// request.  This is critical because Connect IQ's makeWebRequest
// rejects top-level JSON arrays with error -400.
(:background)
class TrioServiceDelegate extends System.ServiceDelegate {

    // Seconds from Unix epoch (1970-01-01) to Garmin epoch (1989-12-31)
    private const EPOCH_OFFSET = 631065600;

    function initialize() {
        ServiceDelegate.initialize();
    }

    // ── Direct route: Trio on the phone sends the numbers over Bluetooth ──
    //
    // Trio sends an array whose first entry carries everything
    // (sgv, delta, direction, iob, cob, glucoseDate and date in Unix
    // milliseconds).  No internet, Nightscout or Garmin Connect relay.
    function onPhoneAppMessage(msg as Communications.PhoneAppMessage) as Void {
        var result = { "err" => -9002 };            // message with nothing usable
        try {
            var d = msg.data;
            if (d instanceof Lang.Array && d.size() > 0) {
                d = d[0];
            }
            if (d instanceof Lang.Dictionary) {
                var r = {};
                var sgv = d["sgv"];
                if (sgv != null) { r["glucose"] = sgv.toString(); }
                var dir = d["direction"];
                if (dir != null) { r["trendRaw"] = dir; }
                var delta = d["delta"];
                if (delta != null && !(delta instanceof Lang.String)) {
                    var n = delta.toNumber();
                    r["delta"] = (n >= 0 ? "+" : "") + n.toString();
                }
                var iob = d["iob"];
                if (iob != null && !(iob instanceof Lang.String)) { r["iob"] = iob.toFloat().format("%.1f"); }
                var cob = d["cob"];
                if (cob != null && !(cob instanceof Lang.String)) { r["cob"] = cob.toFloat().format("%.1f"); }
                var gd = d["glucoseDate"];
                if (gd != null && !(gd instanceof Lang.String)) {
                    r["glucoseDate"] = (gd.toLong() / 1000l).toNumber() - EPOCH_OFFSET;
                }
                var ld = d["date"];
                if (ld != null && !(ld instanceof Lang.String)) {
                    r["loopDate"] = (ld.toLong() / 1000l).toNumber() - EPOCH_OFFSET;
                }
                // Trio sets this from noon on when the pod's final stop (expiry plus the
                // 8-hour grace period) falls in tonight's night hours.
                if (d["podChange"] == true) { r["pod"] = true; }
                if (r.hasKey("glucose")) {
                    r["src"] = "T";                  // came from Trio directly
                    result = r;
                }
            }
        } catch (e) {
        }
        Background.exit(result);
    }

    // ── Fallback route: fetch from Nightscout every 5 minutes ──
    function onTemporalEvent() {
        try {
            // Skip the fetch while Trio's direct messages are arriving:
            // the watch face records when the last one came in.
            var lastTrio = Storage.getValue("lastTrioRx");
            if (lastTrio != null && (Time.now().value() - lastTrio) < 480) {
                Background.exit(null);
                return;
            }
            // Nightscout access token (Admin Tools > Subjects), sent as
            // ?token=...  Leave Secrets.NS_TOKEN empty for a site that is
            // readable without one.
            // The token goes straight into the address (the same request
            // that works from a browser); a trailing slash on the site
            // address is tolerated.
            var base = cleanAddress(Secrets.NS_URL);
            if (base == null) {
                // The address in Secrets.mc cannot work (see cleanAddress).
                // Say so instead of letting the phone time out on it.
                Background.exit({ "err" => -9001 });
                return;
            }
            var url = base + "/pebble";
            if (Secrets.NS_TOKEN.length() > 0) {
                url = url + "?token=" + Secrets.NS_TOKEN;
            }
            Communications.makeWebRequest(
                url,
                null,
                {
                    :method => Communications.HTTP_REQUEST_METHOD_GET,
                    :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
                },
                method(:onReceive)
            );
        } catch (e) {
            // Ensure we always exit so the system does not revoke our
            // temporal-event registration for an unresponsive service.
            Background.exit({ "err" => -9999 });
        }
    }

    // Tidy the site address from Secrets.mc and reject one that cannot
    // work.  Returns null when the address is unusable.
    //  - a doubled "https://https://" is repaired
    //  - trailing slashes are dropped
    //  - it must start with "https://": Garmin Connect on iOS refuses
    //    plain http, which shows up as a timeout (-300), not an error
    //  - no spaces, and no second "://" further along
    function cleanAddress(addr as Lang.String) as Lang.String or Null {
        var a = addr;
        while (a.length() > 16 && a.substring(0, 16).equals("https://https://")) {
            a = a.substring(8, a.length());
        }
        while (a.length() > 0 && a.substring(a.length() - 1, a.length()).equals("/")) {
            a = a.substring(0, a.length() - 1);
        }
        if (a.length() < 12 || !a.substring(0, 8).equals("https://")) {
            return null;
        }
        var rest = a.substring(8, a.length());
        if (rest.find("://") != null || rest.find(" ") != null || rest.find(".") == null) {
            return null;
        }
        return a;
    }

    function onReceive(code as Lang.Number, data as Lang.Dictionary or Lang.String or Null) as Void {
        if (code != 200 || data == null || !(data instanceof Lang.Dictionary)) {
            // Hand the failure code back so the face can show it:
            // 401 = token rejected, negative = Bluetooth/phone/network
            // (e.g. -104 phone not connected, -2 no response from phone).
            Background.exit({ "err" => (code == 200 ? -9998 : code) });
            return;
        }

        var result = {};

        // bgs is an array inside the top-level dict
        var bgs = data["bgs"];
        if (bgs instanceof Lang.Array && bgs.size() > 0) {
            var bg = bgs[0];

            var sgv = bg["sgv"];
            if (sgv != null) {
                result["glucose"] = sgv.toString();
            }

            var dir = bg["direction"];
            if (dir != null) {
                result["trendRaw"] = dir;
            }

            var delta = bg["bgdelta"];
            if (delta != null) {
                var d = delta.toNumber();
                var sign = "";
                if (d >= 0) { sign = "+"; }
                result["delta"] = sign + d.toString();
            }

            var iob = bg["iob"];
            if (iob != null) {
                result["iob"] = iob.toFloat().format("%.1f");
            }

            var cob = bg["cob"];
            if (cob != null) {
                result["cob"] = cob.toFloat().format("%.1f");
            }

            // Reading timestamp → Garmin epoch seconds
            // datetime is Unix milliseconds; toLong() handles all numeric types
            var dt = bg["datetime"];
            if (dt != null && !(dt instanceof Lang.String)) {
                var unixSec = (dt.toLong() / 1000l).toNumber();
                result["glucoseDate"] = unixSec - EPOCH_OFFSET;
            }
        }

        // Use status[0].now as loop timestamp (millis since epoch)
        var status = data["status"];
        if (status instanceof Lang.Array && status.size() > 0) {
            var s0 = status[0];
            var nowTs = s0["now"];
            if (nowTs != null && !(nowTs instanceof Lang.String)) {
                var unixSec = (nowTs.toLong() / 1000l).toNumber();
                result["loopDate"] = unixSec - EPOCH_OFFSET;
            }
        }

        if (result.size() > 0) {
            result["src"] = "N";                     // came from Nightscout
        }
        if (result.size() == 0) {
            result = { "err" => -9997 };   // 200 but nothing usable in the reply
        }
        Background.exit(result);
    }
}
