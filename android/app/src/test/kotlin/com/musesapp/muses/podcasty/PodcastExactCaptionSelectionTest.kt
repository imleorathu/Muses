package com.musesapp.muses.podcasty

import org.junit.Assert.*
import org.junit.Test

class PodcastExactCaptionSelectionTest {
    private val extractor = YouTubeCaptionExtractor()
    private fun track(id: String, lang: String = "ta", auto: Boolean = true, translated: Boolean = false) =
        CaptionTrackInfo(lang, lang, auto, id,
            "https://www.youtube.com/api/timedtext?v=abcdefghijk&lang=$lang" + if (translated) "&tlang=ta" else "")

    @Test fun exactTrackWinsWhenLanguagesRepeat() {
        val first = track("a.ta.first")
        val selected = track("a.ta.second")
        assertSame(selected, extractor.selectCaptionTrack(listOf(first, selected), "ta", selected.trackId))
    }
    @Test fun missingTrackNeverFallsBackToMatchingLanguage() {
        assertThrows(CaptionExtractionException::class.java) {
            extractor.selectCaptionTrack(listOf(track("a.ta")), "ta", "missing")
        }
    }
    @Test fun manualTranslatedAndWrongLanguagesCannotSatisfySelection() {
        for (candidate in listOf(track("a.ta", auto = false), track("a.ta", translated = true), track("a.ta", lang = "en"))) {
            assertThrows(CaptionExtractionException::class.java) {
                extractor.selectCaptionTrack(listOf(candidate), "ta", "a.ta")
            }
        }
    }
    @Test fun ambiguousLanguageRequiresReselection() {
        assertThrows(CaptionExtractionException::class.java) {
            extractor.selectCaptionTrack(listOf(track("a.ta.1"), track("a.ta.2")), "ta")
        }
    }
    private fun hint(lang: String, original: Boolean = false, dubbed: Boolean = false) =
        InnerTubeAudioTrackHint("$lang.4", lang, lang, original, dubbed, dubbed, false)

    @Test fun originalAudioLanguagePicksTheOriginalTrack() {
        val hindi = track("a.hi", "hi")
        val english = track("a.en", "en")
        val original = extractor.originalLanguage(listOf(hint("hi"), hint("en-US", original = true)))
        assertEquals("en-US", original)
        assertSame(english, extractor.selectCaptionTrack(listOf(hindi, english), null, null, original))
    }
    @Test fun loneAutomaticTrackNeedsNoAudioDetails() {
        val only = track("a.ta")
        assertSame(only, extractor.selectCaptionTrack(listOf(track(".en", "en", auto = false), only), null))
    }
    @Test fun plainTrackWinsOverNamedVariantOfTheOriginalLanguage() {
        val plain = track("a.ta")
        assertSame(plain, extractor.selectCaptionTrack(listOf(track("a.ta.x"), plain), null, null, "ta"))
    }
    @Test fun anotherLanguageNeverStandsInForTheOriginal() {
        assertThrows(CaptionSelectionException::class.java) {
            extractor.selectCaptionTrack(listOf(track("a.hi", "hi"), track("a.ta")), null, null, "en")
        }
    }
    @Test fun soleUndubbedAudioIsTheOriginal() {
        assertEquals("ta", extractor.originalLanguage(listOf(hint("ta"), hint("hi", dubbed = true))))
        assertNull(extractor.originalLanguage(listOf(hint("ta"), hint("hi"))))
    }
}
