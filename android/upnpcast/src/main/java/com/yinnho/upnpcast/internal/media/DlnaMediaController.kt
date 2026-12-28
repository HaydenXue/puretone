package com.yinnho.upnpcast.internal.media

import com.yinnho.upnpcast.internal.core.UpnpHttp
import com.yinnho.upnpcast.internal.discovery.RemoteDevice
import com.yinnho.upnpcast.internal.discovery.ServiceInfo
import com.yinnho.upnpcast.internal.util.MetadataBuilder
import com.yinnho.upnpcast.internal.util.SoapXml
import com.yinnho.upnpcast.internal.util.UpnpTime

/** A missing service, failed request or SOAP fault has no successful response. */
internal class DlnaMediaController(
    device: RemoteDevice,
    private val post: suspend (String, String, String) -> String? = UpnpHttp::postSoap,
) {
    private val transport = device.services.firstOrNull { it.serviceType.contains(":AVTransport:") }
    private val rendering = device.services.firstOrNull { it.serviceType.contains(":RenderingControl:") }

    private suspend fun request(service: ServiceInfo?, action: String, params: String = ""): String? {
        if (service == null) return null
        val namespace = service.serviceType
        val channel = if (service === rendering) "<Channel>Master</Channel>" else ""
        val body = """
            <u:$action xmlns:u="$namespace">
                <InstanceID>0</InstanceID>$channel$params
            </u:$action>
        """.trimIndent()
        return post(service.controlURL, "$namespace#$action", body)?.takeUnless(SoapXml::isFault)
    }

    suspend fun playMediaDirect(mediaUrl: String, title: String, mimeType: String): Boolean {
        val metadata = MetadataBuilder.build(title, mediaUrl, mimeType)
        val params = "<CurrentURI>" + MetadataBuilder.escape(mediaUrl) + "</CurrentURI>" +
            "<CurrentURIMetaData><![CDATA[$metadata]]></CurrentURIMetaData>"
        if (request(transport, "SetAVTransportURI", params) == null) return false
        // Some renderers auto-start on SetAVTransportURI and reject a redundant Play.
        return play() || getTransportInfo() == "PLAYING"
    }

    suspend fun play() = request(transport, "Play", "<Speed>1</Speed>") != null
    suspend fun pause() = request(transport, "Pause") != null
    suspend fun stop() = request(transport, "Stop") != null

    suspend fun seek(positionMs: Long): Boolean {
        val target = UpnpTime.format(positionMs.coerceAtLeast(0L))
        return request(transport, "Seek", "<Unit>REL_TIME</Unit><Target>$target</Target>") != null
    }

    suspend fun setVolume(level: Int): Boolean {
        val volume = level.coerceIn(0, 100)
        return request(rendering, "SetVolume", "<DesiredVolume>$volume</DesiredVolume>") != null
    }

    suspend fun getPositionInfo(): Pair<Long, Long>? =
        request(transport, "GetPositionInfo")?.let(SoapXml::parsePositionInfo)

    suspend fun getTransportInfo(): String? =
        request(transport, "GetTransportInfo")?.let { SoapXml.extractValue(it, "CurrentTransportState") }

    suspend fun getVolume(): Int? = request(rendering, "GetVolume")?.let(SoapXml::parseVolume)
}
