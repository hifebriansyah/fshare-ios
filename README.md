# fshare for iOS

The native iPhone and iPad app of [fshare](https://github.com/hifebriansyah/fshare-web) (project `../fshare-web`; the Android app is `../fshare-android`):
share files between devices, at home and from anywhere. Swift and SwiftUI, no WebView; iOS 17 and later.

## What it does

- **Shared** and **My files**: the shared files need no login at home. My files are only for your account. Files go to the one that is open, also from the share sheet, which says where.
- The same history as the web page: the newest file at the bottom, grouped by day, this phone's own files on the right. Search by name, in all folders. The list
  refreshes every 5 seconds while the app is open.
- **Send**: choose files or photos in the app, or take a photo with the camera button. Uploads go one at a time, show their progress, can be cancelled, and iOS goes on with them when the
  app is left. Photos are sent in a form every device can show (JPEG).
- A photo from the camera button is only sent, not kept in Photos.
- **Share from another app**: choose fshare in its share sheet. It sends at once and closes when everything has arrived; keep it open until then.
  Shared text and links are sent as a text file.
- **Look**: pictures and PDF (Quick Look), video, audio and text (the first 256 KB). iOS cannot play WebM and Ogg: download those.
- **Download** gets the file and opens iOS's own sheet, to save it to Files or Photos or hand it to another app. Keep the app open meanwhile.
- **Folders**: make, rename and remove them, and move files into them. A folder itself cannot be moved.
- **Trash**: what you remove can be put back for 30 days.
- **Recordings**: what is said is shown as text under the player. The server writes it down the first time, which takes about four times as long as
  the recording, and keeps it.
- **People** in My files: the faces that the server found in the photos. Tap somebody to see their photos and to give them a name.
- **Photo sync** copies photos and videos from the camera and screenshots to My files, by month (`Photos/2026-12`): the old ones and each new one, the originals,
  with the edited version and the moving part of a Live Photo. Only on Wi-Fi. What the server has already is not sent again. iOS does not say which app a
  picture came from, so fshare looks for the name of the camera in the file: pictures of WhatsApp, Instagram and screen recordings do not have it
  and are left out. It is a copy, one way:
  nothing is ever deleted, not on the phone and not on the server. iOS lets it work while the app is open and now and then on its own, so keep the
  app open the first time. Voice Memos are closed to other apps: share those to fshare.

## Local and Tunnel

The switch at the top chooses how the app reaches the server. Both show the same files, and one login is good for both.

- **Local**: the address on the home network. Faster, and the shared files need no login.
- **Tunnel**: `https://fshare.situs.id`, from anywhere. Everything needs a login. Files over 50 MB go in parts, because Cloudflare takes at most 100 MB
  in one request.

The login opens the browser: Google, then "Continue", and back to the app. There are no passwords. It needs internet, also at home. Accounts are
made on the server (see the README of the website).

## Server address

This is the address for Local. It starts with `mf-asus.local:3004`. Tap "fshare" at the top to change it. Without a port, 3004 is used. iOS asks once whether fshare may use the
local network; without that it finds nothing (Settings › Privacy & Security › Local Network).

The connection at home is plain HTTP, like the web page, and anyone on the network can read and remove the shared files. Use it on a trusted network only.
The login is kept in the keychain, which the app shares with its share extension, and forgotten when this address changes.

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
| `Fshare/Sync.swift` | Photo sync |
| `Fshare/FshareModel.swift` | The list and what is sent |
| `Fshare/SignIn.swift` | The login through the browser |
| `Fshare/Server.swift` | The server's address, the login, and which files this phone sent |
| `Fshare/Pictures.swift` | Small pictures and first frames of videos |
| `Fshare/UI/` | The history, the folders and the trash, the login, a file over the whole screen, the download button, colours |
| `FshareShare/` | The share extension |
| `tools/make_icons.py` | Writes `Assets.xcassets`: the icons ([Lucide](https://lucide.dev), ISC License), the logo, the wallpaper and the app icon (needs Pillow) |
