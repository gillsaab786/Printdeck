# PrintDeck

An iPhone app for a Bambu Lab printer on the home network. It slices models on the phone with
OrcaSlicer's own engine and its full settings, sends the plate to the printer, starts it, and
shows the time left in the Dynamic Island, on the Lock Screen and in Notification Centre.

For personal use. Not made or endorsed by Bambu Lab or OrcaSlicer.

## Get the app

1. **Actions → Build iPhone app** builds on every push to `main`. The first build compiles the
   whole slicing engine and is slow; later ones reuse it.
2. Download `PrintDeck.ipa` from **Releases → latest**.
3. Install it with Sideloadly. Leave **Remove app extensions** off: the Dynamic Island is one.

## Connect the printer (A1)

1. On the printer, turn on **LAN Only** mode, then **Developer Mode** in the same menu.
   Bambu's cloud and the Bambu Handy app do not work while LAN Only is on.
2. Note the IP address, the access code and the serial number.
3. In the app, open **Device**, choose *Bambu Lab A1*, enter the three, and connect. The phone
   must be on the same network as the printer.

## What was added to Orcinus

| Path | What |
| --- | --- |
| `bambu/` | The connection (MQTT, FTPS, camera, AMS) and the Device tab, from Madake Slicer; the hub, notifications and background updates are new |
| `widget/` | The Live Activity |
| `feature/preview/Sources/PrintOnBambu.swift`, `PreviewScreen.swift` | "Send" hands the sliced plate to the printer |
| `scripts/ci/`, `.github/workflows/` | The cloud build |

Firebase analytics and crash reports were removed. The app sends nothing about its use to anyone.

## Licence and credits

GNU AGPL v3 (see `LICENSE`). Built from:

- [Orcinus for iOS](https://github.com/ArtLoz/Orcinus-iOS) at `a4f9e8a9baca9b1d8d05ad390c6ab5f738462815`
- [Madake Slicer](https://github.com/vandalon/madake-slicer) at `2ee4c68dbf75a3f5ba59ae52a3e1aa09c86e8bc4`
- [OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer) 2.5.3
