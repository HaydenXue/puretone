package com.yinnho.upnpcast.internal.util

/**
 * Minimal regex-based extraction of values from SOAP action responses
 */
internal object SoapXml {

    private val fault = Regex("""<(?:[\w.-]+:)?Fault(?:[\s/>])""")

    fun isFault(response: String) = fault.containsMatchIn(response)

    private val values = listOf(
        "CurrentTransportState", "RelTime", "AbsTime", "TrackDuration", "CurrentVolume",
    ).associateWith { name ->
        Regex("""<(?:[\w.-]+:)?$name(?:\s[^>]*)?>\s*([^<]*?)\s*</(?:[\w.-]+:)?$name\s*>""")
    }

    fun extractValue(response: String, tagName: String): String? =
        values[tagName]?.find(response)?.groupValues?.get(1)?.trim()

    fun parsePositionInfo(response: String): Pair<Long, Long>? {
        val current = extractValue(response, "RelTime")?.let(UpnpTime::parseToMs)
            ?: extractValue(response, "AbsTime")?.let(UpnpTime::parseToMs)
            ?: return null
        val duration = extractValue(response, "TrackDuration")?.let(UpnpTime::parseToMs) ?: 0L
        return current to duration
    }

    fun parseVolume(response: String): Int? =
        extractValue(response, "CurrentVolume")?.toIntOrNull()
}
