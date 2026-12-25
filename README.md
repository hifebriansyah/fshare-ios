# fshare for iOS

The native iPhone and iPad app of [fshare](https://github.com/hifebriansyah/fshare-web) (project `../fshare-web`; the Android app is `../fshare-android`):
share files between devices on the home network. Swift and SwiftUI, no WebView; iOS 17 and later. The server needs no change for it.

## What it does

- **Shared** and **My files**: the shared files need no login. My files are only for your account, which is made on the server (see the README of the
  website). Files go to the one that is open, also from the share sheet, which says where.
- The same history as the web page: the newest file at the bottom, grouped by day, this phone's own files on the right. Search by name. The list
  refreshes every 5 seconds while the app is open.
- **Send**: choose files or photos in the app. Uploads go one at a time, show their progress, can be cancelled, and iOS goes on with them when the
  app is left. Photos are sent in a form every device can show (JPEG).
- **Share from another app**: choose fshare in its share sheet. It sends at once and closes when everything has arrived; keep it open until then.
  Shared text and links are sent as a text file.
- **Look**: pictures and PDF (Quick Look), video, audio and text (the first 256 KB). iOS cannot play WebM and Ogg: download those.
- **Download** gets the file and opens iOS's own sheet, to save it to Files or Photos or hand it to another app. Keep the app open meanwhile.
- **Remove** asks first: it removes the file for everyone.

## Server address

It starts with `mf-asus.local:3004`. Tap "fshare" at the top to change it. Without a port, 3004 is used. iOS asks once whether fshare may use the
local network; without that it finds nothing (Settings › Privacy & Security › Local Network).

The connection is plain HTTP, like the web page, and anyone on the network can read and remove the shared files. Use it on a trusted network only.
The login is kept in the keychain, which the app shares with its share extension, and forgotten when the server address changes.

## Build

Needs Xcode 16 or later with an iOS simulator runtime. Open `Fshare.xcodeproj` and press Run, or:

```bash
xcodebuild -project Fshare.xcodeproj -scheme Fshare -destination 'platform=iOS Simulator,name=iPhone 16' test
```

For a real iPhone, choose your team in Xcode under Signing & Capabilities, for both targets. The app and its share extension
share the server's address through the App Group `group.id.situs.fshare`. No other packages are needed. The folders are synchronized:
a new file in them is part of the app without a change to the project file.

To try it without touching the real files, run the server on this computer with another home folder, and give the app in the simulator the address
`127.0.0.1`:

```bash
cd ../fshare-web && cargo build && HOME=/tmp/fshare-test ./target/debug/fshare
```

## Files

| File | What it is |
|---|---|
| `Fshare/Files.swift` | A shared file, the history by day, names, sizes and addresses |
| `Fshare/Api.swift` | The server's API |
| `Fshare/Uploads.swift` | The queue, sent by iOS in the background |
| `Fshare/FshareModel.swift` | The list and what is sent |
| `Fshare/Server.swift` | The server's address, the login, and which files this phone sent |
| `Fshare/Pictures.swift` | Small pictures and first frames of videos |
| `Fshare/UI/` | The history, the login, a file over the whole screen, the download button, colours |
| `FshareShare/` | The share extension |
| `tools/make_icons.py` | Writes `Assets.xcassets`: the icons ([Lucide](https://lucide.dev), ISC License), the logo, the wallpaper and the app icon (needs Pillow) |
