# AZ Downloader

AZ Downloader is an Android app for downloading YouTube videos and playlists as MP4 video or MP3 audio.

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

- Supports YouTube videos and playlists
- Share a YouTube link from the YouTube app and the download starts by itself
- MP4 video and MP3 audio
- Real title, video count, and duration preview
- Choose video quality or MP3 bitrate
- Queue more videos while a download is running
- Live progress, speed, and remaining time
- Skip videos that already exist
- Cancel or remove any active or queued item
- Finished downloads clear themselves from the queue
- Wi-Fi only option so downloads never use mobile data
- Retry failed videos
- Save to any folder you choose
- Background download notification
- Open completed videos directly from the app

## How it works

- Paste a YouTube video or playlist link and click **Preview**. The app reads the real title, thumbnail, video count, and duration from YouTube before anything is downloaded.
- Pick **MP4** and a quality, or **MP3** and a bitrate, then choose a save folder with Android's system folder picker. The app keeps this choice, so later downloads go straight there.
- You can also skip all of that: in the YouTube app tap **Share** and pick **Playlist Downloader**. The app reads the shared link and starts downloading right away using your saved folder, format, and quality. If the video is already downloading, the shared video joins the queue. If you have not chosen a folder yet, the video loads and the app asks you to choose one.
- Downloads run in a foreground service, so they keep going while the app is in the background. A notification shows progress and posts again when the batch finishes.
- **Skip existing files** avoids downloading a video that is already in the chosen folder.
- **Wi-Fi only** blocks every download while the phone is on mobile data. If Wi-Fi drops during a download, the affected videos stop and are marked failed; connect to Wi-Fi and tap **Retry failed** to finish them.
- Each item gets its own queue entry: active downloads show progress, speed, and remaining time. Tap the **×** on an item to cancel and remove it, even while it is downloading. Completed videos leave the queue on their own a moment after they finish, and failed ones can be retried.

## Permissions

- **Internet** — to reach YouTube.
- **Notifications** (Android 13+ asks on first launch) — download progress and completion updates.
- **Foreground service** — keeps downloads running while the app is in the background.
- No broad storage permission is requested; files are written through the folder you pick in the system picker.

## Troubleshooting

- **Preview fails or the download stops with an extractor error** — YouTube changes regularly; install the newest release, which bundles the current downloader engine.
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
