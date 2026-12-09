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
                kind, url = BACKEND.normalize_youtube_url(value)
                self.assertEqual(kind, "video")
                self.assertEqual(url, "https://www.youtube.com/watch?v=jNQXAC9IVRw")

    def test_normalizes_playlists_and_rejects_other_hosts(self):
        self.assertEqual(
            BACKEND.normalize_youtube_url("PL6B3937A5D230E335")[0],
            "playlist",
        )
        self.assertEqual(
            BACKEND.normalize_youtube_url(
                "https://www.youtube.com/playlist?list=PL6B3937A5D230E335"
            )[0],
            "playlist",
        )
        with self.assertRaises(ValueError):
            BACKEND.normalize_youtube_url("https://example.com/watch?v=jNQXAC9IVRw")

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
            def __init__(self, options):
                self.options = options

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc_value, traceback):
                return False

            def download(self, urls):
                self.options["progress_hooks"][0]({
                    "status": "downloading",
                    "downloaded_bytes": 25,
                    "total_bytes": 100,
                    "speed": 12.5,
                    "eta": 3,
                })
                filename = self.options["outtmpl"].replace("%(format_id)s", "test")
                filename = filename.replace("%(ext)s", "mp3")
                Path(filename).write_bytes(b"audio")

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


if __name__ == "__main__":
    unittest.main()
