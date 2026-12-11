"""Narrow Android bridge to the supplied youtube-dl source tree.

The Kotlin podcast downloader streams the selected URL into Muses private storage.
No shell executable or external downloader is invoked.
"""

import json
import re
from youtube_dl import YoutubeDL


def _format_id(value):
    """Safely coerce a format id to a comparable string."""
    if value is None:
        return ""
    return str(value)


def _score_audio_format(f):
    """Score an audio format for selection preference.

    Preferred order: m4a/aac > opus > ogg/vorbis > mp3 > others.
    Higher bitrate = better score within the same container family.
    """
    ext = (f.get("ext") or "").lower()
    acodec = (f.get("acodec") or "").lower()
    abr = int(f.get("abr") or f.get("tbr") or 0)

    # Container preference score
    if ext in ("m4a",) or acodec == "aac":
        container_score = 100
    elif ext in ("webm",) or acodec == "opus":
        container_score = 80
    elif ext in ("ogg",) or acodec == "vorbis":
        container_score = 60
    elif ext in ("mp3",) or acodec == "mp3":
        container_score = 40
    else:
        container_score = 20

    # A muxed format would download video bytes into an incorrectly named audio
    # file. Only audio-only streams are eligible for the direct downloader.
    vcodec = (f.get("vcodec") or "").lower()
    audio_only_bonus = 1000 if vcodec == "none" else 0

    # Prefer formats with direct http/https URLs
    protocol = (f.get("protocol") or "").lower()
    direct_bonus = 30 if protocol in ("http", "https") else 0
    drc_penalty = 10 if "drc" in _format_id(f.get("format_id")) else 0

    # Bitrate and sample rate rank audio-only sources before container preference.
    return (abr, int(f.get("asr") or 0), -drc_penalty, container_score, direct_bonus)


def _get_stream_url(f):
    """Extract the best available stream URL from a format dict.

    YouTube sometimes returns ciphered URLs where the 'url' field is empty
    but the real URL is in 'cipher', 'signatureCipher', or needs player_response
    deciphering. youtube-dl's extract_info should handle this, but we add
    fallbacks here.
    """
    # 1. Direct url field
    url = f.get("url")
    if url and isinstance(url, str) and url.strip():
        return url.strip()

    # Cipher fields are query strings, not downloadable URLs. youtube-dl must
    # decipher them before returning a format to this bridge.
    return None


def _direct_audio_candidate(f):
    """Return a directly downloadable audio-only format, if available."""
    if f.get("acodec") in (None, "none") or f.get("vcodec") != "none":
        return None
    protocol = f.get("protocol") or ""
    if protocol in ("", "http", "https"):
        url = _get_stream_url(f)
        if url and url.startswith(("http://", "https://")):
            return f
    if protocol == "http_dash_segments":
        # The supplied extractor partitions large YouTube audio files into
        # byte-range fragments for its own downloader. The base videoplayback
        # URL serves the complete audio-only resource to our Kotlin downloader.
        # Its fragment URLs each serve only a piece and must not be selected.
        url = _get_stream_url(f)
        if url and url.startswith(("http://", "https://")):
            candidate = dict(f)
            candidate["protocol"] = "https"
            return candidate
    return None


def analyze(video_id, preferred_format_id=None):
    """Analyze a single YouTube video and return audio/caption metadata.

    Returns JSON with audio stream URL, title, channel, duration, thumbnail,
    available formats, and caption-relevant fields.
    """
    value = (video_id or "").strip()
    if not value or len(value) != 11 or not all(
        c.isalnum() or c in "-_" for c in value
    ):
        raise ValueError("Invalid YouTube video ID")

    url = "https://www.youtube.com/watch?v=" + value

    ydl_opts = {
        "socket_timeout": 20,
        "retries": 2,
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "skip_download": True,
        "ignoreerrors": True,
        # Force player response parsing so ciphered URLs are deciphered
    }

    info = None
    extraction_error = None
    try:
        with YoutubeDL(ydl_opts) as downloader:
            info = downloader.extract_info(url, download=False)
    except Exception as exc:
        extraction_error = exc

    if not info:
        if extraction_error is not None:
            raise ValueError(
                "YouTube extraction failed: "
                + str(extraction_error).strip()
                or extraction_error.__class__.__name__
            )
        raise ValueError("YouTube returned no information for this video.")

    # Live videos without duration are not importable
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

    # Gather candidate formats that carry audio
    raw_formats = info.get("formats") or []
    candidates = []
    for f in raw_formats:
        if not isinstance(f, dict):
            continue
        candidate = _direct_audio_candidate(f)
        if candidate is not None:
            candidates.append(candidate)

    if not candidates:
        # Last resort: top-level URL
        top_url = info.get("url")
        if (top_url and isinstance(top_url, str) and top_url.strip()
                and info.get("vcodec") == "none"
                and info.get("protocol") in (None, "http", "https")):
            candidates.append(
                {
                    "format_id": info.get("format_id") or "default",
                    "ext": info.get("ext") or "mp4",
                    "acodec": info.get("acodec") or "unknown",
                    "abr": info.get("abr") or info.get("tbr") or 0,
                    "url": top_url.strip(),
                    "protocol": info.get("protocol") or "https",
                }
            )

    if not candidates:
        detail = ""
        if extraction_error is not None:
            detail = " (extraction error: " + str(extraction_error).strip() + ")"
        # Also list what formats were found for debugging
        fmt_info = ""
        if raw_formats:
            fmt_info = ". Found formats: " + ", ".join(
                f.get("format_id", "?") + ":" + (f.get("acodec") or "?") for f in raw_formats[:10]
            )
        raise ValueError(
            "No downloadable audio format was available for this video." + detail + fmt_info
        )

    # Select preferred format or best-scoring audio
    preferred = _format_id(preferred_format_id)
    selected = None
    if preferred:
        selected = next(
            (f for f in candidates if _format_id(f.get("format_id")) == preferred),
            None,
        )
    if selected is None:
        selected = max(candidates, key=_score_audio_format)

    stream_url = _get_stream_url(selected)
    if not stream_url:
        raise ValueError("Selected audio format has no usable stream URL.")

    http_headers = selected.get("http_headers") or {}
    user_agent = http_headers.get("User-Agent") if isinstance(http_headers, dict) else None

    headers_map = {}
    if isinstance(http_headers, dict):
        for k, v in http_headers.items():
            headers_map[str(k)] = str(v)

    return json.dumps(
        {
            "videoId": info.get("id") or value,
            "url": stream_url,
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
            "httpHeaders": headers_map,
            "availableFormats": [
                {
                    "id": f.get("format_id"),
                    "ext": f.get("ext"),
                    "abr": round(f.get("abr") or f.get("tbr") or 0),
                    "codec": f.get("acodec"),
                    "channels": f.get("audio_channels"),
                    "language": f.get("language"),
                }
                for f in candidates
            ],
        }
    )


def analyzePlaylist(playlist_url, max_items=50):
    """Analyze a YouTube playlist and return playlist metadata with items."""
    value = (playlist_url or "").strip()
    if not value:
        raise ValueError("Invalid YouTube playlist URL")

    ydl_opts = {
        "quiet": True,
        "no_warnings": True,
        "skip_download": True,
        "ignoreerrors": True,
        "extract_flat": True,
        "playlistend": max_items,
    }

    info = None
    extraction_error = None
    try:
        with YoutubeDL(ydl_opts) as downloader:
            info = downloader.extract_info(value, download=False)
    except Exception as exc:
        extraction_error = exc

    if not info:
        if extraction_error is not None:
            raise ValueError(
                "YouTube playlist extraction failed: "
                + str(extraction_error).strip()
                or extraction_error.__class__.__name__
            )
        raise ValueError("YouTube returned no information for this playlist.")

    if info.get("_type") != "playlist" and "entries" not in info:
        raise ValueError("The provided URL is not a YouTube playlist.")

    playlist_title = info.get("title") or "YouTube Playlist"
    playlist_channel = info.get("channel") or info.get("uploader") or "YouTube"
    playlist_id = info.get("id") or ""
    playlist_thumbnail = info.get("thumbnail")

    entries = info.get("entries") or []
    items = []
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        video_id = entry.get("id")
        if not video_id:
            continue
        title = entry.get("title") or "Untitled"
        duration = entry.get("duration") or 0
        duration_ms = int(duration) * 1000
        thumbnail = entry.get("thumbnail")
        channel = entry.get("channel") or entry.get("uploader") or playlist_channel
        items.append(
            {
                "videoId": video_id,
                "title": title,
                "channelName": channel,
                "durationMs": duration_ms,
                "thumbnailUrl": thumbnail,
                "url": "https://www.youtube.com/watch?v=" + video_id,
            }
        )

    if not items:
        raise ValueError("The playlist contains no importable videos.")

    return json.dumps(
        {
            "playlistId": playlist_id,
            "playlistTitle": playlist_title,
            "playlistChannel": playlist_channel,
            "playlistThumbnail": playlist_thumbnail,
            "itemCount": len(items),
            "items": items,
        }
    )
