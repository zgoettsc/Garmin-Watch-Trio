# Garmin-Watch-Trio
## Setting up the watch face (Nightscout address and token)

The face reads glucose, IOB and COB from your Nightscout site every 5 minutes.
The site address and access token are kept out of the repository.

1. In Nightscout: **Admin Tools > Subjects > Add new Subject**, name it
   `watch`, role `readable`, and save. Copy the access token it shows
   (it looks like `watch-0123456789abcdef`).
2. Copy `TrioWatchFace/source/Secrets.mc.example` to
   `TrioWatchFace/source/Secrets.mc`.
3. In `Secrets.mc`, set `NS_URL` to your site (no trailing slash) and
   `NS_TOKEN` to the token. Use `""` for the token if your site is readable
   without one.
4. Build and load the face as usual. `Secrets.mc` is in `.gitignore`; never
   commit it.

### Reading the bottom line of the face

`3m ago` is the time since the watch last got data. While polls are
failing, the date line at the top is replaced by the reason, for example
`E-300 x3 2m`: the code, how many polls in a row have failed, and minutes
since the last failed attempt.

| Code | Meaning |
|---|---|
| `Bad address` | `NS_URL` in `Secrets.mc` is not a usable `https://` address (for example `http://`, a typo, or a space) |
| `E-300` | The phone could not get an answer: usually a wrong address, or Garmin Connect not running |
| `E401` | Nightscout rejected the token |
| `E404` | Wrong site address |
| `E-104` | Phone not connected over Bluetooth |
| `E-2` | No response from the phone (Garmin Connect not running) |
| `E-300` | Request timed out |
| `E-400` | Reply was not the expected JSON |
| other negative | Bluetooth or network problem between watch, phone and site |

## Where the face gets its data

1. **Directly from Trio** over Bluetooth, each time Trio has a new reading
   or loop result. Needs the Trio build that lists "Zack custom" under
   Garmin > Watchface Selection, with that option chosen.
2. **From Nightscout** every 5 minutes, as a fallback. This fetch stands
   down while Trio's messages are arriving (none needed for 8 minutes).

The bottom line shows the age of the data and its route: `2m ago T` came
from Trio, `2m ago N` from Nightscout.

## Signing key

The watch face and Trio Log are signed with your Connect IQ developer key.
The key is private: anyone who has it can sign apps as you. It must never be
in this repository (`.gitignore` blocks `developer_key`, `*.der` and `*.pem`).

Keep it outside the repo, for example `~/garmin-keys/developer_key.der`, and
point the Monkey C extension at it: in VS Code, Settings, search for
`Monkey C: Developer Key Path` and set it to that file. Back the key up
somewhere private (a password manager works), because builds you sideload
later must be signed with the same key.

To make a new key: VS Code command palette, **Monkey C: Generate a Developer
Key**, save it to that folder. Or in a terminal:

```
mkdir -p ~/garmin-keys && cd ~/garmin-keys
openssl genrsa -out developer_key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem -out developer_key.der -nocrypt
rm developer_key.pem
```

## Trio Log (watch app)

Folder `TrioLog/`. A button-driven app for logging to Trio on the phone.
**Logging and labels only: nothing in it doses insulin.**

- Status screen: glucose, change, trend, IOB, COB and data age, asked from
  Trio every 15 seconds while the app is open.
- START opens the menu:
  - **Rescue carbs** 10 / 15 / 20 / 30 g. Saved in Trio as rescue carbs,
    which are not counted or dosed.
  - **Ate** size (small / medium / large), then speed (fast / normal /
    slow). A label only: no carbs are entered.
  - **Didn't eat**. A label only.
  - **Link check**: START pings Trio and shows the round-trip time;
    UP / DOWN play the three vibration strengths.
- After each log the app waits for Trio's answer and shows it ("Logged
  15 g rescue"), or says plainly that the phone was not reached.

Build: open the `TrioLog` folder's `monkey.jungle` (Monkey C: Build for
Device, pick `TrioLog/monkey.jungle` if asked), copy the `.prg` to
`GARMIN/APPS`. Needs the Trio build that knows this app
(ID `B0029D6D-F178-4B8D-9A48-7CD23EBAE78D`). To open it quickly, assign it
to a hot key on the watch (Settings > System > Hot Keys).

### Alerts from Trio (test stage)

Trio can send the app an alert with a level from 1 to 3.
- **App open:** the alert screen appears at once and the watch vibrates in
  the pattern for that level.
- **App closed:** a background service receives it and asks the watch to
  show its "open Trio Log?" prompt. Opening the app from the prompt shows
  the alert and plays the vibration. (A background service cannot vibrate
  or draw by itself.)
The app must have been opened once after installing, so the background
service is registered.
