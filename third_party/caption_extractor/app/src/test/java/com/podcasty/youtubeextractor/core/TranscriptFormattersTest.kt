package com.podcasty.youtubeextractor.core

import org.junit.Assert.assertTrue
import org.junit.Test

class TranscriptFormattersTest {
    @Test fun exportsSrtWithMillisecondTimestamps() {
        val result = TranscriptFormatters.toSrt(
            listOf(Subtitle(start = "1.25", dur = "2.5", text = "Hello world"))
        )
        assertTrue(result.contains("00:00:01,250 --> 00:00:03,750"))
        assertTrue(result.contains("Hello world"))
    }

    @Test fun exportsVttWithHeader() {
        val result = TranscriptFormatters.toVtt(
            listOf(Subtitle(start = "0.0", dur = "1.0", text = "Hello"))
        )
        assertTrue(result.startsWith("WEBVTT"))
        assertTrue(result.contains("00:00:00.000 --> 00:00:01.000"))
    }
}
