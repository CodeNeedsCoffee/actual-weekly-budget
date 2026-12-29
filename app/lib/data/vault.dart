import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the biometric-protected store holds: the saved login and the key that encrypts the offline cache.
class Session {
  Session({required this.url, required this.token, required this.cacheKey, this.accessId, this.accessSecret});
  factory Session.fromJson(Map<String, dynamic> j) => Session(
        url: j['url'] as String,
        token: j['token'] as String,
        cacheKey: base64Decode(j['cacheKey'] as String),
        accessId: j['accessId'] as String?,
        accessSecret: j['accessSecret'] as String?,
      );
  factory Session.create({required String url, required String token, String? accessId, String? accessSecret}) =>
      Session(url: url, token: token, cacheKey: randomKey(), accessId: accessId, accessSecret: accessSecret);

  final String url, token;
  final List<int> cacheKey; // 32 random bytes
  final String? accessId, accessSecret; // optional Cloudflare Access service token

  Map<String, dynamic> toJson() => {
        'url': url,
        'token': token,
        'cacheKey': base64Encode(cacheKey),
        if (accessId != null) 'accessId': accessId,
        if (accessSecret != null) 'accessSecret': accessSecret,
      };

  static List<int> randomKey() {
    final r = Random.secure();
    return List<int>.generate(32, (_) => r.nextInt(256));
  }
}

/// The login and cache key live in an Android keystore key that needs the device owner's biometrics
/// (or the device PIN when biometrics are not available) for every read and write.
class Vault {
  Vault()
      : _bio = const FlutterSecureStorage(
          aOptions: AndroidOptions.biometric(
            enforceBiometrics: true,
            requireBiometricsPerOperation: true,
            storageNamespace: 'vault',
            biometricPromptTitle: 'Unlock Weekly Grind',
            biometricPromptSubtitle: 'Confirm it is you',
          ),
          // Keychain item that needs Face ID / Touch ID, or the device passcode, for every read. It only
          // exists while a passcode is set and never leaves this device (no backup, no iCloud).
          iOptions: IOSOptions(
            accountName: 'weekly_budget_vault',
            accessibility: KeychainAccessibility.passcode,
            accessControlFlags: [AccessControlFlag.userPresence],
          ),
        );

  static const _key = 'session';
  static const _legacy = FlutterSecureStorage(); // the unprotected store earlier versions used
  final FlutterSecureStorage _bio;

  static const _savedKey = 'loginSaved';

  /// Whether there is a login to unlock. Kept outside the vault, because looking inside asks for a fingerprint,
  /// which means nothing to someone who has just installed the app.
  Future<bool> get hasLogin async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_savedKey) ?? false;
    } catch (_) {
      return true; // not sure, so ask
    }
  }

  /// Prompts for biometrics. Null means nothing is saved yet; an auth failure or cancel throws.
  Future<Session?> open() async {
    final raw = await _bio.read(key: _key);
    if (raw != null) return Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    return _migrateLegacy();
  }

  Future<void> save(Session s) async {
    await _bio.write(key: _key, value: jsonEncode(s.toJson()));
    await (await SharedPreferences.getInstance()).setBool(_savedKey, true);
  }

  Future<void> wipe() async {
    try {
      await _bio.delete(key: _key);
    } catch (_) {}
    await _clearLegacy();
    await (await SharedPreferences.getInstance()).remove(_savedKey);
  }

  /// Versions before the lock saved the login without protection; move it in and remove the old copy.
  Future<Session?> _migrateLegacy() async {
    String? url, token;
    try {
      url = await _legacy.read(key: 'bridge_url');
      token = await _legacy.read(key: 'bridge_token');
    } catch (_) {}
    if (url == null || url.isEmpty || token == null || token.isEmpty) return null;
    final s = Session.create(url: url, token: token);
    await save(s);
    await _clearLegacy();
    return s;
  }

  Future<void> _clearLegacy() async {
    try {
      await _legacy.delete(key: 'bridge_url');
      await _legacy.delete(key: 'bridge_token');
    } catch (_) {}
  }
}
