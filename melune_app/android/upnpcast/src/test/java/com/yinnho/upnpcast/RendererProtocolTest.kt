package com.yinnho.upnpcast

import com.yinnho.upnpcast.internal.core.UpnpHttp
import com.yinnho.upnpcast.internal.discovery.DeviceDescriptionParser
import com.yinnho.upnpcast.internal.discovery.SsdpDeviceDiscovery
import com.yinnho.upnpcast.internal.media.DlnaMediaController
import com.yinnho.upnpcast.internal.util.SoapXml
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.xml.parsers.DocumentBuilderFactory

class RendererProtocolTest {
    private val location = "http://10.0.0.10:8200/device/desc.xml".toHttpUrl()

    private fun description(path: String = "control", base: String = "") = """
        <root xmlns="urn:schemas-upnp-org:device-1-0">$base
          <device><friendlyName>Speaker &amp; TV</friendlyName>
            <serviceList><service>
              <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
              <controlURL>$path</controlURL>
            </service></serviceList>
          </device>
        </root>
    """.trimIndent()

    @Test
    fun descriptionIsBoundToSenderAndCannotMoveControlsOffDevice() {
        assertNotNull(DeviceDescriptionParser.location(location.toString(), location.host))
        assertNull(DeviceDescriptionParser.location(location.toString(), "10.0.0.11"))
        assertNull(DeviceDescriptionParser.location("http://example.com/desc.xml", "example.com"))
        assertNull(DeviceDescriptionParser.parse(location, description("//10.0.0.11/control")))
        assertNull(DeviceDescriptionParser.parse(location, description(base = "<URLBase>http://other/</URLBase>")))
        assertNull(DeviceDescriptionParser.parse(location, description().replace("AVTransport", "ConnectionManager")))
        assertNull(DeviceDescriptionParser.parse(location, "<!DOCTYPE root>" + description()))
        assertNull(
            DeviceDescriptionParser.parse(
                location,
                description().replace(
                    "<device>",
                    "<device><deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType>",
                ),
            ),
        )
        assertNull(DeviceDescriptionParser.parse(location, description().replace("AVTransport:1", "AVTransport:invalid")))
    }

    @Test
    fun relativeControlPathsRespectDescriptionDirectoryAndUrlBase() {
        val direct = DeviceDescriptionParser.parse(location, description())!!
        assertEquals("Speaker & TV", direct.displayName)
        assertEquals("http://10.0.0.10:8200/device/control", direct.services.single().controlURL)
        val based = DeviceDescriptionParser.parse(location, description(base = "<URLBase>http://10.0.0.10:8201/dmr/</URLBase>"))!!
        assertEquals("http://10.0.0.10:8201/dmr/control", based.services.single().controlURL)
    }

    @Test
    fun cleartextRoutesKeepTheOriginalHostAndOnlyAcceptLanLiterals() {
        val expected = location.host
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            assertEquals("dlna.invalid", request.url.host)
            assertEquals("$expected:8200", request.header("Host"))
            assertEquals(location.encodedPath, request.url.encodedPath)
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("OK")
                .body("".toResponseBody()).build()
        }.build()
        val call = LanHttp.newCall(client, Request.Builder().url(location).build())
        call.execute().close()
        for (address in listOf("127.0.0.1", "8.8.8.8", "0.0.0.0", "10.1", "192.168.2.999", "localhost")) {
            assertNull(LanHttp.address(address))
        }
        assertEquals(expected, LanHttp.address(expected)?.hostAddress)
    }

    @Test
    fun renderingControlUsesItsOwnChannelAndBoundsVolume() = runBlocking {
        val xml = description().replace(
            "</serviceList>",
            """
            <service>
              <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
              <controlURL>/volume</controlURL>
            </service></serviceList>
            """.trimIndent(),
        )
        val device = DeviceDescriptionParser.parse(location, xml)!!
        val actions = mutableListOf<String>()
        val controller = DlnaMediaController(device) { url, action, body ->
            assertEquals("http://10.0.0.10:8200/volume", url)
            assertTrue(body.contains("<Channel>Master</Channel>"))
            actions.add(action.substringAfter('#'))
            if (action.endsWith("#SetVolume")) {
                assertTrue(body.contains("<DesiredVolume>100</DesiredVolume>"))
                "<OK/>"
            } else {
                "<CurrentVolume>42</CurrentVolume>"
            }
        }
        assertEquals(42, controller.getVolume())
        assertTrue(controller.setVolume(135))
        assertEquals(listOf("GetVolume", "SetVolume"), actions)
    }

    @Test
    fun unicastOnlyAcceptsLanLiteralsAndValidPorts() = runBlocking {
        val discovery = SsdpDeviceDiscovery()
        assertTrue(discovery.search(4000, listOf("not-a-device")).isEmpty())
        assertEquals(1900, discovery.unicastAddress("10.0.0.2")?.port)
        assertEquals(1901, discovery.unicastAddress("172.16.0.2:1901")?.port)
        for (address in listOf("127.0.0.1", "example.com", "10.0.0.1:0", "10.0.0.1:70000", "10.0.0.1:abc")) {
            assertNull(discovery.unicastAddress(address))
        }
    }

    @Test
    fun soapPreservesFractionalProgressAndSupportsNamespacedFields() {
        val xml = "<u:RelTime unit=\"s\"> 0:01:02.3456 </u:RelTime><TrackDuration>00:03:45.6</TrackDuration>"
        assertEquals(62_345L to 225_600L, SoapXml.parsePositionInfo(xml))
        assertEquals(45, SoapXml.parseVolume("<r:CurrentVolume> 45 </r:CurrentVolume>"))
        assertEquals(1_050L to 0L, SoapXml.parsePositionInfo("<RelTime>NOT_IMPLEMENTED</RelTime><AbsTime>00:00:01.05</AbsTime>"))
        assertNull(SoapXml.parsePositionInfo("<Fault/>"))
        assertNull(SoapXml.parsePositionInfo("<RelTime>00:98:88</RelTime>"))
    }

    @Test
    fun soapUsesAdvertisedVersionEscapesMetadataAndRecognizesFaults() = runBlocking {
        val device = DeviceDescriptionParser.parse(location, description().replace("AVTransport:1", "AVTransport:2"))!!
        val actions = mutableListOf<String>()
        val mediaUrl = "http://10.0.0.12/test.aac?a=1&b=2"
        val controller = DlnaMediaController(device) { url, action, body ->
            actions += action.substringAfter('#')
            assertTrue(action.startsWith("urn:schemas-upnp-org:service:AVTransport:2#"))
            assertEquals("http://10.0.0.10:8200/device/control", url)
            val envelope = UpnpHttp.soapEnvelope(body)
            assertTrue(envelope.startsWith("<?xml"))
            val xml = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(envelope.byteInputStream())
            when (actions.last()) {
                "SetAVTransportURI" -> {
                    assertEquals(mediaUrl, xml.getElementsByTagName("CurrentURI").item(0).textContent)
                    val metadata = xml.getElementsByTagName("CurrentURIMetaData").item(0).textContent
                    assertTrue(metadata.contains("audio/aac"))
                    assertTrue(metadata.contains("A &amp; B"))
                    "<OK/>"
                }
                "GetTransportInfo" -> "<CurrentTransportState>PLAYING</CurrentTransportState>"
                "Seek" -> {
                    assertEquals("01:02:03", xml.getElementsByTagName("Target").item(0).textContent)
                    "<OK/>"
                }
                else -> "<s:Fault><faultcode>501</faultcode></s:Fault>"
            }
        }
        assertTrue(controller.playMediaDirect(mediaUrl, "A & B", "audio/aac"))
        assertFalse(controller.pause())
        assertTrue(controller.seek(3_723_000L))
        assertFalse(controller.setVolume(25))
        assertEquals(listOf("SetAVTransportURI", "Play", "GetTransportInfo", "Pause", "Seek"), actions)
    }
}
