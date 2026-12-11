package com.musesapp.muses.podcasty

import org.junit.Assert.*
import org.junit.Test

class PodcastCaptionTimingTest {
    private val parser = YouTubeCaptionExtractor()

    @Test fun appendTextIsNotDiscardedAndWordOffsetsStayAbsolute() {
        val cues = parser.parseJson3CaptionResponse("""{"events":[
          {"tStartMs":1000,"dDurationMs":900,"segs":[{"utf8":"First"}]},
          {"aAppend":1,"tStartMs":2000,"dDurationMs":800,"segs":[{"utf8":"Next ","tOffsetMs":0},{"utf8":"word","tOffsetMs":350}]},
          {"aAppend":1,"tStartMs":2900,"segs":[{"utf8":"\n"}]}]}""")
        assertEquals(2, cues.size)
        assertEquals(listOf(2000L, 2350L), cues[1].words.map { it.startMs })
    }

    @Test fun invalidAndMissingStartsAreNotConvertedToZero() {
        val cues = parser.parseJson3CaptionResponse("""{"events":[
          {"segs":[{"utf8":"No timestamp"}]},
          {"tStartMs":-2,"segs":[{"utf8":"Negative"}]},
          {"tStartMs":"bad","segs":[{"utf8":"Malformed"}]},
          {"tStartMs":0,"dDurationMs":1000,"segs":[{"utf8":"Actual zero"}]}]}""")
        assertEquals(1, cues.size)
        assertEquals(0L, cues.single().startMs)
    }

    @Test fun missingEndDoesNotBecomeAnArbitraryTwoAndAHalfSeconds() {
        val cue = parser.parseJson3CaptionResponse("""{"events":[{"tStartMs":1234,"segs":[{"utf8":"Unknown end"}]}]}""").single()
        assertFalse(cue.hasExplicitEnd)
        assertEquals(cue.startMs, cue.endMs)
    }

    @Test fun partiallyMissingOrBackwardWordOffsetsFallBackToSegmentTiming() {
        for (words in listOf(
            """[{"utf8":"a","tOffsetMs":0},{"utf8":"b"},{"utf8":"c","tOffsetMs":100}]""",
            """[{"utf8":"a","tOffsetMs":100},{"utf8":"b","tOffsetMs":0}]""",
            """[{"utf8":"a","tOffsetMs":0},{"utf8":"b","tOffsetMs":-10}]""",
        )) {
            val cue = parser.parseJson3CaptionResponse("""{"events":[{"tStartMs":0,"dDurationMs":1000,"segs":$words}]}""").single()
            assertTrue(cue.words.isEmpty())
        }
    }
}
