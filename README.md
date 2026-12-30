# AZ Downloader

AZ Downloader is an Android app for downloading YouTube videos and playlists, plus TikTok videos, as MP4 video or MP3 audio.

<p align="center">
  <img src="docs/assets/az-downloader-preview.png" alt="AZ Downloader main screen after previewing a video: title, duration, MP4/MP3 switch, quality menu, save folder and skip-existing options" width="330" />
</p>

## Download

**[Open the AZ Apps download page](https://adhamelzamel1-hash.github.io/AZDownloader/)** for AZ Downloader, Az installer, AZ Auto, and future AZ apps.

### AZ Downloader directly

**[Download the latest AZ Downloader APK](https://github.com/adhamelzamel1-hash/AZDownloader/releases/latest/download/AZ-Downloader.apk)**

- Android 7.0 or newer
- 64-bit ARM phone (`arm64-v8a`)
- Allow installs from your browser or file manager when Android asks

## Features

- Supports YouTube videos and playlists, and TikTok videos (long links and `vm.` / `vt.` / `/t/` short links)
- Paste a link and tap **Download** — it starts right away, no preview step
- Share a YouTube or TikTok link from the YouTube or TikTok app and the download starts by itself
- Paste and forget: failed downloads retry by themselves until they finish, unless you cancel them
- Waits for Wi-Fi instead of failing when **Wi-Fi only** is on, and resumes on its own
- MP4 video and MP3 audio
- Optional real title, video count, and duration preview
- Choose video quality or MP3 bitrate
- Queue more videos while a download is running
- Live progress, speed, and remaining time
- Skip videos that already exist
- Cancel or remove any active, retrying, or queued item
- Finished downloads clear themselves from the queue
- Wi-Fi only option so downloads never use mobile data
- Save to any folder you choose
- Background download notification
- Open completed videos directly from the app

## How it works

- Paste a YouTube or TikTok link and tap **Download**. The app reads the link as part of the download itself, so there is no separate preview wait. Tap **Preview** instead if you want to see the title, video count, and duration before downloading.
- Pick **MP4** and a quality, or **MP3** and a bitrate, then choose a save folder with Android's system folder picker. The app keeps this choice, so later downloads go straight there.
- You can also skip all of that: in the YouTube or TikTok app tap **Share** and pick **Playlist Downloader**. The app starts downloading the shared link right away using your saved folder, format, and quality. If something is already downloading, the shared link joins the queue. If you have not chosen a folder yet, the app asks you to choose one.
- TikTok videos download in one pass (MP4, or MP3 converted from the sound). TikTok chooses the video resolution it serves, so the quality picker mainly applies to YouTube.
- **Paste and forget.** If a download fails — a YouTube hiccup, a dropped connection, an extractor error — the item stays in the queue and retries by itself with growing waits (2s, 4s, 8s, 15s, then every 30s) until it finishes. The item shows **Retrying in Xs (try N)** and the reason why. Nothing is marked failed: it finishes on its own unless you cancel it with **×** or **Cancel**.
- **Wi-Fi only** never lets a download use mobile data. When Wi-Fi is off or the phone is on mobile data, active items show **Waiting for Wi-Fi** and continue on their own the moment Wi-Fi is back. You can turn the switch off to allow mobile data, or tap **×** to drop the item.
- Downloads run in a foreground service, so they keep going while the app is in the background. A notification shows progress and posts again when the batch finishes.
- **Skip existing files** avoids downloading a video that is already in the chosen folder.
- Each item gets its own queue entry: active downloads show progress, speed, and remaining time. Tap the **×** on an item to cancel and remove it, even while it is downloading or retrying. Completed videos leave the queue on their own a moment after they finish.

## Permissions

- **Internet** — to reach YouTube and TikTok.
- **Notifications** (Android 13+ asks on first launch) — download progress and completion updates.
- **Foreground service** — keeps downloads running while the app is in the background.
- No broad storage permission is requested; files are written through the folder you pick in the system picker.

## Troubleshooting

- **A download keeps saying "Retrying…"** — the app is retrying on its own until it succeeds. Leave it running; if it keeps retrying for a long time, update to the newest release, which bundles the current downloader engine. Tap **×** on the item to stop it. For TikTok, a region-blocked post or an expired share link cannot be downloaded; the item keeps retrying until you remove it.
- **Downloads do not appear in the folder** — check that the same folder is still selected under **Save to**, and use **Open download folder** to confirm the file location.
- **Installation is blocked** — allow installs from your browser or file manager once, then open the APK again.

## Build

Requirements: Flutter 3.50 or newer, JDK 17, and an Android SDK with build-tools 36.

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64
```

The APK is created at:

```text
build/app/outputs/flutter-apk/app-release.apk
```

## Third-party components

- yt-dlp and yt-dlp-ejs
- FFmpegKit (LGPL), using OpenH264 and AAC
- Chaquopy and Python
- QuickJS-NG
