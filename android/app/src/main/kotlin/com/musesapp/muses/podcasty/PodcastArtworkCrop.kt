package com.musesapp.muses.podcasty

internal data class PodcastSquareCrop(val left: Int, val top: Int, val side: Int)

/** Conservative encoded-bar detection followed by a centered, undistorted crop.
 * Dark imagery alone is not enough: bars must be near-uniform, paired and
 * approximately symmetric, and leave real content between them.
 */
internal object PodcastArtworkCrop {
    fun square(width: Int, height: Int, pixel: (Int, Int) -> Int): PodcastSquareCrop {
        require(width > 0 && height > 0)
        fun dark(color: Int): Boolean = ((color shr 16) and 255) <= 24 &&
            ((color shr 8) and 255) <= 24 && (color and 255) <= 24
        fun uniform(horizontal: Boolean, edge: Int): Boolean {
            val count = minOf(if (horizontal) width else height, 96)
            var black = 0
            for (i in 0 until count) {
                val along = if (count == 1) 0 else i * ((if (horizontal) width else height) - 1) / (count - 1)
                if (dark(if (horizontal) pixel(along, edge) else pixel(edge, along))) black++
            }
            return black >= count * 0.985
        }
        fun trims(horizontal: Boolean): Pair<Int, Int> {
            val length = if (horizontal) height else width
            val maximum = length / 4
            var first = 0
            while (first < maximum && uniform(horizontal, first)) first++
            var last = 0
            while (last < maximum && uniform(horizontal, length - last - 1)) last++
            val minimum = maxOf(2, length / 100)
            val tolerance = maxOf(2, length / 50)
            // Hitting the scan limit means this could just be a dark scene.
            if (first < minimum || last < minimum || first >= maximum || last >= maximum ||
                kotlin.math.abs(first - last) > tolerance) return 0 to 0
            return first to last
        }
        val (top, bottom) = trims(true)
        val (left, right) = trims(false)
        val contentWidth = width - left - right
        val contentHeight = height - top - bottom
        val side = minOf(contentWidth, contentHeight)
        return PodcastSquareCrop(left + (contentWidth - side) / 2, top + (contentHeight - side) / 2, side)
    }
}
