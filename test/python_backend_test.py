import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

MODULE_PATH = (
    Path(__file__).resolve().parents[1]
    / "android"
    / "app"
    / "src"
    / "main"
    / "python"
    / "downloader_backend.py"
)
SPEC = importlib.util.spec_from_file_location("downloader_backend", MODULE_PATH)
BACKEND = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = BACKEND
SPEC.loader.exec_module(BACKEND)


class BackendUnitTests(unittest.TestCase):
    def test_normalizes_video_links_and_ids(self):
        cases = [
            "jNQXAC9IVRw",
            "https://youtu.be/jNQXAC9IVRw",
            "https://www.youtube.com/watch?v=jNQXAC9IVRw",
            "https://www.youtube.com/shorts/jNQXAC9IVRw",
            "https://m.youtube.com/watch?v=jNQXAC9IVRw",
        ]
        for value in cases:
            with self.subTest(value=value):
                kind, url = BACKEND.normalize_link(value)
                self.assertEqual(kind, "video")
                self.assertEqual(url, "https://www.youtube.com/watch?v=jNQXAC9IVRw")

    def test_normalizes_playlists_and_rejects_other_hosts(self):
        self.assertEqual(
            BACKEND.normalize_link("PL6B3937A5D230E335")[0],
            "playlist",
        )
        self.assertEqual(
            BACKEND.normalize_link(
                "https://www.youtube.com/playlist?list=PL6B3937A5D230E335"
            )[0],
            "playlist",
        )
        with self.assertRaises(ValueError):
            BACKEND.normalize_link("https://example.com/watch?v=jNQXAC9IVRw")

    def test_normalizes_tiktok_video_and_short_links(self):
        cases = [
            (
                "https://www.tiktok.com/@hankgreen1/video/7047596209028074758?is_from_webapp=1&sender_device=pc",
                "https://www.tiktok.com/@hankgreen1/video/7047596209028074758",
            ),
            (
                "https://www.tiktok.com/@_le_cannibale_/video/7139980461132074283/",
                "https://www.tiktok.com/@_le_cannibale_/video/7139980461132074283",
            ),
            (
                "https://m.tiktok.com/@user.name/video/1234567890123456789",
                "https://www.tiktok.com/@user.name/video/1234567890123456789",
            ),
            (
                "https://www.tiktok.com/share/video/7047596209028074758",
                "https://www.tiktok.com/share/video/7047596209028074758",
            ),
            (
                "https://vm.tiktok.com/ZTR45GpSF/",
                "https://vm.tiktok.com/ZTR45GpSF/",
            ),
            (
                "https://vt.tiktok.com/ZSe4FqkKd?share_app_id=123",
                "https://vt.tiktok.com/ZSe4FqkKd/",
            ),
            (
                "https://www.tiktok.com/t/ZTRC5xgJp",
                "https://www.tiktok.com/t/ZTRC5xgJp/",
            ),
        ]
        for value, expected in cases:
            with self.subTest(value=value):
                kind, url = BACKEND.normalize_link(value)
                self.assertEqual(kind, "video")
                self.assertEqual(url, expected)
        for value in [
            "https://www.tiktok.com/@hankgreen1",
            "https://www.tiktok.com/@hankgreen1/photo/7047596209028074758",
            "https://vm.tiktok.com/",
        ]:
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    BACKEND.normalize_link(value)

    def test_tiktok_video_keeps_its_own_url_and_title(self):
        video = BACKEND._video(
            {
                "id": "7047596209028074758",
                "title": "A  caption\nwith   spaces",
                "webpage_url": "https://www.tiktok.com/@hankgreen1/video/7047596209028074758",
                "duration": 21,
            },
            1,
            "https://vm.tiktok.com/ZTR45GpSF/",
        )
        self.assertEqual(
            video,
            {
                "video_id": "7047596209028074758",
                "title": "A caption with spaces",
                "url": "https://www.tiktok.com/@hankgreen1/video/7047596209028074758",
                "duration": 21,
            },
        )
        fallback = BACKEND._video(
            {"id": "7047596209028074758"},
            1,
            "https://vm.tiktok.com/ZTR45GpSF/",
        )
        self.assertEqual(fallback["url"], "https://vm.tiktok.com/ZTR45GpSF/")
        self.assertEqual(fallback["title"], "TikTok video 1")

    def test_tiktok_selectors_match_its_single_file_formats(self):
        self.assertEqual(
            BACKEND._tiktok_video_selector("Best available"),
            "best[ext=mp4][vcodec^=h264]/best[ext=mp4]/best",
        )
        selector = BACKEND._tiktok_video_selector("720p")
        self.assertIn("height<=720", selector)
        self.assertTrue(selector.endswith("best[ext=mp4]/best"))

    def test_normalize_returns_json_payload(self):
        payload = json.loads(BACKEND.normalize("https://youtu.be/jNQXAC9IVRw?si=abc"))
        self.assertEqual(
            payload,
            {"kind": "video", "url": "https://www.youtube.com/watch?v=jNQXAC9IVRw"},
        )
        self.assertEqual(
            json.loads(BACKEND.normalize("PL6B3937A5D230E335"))["kind"],
            "playlist",
        )
        self.assertEqual(
            json.loads(
                BACKEND.normalize("https://www.tiktok.com/@hankgreen1/video/7047596209028074758")
            ),
            {
                "kind": "video",
                "url": "https://www.tiktok.com/@hankgreen1/video/7047596209028074758",
            },
        )
        with self.assertRaises(ValueError):
            BACKEND.normalize("not a link")

    def test_quality_selector_does_not_fall_back_to_unrestricted_best(self):
        selector = BACKEND._format_selector("mp4", "360p")
        self.assertIn("height<=360", selector)
        self.assertFalse(selector.endswith("/best"))
        self.assertNotIn("+", selector)

    def test_audio_bitrate_selector_stays_within_requested_limit(self):
        self.assertIn("abr<=128", BACKEND._format_selector("mp3", "128 kbps"))
        self.assertFalse(BACKEND._format_selector("mp3", "128 kbps").endswith("/best"))

    def test_progress_handles_bytes_and_fragments(self):
        self.assertEqual(
            BACKEND._percent({"downloaded_bytes": 25, "total_bytes": 100}),
            25.0,
        )
        self.assertEqual(
            BACKEND._percent({"fragment_index": 3, "fragment_count": 4}),
            75.0,
        )
        self.assertEqual(BACKEND._percent({}), -1.0)

    def test_progress_callback_uses_primitive_arguments(self):
        class Cancel:
            def get(self):
                return False

        class Emitter:
            def __init__(self):
                self.calls = []

            def emit(self, *arguments):
                self.calls.append(arguments)

        class FakeYoutubeDL:
            calls = []
            muxed = False

            def __init__(self, options):
                self.options = options

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc_value, traceback):
                return False

            def extract_info(self, url, download=True):
                FakeYoutubeDL.calls.append(self.options["format"])
                self.options["progress_hooks"][0]({
                    "status": "downloading",
                    "downloaded_bytes": 25,
                    "total_bytes": 100,
                    "speed": 12.5,
                    "eta": 3,
                })
                fmt = "test"
                if FakeYoutubeDL.muxed:
                    fmt = "18"
                filename = self.options["outtmpl"].replace("%(format_id)s", fmt)
                filename = filename.replace("%(ext)s", "mp3")
                Path(filename).write_bytes(b"audio")
                if FakeYoutubeDL.muxed:
                    return {"acodec": "mp4a.40.2", "vcodec": "avc1.42001E"}
                return {"acodec": "mp4a.40.2", "vcodec": "none"}

        emitter = Emitter()
        with tempfile.TemporaryDirectory() as directory, patch.object(
            BACKEND.yt_dlp, "YoutubeDL", FakeYoutubeDL
        ):
            result = BACKEND.download(
                "https://www.youtube.com/watch?v=jNQXAC9IVRw",
                directory,
                "mp3",
                "128 kbps",
                None,
                Cancel(),
                emitter,
            )
        self.assertEqual(
            emitter.calls,
            [("download", 25.0, 12.5, 3, "Downloading")],
        )
        self.assertEqual(len(json.loads(result)["files"]), 1)

    def _run_mp4(self, results, url="https://www.youtube.com/watch?v=jNQXAC9IVRw"):
        class Cancel:
            def get(self):
                return False

        class Emitter:
            def emit(self, *arguments):
                pass

        class FakeYoutubeDL:
            calls = []
            remaining = list(results)

            def __init__(self, options):
                self.options = options

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc_value, traceback):
                return False

            def extract_info(self, url, download=True):
                FakeYoutubeDL.calls.append(self.options["format"])
                fmt, ext, info = FakeYoutubeDL.remaining.pop(0)
                filename = self.options["outtmpl"]
                filename = filename.replace("%(format_id)s", fmt)
                filename = filename.replace("%(ext)s", ext)
                Path(filename).write_bytes(b"data")
                return info

        FakeYoutubeDL.calls = []
        with tempfile.TemporaryDirectory() as directory, patch.object(
            BACKEND.yt_dlp, "YoutubeDL", FakeYoutubeDL
        ):
            result = BACKEND.download(
                url,
                directory,
                "mp4",
                "Best available",
                None,
                Cancel(),
                Emitter(),
            )
        return FakeYoutubeDL.calls, json.loads(result)["files"]

    def test_tiktok_mp4_downloads_in_one_pass(self):
        calls, files = self._run_mp4(
            [("download", "mp4", {"acodec": "aac", "vcodec": "h264"})],
            url="https://www.tiktok.com/@hankgreen1/video/7047596209028074758",
        )
        self.assertEqual(
            calls,
            ["best[ext=mp4][vcodec^=h264]/best[ext=mp4]/best"],
        )
        self.assertEqual(len(files), 1)

    def test_muxed_audio_pass_skips_the_video_pass(self):
        calls, files = self._run_mp4([
            ("18", "mp4", {"acodec": "mp4a.40.2", "vcodec": "avc1.42001E"}),
            ("395", "mp4", {"acodec": "none", "vcodec": "av01"}),
        ])
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0], "bestaudio[ext=m4a]/bestaudio")
        self.assertEqual(len(files), 1)

    def test_separate_audio_then_video_streams_are_both_downloaded(self):
        calls, files = self._run_mp4([
            ("140", "m4a", {"acodec": "mp4a.40.2", "vcodec": "none"}),
            ("395", "mp4", {"acodec": "none", "vcodec": "av01"}),
        ])
        self.assertEqual(len(calls), 2)
        self.assertTrue(calls[0].startswith("bestaudio"))
        self.assertTrue(calls[1].startswith("bestvideo"))
        self.assertEqual(len(files), 2)

    def test_long_work_directory_keeps_media_filename(self):
        class Cancel:
            def get(self):
                return False

        class Emitter:
            def emit(self, *arguments):
                pass

        class TrimAwareYoutubeDL:
            # yt-dlp's trim_file_name slices the whole path, not the file name
            def __init__(self, options):
                self.options = options

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc_value, traceback):
                return False

            def extract_info(self, url, download=True):
                filename = self.options["outtmpl"]
                filename = filename.replace("%(format_id)s", "140")
                filename = filename.replace("%(ext)s", "m4a")
                trim = self.options.get("trim_file_name")
                if trim:
                    no_ext, *rest = filename.rsplit(".", 2)
                    filename = ".".join([no_ext[:trim], *rest])
                Path(filename).write_bytes(b"audio")
                return {"acodec": "mp4a.40.2", "vcodec": "none"}

        with tempfile.TemporaryDirectory() as base:
            deep = Path(base)
            for _ in range(3):
                deep = deep / ("d" * 40)
            deep.mkdir(parents=True)
            self.assertGreater(len(str(deep / "media")), 120)
            with patch.object(BACKEND.yt_dlp, "YoutubeDL", TrimAwareYoutubeDL):
                result = BACKEND.download(
                    "https://www.youtube.com/watch?v=jNQXAC9IVRw",
                    str(deep),
                    "mp3",
                    "128 kbps",
                    None,
                    Cancel(),
                    Emitter(),
                )
        files = json.loads(result)["files"]
        self.assertEqual([Path(f).name for f in files], ["media.140.m4a"])


if __name__ == "__main__":
    unittest.main()
