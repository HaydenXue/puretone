package com.yinnho.upnpcast.internal.util

/** DIDL-Lite for direct audio. The caller has already selected the stream MIME. */
internal object MetadataBuilder {
    fun escape(text: String) = text.replace("&", "&amp;").replace("<", "&lt;")
        .replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&apos;")

    fun build(title: String, mediaUrl: String, mimeType: String): String {
        val name = escape(title)
        val url = escape(mediaUrl)
        val mime = escape(mimeType)
        return """
            <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
                <item id="1" parentID="0" restricted="1">
                    <dc:title>$name</dc:title>
                    <upnp:class>object.item.audioItem.musicTrack</upnp:class>
                    <res protocolInfo="http-get:*:$mime:*">$url</res>
                </item>
            </DIDL-Lite>
        """.trimIndent()
    }
}
