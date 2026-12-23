import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CachedBody {
  CachedBody(this.body, this.at);
  final String body;
  final DateTime at;
}

/// Keeps the last good answer for each read so the app still shows something when the bridge is unreachable.
abstract class ResponseCache {
  Future<void> put(String key, String body);
  Future<CachedBody?> get(String key);
  Future<void> clear();
}

/// The saved copy is encrypted with AES-256-GCM under a key that only the biometric vault releases,
/// so the files on the phone are unreadable without unlocking the app. Entries that fail to
/// decrypt (wrong key, tampering) are treated as missing.
class EncryptedCache implements ResponseCache {
  EncryptedCache(List<int> key) : _key = SecretKey(key);

  static const _prefix = 'ecache:';
  static const _old = 'cache:'; // plain-text copies from earlier versions
  static final _aes = AesGcm.with256bits();
  static final _sha = Sha256();
  final SecretKey _key;

  /// Removes copies earlier versions left behind: the plain-text ones, and encrypted ones whose entry
  /// names were still readable (a hashed name is exactly 44 characters of base64url).
  static Future<void> removeLegacy() async {
    final p = await SharedPreferences.getInstance();
    final hashed = RegExp(r'^[A-Za-z0-9_-]{43}=$');
    for (final k in p.getKeys().toList()) {
      if (k.startsWith(_old) || (k.startsWith(_prefix) && !hashed.hasMatch(k.substring(_prefix.length)))) {
        await p.remove(k);
      }
    }
  }

  /// The entry name is a hash, so the saved address and routes are not readable either.
  Future<String> _name(String key) async =>
      '$_prefix${base64UrlEncode((await _sha.hash(utf8.encode(key))).bytes)}';

  @override
  Future<void> put(String key, String body) async {
    final at = DateTime.now().millisecondsSinceEpoch;
    final box = await _aes.encrypt(utf8.encode(body), secretKey: _key, aad: utf8.encode('$key|$at'));
    final p = await SharedPreferences.getInstance();
    await p.setString(await _name(key), '$at|${base64Encode(box.concatenation())}');
  }

  @override
  Future<CachedBody?> get(String key) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(await _name(key));
    final cut = raw?.indexOf('|') ?? -1;
    if (raw == null || cut < 0) return null;
    final at = raw.substring(0, cut);
    final ms = int.tryParse(at);
    if (ms == null) return null;
    try {
      final box = SecretBox.fromConcatenation(base64Decode(raw.substring(cut + 1)), nonceLength: 12, macLength: 16);
      final plain = await _aes.decrypt(box, secretKey: _key, aad: utf8.encode('$key|$at'));
      return CachedBody(utf8.decode(plain), DateTime.fromMillisecondsSinceEpoch(ms));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith(_prefix) || k.startsWith(_old))) {
      await p.remove(k);
    }
  }
}
