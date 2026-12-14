"""Audio track selection of the podcast YouTube bridge.

Run from the repository root:
    python3 -m unittest discover -s test/python
"""

import os
import sys
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path[:0] = [
    os.path.join(ROOT, "third_party", "youtube_dl"),
    os.path.join(ROOT, "android", "app", "src", "main", "python"),
]

import muses_youtube_dl as bridge  # noqa: E402


def fmt(format_id, abr, xtags=None, track_id=None, name=None, ext="webm",
        acodec="opus", default=False, auto=None, language=None):
    url = "https://rr1.googlevideo.com/videoplayback?itag=" + format_id.split("-")[0]
    if xtags:
        url += "&xtags=" + xtags.replace("=", "%3D").replace(":", "%3A")
    return {
        "format_id": format_id,
        "url": url,
        "protocol": "https",
        "vcodec": "none",
        "acodec": acodec,
        "ext": ext,
        "abr": abr,
        "audio_track_id": track_id,
        "audio_track_name": name,
        "audio_is_default": default,
        "audio_is_auto_dubbed": auto,
        "language": language or (track_id.split(".")[0] if track_id else None),
    }


class OriginalTrackSelection(unittest.TestCase):
    def choose(self, formats, preferred=None):
        tracks = bridge._group_tracks(formats)
        track, reason = bridge._choose_track(tracks, preferred)
        return tracks, track, reason

    def test_original_beats_higher_bitrate_and_default_dub(self):
        # The dub is louder in bitrate and marked default; the original wins.
        tracks, track, reason = self.choose([
            fmt("251-1", 140, "acont=dubbed-auto:lang=ta", "ta.3", "Tamil", default=True),
            fmt("251-2", 120, "acont=original:lang=en", "en.4", "English original"),
            fmt("140-2", 129, "acont=original:lang=en", "en.4", "English original",
                ext="m4a", acodec="mp4a.40.2"),
            fmt("251-3", 138, "acont=dubbed:lang=hi", "hi.3", "Hindi"),
        ])
        self.assertEqual(reason, "source_marked_original")
        self.assertEqual(track["trackId"], "en.4")
        self.assertEqual(track["languageCode"], "en")
        self.assertEqual(track["best"]["format_id"], "140-2")
        kinds = {t["trackId"]: t["kind"] for t in tracks}
        self.assertEqual(kinds["ta.3"], "auto_dubbed")
        self.assertEqual(kinds["hi.3"], "dubbed")

    def test_single_track_is_used(self):
        _, track, reason = self.choose([fmt("251", 130), fmt("140", 129, ext="m4a")])
        self.assertEqual(reason, "single_track")
        self.assertEqual(track["best"]["format_id"], "251")

    def test_unmarked_tracks_require_a_choice(self):
        _, track, reason = self.choose([
            fmt("251-1", 130, track_id="en.1", name="English"),
            fmt("251-2", 140, track_id="es.1", name="Spanish", default=True),
        ])
        self.assertIsNone(track)
        self.assertEqual(reason, "original_unverified")

    def test_display_name_marks_original_without_xtags(self):
        _, track, reason = self.choose([
            fmt("251-1", 130, track_id="fr.4", name="French (original)"),
            fmt("251-2", 140, track_id="en.3", name="English (dubbed)"),
        ])
        self.assertEqual(reason, "source_marked_original")
        self.assertEqual(track["trackId"], "fr.4")

    def test_person_choice_is_honored_by_track_key(self):
        _, track, reason = self.choose([
            fmt("251-1", 130, track_id="en.1"),
            fmt("251-2", 140, track_id="es.1"),
        ], preferred="en.1")
        self.assertEqual(reason, "user_selected")
        self.assertEqual(track["trackId"], "en.1")

    def test_echoed_automatic_pick_keeps_source_reason(self):
        _, track, reason = self.choose([
            fmt("251-1", 140, "acont=dubbed-auto:lang=ta", "ta.10", "Tamil"),
            fmt("251-2", 120, "acont=original:lang=en", "en.4", "English original"),
        ], preferred="en.4")
        self.assertEqual(reason, "source_marked_original")
        self.assertEqual(track["trackId"], "en.4")

    def test_drc_copy_loses_to_full_range_copy(self):
        _, track, _ = self.choose([
            fmt("251-drc", 140, "acont=original:lang=en", "en.4"),
            fmt("251", 130, "acont=original:lang=en", "en.4"),
        ])
        self.assertEqual(track["best"]["format_id"], "251")

    def test_xtags_in_url_path(self):
        f = fmt("251", 130)
        f["url"] = "https://rr1.googlevideo.com/videoplayback/xtags/acont%3Doriginal%3Alang%3Dde/itag/251"
        self.assertEqual(bridge._track_identity(f)["kind"], "original")
        self.assertEqual(bridge._track_identity(f)["languageCode"], "de")


if __name__ == "__main__":
    unittest.main()
