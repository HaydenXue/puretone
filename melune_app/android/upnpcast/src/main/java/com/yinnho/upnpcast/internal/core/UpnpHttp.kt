package com.yinnho.upnpcast.internal.core

import com.yinnho.upnpcast.LanHttp
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume

/** Only renderer descriptions and SOAP requests use this LAN-only client. */
internal object UpnpHttp {
    private const val MAX_XML_BYTES = 512L * 1024
    private val client = OkHttpClient.Builder()
        .connectTimeout(2, TimeUnit.SECONDS)
        .readTimeout(3, TimeUnit.SECONDS)
        .callTimeout(4, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .build()

    suspend fun get(url: String): String? = execute(Request.Builder().url(url))

    suspend fun postSoap(url: String, soapAction: String, body: String): String? =
        execute(
            Request.Builder().url(url)
                .header("SOAPAction", "\"$soapAction\"")
                .post(soapEnvelope(body).toRequestBody("text/xml; charset=utf-8".toMediaType())),
        )

    private suspend fun execute(builder: Request.Builder): String? = suspendCancellableCoroutine { result ->
        val request = builder.header("User-Agent", "UPnPCast/1.0").build()
        val call = LanHttp.newCall(client, request)
        // A completed scan must not keep sockets or description slots busy on the next scan.
        result.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = result.resume(null)

            override fun onResponse(call: Call, response: Response) {
                val xml = try {
                    response.use {
                        val body = it.body ?: return@use null
                        if (it.code != 200 || body.contentLength() > MAX_XML_BYTES ||
                            body.source().request(MAX_XML_BYTES + 1)
                        ) {
                            return@use null
                        }
                        body.string()
                    }
                } catch (_: IOException) {
                    null
                }
                result.resume(xml)
            }
        })
    }

    fun soapEnvelope(body: String): String = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
            <s:Body>
                $body
            </s:Body>
        </s:Envelope>
    """.trimIndent().trim()
}
