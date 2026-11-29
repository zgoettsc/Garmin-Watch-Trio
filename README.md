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
