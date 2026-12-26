package com.xhd2005.puretone.player

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource

class DlnaCastControllerTest {

    private val device = DlnaDevice(
        id = "http://10.0.0.10:8200/device/desc.xml",
        name = "客厅音箱",
        address = "10.0.0.10",
        isTv = false,
    )

    private class FakeTransport : DlnaTransport {
        val calls = mutableListOf<String>()
        var searchResult: List<DlnaDevice> = emptyList()
        var connectResult = true
        var playResult = true
        var pauseResult = true
        var stopResult = true
        var seekResult = true
        var volumeResult = true
        var progress: DlnaProgress? = DlnaProgress(2_000L, 240_000L, DlnaTransportState.PLAYING)
        var progressSequence: MutableList<DlnaProgress>? = null
        var progressStarted: CompletableDeferred<Unit>? = null
        var releaseProgress: CompletableDeferred<Unit>? = null
        var playResumesProgress: Boolean = false
        var remoteVolume: Int? = 35
        var lastConnectedMime = ""
        var lastConnectedUrl = ""
        var lastSeekMs = -1L
        var lastVolume = -1
        var releaseCount = 0

        override suspend fun search(timeoutMs: Long, unicastTargets: List<String>): List<DlnaDevice> {
            calls += "search:$timeoutMs:${unicastTargets.joinToString(",")}"
            return searchResult
        }

        override suspend fun connectAndPlay(device: DlnaDevice, url: String, title: String, mimeType: String): Boolean {
            calls += "connect:${device.name}:$mimeType"
            lastConnectedUrl = url
            lastConnectedMime = mimeType
            return connectResult
        }

        override suspend fun play(): Boolean {
            calls += "play"
            if (playResumesProgress) {
                progress = progress?.copy(state = DlnaTransportState.PLAYING)
            }
            return playResult
        }

        override suspend fun pause(): Boolean {
            calls += "pause"
            return pauseResult
        }

        override suspend fun stop(): Boolean {
            calls += "stop"
            return stopResult
        }

        override suspend fun seek(positionMs: Long): Boolean {
            calls += "seek:$positionMs"
            lastSeekMs = positionMs
            return seekResult
        }

        override suspend fun setVolume(volume: Int): Boolean {
            calls += "volume:$volume"
            lastVolume = volume
            return volumeResult
        }

        override suspend fun fetchProgress(): DlnaProgress? {
            calls += "progress"
            val snapshot = progressSequence?.removeFirstOrNull() ?: progress
            val gate = releaseProgress
            releaseProgress = null
            progressStarted?.complete(Unit)
            gate?.await()
            return snapshot
        }

        override suspend fun fetchVolume(): Int? {
            calls += "fetchVolume"
            return remoteVolume
        }

        override fun release() {
            calls += "release"
            releaseCount += 1
        }
    }

    private class RecordingListener : DlnaCastController.Listener {
        val states = mutableListOf<DlnaCastState>()
        val progress = mutableListOf<DlnaProgress>()
        val nearEnds = mutableListOf<DlnaCastState>()
        override fun onStateChanged(state: DlnaCastState) {
            states += state
        }
        override fun onProgress(progress: DlnaProgress) {
            this.progress += progress
        }
        override fun onNearEnd(state: DlnaCastState) {
            nearEnds += state
        }
    }

    private fun newController(
        transport: FakeTransport,
        supported: Boolean = true,
        probe: StreamProber = StreamProber {
            StreamProbeResult(
                reachable = true,
                statusCode = 206,
                contentType = "audio/mpeg",
                totalBytes = 2_145_846L,
                acceptsRanges = true,
            )
        },
    ): Pair<DlnaCastController, CoroutineScope> {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val controller = DlnaCastController(
            transport = transport,
            prober = probe,
            supported = supported,
            pollIntervalMs = 60_000L,
            coroutineScope = scope,
        )
        return controller to scope
    }

    private fun request(
        url: String = "https://cdn.example/track.mp3",
        mimeHint: String = "",
        headers: Map<String, String> = emptyMap(),
        durationMs: Long = 214_000L,
    ) = DlnaCastRequest(
        device = device,
        url = url,
        title = "晴天",
        artist = "周杰伦",
        album = "叶惠美",
        durationMs = durationMs,
        mimeTypeHint = mimeHint,
        headers = headers,
    )

    @Test
    fun mimeResolutionUsesUrlExtensionThenHintAndRejectsUnsupported() {
        assertEquals("audio/mpeg", DlnaMimeSupport.resolve("http://cdn.example/a.mp3?token=1"))
        assertEquals("audio/flac", DlnaMimeSupport.resolve("http://cdn.example/a.flac#frag"))
        assertEquals("audio/mp4", DlnaMimeSupport.resolve("http://cdn.example/a.m4a"))
        assertEquals("audio/aac", DlnaMimeSupport.resolve("http://cdn.example/a.aac"))
        assertEquals("audio/mpeg", DlnaMimeSupport.resolve("http://cdn.example/stream", "audio/mpeg"))
        assertEquals("audio/mpeg", DlnaMimeSupport.resolve("http://cdn.example/stream", "mp3"))
        assertEquals("audio/flac", DlnaMimeSupport.resolve("http://cdn.example/stream", "flac"))
        assertNull(DlnaMimeSupport.resolve("http://cdn.example/a.wav"))
        assertNull(DlnaMimeSupport.resolve("http://cdn.example/a.ape"))
        assertNull(DlnaMimeSupport.resolve("http://cdn.example/stream", ""))
    }

    @Test
    fun unsupportedControllerNeverTouchesTransport() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport, supported = false)
        try {
            assertFalse(controller.isSupported())
            val search = controller.search(3000L)
            assertEquals("UNSUPPORTED_ANDROID", search.errorCode)
            assertTrue(search.devices.isEmpty())
            val result = controller.cast(request())
            assertFalse(result.ok)
            assertEquals("UNSUPPORTED_ANDROID", result.errorCode)
            assertFalse(controller.play())
            assertFalse(controller.pause())
            assertFalse(controller.seek(1000L))
            assertFalse(controller.setVolume(10))
            assertFalse(controller.disconnect())
            assertTrue(transport.calls.isEmpty())
            assertFalse(controller.currentState.casting)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun searchForwardsTimeoutAndUnicastTargetsAndDeduplicates() = runBlocking {
        val transport = FakeTransport().apply {
            searchResult = listOf(
                device,
                device.copy(name = "duplicate"),
                device.copy(id = "http://10.0.0.11:8200/desc.xml", name = "客厅电视", address = "10.0.0.11", isTv = true),
            )
        }
        val (controller, scope) = newController(transport)
        try {
            val result = controller.search(1500L, listOf(" 10.0.0.10:1900 ", "", "10.0.0.10:1900"))
            assertEquals("search:1500:10.0.0.10:1900", transport.calls.single())
            assertEquals(2, result.devices.size)
            assertEquals("客厅音箱", result.devices[0].name)
            assertTrue(result.devices[1].isTv)
            assertEquals("", result.errorCode)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun castValidationRejectsLocalCacheHeadersAndUnsupportedFormats() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            val cases = listOf(
                request(url = "https://melune.local.cache/v2%3Aabc") to "UNSUPPORTED_SOURCE",
                request(url = "content://media/external/audio/media/1") to "UNSUPPORTED_SOURCE",
                request(url = "file:///sdcard/Music/a.mp3") to "UNSUPPORTED_SOURCE",
                request(headers = mapOf("Referer" to "https://example.com")) to "UNSUPPORTED_HEADERS",
                request(url = "http://cdn.example/track.wav") to "UNSUPPORTED_FORMAT",
                request(url = "http://cdn.example/track.ape") to "UNSUPPORTED_FORMAT",
                request(url = "not-a-url") to "INVALID_URL",
            )
            for ((req, expectedCode) in cases) {
                val result = controller.cast(req)
                assertFalse(result.ok)
                assertEquals(expectedCode, result.errorCode)
                assertFalse(controller.currentState.casting)
            }
            assertTrue(transport.calls.none { it.startsWith("connect") })
            assertTrue(listener.states.isNotEmpty())
            assertTrue(listener.states.all { it.phase == DlnaPhase.ERROR })
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun unreachableProbeFailsBeforeConnecting() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(
            transport = transport,
            probe = StreamProber { StreamProbeResult(reachable = false, statusCode = 403) },
        )
        try {
            val result = controller.cast(request())
            assertFalse(result.ok)
            assertEquals("SOURCE_UNREACHABLE", result.errorCode)
            assertTrue(transport.calls.isEmpty())
            assertFalse(controller.isCasting)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun castRejectsHtmlProbeResponse() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(
            transport = transport,
            probe = StreamProber {
                StreamProbeResult(reachable = true, statusCode = 200, contentType = "text/html; charset=utf-8")
            },
        )
        try {
            val result = controller.cast(request())
            assertFalse(result.ok)
            assertEquals("SOURCE_UNREACHABLE", result.errorCode)
            assertTrue(transport.calls.none { it.startsWith("connect") })
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun castSuccessPollAndControlsFollowFakeRenderer() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            val result = controller.cast(request(mimeHint = "audio/mpeg"))
            assertTrue(result.ok)
            assertEquals("audio/mpeg", transport.lastConnectedMime)
            assertEquals("https://cdn.example/track.mp3", transport.lastConnectedUrl)
            assertEquals(
                listOf("connect:客厅音箱:audio/mpeg", "fetchVolume"),
                transport.calls.take(2),
            )
            assertTrue(controller.isCasting)
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
            assertEquals(35, controller.currentState.volume)
            assertEquals(214_000L, controller.currentState.durationMs)
            assertEquals("晴天", controller.currentState.title)
            assertTrue(listener.states.any { it.phase == DlnaPhase.CONNECTING && it.casting })
            assertTrue(listener.states.any { it.phase == DlnaPhase.PLAYING && it.casting })

            transport.progress = DlnaProgress(4_500L, 215_000L, DlnaTransportState.PAUSED)
            val polled = controller.refreshNow()
            assertEquals(DlnaPhase.PAUSED, polled.phase)
            assertEquals(4_500L, polled.positionMs)
            assertEquals(215_000L, polled.durationMs)
            assertEquals(1, listener.progress.size)
            assertEquals(DlnaTransportState.PAUSED, listener.progress.single().state)

            assertTrue(controller.play())
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
            assertTrue(controller.pause())
            assertEquals(DlnaPhase.PAUSED, controller.currentState.phase)
            assertTrue(controller.seek(60_000L))
            assertEquals(60_000L, transport.lastSeekMs)
            assertTrue(controller.setVolume(42))
            assertEquals(42, transport.lastVolume)
            assertEquals(42, controller.currentState.volume)

            assertTrue(controller.disconnect())
            assertEquals("stop", transport.calls.last())
            assertFalse(controller.isCasting)
            assertEquals(DlnaPhase.IDLE, controller.currentState.phase)
            assertTrue(listener.states.last().phase == DlnaPhase.IDLE)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun threeConsecutivePollFailuresEndCastWithDeviceLost() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request()).ok)
            transport.progress = null
            controller.refreshNow()
            assertTrue(controller.isCasting)
            controller.refreshNow()
            assertTrue(controller.isCasting)
            controller.refreshNow()
            assertFalse(controller.isCasting)
            assertEquals(DlnaPhase.ERROR, controller.currentState.phase)
            assertEquals("DEVICE_LOST", controller.currentState.errorCode)
            assertTrue(transport.calls.contains("stop"))
            assertNotNull(listener.states.last().errorMessage.let { if (it.isBlank()) null else it })
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun failedCastPublishesErrorAndAllowsImmediateRetry() = runBlocking {
        val transport = FakeTransport().apply { connectResult = false }
        val (controller, scope) = newController(transport)
        try {
            val first = controller.cast(request())
            assertFalse(first.ok)
            assertEquals("CAST_FAILED", first.errorCode)
            assertFalse(controller.isCasting)
            assertEquals(DlnaPhase.ERROR, controller.currentState.phase)

            transport.connectResult = true
            val second = controller.cast(request())
            assertTrue(second.ok)
            assertTrue(controller.isCasting)
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun switchTrackResetsRendererWhenPreviousItemAlreadyEnded() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request(durationMs = 200_000L)).ok)
            transport.progress = DlnaProgress(199_800L, 200_000L, DlnaTransportState.PAUSED)
            controller.refreshNow()
            transport.calls.clear()
            transport.progress = DlnaProgress(0L, 180_000L, DlnaTransportState.PLAYING)

            val result = controller.switchTrack(
                request(durationMs = 180_000L).copy(title = "七里香", trackSeq = 2),
            )
            assertTrue(result.ok)
            val stopIndex = transport.calls.indexOf("stop")
            val connectIndex = transport.calls.indexOfFirst { it.startsWith("connect:") }
            assertTrue(stopIndex >= 0 && connectIndex > stopIndex)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun slowPlayReplyAcceptsElapsedPlaybackButNotAnOldPosition() = runBlocking {
        val clock = TestTimeSource()
        val transport = FakeTransport()
        val delayed = object : DlnaTransport by transport {
            override suspend fun connectAndPlay(device: DlnaDevice, url: String, title: String, mimeType: String): Boolean {
                clock += 5.seconds
                return true
            }
        }
        val controller = DlnaCastController(
            transport = delayed,
            prober = StreamProber { StreamProbeResult(reachable = true) },
            timeSource = clock,
            pollIntervalMs = 60_000L,
        )
        try {
            assertTrue(controller.cast(request().copy(trackSeq = 1)).ok)
            transport.progressSequence = mutableListOf(
                DlnaProgress(70_000L, 214_000L, DlnaTransportState.PLAYING),
                DlnaProgress(5_000L, 214_000L, DlnaTransportState.PLAYING),
            )
            val result = controller.switchTrack(request().copy(trackSeq = 2))
            assertTrue(result.ok)
            assertEquals(5_000L, result.state.positionMs)
            assertEquals(2, result.state.trackSeq)
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun switchTrackDoesNotReissuePlayForOldTrackReportedAtPause() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request(durationMs = 200_000L)).ok)
            transport.calls.clear()
            transport.progressSequence = mutableListOf(
                DlnaProgress(199_000L, 200_000L, DlnaTransportState.PAUSED),
                DlnaProgress(0L, 180_000L, DlnaTransportState.PLAYING),
            )

            val result = controller.switchTrack(
                request(durationMs = 180_000L).copy(title = "七里香", trackSeq = 2),
            )
            assertTrue(result.ok)
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
            assertEquals(180_000L, controller.currentState.durationMs)
            assertEquals(2, controller.currentState.trackSeq)
            assertTrue(transport.calls.none { it == "play" })
            assertTrue(transport.calls.count { it == "progress" } >= 2)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun inFlightPollCannotOverwriteNewTrackSwitchState() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request(durationMs = 200_000L).copy(trackSeq = 1)).ok)
            transport.progress = DlnaProgress(150_000L, 200_000L, DlnaTransportState.PLAYING)
            transport.calls.clear()

            val started = CompletableDeferred<Unit>()
            val release = CompletableDeferred<Unit>()
            transport.progressStarted = started
            transport.releaseProgress = release
            val poll = launch(Dispatchers.Default) { controller.refreshNow() }
            started.await()

            transport.progress = DlnaProgress(0L, 180_000L, DlnaTransportState.PLAYING)
            // Switching must not wait for a slow poll network request.
            val switch = launch(Dispatchers.Default) {
                controller.switchTrack(
                    request(durationMs = 180_000L).copy(title = "七里香", trackSeq = 2),
                )
            }
            switch.join()
            assertEquals("七里香", controller.currentState.title)
            assertEquals(2, controller.currentState.trackSeq)
            assertEquals(0L, controller.currentState.positionMs)

            // The stale old-track poll result finishes later and must be discarded.
            release.complete(Unit)
            poll.join()
            assertTrue(listener.progress.none { it.positionMs == 150_000L })
            assertEquals("七里香", controller.currentState.title)
            assertEquals(2, controller.currentState.trackSeq)
            assertEquals(180_000L, controller.currentState.durationMs)
            assertEquals(0L, controller.currentState.positionMs)
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)

            controller.refreshNow()
            val publishedSeqs = listener.states.filter { it.casting }.map { it.trackSeq }
            assertEquals(publishedSeqs.sorted(), publishedSeqs)
            assertEquals(2, listener.progress.last().trackSeq)
            assertEquals(0L, listener.progress.last().positionMs)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun searchIsRejectedWhileCasting() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request()).ok)
            val search = controller.search(1000L)
            assertEquals("CASTING_ACTIVE", search.errorCode)
            assertTrue(transport.calls.none { it.startsWith("search") })
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun nearEndFiresOncePerTrackAndResetsAfterSeek() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request(durationMs = 10_000L)).ok)
            transport.progress = DlnaProgress(9_600L, 10_000L, DlnaTransportState.PLAYING)
            controller.refreshNow()
            assertEquals(1, listener.nearEnds.size)
            controller.refreshNow()
            assertEquals(1, listener.nearEnds.size)

            transport.progress = DlnaProgress(1_000L, 10_000L, DlnaTransportState.PLAYING)
            assertTrue(controller.seek(1_000L))
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
            assertEquals(1, listener.nearEnds.size)

            transport.progress = DlnaProgress(9_500L, 10_000L, DlnaTransportState.PLAYING)
            controller.refreshNow()
            assertEquals(2, listener.nearEnds.size)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun nearEndAlsoDetectsPausedAtEofAfterPlaying() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request(durationMs = 10_000L)).ok)
            transport.progress = DlnaProgress(9_000L, 10_000L, DlnaTransportState.PLAYING)
            controller.refreshNow()
            assertEquals(0, listener.nearEnds.size)

            transport.progress = DlnaProgress(10_000L, 10_000L, DlnaTransportState.PAUSED)
            val polled = controller.refreshNow()
            assertEquals(DlnaPhase.PAUSED, polled.phase)
            assertEquals(1, listener.nearEnds.size)
            controller.refreshNow()
            assertEquals(1, listener.nearEnds.size)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun switchTrackKeepsDeviceSessionAndResetsProgress() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request(durationMs = 200_000L)).ok)
            transport.progress = DlnaProgress(5_000L, 200_000L, DlnaTransportState.PLAYING)
            controller.refreshNow()
            transport.calls.clear()
            transport.progress = DlnaProgress(0L, 180_000L, DlnaTransportState.PLAYING)

            val nextRequest = request(durationMs = 180_000L).copy(
                title = "七里香",
                artist = "周杰伦",
                trackSeq = 2,
            )
            val result = controller.switchTrack(nextRequest)
            assertTrue(result.ok)
            assertEquals("七里香", controller.currentState.title)
            assertEquals(2, controller.currentState.trackSeq)
            assertEquals(device.id, controller.currentState.device?.id)
            assertEquals(0L, controller.currentState.positionMs)
            assertEquals(180_000L, controller.currentState.durationMs)
            assertEquals(35, controller.currentState.volume)
            assertTrue(controller.isCasting)
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
            assertTrue(transport.calls.any { it == "connect:客厅音箱:audio/mpeg" })
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun switchTrackReissuesPlayWhenRendererSettlesPaused() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request(durationMs = 200_000L)).ok)
            transport.progress = DlnaProgress(0L, 180_000L, DlnaTransportState.PAUSED)
            transport.playResumesProgress = true
            transport.calls.clear()

            val result = controller.switchTrack(request(durationMs = 180_000L).copy(trackSeq = 3))
            assertTrue(result.ok)
            assertTrue(transport.calls.contains("play"))
            assertFalse(transport.calls.contains("stop"))
            assertEquals(DlnaPhase.PLAYING, controller.currentState.phase)
            assertTrue(controller.isCasting)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun persistentPauseGetsJustOneRetryAndMissingPositionNeverRestartsPlayback() = runBlocking {
        for (sample in listOf(DlnaProgress(0L, 180_000L, DlnaTransportState.PAUSED), null)) {
            val transport = FakeTransport()
            val (controller, _) = newController(transport)
            try {
                assertTrue(controller.cast(request()).ok)
                transport.progress = sample
                transport.calls.clear()
                assertFalse(controller.switchTrack(request(durationMs = 180_000L).copy(trackSeq = 2)).ok)
                assertEquals(if (sample == null) 0 else 1, transport.calls.count { it == "play" })
                if (sample == null) assertEquals(2, transport.calls.count { it == "progress" })
            } finally {
                controller.shutdown()
            }
        }
    }

    @Test
    fun switchTrackValidationFailureLeavesCurrentCastUntouched() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request()).ok)
            transport.calls.clear()

            val unsupported = controller.switchTrack(request(url = "http://cdn.example/track.wav", durationMs = 1000L).copy(trackSeq = 3))
            assertFalse(unsupported.ok)
            assertEquals("UNSUPPORTED_FORMAT", unsupported.errorCode)
            assertTrue(controller.isCasting)
            assertEquals("晴天", controller.currentState.title)

            val headerBound = controller.switchTrack(
                request(headers = mapOf("Referer" to "https://example.com")).copy(trackSeq = 4),
            )
            assertFalse(headerBound.ok)
            assertEquals("UNSUPPORTED_HEADERS", headerBound.errorCode)
            assertTrue(controller.isCasting)
            assertTrue(transport.calls.none { it.startsWith("connect") })
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun switchTrackConnectFailureEndsSessionWithError() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request()).ok)
            transport.connectResult = false
            val result = controller.switchTrack(request().copy(title = "失败曲目", trackSeq = 5))
            assertFalse(result.ok)
            assertEquals("CAST_FAILED", result.errorCode)
            assertFalse(controller.isCasting)
            assertEquals(DlnaPhase.ERROR, controller.currentState.phase)
            assertTrue(transport.calls.contains("stop"))
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun networkLossAbortsActiveCastWithDedicatedError() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request()).ok)
            transport.calls.clear()
            assertTrue(controller.abortForNetworkLoss())
            assertFalse(controller.isCasting)
            assertEquals(DlnaPhase.ERROR, controller.currentState.phase)
            assertEquals("NETWORK_LOST", controller.currentState.errorCode)
            assertTrue(transport.calls.contains("stop"))
            assertFalse(controller.abortForNetworkLoss())
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun remoteStopIsReportedWithoutEndingCastSession() = runBlocking {
        val transport = FakeTransport()
        val (controller, scope) = newController(transport)
        try {
            assertTrue(controller.cast(request()).ok)
            transport.progress = DlnaProgress(12_000L, 214_000L, DlnaTransportState.STOPPED)
            val polled = controller.refreshNow()
            assertEquals(DlnaPhase.STOPPED, polled.phase)
            assertTrue(controller.isCasting)
            assertEquals(12_000L, polled.positionMs)
        } finally {
            controller.shutdown()
            scope.cancel()
        }
    }

    @Test
    fun staleFailureAfterSwitchCannotDisconnectTheNextTrack() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        try {
            assertTrue(controller.cast(request().copy(trackSeq = 1)).ok)
            val started = CompletableDeferred<Unit>()
            val release = CompletableDeferred<Unit>()
            transport.progressStarted = started
            transport.releaseProgress = release
            transport.progress = null
            val stale = launch { controller.refreshNow() }
            started.await()
            transport.progress = DlnaProgress(0L, 180_000L, DlnaTransportState.PLAYING)
            assertTrue(controller.switchTrack(request(durationMs = 180_000L).copy(trackSeq = 2)).ok)
            release.complete(Unit)
            stale.join()
            transport.progress = null
            repeat(2) { controller.refreshNow() }
            assertTrue(controller.isCasting)
            assertEquals("DEVICE_LOST", controller.refreshNow().errorCode)
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun staleSwitchNeverCommitsNewMetadataAndPreservesOldExitPosition() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request().copy(trackSeq = 5, songId = "old")).ok)
            transport.progress = DlnaProgress(70_000L, 214_000L, DlnaTransportState.PLAYING)
            controller.refreshNow()
            val failed = controller.switchTrack(request(durationMs = 90_000L).copy(trackSeq = 6, songId = "new"))
            assertFalse(failed.ok)
            assertEquals("CAST_FAILED", failed.errorCode)
            assertTrue(listener.states.none { it.songId == "new" })
            assertEquals(5, failed.state.trackSeq)
            assertEquals(70_000L, failed.state.positionMs)
            assertEquals(true, failed.state.resumeLocal)
            assertFalse(failed.state.reloadLocal)
            assertFalse(transport.calls.contains("play"))
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun firstSamplePrematureEofIsRepairedOnlyOnceAndNeverAfterASeek() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request().copy(trackSeq = 1)).ok)
            fun playing() = DlnaProgress(0L, 180_000L, DlnaTransportState.PLAYING)
            fun ended() = DlnaProgress(180_000L, 180_000L, DlnaTransportState.STOPPED)
            transport.progress = playing()
            assertTrue(controller.switchTrack(request(durationMs = 180_000L).copy(trackSeq = 2)).ok)
            transport.progress = ended()
            assertEquals(DlnaPhase.PLAYING, controller.refreshNow().phase)
            assertEquals(0L, transport.lastSeekMs)
            assertTrue(listener.nearEnds.isEmpty())
            controller.refreshNow()
            assertEquals(1, listener.nearEnds.size)
            transport.progress = playing()
            assertTrue(controller.switchTrack(request(durationMs = 180_000L).copy(trackSeq = 3)).ok)
            assertTrue(controller.seek(179_000L))
            transport.progress = ended()
            controller.refreshNow()
            assertEquals(2, listener.nearEnds.size)
            assertEquals(1, transport.calls.count { it == "seek:0" })
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun resetToZeroAtEofTriggersOnceButMidTrackStopDoesNotAdvance() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request()).ok)
            for (position in listOf(10_000L, 213_000L)) {
                transport.progress = DlnaProgress(position, 214_000L, DlnaTransportState.PLAYING)
                controller.refreshNow()
                transport.progress = DlnaProgress(0L, 0L, DlnaTransportState.IDLE)
                repeat(2) { controller.refreshNow() }
                assertEquals(if (position == 10_000L) 0 else 1, listener.nearEnds.size)
            }
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun zeroPositionBeforeStoppedKeepsEofEvidenceUnlessTheUserSeeks() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        val listener = RecordingListener().also { controller.addListener(it) }
        try {
            assertTrue(controller.cast(request()).ok)
            assertTrue(controller.seek(213_000L))
            transport.progress = DlnaProgress(0L, 214_000L, DlnaTransportState.PLAYING)
            assertEquals(213_000L, controller.refreshNow().positionMs)
            assertTrue(listener.nearEnds.isEmpty())
            transport.progress = DlnaProgress(0L, 0L, DlnaTransportState.STOPPED)
            repeat(2) { controller.refreshNow() }
            assertEquals(1, listener.nearEnds.size)

            assertTrue(controller.play())
            assertTrue(controller.seek(213_000L))
            assertTrue(controller.seek(0L))
            assertEquals(0L, controller.refreshNow().positionMs)
            assertEquals(1, listener.nearEnds.size)
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun pausedExitCarriesAcknowledgedSeekAndDoesNotRefetchOrResume() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        try {
            assertTrue(controller.cast(request().copy(trackSeq = 1)).ok)
            transport.progress = DlnaProgress(100L, 60_000L, DlnaTransportState.PLAYING)
            val trial = request().copy(trackSeq = 2, songId = "trial", isTrial = true)
            assertTrue(controller.switchTrack(trial).ok)
            assertEquals(60_000L, controller.currentState.durationMs)
            assertFalse(controller.switchTrack(trial).ok)
            assertTrue(controller.pause())
            transport.calls.clear()
            assertTrue(controller.seek(42_000L))
            assertEquals(listOf("seek:42000"), transport.calls)
            controller.disconnect()
            val exit = controller.currentState
            assertEquals(false, exit.resumeLocal)
            assertTrue(exit.reloadLocal)
            assertEquals(42_000L, exit.positionMs)
            assertEquals("trial", exit.songId)
            assertEquals(2, exit.trackSeq)
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun aSelectedButUnloadedSongMustNotResumeThePreviousLocalDeck() = runBlocking {
        val request = request().copy(trackSeq = 17, songId = "pending")
        val controller = DlnaCastController(
            transport = FakeTransport(),
            prober = StreamProber { StreamProbeResult(reachable = true) },
            canReuseLocalTrack = { it.songId == "loaded" },
        )
        try {
            assertTrue(controller.cast(request).ok)
            controller.disconnect()
            assertTrue(controller.currentState.reloadLocal)
            assertEquals("pending", controller.currentState.songId)
        } finally {
            controller.shutdown()
        }
    }

    @Test
    fun explicitStopAndSleepDoNotResumeLocalPlayback() = runBlocking {
        val transport = FakeTransport()
        val (controller, _) = newController(transport)
        try {
            assertTrue(controller.cast(request().copy(trackSeq = 7)).ok)
            controller.disconnect(resumeLocal = false)
            assertEquals(false, controller.currentState.resumeLocal)
            assertFalse(controller.currentState.reloadLocal)
        } finally {
            controller.shutdown()
        }
    }
}
