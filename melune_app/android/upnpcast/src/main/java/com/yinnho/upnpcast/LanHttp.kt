package com.yinnho.upnpcast

import okhttp3.Call
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.InetAddress
import java.net.Proxy

/** Cleartext is scoped to this route. Never resolve the alias through system DNS. */
object LanHttp {
    private const val ROUTE = "dlna.invalid"

    internal fun address(host: String): InetAddress? {
        val parts = host.split('.')
        if (parts.size != 4) return null
        val bytes = ByteArray(4)
        for ((i, part) in parts.withIndex()) {
            val n = part.toIntOrNull() ?: return null
            if (n !in 0..255 || part != n.toString()) return null
            bytes[i] = n.toByte()
        }
        return InetAddress.getByAddress(bytes).takeIf { it.isSiteLocalAddress || it.isLinkLocalAddress }
    }

    private data class PinnedDns(val address: InetAddress) : Dns {
        override fun lookup(hostname: String): List<InetAddress> {
            require(hostname == ROUTE)
            return listOf(address)
        }
    }

    fun isLan(url: HttpUrl): Boolean = address(url.host) != null

    fun newCall(client: OkHttpClient, request: Request): Call {
        val url = request.url
        val ip = requireNotNull(address(url.host))
        require(url.username.isEmpty() && url.password.isEmpty())
        val direct = client.newBuilder()
            .proxy(Proxy.NO_PROXY)
            .followRedirects(false)
            .followSslRedirects(false)
        if (url.isHttps) return direct.build().newCall(request)
        // Keep the renderer's original Host and request path on the wire. Distinct
        // pinned DNS instances also isolate pooled connections across devices.
        val routed = request.newBuilder()
            .url(url.newBuilder().host(ROUTE).build())
            .header("Host", if (url.port == 80) url.host else "${url.host}:${url.port}")
            .build()
        return direct.dns(PinnedDns(ip)).build().newCall(routed)
    }
}
