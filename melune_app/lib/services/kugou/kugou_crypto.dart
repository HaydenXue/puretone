import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:pointycastle/export.dart';

/// Pure-Dart KuGou Concept (Lite) & Standard cryptographic signing & encryption engine.
/// 100% aligned with `server/util/crypto.js` & `server/util/helper.js` from MELUNE v2.9.1.
abstract final class KugouCrypto {
  static const int liteAppid = 3116;
  static const int liteClientver = 11440;
  static const int stdAppid = 1005;
  static const int stdClientver = 20489;
  static const int srcAppid = 2919;

  static const String wxLiteAppid = 'wx72b795aca60ad321';
  static const String wxLiteSecret = '33e486041e5e25729a4e3d2da7502f9a';
  static const String wxStdAppid = 'wx79f2c4418704b4f8';
  static const String wxStdSecret = '4efcab88b700769e376e3f6087b8abc9';

  static const String liteSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const String stdSalt = 'OIlwieks28dk2k092lksi2UIkp';
  static const String webSalt = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';
  static const String liteSignKeySalt = '185672dd44712f60bb1736df5a377e82';
  static const String stdSignKeySalt = '57ae12eb6890223e355ccfcb74edf70d';

  static const String liteT2Key = 'fd14b35e3f81af3817a20ae7adae7020';
  static const String liteT2Iv = '17a20ae7adae7020';
  static const String liteT1Key = '5e4ef500e9597fe004bd09a46d8add98';
  static const String liteT1Iv = '04bd09a46d8add98';

  static const String publicLiteRsaPem = '''-----BEGIN PUBLIC KEY-----
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDECi0Np2UR87scwrvTr72L6oO01rBbbBPriSDFPxr3Z5syug0O24QyQO8bg27+0+4kBzTBTBOZ/WWU0WryL1JSXRTXLgFVxtzIY41Pe7lPOgsfTCn5kZcvKhYKJesKnnJDNr5/abvTGf+rHG3YRwsCHcQ08/q6ifSioBszvb3QiwIDAQAB
-----END PUBLIC KEY-----''';

  static const String publicStdRsaPem = '''-----BEGIN PUBLIC KEY-----
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDIAG7QOELSYoIJvTFJhMpe1s/gbjDJX51HBNnEl5HXqTW6lQ7LC8jr9fWZTwusknp+sVGzwd40MwP6U5yDE27M/X1+UR4tvOGOqp94TJtQ1EPnWGWXngpeIW5GxoQGao1rmYWAu6oi1z9XkChrsUdC6DJE5E221wf/4WLFxwAtRQIDAQAB
-----END PUBLIC KEY-----''';

  static final Random _rng = Random.secure();
  static RSAPublicKey? _cachedLiteKey;
  static RSAPublicKey? _cachedStdKey;

  static String md5Hex(String input) =>
      crypto_pkg.md5.convert(utf8.encode(input)).toString();

  static String sha1Hex(String input) =>
      crypto_pkg.sha1.convert(utf8.encode(input)).toString();

  static String sha256Hex(String input) =>
      crypto_pkg.sha256.convert(utf8.encode(input)).toString();

  static String signCloudKey(String hash, {int pid = 20026}) =>
      md5Hex('musicclound$hash${pid}ebd1ac3134c880bda6a2194537843caa0162e2e7');

  static String bytesToHex(Uint8List bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List hexToBytes(String hex) {
    final clean = hex.trim();
    final len = clean.length ~/ 2;
    final out = Uint8List(len);
    for (var i = 0; i < len; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String randomString([int len = 16]) {
    const chars = '1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final sb = StringBuffer();
    for (var i = 0; i < len; i++) {
      sb.write(chars[_rng.nextInt(chars.length)]);
    }
    return sb.toString();
  }

  static String randomHex([int len = 32]) {
    const chars = '0123456789abcdef';
    final sb = StringBuffer();
    for (var i = 0; i < len; i++) {
      sb.write(chars[_rng.nextInt(chars.length)]);
    }
    return sb.toString();
  }

  static String generateGuid() {
    String h(int n) => randomHex(n);
    return '${h(8)}-${h(4)}-4${h(3)}-${['8', '9', 'a', 'b'][_rng.nextInt(4)]}${h(3)}-${h(12)}';
  }

  /// KuGou device MID: decimal representation of MD5(guid) parsed as unsigned big-endian hex.
  static String calculateMid(String guid) {
    final digest = md5Hex(guid);
    return BigInt.parse(digest, radix: 16).toString();
  }

  /// Android API signature (`signatureAndroidParams`):
  /// MD5(salt + sorted(k=v).join('') + body + salt).
  /// Supports raw binary `bodyBytes` (e.g. PCM audio for `/fingerprint.service/v1/music_trackid_mulit`).
  static String signatureAndroidParams(
    Map<String, dynamic> params, {
    String body = '',
    Uint8List? bodyBytes,
    bool isLite = true,
  }) {
    final salt = isLite ? liteSalt : stdSalt;
    final keys = params.keys.toList()..sort();
    final sb = StringBuffer(salt);
    for (final k in keys) {
      final v = params[k];
      final strVal = (v is Map || v is List) ? jsonEncode(v) : '$v';
      sb.write('$k=$strVal');
    }
    if (bodyBytes != null && bodyBytes.isNotEmpty) {
      final prefix = utf8.encode(sb.toString());
      final suffix = utf8.encode(salt);
      final combined = Uint8List(prefix.length + bodyBytes.length + suffix.length);
      combined.setRange(0, prefix.length, prefix);
      combined.setRange(prefix.length, prefix.length + bodyBytes.length, bodyBytes);
      combined.setRange(prefix.length + bodyBytes.length, combined.length, suffix);
      return crypto_pkg.md5.convert(combined).toString();
    }
    sb.write(body);
    sb.write(salt);
    return md5Hex(sb.toString());
  }

  /// Web API signature (`signatureWebParams`):
  /// MD5(webSalt + sorted("k=v").join('') + body + webSalt)
  static String signatureWebParams(
    Map<String, dynamic> params, {
    String body = '',
  }) {
    final pairs = params.entries.map((e) => '${e.key}=${e.value}').toList()
      ..sort();
    return md5Hex('$webSalt${pairs.join('')}$body$webSalt');
  }

  /// `signKey(hash, mid, userid, appid)` for `/v5/url` track URL resolution.
  static String signKey({
    required String hash,
    required String mid,
    String userid = '0',
    int? appid,
    bool isLite = true,
  }) {
    final salt = isLite ? liteSignKeySalt : stdSignKeySalt;
    final useAppid = appid ?? (isLite ? liteAppid : stdAppid);
    return md5Hex('$hash$salt$useAppid$mid${userid.isEmpty ? '0' : userid}');
  }

  /// `signParamsKey(data, appid, clientver)`
  static String signParamsKey(
    Object data, {
    int? appid,
    int? clientver,
    bool isLite = true,
  }) {
    final salt = isLite ? liteSalt : stdSalt;
    final a = appid ?? (isLite ? liteAppid : stdAppid);
    final v = clientver ?? (isLite ? liteClientver : stdClientver);
    return md5Hex('$a$salt$v$data');
  }

  /// AES-CBC PKCS7 encryption helper matching CryptoJS.AES.encrypt.
  static Uint8List _aesCbcProcess({
    required bool encrypt,
    required Uint8List input,
    required Uint8List key,
    required Uint8List iv,
  }) {
    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    );
    cipher.init(
      encrypt,
      PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
        ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
        null,
      ),
    );
    return cipher.process(input);
  }

  /// Matches `cryptoAesEncrypt(data, {key, iv})` returning hex ciphertext.
  static ({String str, String key}) aesEncryptRandom(Object data) {
    final plain = data is String ? data : jsonEncode(data);
    final tempKey = randomString(16).toLowerCase();
    final keyStr = md5Hex(tempKey).substring(0, 32);
    final ivStr = keyStr.substring(keyStr.length - 16);
    final out = _aesCbcProcess(
      encrypt: true,
      input: Uint8List.fromList(utf8.encode(plain)),
      key: Uint8List.fromList(utf8.encode(keyStr)),
      iv: Uint8List.fromList(utf8.encode(ivStr)),
    );
    return (str: bytesToHex(out), key: tempKey);
  }

  static String aesEncryptFixed(String plain, {required String key, required String iv}) {
    final out = _aesCbcProcess(
      encrypt: true,
      input: Uint8List.fromList(utf8.encode(plain)),
      key: Uint8List.fromList(utf8.encode(key)),
      iv: Uint8List.fromList(utf8.encode(iv)),
    );
    return bytesToHex(out);
  }

  /// Matches `cryptoAesDecrypt(hexData, tempKey)` used for KuGou login `secu_params`.
  static dynamic aesDecryptHex(String hexCipher, String tempKey, {String? iv}) {
    final keyStr = iv == null ? md5Hex(tempKey).substring(0, 32) : tempKey;
    final ivStr = iv ?? keyStr.substring(keyStr.length - 16);
    final plainBytes = _aesCbcProcess(
      encrypt: false,
      input: hexToBytes(hexCipher),
      key: Uint8List.fromList(utf8.encode(keyStr)),
      iv: Uint8List.fromList(utf8.encode(ivStr)),
    );
    final text = utf8.decode(plainBytes, allowMalformed: true);
    try {
      return jsonDecode(text);
    } catch (_) {
      return text;
    }
  }

  /// Matches `playlistAesEncrypt(data)` used by `/risk/v3/r_register_dev`.
  static ({String key, String str}) playlistAesEncrypt(Object data) {
    final plain = data is String ? data : jsonEncode(data);
    final key = randomString(6).toLowerCase();
    final digest = md5Hex(key);
    final encKey = digest.substring(0, 16);
    final iv = digest.substring(16, 32);
    final out = _aesCbcProcess(
      encrypt: true,
      input: Uint8List.fromList(utf8.encode(plain)),
      key: Uint8List.fromList(utf8.encode(encKey)),
      iv: Uint8List.fromList(utf8.encode(iv)),
    );
    return (key: key, str: base64Encode(out));
  }

  static dynamic playlistAesDecrypt({required String base64Str, required String key}) {
    final digest = md5Hex(key);
    final encKey = digest.substring(0, 16);
    final iv = digest.substring(16, 32);
    final out = _aesCbcProcess(
      encrypt: false,
      input: base64Decode(base64Str.trim()),
      key: Uint8List.fromList(utf8.encode(encKey)),
      iv: Uint8List.fromList(utf8.encode(iv)),
    );
    final text = utf8.decode(out, allowMalformed: true);
    try {
      return jsonDecode(text);
    } catch (_) {
      return text;
    }
  }

  static RSAPublicKey _publicKey({bool isLite = true}) {
    if (isLite) {
      return _cachedLiteKey ??= _parseRsaPublicKeyFromPem(publicLiteRsaPem);
    }
    return _cachedStdKey ??= _parseRsaPublicKeyFromPem(publicStdRsaPem);
  }

  /// Matches `cryptoRSAEncrypt(data)`: zero-right-padded raw modular exponentiation `m^e mod n`.
  static String rsaEncryptRawHex(Object data, {bool isLite = true}) {
    final pub = _publicKey(isLite: isLite);
    final plain = data is String ? data : jsonEncode(data);
    final src = Uint8List.fromList(utf8.encode(plain));
    final keyLen = (pub.modulus!.bitLength + 7) >> 3;
    final padded = Uint8List(keyLen);
    final copyLen = src.length < keyLen ? src.length : keyLen;
    padded.setRange(0, copyLen, src);
    final m = BigInt.parse(bytesToHex(padded), radix: 16);
    final enc = m.modPow(pub.exponent!, pub.modulus!);
    return enc.toRadixString(16).padLeft(keyLen * 2, '0');
  }

  /// Matches `rsaEncrypt2(data)`: RSAES-PKCS1-v1_5 encryption returning lowercase hex.
  static String rsaEncryptPkcs1Hex(Object data, {bool isLite = true}) {
    final pub = _publicKey(isLite: isLite);
    final plain = data is String ? data : jsonEncode(data);
    final engine = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(pub));
    final cipher = engine.process(Uint8List.fromList(utf8.encode(plain)));
    return bytesToHex(cipher);
  }

  /// Zero-dependency RFC 5280 SubjectPublicKeyInfo ASN.1 DER parser for RSA PEM public keys.
  static RSAPublicKey _parseRsaPublicKeyFromPem(String pem) {
    final b64 = pem
        .replaceAll('-----BEGIN PUBLIC KEY-----', '')
        .replaceAll('-----END PUBLIC KEY-----', '')
        .replaceAll(RegExp(r'\s+'), '');
    final der = base64Decode(b64);

    int pos = 0;
    ({int tag, int start, int length}) readTlv(Uint8List buf, int offset) {
      final tag = buf[offset++];
      var len = buf[offset++];
      if ((len & 0x80) != 0) {
        final count = len & 0x7f;
        len = 0;
        for (var i = 0; i < count; i++) {
          len = (len << 8) | buf[offset++];
        }
      }
      return (tag: tag, start: offset, length: len);
    }

    // Outer SEQUENCE -> skip AlgorithmIdentifier SEQUENCE -> enter BIT STRING
    final outer = readTlv(der, pos);
    pos = outer.start;
    final algId = readTlv(der, pos);
    pos = algId.start + algId.length;
    final bitString = readTlv(der, pos);
    // Skip unused-bits leading byte (0x00) inside BIT STRING
    final rsaSeq = readTlv(der, bitString.start + 1);
    final modTlv = readTlv(der, rsaSeq.start);
    final expTlv = readTlv(der, modTlv.start + modTlv.length);

    BigInt readBigInt(int start, int length) {
      final slice = der.sublist(start, start + length);
      return BigInt.parse(bytesToHex(slice), radix: 16);
    }

    final modulus = readBigInt(modTlv.start, modTlv.length);
    final exponent = readBigInt(expTlv.start, expTlv.length);
    return RSAPublicKey(modulus, exponent);
  }
}
