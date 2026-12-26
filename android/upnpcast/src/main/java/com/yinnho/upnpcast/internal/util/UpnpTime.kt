package com.yinnho.upnpcast.internal.util

import java.util.Locale

/**
 * DLNA time format conversions (HH:MM:SS ↔ milliseconds)
 */
internal object UpnpTime {

    private val time = Regex("""(\d{1,9}):([0-5]\d):([0-5]\d)(?:\.(\d+))?""")

    fun parseToMs(timeString: String): Long? {
        val match = time.matchEntire(timeString.trim()) ?: return null
        val (hours, minutes, seconds, fraction) = match.destructured
        return (hours.toLong() * 3600 + minutes.toLong() * 60 + seconds.toLong()) * 1000 +
            fraction.take(3).padEnd(3, '0').toLong()
    }

    fun format(positionMs: Long): String {
        val totalSeconds = positionMs / 1000
        val hours = totalSeconds / 3600
        val minutes = (totalSeconds % 3600) / 60
        val seconds = totalSeconds % 60
        return String.format(Locale.ROOT, "%02d:%02d:%02d", hours, minutes, seconds)
    }
}
