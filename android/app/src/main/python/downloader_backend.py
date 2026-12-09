from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from urllib.parse import parse_qs, quote, urlparse

import yt_dlp

YOUTUBE_HOSTS = {
    "youtube.com",
    "www.youtube.com",
    "m.youtube.com",
    "music.youtube.com",
    "youtu.be",
}
MP4_QUALITIES = ("Best available", "1080p", "720p", "480p", "360p")
MP3_QUALITIES = ("Best available", "320 kbps", "192 kbps", "128 kbps")


class DownloadCancelled(Exception):
    pass


def runtime_version() -> str:
    return json.dumps({
        "python": sys.version.split()[0],
        "yt_dlp": yt_dlp.version.__version__,
    })


def normalize_youtube_url(value: str) -> tuple[str, str]:
    text = str(value or "").strip()
    if not text:
        raise ValueError("Paste a YouTube video or playlist link first.")
    if "://" not in text:
        if re.fullmatch(r"[A-Za-z0-9_-]{11}", text):
            return "video", f"https://www.youtube.com/watch?v={quote(text, safe='')}"
        if re.fullmatch(r"[A-Za-z0-9_-]{10,200}", text):
            return "playlist", f"https://www.youtube.com/playlist?list={quote(text, safe='')}"
        raise ValueError("Paste a valid YouTube video or playlist link.")

    parsed = urlparse(text)
    host = (parsed.hostname or "").lower()
    if parsed.scheme not in {"http", "https"} or host not in YOUTUBE_HOSTS:
        raise ValueError("Only YouTube video and playlist links are supported.")
    if parsed.username or parsed.password:
        raise ValueError("That YouTube link is not valid.")

    playlist_ids = parse_qs(parsed.query).get("list", [])
    playlist_id = playlist_ids[0].strip() if playlist_ids else ""
    if playlist_id:
        if not re.fullmatch(r"[A-Za-z0-9_-]{10,200}", playlist_id):
            raise ValueError("That link does not contain a valid YouTube playlist ID.")
        return "playlist", f"https://www.youtube.com/playlist?list={quote(playlist_id, safe='')}"

    path = parsed.path.rstrip("/")
    if host == "youtu.be":
        video_id = path.lstrip("/").split("/", 1)[0]
    elif path == "/watch":
        video_ids = parse_qs(parsed.query).get("v", [])
        video_id = video_ids[0].strip() if video_ids else ""
    elif path.startswith(("/shorts/", "/embed/", "/live/")):
        parts = path.split("/")
        video_id = parts[2] if len(parts) > 2 else ""
    else:
        video_id = ""
    if not re.fullmatch(r"[A-Za-z0-9_-]{11}", video_id):
        raise ValueError("That link does not contain a valid YouTube video ID.")
    return "video", f"https://www.youtube.com/watch?v={quote(video_id, safe='')}"


def _base_options(qjs: str | None) -> dict:
    options = {
        "quiet": True,
        "no_warnings": True,
        "socket_timeout": 20,
        "retries": 3,
        "fragment_retries": 3,
        "cachedir": False,
        "noprogress": True,
    }
    if qjs:
        options["js_runtimes"] = {"quickjs": {"path": qjs}}
    return options


def _video(entry: dict, fallback_index: int) -> dict | None:
    video_id = str(entry.get("id") or "").strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]{11}", video_id):
        return None
    duration = entry.get("duration") or 0
    try:
        duration = max(0, int(duration))
    except (TypeError, ValueError):
        duration = 0
    return {
        "video_id": video_id,
        "title": str(entry.get("title") or entry.get("name") or f"Video {fallback_index}"),
        "url": f"https://www.youtube.com/watch?v={quote(video_id, safe='')}",
        "duration": duration,
    }


def preview(value: str, qjs: str | None = None) -> str:
    kind, url = normalize_youtube_url(value)
    options = _base_options(qjs)
    options.update({
        "skip_download": True,
        "extract_flat": "in_playlist",
        "ignoreerrors": True,
        "noplaylist": kind == "video",
    })
    with yt_dlp.YoutubeDL(options) as ydl:
        info = ydl.extract_info(url, download=False)
    if not isinstance(info, dict):
        raise ValueError("YouTube did not return a video or playlist.")

    if kind == "video":
        video = _video(info, 1)
        if video is None:
            raise ValueError("YouTube did not return a downloadable video.")
        result = {
            "playlist_id": video["video_id"],
            "title": video["title"],
            "uploader": str(info.get("uploader") or info.get("channel") or ""),
            "kind": "video",
            "unavailable_count": 0,
            "videos": [video],
        }
    else:
        videos = []
        unavailable = 0
        for entry in info.get("entries") or []:
            if not isinstance(entry, dict):
                unavailable += 1
                continue
            video = _video(entry, len(videos) + 1)
            if video is None:
                unavailable += 1
            else:
                videos.append(video)
        if not videos:
            raise ValueError("No downloadable videos were found in this playlist.")
        result = {
            "playlist_id": str(info.get("id") or ""),
            "title": str(info.get("title") or "YouTube playlist"),
            "uploader": str(info.get("uploader") or info.get("channel") or ""),
            "kind": "playlist",
            "unavailable_count": unavailable,
            "videos": videos,
        }
    return json.dumps(result, ensure_ascii=False)


def _format_selector(media_format: str, quality: str) -> str:
    if media_format == "mp3":
        if quality == "Best available":
            return "bestaudio[ext=m4a]/bestaudio"
        bitrate = int(quality.split()[0])
        return f"bestaudio[abr<={bitrate}]/bestaudio"
    if quality == "Best available":
        return "bestvideo[ext=mp4]/bestvideo/best[ext=mp4]"
    height = int(quality[:-1])
    return (
        f"bestvideo[height<={height}][ext=mp4]/"
        f"bestvideo[height<={height}]/"
        f"best[height<={height}][ext=mp4]"
    )


def _audio_selector() -> str:
    return "bestaudio[ext=m4a]/bestaudio"


def _percent(data: dict) -> float:
    total = data.get("total_bytes") or data.get("total_bytes_estimate")
    downloaded = data.get("downloaded_bytes")
    if total and downloaded is not None:
        try:
            return max(0.0, min(100.0, float(downloaded) / float(total) * 100.0))
        except (TypeError, ValueError, ZeroDivisionError):
            pass
    fragment_total = data.get("fragment_count")
    fragment_done = data.get("fragment_index")
    if fragment_total and fragment_done is not None:
        try:
            return max(0.0, min(100.0, float(fragment_done) / float(fragment_total) * 100.0))
        except (TypeError, ValueError, ZeroDivisionError):
            pass
    return -1.0


def download(
    video_url: str,
    directory: str,
    media_format: str,
    quality: str,
    qjs: str | None,
    cancel,
    emit,
) -> str:
    if media_format not in {"mp4", "mp3"}:
        raise ValueError("Choose MP4 video or MP3 audio.")
    qualities = MP4_QUALITIES if media_format == "mp4" else MP3_QUALITIES
    if quality not in qualities:
        raise ValueError("Choose a quality from the list.")
    work_dir = Path(directory)
    work_dir.mkdir(parents=True, exist_ok=True)

    def progress_hook(data: dict) -> None:
        if cancel.get():
            raise DownloadCancelled()
        status = data.get("status")
        if status == "downloading":
            emit.emit(
                "download",
                _percent(data),
                float(data.get("speed") or 0.0),
                int(data.get("eta") or 0),
                "Downloading",
            )
        elif status == "finished":
            emit.emit("download", 80.0, 0.0, 0, "Processing")

    options = _base_options(qjs)
    options.update({
        "noplaylist": True,
        "outtmpl": str(work_dir / "media.%(format_id)s.%(ext)s"),
        "continuedl": True,
        "overwrites": False,
        "progress_hooks": [progress_hook],
        "restrictfilenames": True,
        "trim_file_name": 120,
    })
    selectors = [_format_selector(media_format, quality)]
    if media_format == "mp4":
        selectors.append(_audio_selector())
    for selector in selectors:
        if cancel.get():
            raise DownloadCancelled()
        options["format"] = selector
        with yt_dlp.YoutubeDL(options) as ydl:
            ydl.download([video_url])
    files = [
        str(path) for path in work_dir.glob("media.*")
        if path.is_file() and not path.name.endswith((".part", ".ytdl", ".tmp"))
    ]
    if not files:
        raise RuntimeError("The download finished without creating a media file.")
    return json.dumps({"files": files}, ensure_ascii=False)
