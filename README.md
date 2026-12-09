# AZ Downloader

AZ Downloader is an Android app for downloading YouTube videos and playlists as MP4 video or MP3 audio.

## Download all AZ apps

**[Open the AZ Apps download page](https://adhamelzamel1-hash.github.io/AZDownloader/)** for AZ Downloader, AZ Auto, and future AZ apps.

### AZ Downloader directly

**[Download the latest AZ Downloader APK](https://github.com/adhamelzamel1-hash/AZDownloader/releases/latest/download/AZ-Downloader.apk)**

- Android 7.0 or newer
- 64-bit ARM phone (`arm64-v8a`)
- Allow installs from your browser or file manager when Android asks

## Features

- Supports YouTube videos and playlists
- MP4 video and MP3 audio
- Real title, video count, and duration preview
- Choose video quality or MP3 bitrate
- Queue more videos while a download is running
- Live progress, speed, and remaining time
- Skip videos that already exist
- Cancel active and waiting downloads
- Retry failed videos
- Save to any folder you choose
- Background download notification
- Open completed videos directly from the app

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
