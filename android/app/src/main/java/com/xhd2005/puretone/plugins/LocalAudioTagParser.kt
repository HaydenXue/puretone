package com.xhd2005.puretone.plugins

import android.content.Context
import android.net.Uri
import java.io.BufferedInputStream
import java.io.InputStream
import java.nio.charset.Charset
import java.nio.charset.StandardCharsets

data class ExtractedAudioTags(
    val title: String = "",
    val artist: String = "",
    val album: String = "",
    val durationMs: Long = 0L,
) {
    fun hasAnyText(): Boolean = title.isNotBlank() || artist.isNotBlank() || album.isNotBlank()
}

/**
 * Pure-Kotlin, JVM-testable embedded audio metadata parser and charset cleaner.
 * Handles:
 * - GBK / GB18030 CJK tags mis-decoded as ISO-8859-1 (common in older MP3 ID3v1/v2.3 files)
 * - Direct ID3v2.2 / v2.3 / v2.4 header frame parsing (TIT2, TPE1, TPE2, TALB)
 * - Direct FLAC VORBIS_COMMENT block parsing (TITLE, ARTIST, ALBUMARTIST, ALBUM)
 * - Graceful merging with Android MediaStore + filename inference
 */
object LocalAudioTagParser {

    private val GB18030: Charset by lazy {
        runCatching { Charset.forName("GB18030") }
            .recoverCatching { Charset.forName("GBK") }
            .getOrDefault(StandardCharsets.UTF_8)
    }

    private val UNKNOWN_VALUES = setOf(
        "",
        "<unknown>",
        "unknown",
        "unknown artist",
        "unknown album",
        "未知歌手",
        "未知专辑",
        "未知艺术家",
        "null",
    )

    fun isUnknownTagValue(raw: String?): Boolean {
        val clean = raw?.trim().orEmpty()
        if (clean.isEmpty()) return true
        return clean.lowercase() in UNKNOWN_VALUES
    }

    fun containsCjk(text: String): Boolean {
        for (ch in text) {
            val code = ch.code
            if (code in 0x4E00..0x9FFF || code in 0x3400..0x4DBF || code in 0x3040..0x30FF || code in 0xAC00..0xD7AF) {
                return true
            }
        }
        return false
    }

    /**
     * Repairs classic MP3 ID3 Latin-1 mojibake where GBK/GB18030 bytes were read as ISO-8859-1.
     * Leaves valid ASCII, UTF-8 CJK, and European accented Latin strings untouched.
     */
    fun repairMojibake(raw: String?): String {
        val cleaned = raw?.replace("\u0000", "")?.trim().orEmpty()
        if (cleaned.isEmpty()) return ""
        if (containsCjk(cleaned)) return cleaned

        var highLatinCount = 0
        for (ch in cleaned) {
            val code = ch.code
            if (code > 0xFF) return cleaned
            if (code in 0x80..0xFF) highLatinCount += 1
        }
        if (highLatinCount < 2) return cleaned

        val rawBytes = cleaned.toByteArray(StandardCharsets.ISO_8859_1)
        val decoded = runCatching { String(rawBytes, GB18030).trim() }.getOrDefault("")
        if (decoded.isEmpty() || decoded.contains('\uFFFD')) return cleaned
        // Accept GB18030 repair only when it genuinely recovers CJK characters
        return if (containsCjk(decoded)) decoded else cleaned
    }

    fun parseFlacVorbisComments(input: InputStream): ExtractedAudioTags? {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 8192)
        val magic = ByteArray(4)
        if (!readFully(bis, magic) || String(magic, StandardCharsets.US_ASCII) != "fLaC") {
            return null
        }

        var blocksRead = 0
        while (blocksRead < 32) {
            blocksRead += 1
            val hdr = ByteArray(4)
            if (!readFully(bis, hdr)) break
            val isLast = (hdr[0].toInt() and 0x80) != 0
            val blockType = hdr[0].toInt() and 0x7F
            val length = ((hdr[1].toInt() and 0xFF) shl 16) or
                ((hdr[2].toInt() and 0xFF) shl 8) or
                (hdr[3].toInt() and 0xFF)

            if (blockType == 4 && length in 8..(2 * 1024 * 1024)) {
                val payload = ByteArray(length)
                if (!readFully(bis, payload)) return null
                return decodeVorbisCommentPayload(payload)
            } else {
                if (length > 0 && !skipFully(bis, length.toLong())) break
            }
            if (isLast) break
        }
        return null
    }

    private fun decodeVorbisCommentPayload(payload: ByteArray): ExtractedAudioTags? {
        var offset = 0
        if (payload.size < 8) return null
        val vendorLen = readLittleEndianInt(payload, offset)
        offset += 4
        if (vendorLen < 0 || offset + vendorLen + 4 > payload.size) return null
        offset += vendorLen

        val commentCount = readLittleEndianInt(payload, offset).coerceIn(0, 256)
        offset += 4

        var title = ""
        var artist = ""
        var albumArtist = ""
        var album = ""

        for (i in 0 until commentCount) {
            if (offset + 4 > payload.size) break
            val len = readLittleEndianInt(payload, offset)
            offset += 4
            if (len <= 0 || offset + len > payload.size) break
            val entry = String(payload, offset, len, StandardCharsets.UTF_8)
            offset += len
            val eq = entry.indexOf('=')
            if (eq <= 0) continue
            val key = entry.substring(0, eq).trim().uppercase()
            val value = repairMojibake(entry.substring(eq + 1))
            if (isUnknownTagValue(value)) continue
            when (key) {
                "TITLE" -> if (title.isEmpty()) title = value
                "ARTIST" -> artist = if (artist.isEmpty()) value else if (!artist.contains(value)) "$artist / $value" else artist
                "ALBUMARTIST", "ALBUM ARTIST" -> if (albumArtist.isEmpty()) albumArtist = value
                "ALBUM" -> if (album.isEmpty()) album = value
            }
        }

        val finalArtist = artist.ifEmpty { albumArtist }
        val result = ExtractedAudioTags(title = title, artist = finalArtist, album = album)
        return if (result.hasAnyText()) result else null
    }

    fun parseId3v2Frames(input: InputStream): ExtractedAudioTags? {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 8192)
        val header = ByteArray(10)
        if (!readFully(bis, header)) return null
        if (header[0] != 'I'.code.toByte() || header[1] != 'D'.code.toByte() || header[2] != '3'.code.toByte()) {
            return null
        }
        val majorVersion = header[3].toInt() and 0xFF
        if (majorVersion !in 2..4) return null
        val flags = header[5].toInt() and 0xFF
        val tagSize = ((header[6].toInt() and 0x7F) shl 21) or
            ((header[7].toInt() and 0x7F) shl 14) or
            ((header[8].toInt() and 0x7F) shl 7) or
            (header[9].toInt() and 0x7F)
        if (tagSize <= 0) return null

        val readLimit = tagSize.coerceAtMost(512 * 1024)
        val buf = ByteArray(readLimit)
        val actualLen = readUpTo(bis, buf)
        if (actualLen <= 0) return null

        var pos = 0
        // Skip extended header if present (v2.3 / v2.4)
        if ((flags and 0x40) != 0 && majorVersion >= 3 && pos + 4 <= actualLen) {
            val extSize = if (majorVersion == 4) {
                readSynchsafeInt(buf, pos)
            } else {
                readBigEndianInt(buf, pos) + 4
            }
            if (extSize in 4..(actualLen - pos)) {
                pos += extSize
            }
        }

        var title = ""
        var artist = ""
        var albumArtist = ""
        var album = ""

        val frameHeaderLen = if (majorVersion == 2) 6 else 10
        while (pos + frameHeaderLen <= actualLen) {
            if (buf[pos].toInt() == 0) break // padding
            val frameId: String
            val frameSize: Int
            if (majorVersion == 2) {
                frameId = String(buf, pos, 3, StandardCharsets.ISO_8859_1)
                frameSize = ((buf[pos + 3].toInt() and 0xFF) shl 16) or
                    ((buf[pos + 4].toInt() and 0xFF) shl 8) or
                    (buf[pos + 5].toInt() and 0xFF)
            } else {
                frameId = String(buf, pos, 4, StandardCharsets.ISO_8859_1)
                frameSize = if (majorVersion == 4) {
                    readSynchsafeInt(buf, pos + 4)
                } else {
                    readBigEndianInt(buf, pos + 4)
                }
            }
            pos += frameHeaderLen
            if (frameSize <= 0 || pos + frameSize > actualLen) break

            val normalizedId = when (frameId) {
                "TIT2", "TT2" -> "TITLE"
                "TPE1", "TP1" -> "ARTIST"
                "TPE2", "TP2" -> "ALBUMARTIST"
                "TALB", "TAL" -> "ALBUM"
                else -> ""
            }
            if (normalizedId.isNotEmpty() && frameSize > 1) {
                val decoded = decodeId3TextFrame(buf, pos, frameSize)
                if (!isUnknownTagValue(decoded)) {
                    when (normalizedId) {
                        "TITLE" -> if (title.isEmpty()) title = decoded
                        "ARTIST" -> if (artist.isEmpty()) artist = decoded
                        "ALBUMARTIST" -> if (albumArtist.isEmpty()) albumArtist = decoded
                        "ALBUM" -> if (album.isEmpty()) album = decoded
                    }
                }
            }
            pos += frameSize
            if (title.isNotEmpty() && artist.isNotEmpty() && album.isNotEmpty()) break
        }

        val finalArtist = artist.ifEmpty { albumArtist }
        val result = ExtractedAudioTags(title = title, artist = finalArtist, album = album)
        return if (result.hasAnyText()) result else null
    }

    private fun decodeId3TextFrame(buf: ByteArray, offset: Int, length: Int): String {
        if (length <= 1) return ""
        val encoding = buf[offset].toInt() and 0xFF
        val dataStart = offset + 1
        val dataLen = length - 1
        val raw = when (encoding) {
            0 -> {
                // ISO-8859-1 (often actually GBK/GB18030 in Chinese MP3 libraries)
                val latin = String(buf, dataStart, dataLen, StandardCharsets.ISO_8859_1)
                repairMojibake(latin)
            }
            1 -> runCatching { String(buf, dataStart, dataLen, StandardCharsets.UTF_16) }.getOrDefault("")
            2 -> runCatching { String(buf, dataStart, dataLen, StandardCharsets.UTF_16BE) }.getOrDefault("")
            3 -> String(buf, dataStart, dataLen, StandardCharsets.UTF_8)
            else -> repairMojibake(String(buf, dataStart, dataLen, StandardCharsets.ISO_8859_1))
        }
        return raw.replace("\u0000", " / ").trim().trim('/').trim()
    }

    /**
     * Decodes raw text bytes (e.g. sidecar `.lrc` files) supporting UTF-8 BOM, UTF-16 LE/BE,
     * valid UTF-8, and GB18030/GBK fallback cleanly with zero mojibake.
     */
    fun decodeTextBytesAuto(bytes: ByteArray): String {
        if (bytes.isEmpty()) return ""
        if (bytes.size >= 3 &&
            (bytes[0].toInt() and 0xFF) == 0xEF &&
            (bytes[1].toInt() and 0xFF) == 0xBB &&
            (bytes[2].toInt() and 0xFF) == 0xBF
        ) {
            return String(bytes, 3, bytes.size - 3, StandardCharsets.UTF_8).trim()
        }
        if (bytes.size >= 2) {
            val b0 = bytes[0].toInt() and 0xFF
            val b1 = bytes[1].toInt() and 0xFF
            if ((b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF)) {
                return runCatching { String(bytes, StandardCharsets.UTF_16).trim() }.getOrDefault("")
            }
        }
        val utf8 = String(bytes, StandardCharsets.UTF_8)
        if (!utf8.contains('\uFFFD')) {
            return utf8.trim()
        }
        val gb = runCatching { String(bytes, GB18030).trim() }.getOrDefault("")
        return if (gb.isNotEmpty() && !gb.contains('\uFFFD')) gb else utf8.trim()
    }

    /**
     * Extracts embedded lyrics from FLAC VORBIS_COMMENT (`LYRICS` / `UNSYNCEDLYRICS`) or
     * MP3 ID3v2 (`USLT` / `ULT` / `TXXX:LYRICS`), streaming cleanly past large `APIC` cover frames.
     */
    fun extractEmbeddedLyrics(input: InputStream, formatHint: String = ""): String {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 8192)
        bis.mark(16)
        val head = ByteArray(4)
        val n = bis.read(head)
        bis.reset()
        if (n < 3) return ""
        val upper = formatHint.uppercase()
        return when {
            head[0] == 'f'.code.toByte() && head[1] == 'L'.code.toByte() && head[2] == 'a'.code.toByte() ->
                parseFlacEmbeddedLyrics(bis)
            head[0] == 'I'.code.toByte() && head[1] == 'D'.code.toByte() && head[2] == '3'.code.toByte() ->
                parseId3v2EmbeddedLyrics(bis)
            upper == "FLAC" -> parseFlacEmbeddedLyrics(bis)
            upper == "MP3" -> parseId3v2EmbeddedLyrics(bis)
            else -> ""
        }
    }

    fun extractEmbeddedLyricsFromUri(context: Context, contentUri: String, formatHint: String = ""): String {
        val uri = runCatching { Uri.parse(contentUri) }.getOrNull() ?: return ""
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use { stream ->
                extractEmbeddedLyrics(stream, formatHint)
            }.orEmpty()
        }.getOrDefault("")
    }

    fun parseFlacEmbeddedLyrics(input: InputStream): String {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 8192)
        val magic = ByteArray(4)
        if (!readFully(bis, magic) || String(magic, StandardCharsets.US_ASCII) != "fLaC") {
            return ""
        }
        var blocksRead = 0
        while (blocksRead < 48) {
            blocksRead += 1
            val hdr = ByteArray(4)
            if (!readFully(bis, hdr)) break
            val isLast = (hdr[0].toInt() and 0x80) != 0
            val blockType = hdr[0].toInt() and 0x7F
            val length = ((hdr[1].toInt() and 0xFF) shl 16) or
                ((hdr[2].toInt() and 0xFF) shl 8) or
                (hdr[3].toInt() and 0xFF)

            if (blockType == 4 && length in 8..(4 * 1024 * 1024)) {
                val payload = ByteArray(length)
                if (!readFully(bis, payload)) return ""
                return decodeVorbisLyricsPayload(payload)
            } else {
                if (length > 0 && !skipFully(bis, length.toLong())) break
            }
            if (isLast) break
        }
        return ""
    }

    private fun decodeVorbisLyricsPayload(payload: ByteArray): String {
        var offset = 0
        if (payload.size < 8) return ""
        val vendorLen = readLittleEndianInt(payload, offset)
        offset += 4
        if (vendorLen < 0 || offset + vendorLen + 4 > payload.size) return ""
        offset += vendorLen
        val commentCount = readLittleEndianInt(payload, offset).coerceIn(0, 512)
        offset += 4
        var fallbackLyrics = ""
        for (i in 0 until commentCount) {
            if (offset + 4 > payload.size) break
            val len = readLittleEndianInt(payload, offset)
            offset += 4
            if (len <= 0 || offset + len > payload.size) break
            val entry = String(payload, offset, len, StandardCharsets.UTF_8)
            offset += len
            val eq = entry.indexOf('=')
            if (eq <= 0) continue
            val key = entry.substring(0, eq).trim().uppercase()
            if (key == "LYRICS" || key == "UNSYNCEDLYRICS" || key == "UNSYNCED LYRICS" || key == "SYNCEDLYRICS" || key == "LYRIC" || key == "USLT") {
                val value = entry.substring(eq + 1).replace("\u0000", "").trim()
                if (value.isNotEmpty()) {
                    // Prefer timestamped LRC if multiple lyrics tags exist
                    if (value.contains('[') && value.contains(']')) return value
                    if (fallbackLyrics.isEmpty()) fallbackLyrics = value
                }
            }
        }
        return fallbackLyrics
    }

    fun parseId3v2EmbeddedLyrics(input: InputStream): String {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 8192)
        val header = ByteArray(10)
        if (!readFully(bis, header)) return ""
        if (header[0] != 'I'.code.toByte() || header[1] != 'D'.code.toByte() || header[2] != '3'.code.toByte()) {
            return ""
        }
        val majorVersion = header[3].toInt() and 0xFF
        if (majorVersion !in 2..4) return ""
        val flags = header[5].toInt() and 0xFF
        val tagSize = ((header[6].toInt() and 0x7F) shl 21) or
            ((header[7].toInt() and 0x7F) shl 14) or
            ((header[8].toInt() and 0x7F) shl 7) or
            (header[9].toInt() and 0x7F)
        if (tagSize <= 0) return ""

        var remaining = tagSize.toLong()
        if ((flags and 0x40) != 0 && majorVersion >= 3 && remaining >= 4L) {
            val extLenBytes = ByteArray(4)
            if (!readFully(bis, extLenBytes)) return ""
            remaining -= 4L
            val extBody = if (majorVersion == 4) {
                (readSynchsafeInt(extLenBytes, 0) - 4).coerceAtLeast(0)
            } else {
                readBigEndianInt(extLenBytes, 0).coerceAtLeast(0)
            }
            if (extBody > 0 && extBody <= remaining) {
                if (!skipFully(bis, extBody.toLong())) return ""
                remaining -= extBody.toLong()
            }
        }

        val frameHeaderLen = if (majorVersion == 2) 6 else 10
        val fh = ByteArray(frameHeaderLen)
        var fallbackLyrics = ""

        while (remaining >= frameHeaderLen) {
            if (!readFully(bis, fh)) break
            remaining -= frameHeaderLen
            if (fh[0].toInt() == 0) break // padding
            val frameId: String
            val frameSize: Int
            if (majorVersion == 2) {
                frameId = String(fh, 0, 3, StandardCharsets.ISO_8859_1)
                frameSize = ((fh[3].toInt() and 0xFF) shl 16) or
                    ((fh[4].toInt() and 0xFF) shl 8) or
                    (fh[5].toInt() and 0xFF)
            } else {
                frameId = String(fh, 0, 4, StandardCharsets.ISO_8859_1)
                frameSize = if (majorVersion == 4) {
                    readSynchsafeInt(fh, 4)
                } else {
                    readBigEndianInt(fh, 4)
                }
            }
            if (frameSize <= 0 || frameSize.toLong() > remaining) break

            val isUslt = frameId == "USLT" || frameId == "ULT"
            val isTxxx = frameId == "TXXX" || frameId == "TXX"
            if ((isUslt || isTxxx) && frameSize <= 1024 * 1024) {
                val frameBytes = ByteArray(frameSize)
                if (!readFully(bis, frameBytes)) break
                remaining -= frameSize
                val extracted = if (isUslt) {
                    decodeId3UsltFrame(frameBytes)
                } else {
                    decodeId3TxxxLyricsFrame(frameBytes)
                }
                if (extracted.isNotEmpty()) {
                    if (extracted.contains('[') && extracted.contains(']')) return extracted
                    if (fallbackLyrics.isEmpty()) fallbackLyrics = extracted
                }
            } else {
                if (!skipFully(bis, frameSize.toLong())) break
                remaining -= frameSize
            }
        }
        return fallbackLyrics
    }

    private fun decodeId3UsltFrame(frame: ByteArray): String {
        if (frame.size <= 5) return ""
        val encoding = frame[0].toInt() and 0xFF
        // Bytes 1..3 are 3-char ISO-639-2 language code; byte 4+ is content descriptor + NUL + lyrics
        val isUtf16 = encoding == 1 || encoding == 2
        val textStart = skipNullTerminatedString(frame, 4, isUtf16)
        if (textStart >= frame.size) return ""
        return decodeId3PayloadWithEncoding(frame, textStart, frame.size - textStart, encoding)
    }

    private fun decodeId3TxxxLyricsFrame(frame: ByteArray): String {
        if (frame.size <= 2) return ""
        val encoding = frame[0].toInt() and 0xFF
        val isUtf16 = encoding == 1 || encoding == 2
        val valueStart = skipNullTerminatedString(frame, 1, isUtf16)
        if (valueStart <= 1 || valueStart >= frame.size) return ""
        val descEnd = (valueStart - if (isUtf16) 2 else 1).coerceAtLeast(1)
        val desc = decodeId3PayloadWithEncoding(frame, 1, descEnd - 1, encoding).uppercase()
        if (desc != "LYRICS" && desc != "UNSYNCEDLYRICS" && desc != "UNSYNCED LYRICS" && desc != "LYRIC") {
            return ""
        }
        return decodeId3PayloadWithEncoding(frame, valueStart, frame.size - valueStart, encoding)
    }

    private fun skipNullTerminatedString(buf: ByteArray, start: Int, isUtf16: Boolean): Int {
        var i = start
        if (isUtf16) {
            while (i + 1 < buf.size) {
                if (buf[i].toInt() == 0 && buf[i + 1].toInt() == 0) {
                    return i + 2
                }
                i += 2
            }
            return buf.size
        }
        while (i < buf.size) {
            if (buf[i].toInt() == 0) return i + 1
            i += 1
        }
        return buf.size
    }

    private fun decodeId3PayloadWithEncoding(buf: ByteArray, offset: Int, length: Int, encoding: Int): String {
        if (length <= 0 || offset >= buf.size) return ""
        val safeLen = length.coerceAtMost(buf.size - offset)
        val raw = when (encoding) {
            0 -> {
                val slice = buf.copyOfRange(offset, offset + safeLen)
                decodeTextBytesAuto(slice)
            }
            1 -> runCatching { String(buf, offset, safeLen, StandardCharsets.UTF_16) }.getOrDefault("")
            2 -> runCatching { String(buf, offset, safeLen, StandardCharsets.UTF_16BE) }.getOrDefault("")
            3 -> String(buf, offset, safeLen, StandardCharsets.UTF_8)
            else -> decodeTextBytesAuto(buf.copyOfRange(offset, offset + safeLen))
        }
        return raw.replace("\u0000", "").replace("\r\n", "\n").replace('\r', '\n').trim()
    }

    fun parseEmbeddedTagsFromUri(context: Context, contentUri: String, formatHint: String): ExtractedAudioTags? {
        val uri = runCatching { Uri.parse(contentUri) }.getOrNull() ?: return null
        val upper = formatHint.uppercase()
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use { stream ->
                val bis = BufferedInputStream(stream, 8192)
                bis.mark(16)
                val head = ByteArray(4)
                val n = bis.read(head)
                bis.reset()
                if (n < 3) return null
                when {
                    head[0] == 'f'.code.toByte() && head[1] == 'L'.code.toByte() && head[2] == 'a'.code.toByte() ->
                        parseFlacVorbisComments(bis)
                    head[0] == 'I'.code.toByte() && head[1] == 'D'.code.toByte() && head[2] == '3'.code.toByte() ->
                        parseId3v2Frames(bis)
                    upper == "FLAC" -> parseFlacVorbisComments(bis)
                    upper == "MP3" -> parseId3v2Frames(bis)
                    else -> null
                }
            }
        }.getOrNull()
    }

    fun mergeBestLocalTags(
        mediaStoreTitle: String,
        mediaStoreArtist: String,
        mediaStoreAlbum: String,
        embedded: ExtractedAudioTags?,
        displayName: String,
        inferredTitle: String,
        inferredArtist: String,
    ): ExtractedAudioTags {
        val baseNoExt = displayName.substringBeforeLast('.').trim()

        val cleanMsTitle = repairMojibake(mediaStoreTitle)
        val cleanMsArtist = repairMojibake(mediaStoreArtist)
        val cleanMsAlbum = repairMojibake(mediaStoreAlbum)

        val embTitle = repairMojibake(embedded?.title)
        val embArtist = repairMojibake(embedded?.artist)
        val embAlbum = repairMojibake(embedded?.album)

        val msTitleLooksFilename = cleanMsTitle.isEmpty() ||
            cleanMsTitle.equals(baseNoExt, ignoreCase = true) ||
            cleanMsTitle.equals(displayName, ignoreCase = true)

        val finalTitle = when {
            !isUnknownTagValue(embTitle) && !embTitle.equals(displayName, ignoreCase = true) -> embTitle
            !isUnknownTagValue(cleanMsTitle) && !msTitleLooksFilename -> cleanMsTitle
            inferredTitle.isNotEmpty() -> inferredTitle
            !isUnknownTagValue(cleanMsTitle) -> cleanMsTitle
            else -> baseNoExt.ifEmpty { "本地音频" }
        }

        val finalArtist = when {
            !isUnknownTagValue(embArtist) -> embArtist
            !isUnknownTagValue(cleanMsArtist) -> cleanMsArtist
            inferredArtist.isNotEmpty() -> inferredArtist
            else -> "未知歌手"
        }

        val finalAlbum = when {
            !isUnknownTagValue(embAlbum) -> embAlbum
            !isUnknownTagValue(cleanMsAlbum) -> cleanMsAlbum
            else -> ""
        }

        return ExtractedAudioTags(
            title = finalTitle,
            artist = finalArtist,
            album = finalAlbum,
            durationMs = embedded?.durationMs ?: 0L,
        )
    }

    /**
     * Pure-Kotlin binary embedded album cover extractor for MP3 (ID3v2 APIC / PIC)
     * and FLAC (METADATA_BLOCK_PICTURE). Used as a reliable fallback when Android
     * MediaMetadataRetriever fails on non-standard or large ID3v2/FLAC cover frames.
     */
    fun extractEmbeddedCoverBytes(input: InputStream, formatHint: String = ""): ByteArray? {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 16384)
        bis.mark(16)
        val probe = ByteArray(4)
        val n = readUpTo(bis, probe)
        bis.reset()
        if (n < 3) return null
        val hint = formatHint.lowercase()
        val isId3 = probe[0] == 'I'.code.toByte() && probe[1] == 'D'.code.toByte() && probe[2] == '3'.code.toByte()
        val isFlac = n >= 4 && String(probe, StandardCharsets.US_ASCII) == "fLaC"
        return when {
            isFlac -> parseFlacEmbeddedCover(bis)
            isId3 -> parseId3v2EmbeddedCover(bis)
            hint.contains("flac") -> parseFlacEmbeddedCover(bis)
            else -> parseId3v2EmbeddedCover(bis)
        }
    }

    fun extractEmbeddedCoverBytesFromUri(context: Context, contentUri: String, formatHint: String = ""): ByteArray? {
        if (contentUri.isBlank()) return null
        return runCatching {
            val uri = Uri.parse(contentUri)
            context.contentResolver.openInputStream(uri)?.use { stream ->
                extractEmbeddedCoverBytes(stream, formatHint)
            }
        }.getOrNull()
    }

    fun parseFlacEmbeddedCover(input: InputStream): ByteArray? {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 16384)
        val magic = ByteArray(4)
        if (!readFully(bis, magic) || String(magic, StandardCharsets.US_ASCII) != "fLaC") {
            return null
        }
        var fallbackPic: ByteArray? = null
        var blocksRead = 0
        while (blocksRead < 64) {
            blocksRead += 1
            val hdr = ByteArray(4)
            if (!readFully(bis, hdr)) break
            val isLast = (hdr[0].toInt() and 0x80) != 0
            val blockType = hdr[0].toInt() and 0x7F
            val length = ((hdr[1].toInt() and 0xFF) shl 16) or
                ((hdr[2].toInt() and 0xFF) shl 8) or
                (hdr[3].toInt() and 0xFF)

            if (blockType == 6 && length in 32..(12 * 1024 * 1024)) {
                val payload = ByteArray(length)
                if (!readFully(bis, payload)) break
                val parsed = decodeFlacPicturePayload(payload)
                if (parsed != null) {
                    val (picType, imgBytes) = parsed
                    if (picType == 3) return imgBytes // Front Cover
                    if (fallbackPic == null) fallbackPic = imgBytes
                }
            } else {
                if (length > 0 && !skipFully(bis, length.toLong())) break
            }
            if (isLast) break
        }
        return fallbackPic
    }

    private fun decodeFlacPicturePayload(payload: ByteArray): Pair<Int, ByteArray>? {
        if (payload.size < 32) return null
        var pos = 0
        val picType = readBigEndianInt(payload, pos)
        pos += 4
        val mimeLen = readBigEndianInt(payload, pos)
        pos += 4
        if (mimeLen < 0 || pos + mimeLen + 4 > payload.size) return null
        pos += mimeLen
        val descLen = readBigEndianInt(payload, pos)
        pos += 4
        if (descLen < 0 || pos + descLen + 20 > payload.size) return null
        pos += descLen
        // width(4) + height(4) + depth(4) + colors(4)
        pos += 16
        val dataLen = readBigEndianInt(payload, pos)
        pos += 4
        if (dataLen <= 64 || pos + dataLen > payload.size) return null
        val bytes = payload.copyOfRange(pos, pos + dataLen)
        return picType to bytes
    }

    fun parseId3v2EmbeddedCover(input: InputStream): ByteArray? {
        val bis = if (input is BufferedInputStream) input else BufferedInputStream(input, 16384)
        val header = ByteArray(10)
        if (!readFully(bis, header)) return null
        if (header[0] != 'I'.code.toByte() || header[1] != 'D'.code.toByte() || header[2] != '3'.code.toByte()) {
            return null
        }
        val majorVersion = header[3].toInt() and 0xFF
        if (majorVersion !in 2..4) return null
        val tagFlags = header[5].toInt() and 0xFF
        val tagUnsync = (tagFlags and 0x80) != 0
        val tagSize = ((header[6].toInt() and 0x7F) shl 21) or
            ((header[7].toInt() and 0x7F) shl 14) or
            ((header[8].toInt() and 0x7F) shl 7) or
            (header[9].toInt() and 0x7F)
        if (tagSize <= 0) return null

        val readLimit = tagSize.coerceAtMost(8 * 1024 * 1024)
        val rawBuf = ByteArray(readLimit)
        val rawLen = readUpTo(bis, rawBuf)
        if (rawLen <= 0) return null
        val buf = if (tagUnsync && majorVersion < 4) removeUnsync(rawBuf, rawLen) else rawBuf
        val actualLen = if (tagUnsync && majorVersion < 4) buf.size else rawLen

        var pos = 0
        if ((tagFlags and 0x40) != 0 && majorVersion >= 3 && pos + 4 <= actualLen) {
            val extSize = if (majorVersion == 4) {
                readSynchsafeInt(buf, pos)
            } else {
                readBigEndianInt(buf, pos) + 4
            }
            if (extSize in 4..(actualLen - pos)) {
                pos += extSize
            }
        }

        val frameHeaderLen = if (majorVersion == 2) 6 else 10
        var fallbackPic: ByteArray? = null
        while (pos + frameHeaderLen <= actualLen) {
            if (buf[pos].toInt() == 0) break
            val frameId: String
            val frameSize: Int
            var frameUnsync = false
            if (majorVersion == 2) {
                frameId = String(buf, pos, 3, StandardCharsets.ISO_8859_1)
                frameSize = ((buf[pos + 3].toInt() and 0xFF) shl 16) or
                    ((buf[pos + 4].toInt() and 0xFF) shl 8) or
                    (buf[pos + 5].toInt() and 0xFF)
            } else {
                frameId = String(buf, pos, 4, StandardCharsets.ISO_8859_1)
                val rawSize = if (majorVersion == 4) {
                    readSynchsafeInt(buf, pos + 4)
                } else {
                    readBigEndianInt(buf, pos + 4)
                }
                // Some v2.4 taggers mistakenly write non-synchsafe big-endian sizes on large APIC frames
                frameSize = if (majorVersion == 4 && (rawSize <= 0 || pos + frameHeaderLen + rawSize > actualLen)) {
                    val alt = readBigEndianInt(buf, pos + 4)
                    if (alt > 0 && pos + frameHeaderLen + alt <= actualLen) alt else rawSize
                } else {
                    rawSize
                }
                val frameFlagsLow = buf[pos + 9].toInt() and 0xFF
                if (majorVersion == 4 && (frameFlagsLow and 0x02) != 0) {
                    frameUnsync = true
                }
            }
            pos += frameHeaderLen
            if (frameSize <= 0 || pos + frameSize > actualLen) break

            if (frameId == "APIC" || frameId == "PIC") {
                val frameBytes = if (frameUnsync || (tagUnsync && majorVersion == 4)) {
                    removeUnsync(buf.copyOfRange(pos, pos + frameSize), frameSize)
                } else {
                    buf.copyOfRange(pos, pos + frameSize)
                }
                val parsed = decodeId3PictureFrame(frameBytes, isV22 = (frameId == "PIC"))
                if (parsed != null) {
                    val (picType, imgBytes) = parsed
                    if (picType == 3) return imgBytes // Front Cover
                    if (fallbackPic == null) fallbackPic = imgBytes
                }
            }
            pos += frameSize
        }
        return fallbackPic
    }

    private fun removeUnsync(src: ByteArray, len: Int): ByteArray {
        val out = ByteArray(len)
        var j = 0
        var i = 0
        while (i < len) {
            out[j++] = src[i]
            if (src[i] == 0xFF.toByte() && i + 1 < len && src[i + 1] == 0x00.toByte()) {
                i += 2
            } else {
                i += 1
            }
        }
        return out.copyOf(j)
    }

    private fun decodeId3PictureFrame(frame: ByteArray, isV22: Boolean): Pair<Int, ByteArray>? {
        if (frame.size < 16) return null
        val encoding = frame[0].toInt() and 0xFF
        var pos = 1
        if (isV22) {
            // 3-byte image format ("JPG", "PNG")
            pos += 3
            if (pos >= frame.size) return null
        } else {
            // Null-terminated MIME string (e.g. "image/jpeg\0")
            while (pos < frame.size && frame[pos].toInt() != 0) pos += 1
            if (pos >= frame.size) return null
            pos += 1 // skip NUL
        }
        if (pos >= frame.size) return null
        val picType = frame[pos].toInt() and 0xFF
        pos += 1
        // Null-terminated description (UTF-16 uses 2-byte 0x00 0x00 terminator)
        if (encoding == 1 || encoding == 2) {
            while (pos + 1 < frame.size && (frame[pos].toInt() != 0 || frame[pos + 1].toInt() != 0)) {
                pos += 2
            }
            pos += 2
        } else {
            while (pos < frame.size && frame[pos].toInt() != 0) pos += 1
            pos += 1
        }
        val imageStart = alignImageSignatureOffset(frame, pos.coerceAtMost(frame.size))
        if (imageStart < 0 || frame.size - imageStart <= 64) return null
        return picType to frame.copyOfRange(imageStart, frame.size)
    }

    private fun alignImageSignatureOffset(frame: ByteArray, start: Int): Int {
        if (start < frame.size - 4 && hasKnownImageMagic(frame, start)) return start
        val searchFrom = (start - 8).coerceAtLeast(4)
        val searchTo = (start + 96).coerceAtMost(frame.size - 4)
        for (i in searchFrom..searchTo) {
            if (hasKnownImageMagic(frame, i)) return i
        }
        return if (start < frame.size - 64) start else -1
    }

    private fun hasKnownImageMagic(b: ByteArray, i: Int): Boolean {
        if (i < 0 || i + 4 > b.size) return false
        val b0 = b[i].toInt() and 0xFF
        val b1 = b[i + 1].toInt() and 0xFF
        val b2 = b[i + 2].toInt() and 0xFF
        val b3 = b[i + 3].toInt() and 0xFF
        // JPEG: FF D8 FF
        if (b0 == 0xFF && b1 == 0xD8 && b2 == 0xFF) return true
        // PNG: 89 50 4E 47
        if (b0 == 0x89 && b1 == 0x50 && b2 == 0x4E && b3 == 0x47) return true
        // WebP: RIFF
        if (b0 == 0x52 && b1 == 0x49 && b2 == 0x46 && b3 == 0x46) return true
        return false
    }

    private fun readFully(input: InputStream, dst: ByteArray): Boolean {
        var offset = 0
        while (offset < dst.size) {
            val n = input.read(dst, offset, dst.size - offset)
            if (n <= 0) return false
            offset += n
        }
        return true
    }

    private fun readUpTo(input: InputStream, dst: ByteArray): Int {
        var offset = 0
        while (offset < dst.size) {
            val n = input.read(dst, offset, dst.size - offset)
            if (n <= 0) break
            offset += n
        }
        return offset
    }

    private fun skipFully(input: InputStream, bytes: Long): Boolean {
        var rem = bytes
        while (rem > 0) {
            val skipped = input.skip(rem)
            if (skipped > 0) {
                rem -= skipped
            } else {
                if (input.read() < 0) return false
                rem -= 1
            }
        }
        return true
    }

    private fun readLittleEndianInt(buf: ByteArray, offset: Int): Int {
        return (buf[offset].toInt() and 0xFF) or
            ((buf[offset + 1].toInt() and 0xFF) shl 8) or
            ((buf[offset + 2].toInt() and 0xFF) shl 16) or
            ((buf[offset + 3].toInt() and 0xFF) shl 24)
    }

    private fun readBigEndianInt(buf: ByteArray, offset: Int): Int {
        return ((buf[offset].toInt() and 0xFF) shl 24) or
            ((buf[offset + 1].toInt() and 0xFF) shl 16) or
            ((buf[offset + 2].toInt() and 0xFF) shl 8) or
            (buf[offset + 3].toInt() and 0xFF)
    }

    private fun readSynchsafeInt(buf: ByteArray, offset: Int): Int {
        return ((buf[offset].toInt() and 0x7F) shl 21) or
            ((buf[offset + 1].toInt() and 0x7F) shl 14) or
            ((buf[offset + 2].toInt() and 0x7F) shl 7) or
            (buf[offset + 3].toInt() and 0x7F)
    }
}
