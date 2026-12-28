package com.yinnho.upnpcast.internal.discovery

import com.yinnho.upnpcast.LanHttp
import com.yinnho.upnpcast.internal.core.UpnpHttp
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.w3c.dom.Element
import java.io.StringReader
import javax.xml.parsers.DocumentBuilderFactory
import org.xml.sax.InputSource

/** Resolve only services belonging to the responding LAN device, including relative control URLs. */
internal object DeviceDescriptionParser {
    private val serviceType = Regex("""urn:schemas-upnp-org:service:(AVTransport|RenderingControl):[1-9][0-9]*""")

    fun location(raw: String, sender: String): HttpUrl? =
        raw.toHttpUrlOrNull()?.takeIf { it.host == sender && LanHttp.isLan(it) && it.hasNoCredentials() }

    private fun HttpUrl.hasNoCredentials() = username.isEmpty() && password.isEmpty()

    suspend fun fetch(location: HttpUrl): RemoteDevice? {
        val xml = UpnpHttp.get(location.toString()) ?: return null
        return parse(location, xml)
    }

    private fun Element.children(name: String): List<Element> {
        val result = mutableListOf<Element>()
        val nodes = childNodes
        for (i in 0 until nodes.length) {
            val child = nodes.item(i) as? Element ?: continue
            if (child.localName.equals(name, ignoreCase = true)) result.add(child)
        }
        return result
    }

    private fun Element.value(name: String) = children(name).firstOrNull()?.textContent?.trim().orEmpty()

    fun parse(location: HttpUrl, xml: String): RemoteDevice? {
        if (!LanHttp.isLan(location) || !location.hasNoCredentials() || xml.contains("<!DOCTYPE", true)) return null
        val root = try {
            DocumentBuilderFactory.newInstance().apply {
                isNamespaceAware = true
                isExpandEntityReferences = false
            }.newDocumentBuilder().parse(InputSource(StringReader(xml.trim()))).documentElement
        } catch (_: Exception) {
            return null
        }
        val base = root.value("URLBase").takeIf { it.isNotBlank() }?.let { location.resolve(it) } ?: location
        if (base.host != location.host || !base.hasNoCredentials()) return null
        val devices = root.getElementsByTagNameNS("*", "device")
        for (i in 0 until devices.length) {
            val device = devices.item(i) as? Element ?: continue
            if (device.value("deviceType").contains(":MediaServer:")) continue
            val services = device.children("serviceList").flatMap { it.children("service") }.mapNotNull { service ->
                val type = service.value("serviceType")
                // The advertised type will be used as the SOAP XML namespace and action header.
                if (!serviceType.matches(type)) return@mapNotNull null
                val path = service.value("controlURL").ifBlank { return@mapNotNull null }
                val endpoint = base.resolve(path) ?: return@mapNotNull null
                if (endpoint.host != location.host || !endpoint.hasNoCredentials()) return@mapNotNull null
                ServiceInfo(type, endpoint.toString())
            }
            // ssdp:all and rootdevice also return routers and media servers.
            if (services.none { it.serviceType.contains(":AVTransport:") }) continue
            return RemoteDevice(
                id = location.toString(),
                displayName = device.value("friendlyName").ifBlank { "DLNA Device" },
                address = location.host,
                model = device.value("modelName"),
                services = services,
            )
        }
        return null
    }
}
