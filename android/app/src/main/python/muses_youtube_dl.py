"""Narrow Android bridge to the supplied youtube-dl source tree.

The Kotlin podcast downloader streams the selected URL into Muses private storage.
No shell executable or external downloader is invoked.
"""

import json
from youtube_dl import YoutubeDL


def analyze(video_id, preferred_format_id=None):
    if len(video_id) != 11 or not all(c.isalnum() or c in "-_" for c in video_id):
        raise ValueError("Invalid YouTube video ID")
    url = "https://www.youtube.com/watch?v=" + video_id
    with YoutubeDL({"quiet": True, "no_warnings": True, "noplaylist": True,
                    "skip_download": True, "ignoreerrors": False}) as downloader:
        info = downloader.extract_info(url, download=False)
    if not info or info.get("is_live") or info.get("was_live") and not info.get("duration"):
        raise ValueError("Live or unavailable videos cannot be imported")
    formats = [f for f in info.get("formats", ())
               if f.get("url") and f.get("acodec") not in (None, "none")
               and f.get("vcodec") == "none"
               and f.get("protocol") in ("http", "https")]
    if not formats:
        raise ValueError("No downloadable audio-only HTTP format was available")
    selected = next((f for f in formats if f.get("format_id") == preferred_format_id), None)
    if selected is None:
        selected = max(formats, key=lambda f: (f.get("abr") or f.get("tbr") or 0,
                                               f.get("filesize") or 0))
    return json.dumps({
        "videoId": info.get("id") or video_id,
        "url": selected["url"],
        "mimeType": "audio/" + (selected.get("ext") or "mp4"),
        "codec": selected.get("acodec") or "unknown",
        "bitrateKbps": int(selected.get("abr") or selected.get("tbr") or 0),
        "durationMs": int((info.get("duration") or 0) * 1000),
        "title": info.get("title") or "YouTube Podcast",
        "channelName": info.get("channel") or info.get("uploader") or "YouTube",
        "description": info.get("description") or "",
        "thumbnailUrl": info.get("thumbnail"),
        "uploadDate": info.get("upload_date"),
        "language": selected.get("language") or info.get("language"),
        "formatId": selected.get("format_id") or "default",
        "userAgent": (selected.get("http_headers") or {}).get("User-Agent"),
        "availableFormats": [{"id": f.get("format_id"), "ext": f.get("ext"),
                              "abr": f.get("abr"), "language": f.get("language")}
                             for f in formats],
    })
