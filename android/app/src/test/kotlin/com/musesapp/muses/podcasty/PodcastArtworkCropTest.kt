package com.musesapp.muses.podcasty

import org.junit.Assert.*
import org.junit.Test

class PodcastArtworkCropTest {
    private val black = 0xff000000.toInt()
    private val white = 0xffffffff.toInt()

    @Test fun removesEmbeddedYouTubeLetterboxThenCropsWithoutStretching() {
        val crop = PodcastArtworkCrop.square(480, 360) { _, y -> if (y < 45 || y >= 315) black else white }
        assertEquals(PodcastSquareCrop(105, 45, 270), crop)
    }
    @Test fun repairsPreviouslyStoredSquareThumbnailsWithEmbeddedBars() {
        val crop = PodcastArtworkCrop.square(360, 360) { _, y -> if (y < 45 || y >= 315) black else white }
        assertEquals(PodcastSquareCrop(45, 45, 270), crop)
    }
    @Test fun normalLandscapeAndPortraitAreOnlyCenterCropped() {
        assertEquals(PodcastSquareCrop(280, 0, 720), PodcastArtworkCrop.square(1280, 720) { _, _ -> white })
        assertEquals(PodcastSquareCrop(0, 280, 720), PodcastArtworkCrop.square(720, 1280) { _, _ -> white })
    }
    @Test fun doesNotMistakeADarkSceneOrUnpairedEdgeForEncodedBars() {
        assertEquals(PodcastSquareCrop(60, 0, 360), PodcastArtworkCrop.square(480, 360) { _, _ -> black })
        assertEquals(PodcastSquareCrop(60, 0, 360), PodcastArtworkCrop.square(480, 360) { _, y -> if (y < 45) black else white })
    }
    @Test fun removesSymmetricPillarboxBeforeSquareCrop() {
        assertEquals(PodcastSquareCrop(50, 50, 300), PodcastArtworkCrop.square(400, 400) { x, _ -> if (x < 50 || x >= 350) black else white })
    }
}
