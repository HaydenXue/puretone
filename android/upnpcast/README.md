# UPnPCast audio transport

Derived from [yinnho/UPnPCast](https://github.com/yinnho/UPnPCast) v1.3.0. The original MIT notice is in [LICENSE](LICENSE).

This internal Android module implements direct HTTP(S) audio playback. It exposes device discovery, AVTransport commands, volume control, and fresh position and transport readings. The playback service owns the session and queue. No local file server or media scanner is included.

- SSDP uses CRLF and an ephemeral socket per search. Explicit unicast searches accept replies only from the requested private IPv4 addresses.
- Description and SOAP endpoints stay on the responding host. The cleartext route pins a private or link-local address, keeps the original Host header, and disables proxies and redirects.
- The XML declaration starts at byte zero. SOAP actions use the advertised service version. A SOAP fault fails the request even when the HTTP status is successful.

Run `./gradlew :upnpcast:testDebugUnitTest` from the Android directory.
