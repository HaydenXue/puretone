# UPnPCast (vendored, patched)

Source vendored from [`yinnho/UPnPCast`](https://github.com/yinnho/UPnPCast) `v1.3.0` (MIT, see `LICENSE`).
MELUNE keeps a local Android library module so the offline build and these protocol fixes remain deterministic:

- SSDP M-SEARCH uses CRLF line endings (strict renderers that require CRLF ignore LF-only requests).
- SOAP envelopes are trimmed so the `<?xml ...?>` declaration starts at byte 0.
- `search()` clears stale discovery caches, holds `MulticastLock` only during discovery, and supports unicast M-SEARCH fallback for AP multicast isolation.
- DIDL-Lite `detectMimeType()` recognises FLAC / M4A / AAC / OGG / WAV URLs instead of defaulting them to video/mp4.
