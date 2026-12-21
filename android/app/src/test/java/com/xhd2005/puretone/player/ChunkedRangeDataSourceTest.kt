package com.xhd2005.puretone.player

import androidx.media3.common.C
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChunkedRangeDataSourceTest {

    @Test
    fun detectsGooglevideoHostsForProactive512kChunking() {
        assertTrue(
            ChunkedRangeDataSource.requiresProactiveChunking(
                "https://rr1---sn-ogul7n7s.googlevideo.com/videoplayback?itag=140",
            ),
        )
        assertTrue(ChunkedRangeDataSource.requiresProactiveChunking("https://googlevideo.com/stream"))
        assertFalse(ChunkedRangeDataSource.requiresProactiveChunking("https://fs.ios.kugou.com/track.flac"))
        assertFalse(ChunkedRangeDataSource.requiresProactiveChunking("https://upos-sz-mirrorcos.bilivideo.com/a.m4s"))
        assertFalse(ChunkedRangeDataSource.requiresProactiveChunking(""))
        assertFalse(ChunkedRangeDataSource.requiresProactiveChunking(null as String?))
    }

    @Test
    fun parsesContentRangeTotalCaseInsensitively() {
        assertEquals(
            3_449_447L,
            ChunkedRangeDataSource.parseContentRangeTotal(
                mapOf("content-range" to listOf("bytes 0-524287/3449447")),
            ),
        )
        assertEquals(
            3_449_447L,
            ChunkedRangeDataSource.parseContentRangeTotal(
                mapOf("Content-Range" to listOf("bytes 524288-1048575/3449447")),
            ),
        )
        assertEquals(
            C.LENGTH_UNSET.toLong(),
            ChunkedRangeDataSource.parseContentRangeTotal(
                mapOf("Content-Range" to listOf("bytes 0-524287/*")),
            ),
        )
        assertEquals(
            C.LENGTH_UNSET.toLong(),
            ChunkedRangeDataSource.parseContentRangeTotal(emptyMap()),
        )
    }

    @Test
    fun computesExactBoundedChunkSlicesThroughEofAndSeeks() {
        val total = 1_200_000L
        val step = 524_288L

        // Initial unbounded open before total length is known -> first slice is 512KB
        assertEquals(
            step,
            ChunkedRangeDataSource.computeNextChunkLength(
                nextOffset = 0L,
                remainingRequested = C.LENGTH_UNSET.toLong(),
                knownTotalBytes = C.LENGTH_UNSET.toLong(),
                chunkSizeBytes = step,
            ),
        )
        // Second chunk once total is known -> 512KB
        assertEquals(
            step,
            ChunkedRangeDataSource.computeNextChunkLength(
                nextOffset = step,
                remainingRequested = C.LENGTH_UNSET.toLong(),
                knownTotalBytes = total,
                chunkSizeBytes = step,
            ),
        )
        // Final tail chunk clamps cleanly to remaining bytes (1_200_000 - 1_048_576 = 151_424)
        assertEquals(
            total - step * 2,
            ChunkedRangeDataSource.computeNextChunkLength(
                nextOffset = step * 2,
                remainingRequested = C.LENGTH_UNSET.toLong(),
                knownTotalBytes = total,
                chunkSizeBytes = step,
            ),
        )
        // Past EOF returns 0
        assertEquals(
            0L,
            ChunkedRangeDataSource.computeNextChunkLength(
                nextOffset = total,
                remainingRequested = C.LENGTH_UNSET.toLong(),
                knownTotalBytes = total,
                chunkSizeBytes = step,
            ),
        )
        // Bounded caller request (e.g. seek probe of 4096 bytes) never over-fetches
        assertEquals(
            4096L,
            ChunkedRangeDataSource.computeNextChunkLength(
                nextOffset = 100_000L,
                remainingRequested = 4096L,
                knownTotalBytes = total,
                chunkSizeBytes = step,
            ),
        )
    }
}
