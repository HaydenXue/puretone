package com.yinnho.upnpcast.internal.discovery

import com.yinnho.upnpcast.LanHttp
import com.yinnho.upnpcast.internal.util.SsdpHeaders
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.DatagramPacket
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/** A scan owns its socket, deduplication set, and description requests. */
internal class SsdpDeviceDiscovery {
    private val descriptionSlots = Semaphore(4)
    private val multicast = InetSocketAddress("239.255.255.250", 1900)
    private val searchTargets = listOf("upnp:rootdevice", "urn:schemas-upnp-org:device:MediaRenderer:1", "ssdp:all")

    internal fun unicastAddress(target: String): InetSocketAddress? {
        val host = LanHttp.address(target.substringBefore(':')) ?: return null
        val port = target.substringAfter(':', "1900").toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
        return InetSocketAddress(host, port)
    }

    private fun sendSearch(socket: MulticastSocket, target: String, destination: InetSocketAddress) {
        val message = listOf(
            "M-SEARCH * HTTP/1.1",
            "HOST: 239.255.255.250:1900",
            "MAN: \"ssdp:discover\"",
            "MX: 2",
            "ST: $target",
            "USER-AGENT: UPnPCast/1.0",
            "",
            "",
        ).joinToString("\r\n").toByteArray(Charsets.UTF_8)
        try {
            socket.send(DatagramPacket(message, message.size, destination))
        } catch (_: IOException) {
            // One unavailable destination should not cancel the other requests.
        }
    }

    suspend fun search(timeout: Long, unicastTargets: List<String>): List<RemoteDevice> = withContext(Dispatchers.IO) {
        val targets = if (unicastTargets.isEmpty()) listOf(multicast) else unicastTargets.take(16).mapNotNull(::unicastAddress).distinct()
        if (targets.isEmpty()) return@withContext emptyList()
        val found = ConcurrentHashMap<String, RemoteDevice>()
        val requests = mutableMapOf<String, Job>()
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeout)
        try {
            // M-SEARCH responses are unicast to the request's source port. An
            // ephemeral socket avoids conflicts with other apps listening on 1900.
            MulticastSocket(0).use { socket ->
                socket.timeToLive = 2
                for (st in searchTargets) {
                    for (target in targets) sendSearch(socket, st, target)
                }
                val buffer = ByteArray(8192)
                val packet = DatagramPacket(buffer, buffer.size)
                while (true) {
                    ensureActive()
                    val left = TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime())
                    if (left <= 0L) break
                    socket.soTimeout = minOf(left, 250L).toInt()
                    packet.length = buffer.size
                    try {
                        socket.receive(packet)
                    } catch (_: SocketTimeoutException) {
                        continue
                    }
                    if (requests.size >= 64) continue
                    if (unicastTargets.isNotEmpty() && targets.none { it.address == packet.address }) continue
                    val message = String(buffer, 0, packet.length, Charsets.UTF_8)
                    if (!message.startsWith("HTTP/1.1 200", ignoreCase = true)) continue
                    val headers = SsdpHeaders.parse(message)
                    val raw = headers["location"] ?: continue
                    val sender = packet.address.hostAddress ?: continue
                    val location = DeviceDescriptionParser.location(raw, sender) ?: continue
                    val key = location.toString()
                    if (key in requests) continue
                    requests[key] = launch {
                        descriptionSlots.withPermit {
                            val device = DeviceDescriptionParser.fetch(location) ?: return@withPermit
                            found[key] = device
                        }
                    }
                }
            }
            found.values.toList()
        } finally {
            requests.values.forEach { it.cancel() }
        }
    }
}
