from __future__ import annotations

import json
import re
import sys
import time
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
TIKTOK_HOSTS = {
    "tiktok.com",
    "www.tiktok.com",
    "m.tiktok.com",
    "vm.tiktok.com",
    "vt.tiktok.com",
    "tiktokv.com",
    "www.tiktokv.com",
}
MP4_QUALITIES = ("Best available", "1080p", "720p", "480p", "360p")
MP3_QUALITIES = ("Best available", "320 kbps", "192 kbps", "128 kbps")
PLAYER_CLIENTS = ("tv_samsung", "web_embedded")
CHALLENGE_ATTEMPTS = 4
CHALLENGE_MARKERS = (
    "sign in to confirm",
    "not a bot",
    "please sign in",
    "page needs to be reloaded",
    "requested format is not available",
)


def _is_challenge(error: BaseException) -> bool:
    text = str(error).lower()
    return any(marker in text for marker in CHALLENGE_MARKERS)


class DownloadCancelled(Exception):
    pass


class _YtdlpLog:
    LIMIT = 200

    def __init__(self) -> None:
        self.lines: list[tuple[str, str]] = []

    def clear(self) -> None:
        self.lines.clear()

    def _add(self, level: str, msg) -> None:
        text = " ".join(str(msg or "").split())
        if not text:
            return
        self.lines.append((level, text))
        if len(self.lines) > self.LIMIT:
            del self.lines[: len(self.lines) - self.LIMIT]

    def debug(self, msg) -> None:
        self._add("debug", msg)

    def info(self, msg) -> None:
        self._add("debug", msg)

    def warning(self, msg) -> None:
        self._add("warning", msg)

    def error(self, msg) -> None:
        self._add("error", msg)

    def important(self) -> list[str]:
        picked = [text for level, text in self.lines if level in {"warning", "error"}]
        if picked:
            return picked
        return [text for _, text in self.lines[-4:]]


def _failure_message(headline: str, log: _YtdlpLog, work_dir: Path) -> str:
    parts = [" ".join(str(headline or "").split()) or "The download failed."]
    details = log.important()
    if details:
        parts.append("yt-dlp: " + " | ".join(line[:180] for line in details[-3:]))
    try:
        leftovers = sorted(
            f"{path.name} ({path.stat().st_size} bytes)"
            for path in work_dir.iterdir()
            if path.is_file()
        )
    except OSError:
        leftovers = []
    if leftovers:
        parts.append("files: " + ", ".join(leftovers[-4:]))
    message = " — ".join(parts)
    return message[:700] + ("…" if len(message) > 700 else "")


def runtime_version() -> str:
    return json.dumps({
        "python": sys.version.split()[0],
        "yt_dlp": yt_dlp.version.__version__,
    })


def _normalize_tiktok_url(host: str, parsed) -> str:
    path = parsed.path.rstrip("/")
    if host in {"vm.tiktok.com", "vt.tiktok.com"}:
        code = path.lstrip("/").split("/", 1)[0]
        if re.fullmatch(r"[A-Za-z0-9_]{4,64}", code):
            return f"https://{host}/{code}/"
        raise ValueError("That TikTok link is not valid.")
    short = re.fullmatch(r"/t/([A-Za-z0-9_]{4,64})", path)
    if short:
        return f"https://www.tiktok.com/t/{short.group(1)}/"
    user_video = re.fullmatch(r"/@([A-Za-z0-9_.]+)/video/(\d{5,32})", path)
    if user_video:
        return f"https://www.tiktok.com/@{user_video.group(1)}/video/{user_video.group(2)}"
    plain_video = re.fullmatch(r"/(?:share/)?video/(\d{5,32})", path)
    if plain_video:
        return f"https://www.tiktok.com/share/video/{plain_video.group(1)}"
    raise ValueError("That TikTok link is not valid.")


def _is_tiktok_url(url: str) -> bool:
    try:
        return (urlparse(url).hostname or "").lower() in TIKTOK_HOSTS
    except ValueError:
        return False


def normalize_link(value: str) -> tuple[str, str]:
    text = str(value or "").strip()
    if not text:
        raise ValueError("Paste a YouTube or TikTok link first.")
    if "://" not in text:
        if re.fullmatch(r"[A-Za-z0-9_-]{11}", text):
            return "video", f"https://www.youtube.com/watch?v={quote(text, safe='')}"
        if re.fullmatch(r"[A-Za-z0-9_-]{10,200}", text):
            return "playlist", f"https://www.youtube.com/playlist?list={quote(text, safe='')}"
        raise ValueError("Paste a valid YouTube video or playlist link.")

    parsed = urlparse(text)
    host = (parsed.hostname or "").lower()
    if parsed.scheme not in {"http", "https"}:
        raise ValueError("Only YouTube and TikTok links are supported.")
    if parsed.username or parsed.password:
        raise ValueError("That link is not valid.")
    if host in TIKTOK_HOSTS:
        return "video", _normalize_tiktok_url(host, parsed)
    if host not in YOUTUBE_HOSTS:
        raise ValueError("Only YouTube and TikTok links are supported.")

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


def normalize(value: str) -> str:
    kind, url = normalize_link(value)
    return json.dumps({"kind": kind, "url": url}, ensure_ascii=False)


def _base_options(qjs: str | None) -> dict:
    options = {
        "quiet": True,
        "no_warnings": True,
        "socket_timeout": 20,
        "retries": 3,
        "fragment_retries": 3,
        "cachedir": False,
        "noprogress": True,
        "extractor_args": {"youtube": {"player_client": list(PLAYER_CLIENTS)}},
    }
    if qjs:
        options["js_runtimes"] = {"quickjs": {"path": qjs}}
    return options


def _video(entry: dict, fallback_index: int, fallback_url: str = "") -> dict | None:
    video_id = str(entry.get("id") or "").strip()
    if fallback_url and _is_tiktok_url(fallback_url):
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", video_id):
            return None
        url = str(entry.get("webpage_url") or "").strip()
        if not url.startswith(("http://", "https://")):
            url = fallback_url
        default_title = f"TikTok video {fallback_index}"
    else:
        if not re.fullmatch(r"[A-Za-z0-9_-]{11}", video_id):
            return None
        url = f"https://www.youtube.com/watch?v={quote(video_id, safe='')}"
        default_title = f"Video {fallback_index}"
    duration = entry.get("duration") or 0
    try:
        duration = max(0, int(duration))
    except (TypeError, ValueError):
        duration = 0
    title = " ".join(str(entry.get("title") or entry.get("name") or default_title).split())
    return {
        "video_id": video_id,
        "title": title[:200] or default_title,
        "url": url,
        "duration": duration,
    }


def preview(value: str, qjs: str | None = None) -> str:
    kind, url = normalize_link(value)
    tiktok = _is_tiktok_url(url)
    label = "TikTok" if tiktok else "YouTube"
    options = _base_options(qjs)
    options.update({
        "skip_download": True,
        "extract_flat": "in_playlist",
        "ignoreerrors": True,
        "noplaylist": kind == "video",
    })
    with yt_dlp.YoutubeDL(options) as ydl:
        info = None
        for attempt in range(1, CHALLENGE_ATTEMPTS + 1):
            try:
                info = ydl.extract_info(url, download=False)
            except Exception as error:
                if attempt >= CHALLENGE_ATTEMPTS or not _is_challenge(error):
                    raise
                info = None
            if isinstance(info, dict):
                break
            if attempt < CHALLENGE_ATTEMPTS:
                time.sleep(attempt * 1.0)
    if not isinstance(info, dict):
        raise ValueError(f"{label} did not return a video or playlist.")

    if kind == "video":
        video = _video(info, 1, url)
        if video is None:
            raise ValueError(f"{label} did not return a downloadable video.")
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
            return _audio_selector() + "/best[ext=mp4]"
        bitrate = int(quality.split()[0])
        return f"bestaudio[abr<={bitrate}]/bestaudio/best[ext=mp4]"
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


def _tiktok_video_selector(quality: str) -> str:
    # TikTok also serves H.265 (bytevc1); H.264 plays in more apps.
    if quality == "Best available":
        candidates = ["best[ext=mp4][vcodec^=h264]", "best[ext=mp4]", "best"]
    else:
        height = int(quality[:-1])
        candidates = [
            f"best[height<={height}][ext=mp4][vcodec^=h264]",
            f"best[height<={height}][ext=mp4]",
            f"best[height<={height}]",
            "best[ext=mp4][vcodec^=h264]",
            "best[ext=mp4]",
            "best",
        ]
    return "/".join(candidates)


def _is_muxed(info) -> bool:
    if not isinstance(info, dict):
        return False
    return (
        info.get("acodec") not in (None, "none")
        and info.get("vcodec") not in (None, "none")
    )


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

    state = {"muxed": False}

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

    log = _YtdlpLog()
    options = _base_options(qjs)
    options.update({
        "logger": log,
        "retries": 5,
        "noplaylist": True,
        "outtmpl": str(work_dir / "media.%(format_id)s.%(ext)s"),
        "continuedl": True,
        "overwrites": False,
        "progress_hooks": [progress_hook],
        "restrictfilenames": True,
    })
    if media_format == "mp3":
        plans = [[_format_selector("mp3", quality)]]
    elif _is_tiktok_url(video_url):
        # TikTok posts are already single muxed files; skip the audio pass.
        plans = [[_tiktok_video_selector(quality)]]
    else:
        # Audio first: each pass lands on whichever formats YouTube offered.
        # If only muxed (web_embedded) streams survive the challenge retries,
        # the fallback plan grabs a single muxed file and the video pass is
        # skipped; otherwise the video pass may still get a muxed file that
        # Kotlin merges with the audio-only file.
        plans = [
            [_audio_selector(), _format_selector("mp4", quality)],
            ["best[ext=mp4]/best"],
        ]
    for plan_index, plan in enumerate(plans):
        failed = False
        for selector in plan:
            if state["muxed"]:
                break
            if cancel.get():
                raise DownloadCancelled()
            options["format"] = selector
            failure = None
            result = None
            for attempt in range(1, CHALLENGE_ATTEMPTS + 1):
                if cancel.get():
                    raise DownloadCancelled()
                log.clear()
                try:
                    with yt_dlp.YoutubeDL(options) as ydl:
                        result = ydl.extract_info(video_url, download=True)
                    failure = None
                    break
                except Exception as error:
                    if cancel.get() or isinstance(error, DownloadCancelled):
                        raise DownloadCancelled() from error
                    failure = error
                    if attempt >= CHALLENGE_ATTEMPTS or not _is_challenge(error):
                        break
                    time.sleep(attempt * 1.0)
            if failure is not None:
                headline = str(failure) or type(failure).__name__
                error = RuntimeError(_failure_message(headline, log, work_dir))
                if _is_challenge(failure) and plan_index < len(plans) - 1:
                    failed = True
                    break
                raise error from failure
            if _is_muxed(result):
                state["muxed"] = True
        if not failed:
            break
    files = [
        str(path) for path in work_dir.glob("media.*")
        if path.is_file() and not path.name.endswith((".part", ".ytdl", ".tmp"))
    ]
    if not files:
        raise RuntimeError(
            _failure_message("The download finished without creating a media file.", log, work_dir)
        )
    return json.dumps({"files": files}, ensure_ascii=False)
