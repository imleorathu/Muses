package com.podcasty.youtubeextractor.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class YouTubeUrlParserTest {
    private val id = "7GeFt8suV8E"

    @Test fun parsesWatchUrl() {
        assertEquals(id, YouTubeUrlParser.extractVideoId("https://www.youtube.com/watch?v=$id"))
    }

    @Test fun parsesShortUrl() {
        assertEquals(id, YouTubeUrlParser.extractVideoId("https://youtu.be/$id?t=10"))
    }

    @Test fun parsesShortsUrl() {
        assertEquals(id, YouTubeUrlParser.extractVideoId("https://youtube.com/shorts/$id"))
    }

    @Test fun parsesLiveUrl() {
        assertEquals(id, YouTubeUrlParser.extractVideoId("https://youtube.com/live/$id"))
    }

    @Test fun parsesEmbedUrl() {
        assertEquals(id, YouTubeUrlParser.extractVideoId("https://www.youtube.com/embed/$id"))
    }

    @Test fun acceptsBareVideoId() {
        assertEquals(id, YouTubeUrlParser.extractVideoId(id))
    }

    @Test fun rejectsNonYoutubeHost() {
        assertThrows(IllegalArgumentException::class.java) {
            YouTubeUrlParser.extractVideoId("https://example.com/watch?v=$id")
        }
    }
}
