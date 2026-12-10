"""Narrow Android bridge to the supplied youtube-dl source tree.

The Kotlin podcast downloader streams the selected URL into Muses private storage.
No shell executable or external downloader is invoked.
"""

import json
from youtube_dl import YoutubeDL


def _format_id(value):
    """Safely coerce a format id to a comparable string."""
    if value is None:
        return ""
    return str(value)


def analyze(video_id, preferred_format_id=None):
    # Light validation: an 11-char YouTube id is alphanumeric plus dash/underscore.
    # Be lenient here so a malformed id surfaces as a clean analysis failure
    # rather than a cryptic exception downstream.
    value = (video_id or "").strip()
    if not value or len(value) != 11 or not all(
        c.isalnum() or c in "-_" for c in value
    ):
        raise ValueError("Invalid YouTube video ID")

    url = "https://www.youtube.com/watch?v=" + value

    # ignoreerrors=True so transient extraction issues (age gate, region,
    # signature cipher) do not abort the whole analysis. We inspect the
    # returned info dict ourselves and raise only when we truly cannot proceed.
    ydl_opts = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "skip_download": True,
        "ignoreerrors": True,
    }

    info = None
    extraction_error = None
    try:
        with YoutubeDL(ydl_opts) as downloader:
            info = downloader.extract_info(url, download=False)
    except Exception as exc:  # youtube-dl network / parse failures
        extraction_error = exc

    if not info:
        if extraction_error is not None:
            raise ValueError(
                "YouTube extraction failed: "
                + str(extraction_error).strip()
                or extraction_error.__class__.__name__
            )
        raise ValueError("YouTube returned no information for this video.")

    # Live videos without a duration are not importable as podcasts, but a
    # live video that already has a duration (completed premiere, etc.) is fine.
    if info.get("is_live") and not info.get("duration"):
        raise ValueError("Live videos cannot be imported as podcasts.")
    if info.get("was_live") and not info.get("duration"):
        raise ValueError("Past live streams without duration cannot be imported.")

    title = info.get("title") or "YouTube Podcast"
    channel_name = info.get("channel") or info.get("uploader") or "YouTube"
    description = info.get("description") or ""
    thumbnail_url = info.get("thumbnail")
    upload_date = info.get("upload_date")
    duration = info.get("duration") or 0
    duration_ms = int(duration) * 1000

    # Gather every candidate format that carries audio. We deliberately do not
    # require vcodec == "none" because YouTube frequently returns adaptive
    # audio-only formats whose vcodec field is absent or whose URL is
    # signature-ciphered at extraction time. We accept any format with a usable
    # audio codec and a direct URL.
    raw_formats = info.get("formats") or []
    candidates = []
    for f in raw_formats:
        if not isinstance(f, dict):
            continue
        acodec = f.get("acodec")
        if acodec in (None, "none"):
            continue
        fmt_url = f.get("url")
        if not fmt_url:
            continue
        protocol = f.get("protocol") or ""
        # Accept http/https and also unknown protocols (the direct URL may still
        # work); only skip clearly unusable ones.
        if protocol and protocol not in ("http", "https", "m3u8", "m3u8_native"):
            continue
        candidates.append(f)

    if not candidates:
        # Last resort: if the top-level entry itself has a playable URL, use it.
        top_url = info.get("url")
        if top_url:
            candidates.append(
                {
                    "format_id": info.get("format_id") or "default",
                    "ext": info.get("ext") or "mp4",
                    "acodec": info.get("acodec") or "unknown",
                    "abr": info.get("abr") or info.get("tbr") or 0,
                    "url": top_url,
                    "protocol": info.get("protocol") or "https",
                }
            )

    if not candidates:
        detail = ""
        if extraction_error is not None:
            detail = " (extraction error: " + str(extraction_error).strip() + ")"
        raise ValueError(
            "No downloadable audio format was available for this video." + detail
        )

    # Select the preferred format if requested, else the highest-bitrate audio.
    preferred = _format_id(preferred_format_id)
    selected = None
    if preferred:
        selected = next(
            (f for f in candidates if _format_id(f.get("format_id")) == preferred),
            None,
        )
    if selected is None:
        selected = max(
            candidates,
            key=lambda f: int(f.get("abr") or f.get("tbr") or 0),
        )

    http_headers = selected.get("http_headers") or {}
    user_agent = http_headers.get("User-Agent") if isinstance(http_headers, dict) else None

    return json.dumps(
        {
            "videoId": info.get("id") or value,
            "url": selected["url"],
            "mimeType": "audio/" + (selected.get("ext") or "mp4"),
            "codec": selected.get("acodec") or "unknown",
            "bitrateKbps": int(selected.get("abr") or selected.get("tbr") or 0),
            "durationMs": duration_ms,
            "title": title,
            "channelName": channel_name,
            "description": description,
            "thumbnailUrl": thumbnail_url,
            "uploadDate": upload_date,
            "language": selected.get("language") or info.get("language"),
            "formatId": selected.get("format_id") or "default",
            "userAgent": user_agent,
            "availableFormats": [
                {
                    "id": f.get("format_id"),
                    "ext": f.get("ext"),
                    "abr": f.get("abr"),
                    "language": f.get("language"),
                }
                for f in candidates
            ],
        }
    )
