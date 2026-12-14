"""Narrow Android bridge to the supplied youtube-dl source tree.

The Kotlin podcast downloader streams the selected URL into Muses private storage.
No shell executable or external downloader is invoked.
"""

import json
import re
from urllib.parse import parse_qs, unquote, urlparse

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

    # Only formats of one audio track are ever compared here, so bitrate
    # never decides between an original and a dub. A dynamic-range-compressed
    # copy loses to the full-range one; then bitrate, sample rate, container.
    return (-drc_penalty, abr, int(f.get("asr") or 0), container_score, direct_bonus)


# YouTube tags every audio stream URL with xtags, for example
# "acont=original:lang=en" or "acont=dubbed-auto:lang=ta". acont names what
# the track is; it is the source's own statement of the original track.
_ACONT_KINDS = {
    "original": "original",
    "dubbed-auto": "auto_dubbed",
    "dubbed": "dubbed",
    "descriptive": "descriptive",
    "secondary": "secondary",
}


def _xtags(f):
    """Parse the xtags of a format's stream URL into a dict."""
    url = f.get("url") or ""
    try:
        parsed = urlparse(url)
    except ValueError:
        return {}
    raw = (parse_qs(parsed.query).get("xtags") or [None])[0]
    if raw is None:
        match = re.search(r"/xtags/([^/]+)", parsed.path or "")
        raw = unquote(match.group(1)) if match else ""
    tags = {}
    for part in raw.split(":"):
        key, _, value = part.partition("=")
        if key:
            tags[key.strip().lower()] = value.strip()
    return tags


def _text(value):
    if value is None:
        return None
    value = str(value).strip()
    return value or None


def _track_identity(f):
    """Describe the audio track a format belongs to, from source metadata only.

    Never consults the device language or the caption language.
    """
    tags = _xtags(f)
    acont = (tags.get("acont") or "").lower()
    track_id = _text(f.get("audio_track_id"))
    name = _text(f.get("audio_track_name"))
    lower_name = (name or "").lower()
    extractor_language = _text(f.get("language"))
    language = (
        _text(tags.get("lang"))
        or (track_id.split(".")[0] if track_id else None)
        or (extractor_language.split("-desc")[0] if extractor_language else None)
    )
    if acont in _ACONT_KINDS:
        kind = _ACONT_KINDS[acont]
    elif f.get("audio_is_auto_dubbed"):
        kind = "auto_dubbed"
    elif "original" in lower_name:
        kind = "original"
    elif "descriptive" in lower_name or (extractor_language or "").endswith("desc"):
        kind = "descriptive"
    elif "dubbed" in lower_name:
        kind = "dubbed"
    else:
        kind = "unknown"
    if f.get("audio_is_auto_dubbed") and kind == "dubbed":
        kind = "auto_dubbed"
    if track_id:
        key = track_id
    elif language or acont:
        key = (language or "und") + ":" + (acont or "unknown")
    else:
        key = "default"
    return {
        "key": key,
        "trackId": track_id,
        "languageCode": language,
        "displayName": name,
        "kind": kind,
        "acont": acont or None,
        "isDefault": bool(f.get("audio_is_default")),
    }


def _group_tracks(candidates):
    """Group audio-only formats by the audio track they carry, in source order."""
    tracks = []
    by_key = {}
    for f in candidates:
        identity = _track_identity(f)
        track = by_key.get(identity["key"])
        if track is None:
            track = dict(identity)
            track["formats"] = []
            by_key[identity["key"]] = track
            tracks.append(track)
        track["formats"].append(f)
    for track in tracks:
        track["best"] = max(track["formats"], key=_score_audio_format)
    return tracks


def _choose_track(tracks, preferred):
    """Pick the track to download and say how it was identified.

    Returns (track or None, reason). None means the original could not be
    verified among several tracks: the caller must ask, never guess.
    """
    originals = [t for t in tracks if t["kind"] == "original"]
    if len(originals) == 1:
        automatic = originals[0], "source_marked_original"
    elif len(tracks) == 1:
        automatic = tracks[0], "single_track"
    else:
        automatic = None, "original_unverified"
    if preferred:
        chosen = None
        for track in tracks:
            if track["key"] == preferred or track["trackId"] == preferred:
                chosen = track
                break
        if chosen is None:
            for track in tracks:
                if any(_format_id(f.get("format_id")) == preferred for f in track["formats"]):
                    chosen = track
                    break
        if chosen is not None:
            # The sheet sends back the track it was offered. Keep the source's
            # reason when that is the automatic pick: the user chose nothing.
            if chosen is automatic[0]:
                return automatic
            return chosen, "user_selected"
    return automatic


def _track_summary(track):
    best = track["best"]
    kind = track["kind"]
    return {
        "key": track["key"],
        "trackId": track["trackId"],
        "languageCode": track["languageCode"],
        "displayName": track["displayName"],
        "kind": kind,
        "isOriginal": kind == "original",
        "isAutoDubbed": kind == "auto_dubbed",
        "isDubbed": kind in ("dubbed", "auto_dubbed"),
        "isDescriptive": kind == "descriptive",
        "isDefault": track["isDefault"],
        "bestFormatId": _format_id(best.get("format_id")),
        "codec": best.get("acodec"),
        "ext": best.get("ext"),
        "abr": round(best.get("abr") or best.get("tbr") or 0),
    }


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


def analyze(video_id, preferred_track=None):
    """Analyze a single YouTube video and return audio/caption metadata.

    Returns JSON with the original audio track's stream URL, title, channel,
    duration, thumbnail and every audio track found. preferred_track is a
    track key, YouTube track id or format id the person chose. When several
    tracks exist and none is marked original, no URL is returned and
    needsAudioTrackChoice is true.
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

    # Choose the audio track first (original over dubs, whatever their
    # bitrate or default flag), then the best format of that track.
    tracks = _group_tracks(candidates)
    track, reason = _choose_track(tracks, _format_id(preferred_track))
    summaries = [_track_summary(t) for t in tracks]
    originals = [t for t in tracks if t["kind"] == "original"]
    original_language = originals[0]["languageCode"] if len(originals) == 1 else None

    base = {
        "videoId": info.get("id") or value,
        "durationMs": duration_ms,
        "title": title,
        "channelName": channel_name,
        "description": description,
        "thumbnailUrl": thumbnail_url,
        "uploadDate": upload_date,
        "originalLanguage": original_language,
        "audioTracks": summaries,
        "selectionReason": reason,
    }
    if track is None:
        base.update({"needsAudioTrackChoice": True, "url": None})
        return json.dumps(base)

    selected = track["best"]
    stream_url = _get_stream_url(selected)
    if not stream_url:
        raise ValueError("Selected audio format has no usable stream URL.")

    http_headers = selected.get("http_headers") or {}
    user_agent = http_headers.get("User-Agent") if isinstance(http_headers, dict) else None

    headers_map = {}
    if isinstance(http_headers, dict):
        for k, v in http_headers.items():
            headers_map[str(k)] = str(v)

    # A lone track carries no dub markers: it is the upload's own audio.
    is_original = track["kind"] == "original" or (
        reason == "single_track" and track["kind"] == "unknown"
    )
    base.update(
        {
            "needsAudioTrackChoice": False,
            "url": stream_url,
            "mimeType": "audio/" + (selected.get("ext") or "mp4"),
            "codec": selected.get("acodec") or "unknown",
            "bitrateKbps": int(selected.get("abr") or selected.get("tbr") or 0),
            "language": track["languageCode"],
            "formatId": selected.get("format_id") or "default",
            "audioTrackKey": track["key"],
            "audioTrackId": track["trackId"],
            "audioTrackKind": track["kind"],
            "audioTrackDisplayName": track["displayName"],
            "isOriginalAudio": is_original,
            "userAgent": user_agent,
            "httpHeaders": headers_map,
        }
    )
    if is_original and not base["originalLanguage"]:
        base["originalLanguage"] = track["languageCode"]
    return json.dumps(base)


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
