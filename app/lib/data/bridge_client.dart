import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'cache.dart';
import 'models.dart';

class BridgeException implements Exception {
  BridgeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Talks to the bridge service; the base URL and token come from the user's settings.
class BridgeClient {
  BridgeClient({
    required this.baseUrl,
    required this.token,
    http.Client? client,
    this.cache,
    this.allowInsecure = false,
    this.accessId,
    this.accessSecret,
    this.retryDelays = const [Duration(seconds: 1), Duration(seconds: 2)],
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String token;

  /// Plain http is refused unless this is set, which only debug builds do (for the emulator).
  final bool allowInsecure;

  /// Optional Cloudflare Access service token, sent so the request is let through to the bridge.
  final String? accessId, accessSecret;
  final http.Client _client;

  /// Waits between attempts of a read whose connection failed (the network is often not up yet right after
  /// the phone wakes). Writes are never repeated.
  final List<Duration> retryDelays;
  final ResponseCache? cache;

  /// Set while the last read was answered from the saved copy because the bridge could not be reached.
  final ValueNotifier<DateTime?> offlineSince = ValueNotifier(null);

  /// Checks a bridge address typed by the user and returns it tidied up (no trailing slash).
  /// The token is a password for the budget, so only https is accepted outside debug builds.
  static String checkAddress(String raw, {bool allowInsecure = false}) {
    final u = Uri.tryParse(raw.trim());
    if (u == null || !u.hasScheme || u.host.isEmpty) throw BridgeException('Enter the full address, like https://grind.example.com');
    final secure = u.scheme == 'https';
    if (!secure && !(allowInsecure && u.scheme == 'http')) {
      throw BridgeException('The address must start with https:// because the connection carries your budget');
    }
    if (u.userInfo.isNotEmpty || u.hasQuery || u.fragment.isNotEmpty) {
      throw BridgeException('The address should be just the host, like https://grind.example.com');
    }
    return u.toString().replaceAll(RegExp(r'/+$'), '');
  }

  Uri _uri(String path) {
    final base = checkAddress(baseUrl, allowInsecure: allowInsecure);
    return Uri.parse(base + path);
  }

  /// One request: never follows redirects (a redirect could point the token somewhere else) and never
  /// sends over plain http outside debug builds.
  Future<http.Response> _send(String method, String path, {Object? body, required Duration timeout}) async {
    final req = http.Request(method, _uri(path))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token';
    if (accessId != null && accessSecret != null) {
      req.headers['CF-Access-Client-Id'] = accessId!;
      req.headers['CF-Access-Client-Secret'] = accessSecret!;
    }
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final res = await http.Response.fromStream(await _client.send(req).timeout(timeout));
    if (res.statusCode >= 300 && res.statusCode < 400) {
      throw BridgeException('The bridge redirected the request. If it sits behind Cloudflare Access, check the service token.');
    }
    if (res.statusCode == 403) {
      throw BridgeException('Blocked before reaching the bridge. If it sits behind Cloudflare Access, check the service token.');
    }
    return res;
  }

  Future<Map<String, dynamic>> _getJson(String path, {bool cached = true}) async {
    final http.Response res;
    try {
      res = await _read(path);
    } on BridgeException {
      rethrow; // an address, redirect or access problem is not "offline"
    } catch (e) {
      final saved = cached ? await _saved(path) : null;
      if (saved == null) throw BridgeException('Cannot reach the bridge');
      offlineSince.value = saved.at;
      return jsonDecode(saved.body) as Map<String, dynamic>;
    }
    if (res.statusCode == 401) throw BridgeException('Token rejected');
    if (res.statusCode != 200) throw BridgeException('Bridge error ${res.statusCode}');
    if (cached) {
      offlineSince.value = null;
      try {
        await cache?.put('$baseUrl$path', res.body);
      } catch (_) {}
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Gateway errors: Cloudflare or the proxy answered, but the bridge behind it did not.
  static bool _gatewayDown(int status) => (status >= 502 && status <= 504) || (status >= 520 && status <= 530);

  Future<http.Response> _read(String path) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final res = await _send('GET', path, timeout: const Duration(seconds: 25));
        if (!_gatewayDown(res.statusCode)) return res;
        throw http.ClientException('gateway error ${res.statusCode}');
      } on BridgeException {
        rethrow;
      } on TimeoutException {
        rethrow; // already waited long enough
      } catch (_) {
        if (attempt >= retryDelays.length) rethrow;
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }

  Future<CachedBody?> _saved(String path) async {
    try {
      return await cache?.get('$baseUrl$path');
    } catch (_) {
      return null;
    }
  }

  Future<List<CategoryWeek>> weekly() async {
    final json = await _getJson('/weekly');
    return [for (final c in json['categories'] as List) CategoryWeek.fromJson(c as Map<String, dynamic>)];
  }

  Future<List<InboxTransaction>> uncategorized() async {
    final json = await _getJson('/transactions/uncategorized');
    return [for (final t in json['transactions'] as List) InboxTransaction.fromJson(t as Map<String, dynamic>)];
  }

  Future<List<BudgetCategory>> categories() async {
    final json = await _getJson('/categories');
    return [for (final c in json['categories'] as List) BudgetCategory.fromJson(c as Map<String, dynamic>)];
  }

  Future<void> setCategory(String transactionId, String categoryId) =>
      _post('/transactions/$transactionId/category', {'categoryId': categoryId}, timeout: const Duration(seconds: 30));

  Future<void> split(String transactionId, List<Map<String, dynamic>> parts) =>
      _post('/transactions/$transactionId/split', {'parts': parts}, timeout: const Duration(seconds: 30), conflict: 'Already split');

  Future<List<AccountSync>> syncStatus() async {
    final json = await _getJson('/sync/status');
    return [for (final a in json['accounts'] as List) AccountSync.fromJson(a as Map<String, dynamic>)];
  }

  /// Runs the bank sync; a long call, so it waits up to two minutes.
  Future<SyncResult> sync() async {
    final json = await _post('/sync', const {}, timeout: const Duration(minutes: 2), conflict: 'A sync is already running');
    return SyncResult(
      ok: json['ok'] as bool,
      error: json['error'] as String?,
      accounts: [for (final a in json['accounts'] as List) AccountSync.fromJson(a as Map<String, dynamic>)],
    );
  }

  Future<Forecast> forecast() async => Forecast.fromJson(await _getJson('/forecast?days=14'));

  Future<Payoff?> payoff() async {
    try {
      return Payoff.fromJson(await _getJson('/payoff'));
    } on BridgeException {
      return null; // payoff card not configured
    }
  }

  Future<BalanceProposal> balancingProposal() async =>
      BalanceProposal.fromJson(await _getJson('/balancing/proposal'));

  Future<RebalanceProposal> rebalanceProposal({required bool includeSavings}) async =>
      RebalanceProposal.fromJson(await _getJson('/rebalance/proposal?includeSavings=${includeSavings ? 1 : 0}'));

  Future<void> applyRebalance(RebalanceProposal p) async {
    await _post('/rebalance/apply', {'id': p.id, 'from': p.from, 'to': p.to, 'includeSavings': p.includeSavings});
  }

  Future<SweepProposal> sweepProposal({int? amount}) async =>
      SweepProposal.fromJson(await _getJson('/sweep/proposal${amount == null ? '' : '?amount=$amount'}'));

  Future<void> applySweep(SweepProposal p, {int? amount}) async {
    await _post('/sweep/apply', {'id': p.id, 'month': p.month, 'amount': ?amount});
  }

  Future<Recovery> recovery() async => Recovery.fromJson(await _getJson('/recovery'));

  Future<List<BalanceLogEntry>> balancingLog() async {
    final json = await _getJson('/balancing/log');
    return [for (final e in json['entries'] as List) BalanceLogEntry.fromJson(e as Map<String, dynamic>)];
  }

  /// Every write goes through here (and so through [_send]), so none can miss the Access headers.
  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 60),
    String conflict = 'The plan changed, refresh and review again',
  }) async {
    final http.Response res;
    try {
      res = await _send('POST', path, body: body, timeout: timeout);
    } on BridgeException {
      rethrow;
    } catch (_) {
      throw BridgeException('Cannot reach the bridge');
    }
    if (_gatewayDown(res.statusCode)) throw BridgeException('Cannot reach the bridge');
    if (res.statusCode == 401) throw BridgeException('Token rejected');
    if (res.statusCode == 409) throw BridgeException(conflict);
    if (res.statusCode == 500 && path.endsWith('/apply')) throw BridgeException(_applyError(res.body));
    if (res.statusCode != 200) throw BridgeException('Bridge error ${res.statusCode}');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Whether a failed apply left the budget untouched matters, so the bridge's reason is shown.
  static String _applyError(String body) {
    try {
      final error = (jsonDecode(body) as Map<String, dynamic>)['error'];
      if (error is String && error != 'internal error') return 'Could not apply: $error';
    } catch (_) {}
    return 'Bridge error 500';
  }

  Future<void> applyBalancing(BalanceProposal p) async {
    await _post('/balancing/apply', {'id': p.id, 'from': p.from, 'to': p.to});
  }

  /// Returns the number of cells that could not be restored because they were changed since.
  Future<int> revertBalancing(String logId) async {
    final json = await _post('/balancing/revert', {'id': logId});
    return (json['conflicts'] as List).length;
  }

  Future<AffordResult> afford(int cents, String categoryId) async => AffordResult.fromJson(
      await _post('/afford', {'amount': cents, 'categoryId': categoryId}, timeout: const Duration(seconds: 30)));

  Future<String> health() async {
    final json = await _getJson('/health', cached: false);
    // Without a valid token the bridge only says it is up, so a missing version means the token is wrong.
    final v = json['apiClientVersion'];
    if (v is! String) throw BridgeException('Token rejected');
    return v;
  }
}
