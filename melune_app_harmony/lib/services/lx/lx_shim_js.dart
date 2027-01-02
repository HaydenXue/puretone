/// 洛雪（LX）自定义源 API 的 JS 兼容层。
///
/// 这段脚本被注进鸿蒙侧隐藏 Web 沙箱里，先于用户音源脚本执行：
/// 它把 `lx.request / lx.on / lx.send / lx.utils` 补齐，再提供一个
/// `window.__lxHost` 给 Dart 侧调用（Dart 通过 ArkTS 的 runJavaScriptExt 唤醒）。
///
/// 约定：
/// - Dart → JS：`__lxHost.load(code)` 装载音源脚本；`__lxHost.request(callId, action, infoJson)`
///   发一条 request 事件，拿到脚本的应答后用 `meluneLx.result(callId, json)` 回传。
/// - JS → ArkTS：`meluneLx.http(...)` 发网络请求，结果异步从 `window.__lxHttpDone` 回来。
library;

const String kLxShimScript = r'''
(function () {
  if (window.__lxHost && window.__lxHost.__v === 2) { return 'already'; }

  var EVENT_NAMES = {
    request: 'request',
    inited: 'inited',
    updateAlert: 'updateAlert',
    musicUrl: 'musicUrl',
    lyric: 'lyric',
    pic: 'pic'
  };

  // ---------------- 字节 / 编码工具 ----------------
  function utf8ToBytes(str) {
    var out = [];
    for (var i = 0; i < str.length; i++) {
      var c = str.charCodeAt(i);
      if (c < 0x80) { out.push(c); }
      else if (c < 0x800) { out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f)); }
      else if (c >= 0xd800 && c <= 0xdbff) {
        var c2 = str.charCodeAt(++i);
        var cp = 0x10000 + ((c - 0xd800) << 10) + (c2 - 0xdc00);
        out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
      } else { out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f)); }
    }
    return new Uint8Array(out);
  }

  function utf8Decode(bytes) {
    var out = '';
    var i = 0;
    while (i < bytes.length) {
      var b = bytes[i++];
      if (b < 0x80) { out += String.fromCharCode(b); }
      else if (b < 0xe0) { out += String.fromCharCode(((b & 0x1f) << 6) | (bytes[i++] & 0x3f)); }
      else if (b < 0xf0) {
        out += String.fromCharCode(((b & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f));
      } else {
        var cp = ((b & 0x07) << 18) | ((bytes[i++] & 0x3f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f);
        cp -= 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
      }
    }
    return out;
  }

  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function bytesToB64(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0, c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out += B64[a >> 2];
      out += B64[((a & 3) << 4) | (b >> 4)];
      out += i + 1 < bytes.length ? B64[((b & 15) << 2) | (c >> 6)] : '=';
      out += i + 2 < bytes.length ? B64[c & 63] : '=';
    }
    return out;
  }

  function b64ToBytes(str) {
    str = String(str).replace(/[^A-Za-z0-9+/=]/g, '');
    var out = [];
    for (var i = 0; i < str.length; i += 4) {
      var c1 = B64.indexOf(str[i]), c2 = B64.indexOf(str[i + 1]);
      var c3 = str[i + 2] === '=' ? -1 : B64.indexOf(str[i + 2]);
      var c4 = str[i + 3] === '=' ? -1 : B64.indexOf(str[i + 3]);
      out.push((c1 << 2) | (c2 >> 4));
      if (c3 >= 0) { out.push(((c2 & 15) << 4) | (c3 >> 2)); }
      if (c4 >= 0) { out.push(((c3 & 3) << 6) | c4); }
    }
    return new Uint8Array(out);
  }

  function hexToBytes(str) {
    str = String(str);
    var out = [];
    for (var i = 0; i < str.length; i += 2) { out.push(parseInt(str.substr(i, 2), 16)); }
    return new Uint8Array(out);
  }

  function bytesToHex(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) { s += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16); }
    return s;
  }

  // 让 Uint8Array 像 Node Buffer 一样能 .toString('hex'|'base64'|'utf8')
  function asBuffer(u8) {
    var b = u8 instanceof Uint8Array ? u8 : new Uint8Array(u8);
    if (!b.__bufferPatched) {
      b.__bufferPatched = true;
      Object.defineProperty(b, 'toString', {
        value: function (enc) {
          enc = (enc || 'utf8').toLowerCase();
          if (enc === 'hex') { return bytesToHex(b); }
          if (enc === 'base64') { return bytesToB64(b); }
          if (enc === 'binary' || enc === 'latin1') {
            var s = '';
            for (var i = 0; i < b.length; i++) { s += String.fromCharCode(b[i]); }
            return s;
          }
          return utf8Decode(b);
        },
        enumerable: false
      });
    }
    return b;
  }

  var buffer = {
    from: function (data, enc) {
      if (typeof data === 'string') {
        if (enc === 'hex') { return asBuffer(hexToBytes(data)); }
        if (enc === 'base64') { return asBuffer(b64ToBytes(data)); }
        return asBuffer(utf8ToBytes(data));
      }
      if (data instanceof ArrayBuffer) { return asBuffer(new Uint8Array(data)); }
      if (Array.isArray(data)) { return asBuffer(new Uint8Array(data)); }
      return asBuffer(data);
    },
    buf2hex: function (b) { return bytesToHex(b); },
    buf2str: function (b) { return utf8Decode(b); }
  };

  // ---------------- md5 / sha1 ----------------
  function md5(str) {
    var bytes = typeof str === 'string' ? utf8ToBytes(str) : str;
    var len = bytes.length;
    var nBlocks = ((len + 8) >> 6) + 1;
    var words = new Int32Array(nBlocks * 16);
    for (var i = 0; i < len; i++) { words[i >> 2] |= bytes[i] << ((i % 4) * 8); }
    words[len >> 2] |= 0x80 << ((len % 4) * 8);
    words[nBlocks * 16 - 2] = len * 8;

    var a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
    var S = [7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
      5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
      4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
      6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21];
    var K = [];
    for (var k = 0; k < 64; k++) { K[k] = (Math.floor(Math.abs(Math.sin(k + 1)) * 4294967296)) | 0; }

    for (var blk = 0; blk < nBlocks; blk++) {
      var off = blk * 16;
      var A = a0, B = b0, C = c0, D = d0;
      for (var j = 0; j < 64; j++) {
        var F, g;
        if (j < 16) { F = (B & C) | (~B & D); g = j; }
        else if (j < 32) { F = (D & B) | (~D & C); g = (5 * j + 1) % 16; }
        else if (j < 48) { F = B ^ C ^ D; g = (3 * j + 5) % 16; }
        else { F = C ^ (B | ~D); g = (7 * j) % 16; }
        F = (F + A + K[j] + words[off + g]) | 0;
        A = D; D = C; C = B;
        B = (B + ((F << S[j]) | (F >>> (32 - S[j])))) | 0;
      }
      a0 = (a0 + A) | 0; b0 = (b0 + B) | 0; c0 = (c0 + C) | 0; d0 = (d0 + D) | 0;
    }

    var out = new Uint8Array(16);
    var vals = [a0, b0, c0, d0];
    for (var vi = 0; vi < 4; vi++) {
      for (var bi = 0; bi < 4; bi++) { out[vi * 4 + bi] = (vals[vi] >> (bi * 8)) & 0xff; }
    }
    return bytesToHex(out);
  }

  function sha1(str) {
    var bytes = typeof str === 'string' ? utf8ToBytes(str) : str;
    var len = bytes.length;
    var nBlocks = ((len + 8) >> 6) + 1;
    var words = new Int32Array(nBlocks * 16);
    for (var i = 0; i < len; i++) { words[i >> 2] |= bytes[i] << ((i % 4) * 8); }
    words[len >> 2] |= 0x80 << ((len % 4) * 8);
    words[nBlocks * 16 - 2] = len * 8;
    var H = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0];
    for (var blk = 0; blk < nBlocks; blk++) {
      var w = [];
      for (var t = 0; t < 16; t++) { w[t] = words[blk * 16 + t] | 0; }
      for (var t2 = 16; t2 < 80; t2++) {
        var x = w[t2 - 3] ^ w[t2 - 8] ^ w[t2 - 14] ^ w[t2 - 16];
        w[t2] = ((x << 1) | (x >>> 31)) | 0;
      }
      var a = H[0], b = H[1], c = H[2], d = H[3], e = H[4];
      for (var s = 0; s < 80; s++) {
        var f, kk;
        if (s < 20) { f = (b & c) | (~b & d); kk = 0x5a827999; }
        else if (s < 40) { f = b ^ c ^ d; kk = 0x6ed9eba1; }
        else if (s < 60) { f = (b & c) | (b & d) | (c & d); kk = 0x8f1bbcdc; }
        else { f = b ^ c ^ d; kk = 0xca62c1d6; }
        var tmp = (((a << 5) | (a >>> 27)) + f + e + kk + w[s]) | 0;
        e = d; d = c; c = ((b << 30) | (b >>> 2)) | 0; b = a; a = tmp;
      }
      H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0;
      H[3] = (H[3] + d) | 0; H[4] = (H[4] + e) | 0;
    }
    var out = new Uint8Array(20);
    for (var hi = 0; hi < 5; hi++) {
      for (var bi2 = 0; bi2 < 4; bi2++) { out[hi * 4 + bi2] = (H[hi] >> (24 - bi2 * 8)) & 0xff; }
    }
    return bytesToHex(out);
  }

  // ---------------- AES（CBC / ECB，PKCS7） ----------------
  var SBOX = null, INV_SBOX = null;
  function initAesTables() {
    if (SBOX) { return; }
    SBOX = new Uint8Array(256); INV_SBOX = new Uint8Array(256);
    var p = 1, q = 1;
    do {
      p = (p ^ (p << 1) ^ (p & 0x80 ? 0x1b : 0)) & 0xff;
      q ^= q << 1; q ^= q << 2; q ^= q << 4; q &= 0xff;
      if (q & 0x80) { q ^= 0x09; }
      SBOX[p] = (q ^ ((q << 1) | (q >>> 7)) ^ ((q << 2) | (q >>> 6)) ^ ((q << 3) | (q >>> 5)) ^ ((q << 4) | (q >>> 4)) ^ 0x63) & 0xff;
    } while (p !== 1);
    SBOX[0] = 0x63;
    for (var i = 0; i < 256; i++) { INV_SBOX[SBOX[i]] = i; }
  }

  function xtime(x) { return ((x << 1) ^ (x & 0x80 ? 0x1b : 0)) & 0xff; }
  function mul(a, b) {
    var r = 0;
    while (b) { if (b & 1) { r ^= a; } a = xtime(a); b >>= 1; }
    return r & 0xff;
  }

  function expandKey(key) {
    initAesTables();
    var nk = key.length / 4, nr = nk + 6;
    var w = [];
    for (var i = 0; i < nk; i++) {
      w.push([key[i * 4], key[i * 4 + 1], key[i * 4 + 2], key[i * 4 + 3]]);
    }
    var rcon = 1;
    for (var j = nk; j < 4 * (nr + 1); j++) {
      var t = w[j - 1].slice();
      if (j % nk === 0) {
        t = [t[1], t[2], t[3], t[0]];
        for (var s = 0; s < 4; s++) { t[s] = SBOX[t[s]]; }
        t[0] ^= rcon;
        rcon = xtime(rcon);
      } else if (nk > 6 && j % nk === 4) {
        for (var s2 = 0; s2 < 4; s2++) { t[s2] = SBOX[t[s2]]; }
      }
      w.push([w[j - nk][0] ^ t[0], w[j - nk][1] ^ t[1], w[j - nk][2] ^ t[2], w[j - nk][3] ^ t[3]]);
    }
    return { w: w, nr: nr };
  }

  function addRoundKey(state, w, r) {
    for (var k = 0; k < 16; k++) { state[k] ^= w[r * 4 + (k >> 2)][k % 4]; }
  }

  function subBytes(state) {
    for (var i = 0; i < 16; i++) { state[i] = SBOX[state[i]]; }
  }

  function invSubBytes(state) {
    for (var i = 0; i < 16; i++) { state[i] = INV_SBOX[state[i]]; }
  }

  function shiftRows(state) {
    var t = state.slice();
    state[1] = t[5]; state[5] = t[9]; state[9] = t[13]; state[13] = t[1];
    state[2] = t[10]; state[6] = t[14]; state[10] = t[2]; state[14] = t[6];
    state[3] = t[15]; state[7] = t[3]; state[11] = t[7]; state[15] = t[11];
  }

  function invShiftRows(state) {
    var t = state.slice();
    state[1] = t[13]; state[5] = t[1]; state[9] = t[5]; state[13] = t[9];
    state[2] = t[10]; state[6] = t[14]; state[10] = t[2]; state[14] = t[6];
    state[3] = t[7]; state[7] = t[11]; state[11] = t[15]; state[15] = t[3];
  }

  function mixColumns(state) {
    for (var c = 0; c < 4; c++) {
      var a0 = state[c * 4], a1 = state[c * 4 + 1], a2 = state[c * 4 + 2], a3 = state[c * 4 + 3];
      state[c * 4] = mul(a0, 2) ^ mul(a1, 3) ^ a2 ^ a3;
      state[c * 4 + 1] = a0 ^ mul(a1, 2) ^ mul(a2, 3) ^ a3;
      state[c * 4 + 2] = a0 ^ a1 ^ mul(a2, 2) ^ mul(a3, 3);
      state[c * 4 + 3] = mul(a0, 3) ^ a1 ^ a2 ^ mul(a3, 2);
    }
  }

  function invMixColumns(state) {
    for (var c = 0; c < 4; c++) {
      var a0 = state[c * 4], a1 = state[c * 4 + 1], a2 = state[c * 4 + 2], a3 = state[c * 4 + 3];
      state[c * 4] = mul(a0, 14) ^ mul(a1, 11) ^ mul(a2, 13) ^ mul(a3, 9);
      state[c * 4 + 1] = mul(a0, 9) ^ mul(a1, 14) ^ mul(a2, 11) ^ mul(a3, 13);
      state[c * 4 + 2] = mul(a0, 13) ^ mul(a1, 9) ^ mul(a2, 14) ^ mul(a3, 11);
      state[c * 4 + 3] = mul(a0, 11) ^ mul(a1, 13) ^ mul(a2, 9) ^ mul(a3, 14);
    }
  }

  function encBlock(state, ks) {
    var nr = ks.nr, w = ks.w;
    addRoundKey(state, w, 0);
    for (var r = 1; r < nr; r++) {
      subBytes(state); shiftRows(state); mixColumns(state); addRoundKey(state, w, r);
    }
    subBytes(state); shiftRows(state); addRoundKey(state, w, nr);
    return state;
  }

  function decBlock(state, ks) {
    var nr = ks.nr, w = ks.w;
    addRoundKey(state, w, nr);
    for (var r = nr - 1; r > 0; r--) {
      invShiftRows(state); invSubBytes(state); addRoundKey(state, w, r); invMixColumns(state);
    }
    invShiftRows(state); invSubBytes(state); addRoundKey(state, w, 0);
    return state;
  }

  function pkcs7Pad(bytes) {
    var pad = 16 - (bytes.length % 16);
    var out = new Uint8Array(bytes.length + pad);
    out.set(bytes);
    for (var i = 0; i < pad; i++) { out[bytes.length + i] = pad; }
    return out;
  }

  function pkcs7Unpad(bytes) {
    var pad = bytes[bytes.length - 1];
    if (pad < 1 || pad > 16) { return bytes; }
    return bytes.slice(0, bytes.length - pad);
  }

  function aesEncrypt(data, mode, key, iv) {
    initAesTables();
    var isEcb = /ecb/i.test(String(mode || ''));
    var bytes = typeof data === 'string' ? utf8ToBytes(data) : data;
    var keyBytes = typeof key === 'string' ? utf8ToBytes(key) : key;
    if (keyBytes.length !== 16 && keyBytes.length !== 24 && keyBytes.length !== 32) {
      keyBytes = utf8ToBytes(bytesToHex(keyBytes).substr(0, 32));
    }
    var ivBytes = iv ? (typeof iv === 'string' ? utf8ToBytes(iv) : iv) : new Uint8Array(16);
    var padded = pkcs7Pad(bytes);
    var ks = expandKey(keyBytes);
    var out = new Uint8Array(padded.length);
    var prev = ivBytes;
    for (var off = 0; off < padded.length; off += 16) {
      var block = new Uint8Array(16);
      for (var i = 0; i < 16; i++) {
        block[i] = isEcb ? padded[off + i] : (padded[off + i] ^ prev[i]);
      }
      block = encBlock(block, ks);
      out.set(block, off);
      prev = block;
    }
    return asBuffer(out);
  }

  function aesDecrypt(data, mode, key, iv) {
    initAesTables();
    var isEcb = /ecb/i.test(String(mode || ''));
    var bytes = typeof data === 'string' ? utf8ToBytes(data) : data;
    var keyBytes = typeof key === 'string' ? utf8ToBytes(key) : key;
    var ivBytes = iv ? (typeof iv === 'string' ? utf8ToBytes(iv) : iv) : new Uint8Array(16);
    var ks = expandKey(keyBytes);
    var out = new Uint8Array(bytes.length);
    var prev = ivBytes;
    for (var off = 0; off < bytes.length; off += 16) {
      var block = bytes.slice(off, off + 16);
      var cipher = block.slice();
      var plain = decBlock(block, ks);
      if (isEcb) { out.set(plain, off); }
      else {
        for (var i = 0; i < 16; i++) { out[off + i] = plain[i] ^ prev[i]; }
        prev = cipher;
      }
    }
    return asBuffer(pkcs7Unpad(out));
  }

  // ---------------- RSA（PKCS#1 v1.5） ----------------
  function derReadElement(der, pos) {
    var tag = der[pos];
    var len = der[pos + 1];
    var p = pos + 2;
    if (len & 0x80) {
      var n = len & 0x7f;
      len = 0;
      for (var i = 0; i < n; i++) { len = (len << 8) | der[p + i]; }
      p += n;
    }
    return { tag: tag, start: p, len: len, next: p + len };
  }

  function bytesToBigInt(bytes) {
    var hex = bytesToHex(bytes);
    if (!hex) { return BigInt(0); }
    return BigInt('0x' + hex);
  }

  function bigIntToBytes(value, size) {
    var hex = value.toString(16);
    if (hex.length % 2) { hex = '0' + hex; }
    var bytes = hexToBytes(hex);
    if (!size || bytes.length === size) { return bytes; }
    var out = new Uint8Array(size);
    if (bytes.length > size) { out.set(bytes.subarray(bytes.length - size)); }
    else { out.set(bytes, size - bytes.length); }
    return out;
  }

  function modPow(base, exp, mod) {
    var result = BigInt(1);
    var b = base % mod;
    var e = exp;
    while (e > BigInt(0)) {
      if (e & BigInt(1)) { result = (result * b) % mod; }
      b = (b * b) % mod;
      e = e >> BigInt(1);
    }
    return result;
  }

  /// 洛雪 `lx.utils.crypto.rsaEncrypt(buffer, publicKeyBase64)`。
  /// 兼容两种公钥：PKCS#1 `RSAPublicKey`（SEQUENCE{模数,指数}）与
  /// X.509 `SubjectPublicKeyInfo`（SEQUENCE{算法,BIT STRING}）。
  function rsaParseKey(der) {
    if (der.length === 0 || der[0] !== 0x30) {
      throw new Error('rsaEncrypt: 公钥既不是 base64 也不是 PEM');
    }
    var seq = derReadElement(der, 0);
    var first = derReadElement(der, seq.start);
    if (first.tag === 0x03) {
      // BIT STRING：首字节是未用位数，后面才是 RSAPublicKey
      var inner = der.subarray(first.start + 1, first.start + first.len);
      return rsaParseKey(inner);
    }
    if (first.tag === 0x30) {
      // 算法标识后面跟 BIT STRING
      var bits = derReadElement(der, first.next);
      var inner2 = der.subarray(bits.start + 1, bits.start + bits.len);
      return rsaParseKey(inner2);
    }
    var m = first;
    var e = derReadElement(der, m.next);
    return {
      n: bytesToBigInt(der.subarray(m.start, m.start + m.len)),
      e: bytesToBigInt(der.subarray(e.start, e.start + e.len))
    };
  }

  function rsaEncrypt(data, key) {
    var keyStr = String(key || '').replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
    var der = b64ToBytes(keyStr);
    var parsed = rsaParseKey(der);
    var n = parsed.n, exp = parsed.e;
    var msg = typeof data === 'string' ? utf8ToBytes(data) : data;
    var k = Math.ceil(n.toString(2).length / 8);
    var psLen = k - 3 - msg.length;
    if (psLen < 8) { throw new Error('rsaEncrypt: 明文过长'); }
    var em = new Uint8Array(k);
    em[1] = 0x02;
    var rnd = randomBytes(psLen);
    for (var i = 0; i < psLen; i++) { em[2 + i] = (rnd[i] % 255) + 1; }
    em.set(msg, 2 + psLen + 1);
    var c = modPow(bytesToBigInt(em), exp, n);
    return asBuffer(bigIntToBytes(c, k));
  }

  function randomBytes(size) {
    var out = new Uint8Array(size);
    if (window.crypto && window.crypto.getRandomValues) { window.crypto.getRandomValues(out); }
    else { for (var i = 0; i < size; i++) { out[i] = Math.floor(Math.random() * 256); } }
    return asBuffer(out);
  }

  var utils = {
    buffer: buffer,
    crypto: {
      md5: md5,
      sha1: sha1,
      randomBytes: randomBytes,
      aesEncrypt: aesEncrypt,
      aesDecrypt: aesDecrypt,
      rsaEncrypt: rsaEncrypt
    },
    str2b64: function (s) { return bytesToB64(utf8ToBytes(String(s))); },
    b64Decode: function (s) { return utf8Decode(b64ToBytes(String(s))); }
  };

  // ---------------- LX 事件总线 ----------------
  var listeners = {};
  var initedPayload = null;
  var pendingRequests = {};
  var requestSeq = 0;

  function on(event, handler) {
    if (!listeners[event]) { listeners[event] = []; }
    listeners[event].push(handler);
  }

  function emit(event, data) {
    var out = [];
    var arr = listeners[event];
    if (!arr) { return out; }
    for (var i = 0; i < arr.length; i++) {
      try {
        out.push(arr[i](data, EVENT_NAMES));
      } catch (e) {
        try { meluneLx.log('error', 'listener ' + event + ' threw ' + e); } catch (e2) {}
      }
    }
    return out;
  }

  function send(event, data) {
    if (event === EVENT_NAMES.inited) {
      initedPayload = data;
      try { meluneLx.log('info', 'source inited: ' + JSON.stringify(data)); } catch (e) {}
      // 异步 inited（真实社区源大多先 await 远程信息再上报）立刻回给 Dart
      try { meluneLx.result('inited', JSON.stringify({ ok: true, inited: data })); } catch (e) {}
      return;
    }
    // musicUrl / lyric / pic 等应答：找到等待中的那条 request，回给 Dart
    var key = data && data.action ? String(data.action) : '';
    var waiter = pendingRequests[key];
    if (waiter) {
      delete pendingRequests[key];
      try { meluneLx.result(waiter, JSON.stringify(data)); } catch (e) {}
      return;
    }
    emit(event, data);
  }

  var lx = {
    EVENT_NAMES: EVENT_NAMES,
    version: '2.0.0',
    env: 'mobile',
    currentScriptInfo: { name: '', description: '', version: '', author: '', homepage: '', rawScript: '' },
    request: function (url, options, callback) {
      if (typeof options === 'function') { callback = options; options = {}; }
      hostHttp(url, options || {}, callback || function () {});
    },
    on: on,
    send: send,
    utils: utils
  };

  window.lx = lx;
  window.globalThis.lx = lx;

  // ---------------- 给 Dart 的入口 ----------------
  window.__lxHost = {
    __v: 2,
    load: function (code, scriptInfoJson) {
      try {
        // 同一个沙箱页面里换脚本时，先把上一份脚本的事件监听清干净，
        // 否则旧源也会应答新请求，出现「A 源问出 B 源结果」的串台。
        listeners = {};
        pendingRequests = {};
        initedPayload = null;
        if (scriptInfoJson) {
          try { lx.currentScriptInfo = JSON.parse(scriptInfoJson); } catch (e) {}
        }
        (0, eval)(code);
        return JSON.stringify({ ok: true, inited: initedPayload });
      } catch (e) {
        return JSON.stringify({ ok: false, error: String(e && e.stack ? e.stack : e) });
      }
    },
    request: function (callId, action, infoJson) {
      var info = {};
      try { info = infoJson ? JSON.parse(infoJson) : {}; } catch (e) {}
      pendingRequests[String(action)] = callId;
      var source = info.source || '';
      var act = String(action);
      // 洛雪约定：request handler 直接 return Promise（数据）或 return 数据，
      // 由宿主负责回传。老式脚本则自己调 send(request, {...})，两条都支持。
      var reply = function (data, error) {
        var payload = { source: source, action: act };
        if (error) { payload.error = error; } else { payload.data = data; }
        send(EVENT_NAMES.request, payload);
      };
      var results = emit(EVENT_NAMES.request, {
        source: source,
        action: act,
        info: info.info || {},
        musicInfo: info.musicInfo || (info.info ? info.info.musicInfo : undefined)
      });
      for (var i = 0; i < results.length; i++) {
        var r = results[i];
        if (r && typeof r.then === 'function') {
          (function (p) {
            p.then(function (data) {
              reply(typeof data === 'string' ? { url: data } : data);
            }).catch(function (e) {
              reply(null, String((e && e.message) || e));
            });
          })(r);
          return '1';
        }
        if (typeof r === 'string' && r) {
          reply({ url: r });
          return '1';
        }
        if (r && typeof r === 'object') {
          reply(r);
          return '1';
        }
      }
      return '1';
    },
    inited: function () { return JSON.stringify(initedPayload); }
  };

  window.__lxHttpDone = function (res) {
    var cb = httpWaiters[res.id];
    if (!cb) { return; }
    delete httpWaiters[res.id];
    try { cb(res); } catch (e) {}
  };

  var httpWaiters = {};
  var httpSeq = 0;

  function hostHttp(url, opts, callback) {
    var id = 'h' + (++httpSeq);
    var headers = opts.headers || {};
    var body = '';
    if (opts.body !== undefined && opts.body !== null) {
      body = typeof opts.body === 'string' ? opts.body : JSON.stringify(opts.body);
    }
    httpWaiters[id] = function (res) {
      var resp = { statusCode: res.status, body: res.body, headers: {} };
      try { resp.headers = JSON.parse(res.headers || '{}'); } catch (e) { resp.headers = {}; }
      // 洛雪官方语义：resp.body 默认是字符串，只有 format:'json' 才转对象。
      // 但社区脚本里既有「当字符串用」的（野草：body.split），也有「当对象用」的
      // （lerd 聚合API：body.code / body.data）。这里做兼容：JSON 响应包成
      // String 对象并把解析后的键挂上去，两种写法都能跑。
      if (typeof resp.body === 'string') {
        var text = resp.body;
        var probe = text.trim();
        var parsed = null;
        if (probe.length > 1 && (probe.charAt(0) === '{' || probe.charAt(0) === '[')) {
          try { parsed = JSON.parse(probe); } catch (e) { parsed = null; }
        }
        if (parsed !== null && parsed !== undefined && typeof parsed === 'object') {
          if (opts.format === 'json') {
            resp.body = parsed;
          } else {
            var boxed = new String(text);
            for (var pk in parsed) {
              try { boxed[pk] = parsed[pk]; } catch (e) {}
            }
            resp.body = boxed;
          }
        }
      }
      if (res.error || !res.status || res.status >= 400) {
        try {
          window.meluneLx.log('error', 'http ' + (opts.method || 'GET') + ' ' + url +
            ' => ' + (res.error || res.status) + ' body=' + String(res.body || '').slice(0, 160));
        } catch (e) {}
        callback(new Error('http ' + (res.error || res.status)), resp);
      } else {
        callback(null, resp);
      }
    };
    try {
      window.meluneLx.http(id, String(url), String(opts.method || 'GET').toUpperCase(),
        JSON.stringify(headers), body, opts.timeout || 15000);
    } catch (e) {
      delete httpWaiters[id];
      callback(e, null);
    }
  }

  return 'shim-ready';
})();
''';
