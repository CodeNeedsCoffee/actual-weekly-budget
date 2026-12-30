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

/// Someone else changed the same thing first. [now] is where it is, when the server said so.
class BridgeConflict extends BridgeException {
  BridgeConflict(super.message, [this.now]);
  final String? now;
}

/// Talks to the bridge service; the base URL and token come from the user's settings.
class BridgeClient {
  BridgeClient({
    required this.baseUrl,
    required this.token,
    http.Client? client,
    this.cache,
    this.allowInsecure = false,
    this.demo = false,
    this.accessId,
    this.accessSecret,
    this.retryDelays = const [Duration(seconds: 1), Duration(seconds: 2)],
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String token;

  /// Plain http is refused unless this is set, which only debug builds do (for the emulator).
  final bool allowInsecure;

  /// Made-up numbers from inside the app, see demo.dart.
  final bool demo;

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
      throw BridgeException('The server sent the app somewhere else. If it sits behind Cloudflare Access, check the service token.');
    }
    if (res.statusCode == 403) {
      throw BridgeException('The connection was blocked. If it sits behind Cloudflare Access, check the service token.');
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
      if (saved == null) throw BridgeException('Can’t connect right now');
      offlineSince.value = saved.at;
      return jsonDecode(saved.body) as Map<String, dynamic>;
    }
    if (res.statusCode == 401) throw BridgeException('The server did not accept your token');
    if (res.statusCode != 200) throw BridgeException(_serverError(res.statusCode));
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

  /// The copy saved by an earlier read, to show at once while the fresh one is on its way.
  Future<T?> saved<T>(String path, T Function(Map<String, dynamic>) parse) async {
    try {
      final copy = await _saved(path);
      return copy == null ? null : parse(jsonDecode(copy.body) as Map<String, dynamic>);
    } catch (_) {
      return null; // written by another version
    }
  }

  Future<WeekView> weekly() async => WeekView.fromJson(await _getJson('/weekly'));
  Future<WeekView?> savedWeekly() => saved('/weekly', WeekView.fromJson);

  Future<Inbox> uncategorized() async => Inbox.fromJson(await _getJson('/transactions/uncategorized'));

  Future<List<BudgetCategory>> categories() async {
    final json = await _getJson('/categories');
    return [for (final c in json['categories'] as List) BudgetCategory.fromJson(c as Map<String, dynamic>)];
  }

  Future<void> setCategory(String transactionId, String categoryId) =>
      _post('/transactions/$transactionId/category', {'categoryId': categoryId}, timeout: const Duration(seconds: 30), conflict: 'That purchase was already sorted');

  Future<void> split(String transactionId, List<Map<String, dynamic>> parts) =>
      _post('/transactions/$transactionId/split', {'parts': parts}, timeout: const Duration(seconds: 30), conflict: 'That purchase was already split');

  /// Money that came in lately, already sorted.
  Future<List<Deposit>> deposits() async => [for (final d in (await _getJson('/deposits'))['deposits'] as List) Deposit.fromJson(d as Map<String, dynamic>)];

  /// Puts a sorted deposit into other budgets. Refused when it is no longer as [d] shows it.
  Future<void> reallocate(Deposit d, List<DepositPart> parts) => _post('/deposits/${d.id}', {'was': d.parts, 'parts': parts},
      timeout: const Duration(seconds: 30), conflict: 'It was changed somewhere else since');

  /// What makes up a budget's month so far.
  Future<PurchaseList> purchases(String budgetId) async => PurchaseList.fromJson(await _getJson('/purchases?category=${Uri.encodeQueryComponent(budgetId)}'));

  /// Puts a sorted purchase into other budgets. Refused when it is no longer as [was] says.
  Future<void> movePurchase(String id, {required List<DepositPart> was, required List<DepositPart> to}) => _post('/purchases/$id', {'was': was, 'parts': to},
      timeout: const Duration(seconds: 30), conflict: 'It was changed somewhere else since');

  /// Moves money for this week from one budget to another. Returns the entry that undoes it.
  Future<String?> moveBudget({required String from, required String to, required int amount}) async =>
      (await _post('/budgets/move', {'fromId': from, 'toId': to, 'amount': amount}, conflict: 'That budget doesn’t have that much left anymore'))['logId'] as String?;

  /// Money between two accounts: links it to its other side, or has a missing side made in [accountId].
  Future<void> transfer(String transactionId, {String? otherId, String? accountId}) => _post(
      '/transactions/$transactionId/transfer', {'otherId': ?otherId, 'accountId': ?accountId},
      timeout: const Duration(seconds: 30), conflict: 'That was already sorted');

  /// Undoes [setCategory], [split] or [transfer]. Refused when the purchase was changed somewhere else since.
  Future<void> uncategorize(String transactionId, {String? categoryId, bool transfer = false}) => _post(
      '/transactions/$transactionId/uncategorize', transfer ? {'transfer': true} : categoryId == null ? {'split': true} : {'categoryId': categoryId},
      timeout: const Duration(seconds: 30), conflict: 'It was changed somewhere else since');

  Future<({List<AccountSync> accounts, int everyHours})> syncStatus() async {
    final json = await _getJson('/sync/status');
    return (
      accounts: [for (final a in json['accounts'] as List) AccountSync.fromJson(a as Map<String, dynamic>)],
      everyHours: (json['everyHours'] as num? ?? 0).round(),
    );
  }

  /// Runs the bank sync; a long call, so it waits up to two minutes.
  Future<SyncResult> sync() async {
    final json = await _post('/sync', const {}, timeout: const Duration(minutes: 2), conflict: 'Your banks are already being checked');
    return SyncResult(
      ok: json['ok'] as bool,
      error: json['error'] as String?,
      accounts: [for (final a in json['accounts'] as List) AccountSync.fromJson(a as Map<String, dynamic>)],
    );
  }

  static const _forecastPath = '/forecast?days=14';
  Future<Forecast> forecast() async => Forecast.fromJson(await _getJson(_forecastPath));
  Future<Forecast?> savedForecast() => saved(_forecastPath, Forecast.fromJson);

  /// Tells the household that [amount] was moved to Checking, or with null that it was not.
  Future<void> setMoved(int? amount) => _post('/forecast/moved', {'amount': amount}, timeout: const Duration(seconds: 30));

  Future<Payoff?> payoff() async {
    try {
      return Payoff.fromJson(await _getJson('/payoff'));
    } on BridgeException {
      return null; // payoff card not configured
    }
  }

  /// The months that can be closed, the newest first. Empty when the server is too old to know.
  Future<List<ClosingMonth>> months() async {
    List<ClosingMonth> parse(Map<String, dynamic> j) => [for (final m in j['months'] as List) ClosingMonth.fromJson(m as Map<String, dynamic>)];
    final http.Response res;
    try {
      res = await _read('/months');
    } on BridgeException {
      rethrow;
    } catch (_) {
      return await saved('/months', parse) ?? (throw BridgeException('Can’t connect right now'));
    }
    if (res.statusCode == 404) return const [];
    if (res.statusCode == 401) throw BridgeException('The server did not accept your token');
    if (res.statusCode != 200) throw BridgeException(_serverError(res.statusCode));
    try {
      await cache?.put('$baseUrl/months', res.body);
    } catch (_) {}
    return parse(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// Marks a month as closed for everyone, or with [again] opens it again.
  Future<void> closeMonth(String month, {bool again = false}) => _post('/months/close', {'month': month, if (again) 'again': true},
      timeout: const Duration(seconds: 30), conflict: 'That month can’t be closed anymore');

  /// The plans below settle [month], or without it the month that ended last.
  Future<BalanceProposal> balancingProposal({String? month}) async =>
      BalanceProposal.fromJson(await _getJson('/balancing/proposal${month == null ? '' : '?to=$month'}'));

  Future<RebalanceProposal> rebalanceProposal({required bool includeSavings, String? month}) async =>
      RebalanceProposal.fromJson(await _getJson('/rebalance/proposal?${month == null ? '' : 'from=$month&to=$month&'}includeSavings=${includeSavings ? 1 : 0}'));

  /// Applying returns the entry that undoes it, or null when there was nothing left to change.
  Future<String?> applyRebalance(RebalanceProposal p) async {
    final json = await _post('/rebalance/apply', {'id': p.id, 'from': p.from, 'to': p.to, 'includeSavings': p.includeSavings});
    return json['logId'] as String?;
  }

  Future<WeekWrap> wrap() async => WeekWrap.fromJson(await _getJson('/wrap'));

  /// Covers what last week went over by. Returns the entry that undoes it.
  Future<String?> applyWrap(WeekWrap w, CoverPlan plan) async => (await _post('/wrap/apply', {'to': w.to, 'moves': plan.moves}))['logId'] as String?;

  /// Carries last week over as it is, or with [again] takes that back.
  Future<void> leaveWrap(WeekWrap w, {bool again = false}) => _post('/wrap/leave', {'to': w.to, if (again) 'again': true}, timeout: const Duration(seconds: 30));

  /// Counts a budget by the week, or like a bill by the month. For everyone in the household.
  Future<void> setPace(String budgetId, {required bool monthly}) =>
      _post('/budgets/$budgetId/pace', {'pace': monthly ? 'monthly' : 'weekly'}, timeout: const Duration(seconds: 30));

  Future<SweepProposal> sweepProposal({int? amount, String? month}) async {
    final query = [if (month != null) 'month=$month', if (amount != null) 'amount=$amount'].join('&');
    return SweepProposal.fromJson(await _getJson('/sweep/proposal${query.isEmpty ? '' : '?$query'}'));
  }

  Future<String?> applySweep(SweepProposal p, {int? amount}) async {
    final json = await _post('/sweep/apply', {'id': p.id, 'month': p.month, 'amount': ?amount});
    return json['logId'] as String?;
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
    String conflict = 'Something changed in your budget. Have another look first',
  }) async {
    final http.Response res;
    try {
      res = await _send('POST', path, body: body, timeout: timeout);
    } on BridgeException {
      rethrow;
    } catch (_) {
      throw BridgeException('Can’t connect right now');
    }
    if (_gatewayDown(res.statusCode)) throw BridgeException('Can’t connect right now');
    if (res.statusCode == 401) throw BridgeException('The server did not accept your token');
    if (res.statusCode == 409) throw BridgeConflict(conflict, _now(res.body));
    if (res.statusCode == 500 && path.endsWith('/apply')) throw BridgeException(_applyError(res.body));
    if (res.statusCode != 200) throw BridgeException(_serverError(res.statusCode));
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  static String? _now(String body) {
    try {
      return (jsonDecode(body) as Map<String, dynamic>)['now'] as String?;
    } catch (_) {
      return null;
    }
  }

  static String _serverError(int status) => switch (status) {
        404 => 'Your server doesn’t know this. It may need an update',
        422 || 501 => 'This isn’t set up on your server yet',
        429 => 'Too many tries. Wait a few minutes',
        _ => 'The server had a problem ($status)',
      };

  /// Whether a failed apply left the budget untouched matters, so the bridge's reason is shown.
  static String _applyError(String body) {
    try {
      final error = (jsonDecode(body) as Map<String, dynamic>)['error'];
      if (error is String && error != 'internal error') return 'That didn’t work: $error';
    } catch (_) {}
    return _serverError(500);
  }

  Future<String?> applyBalancing(BalanceProposal p) async {
    final json = await _post('/balancing/apply', {'id': p.id, 'from': p.from, 'to': p.to});
    return json['logId'] as String?;
  }

  /// Returns the number of cells that could not be restored because they were changed since.
  Future<int> revertBalancing(String logId) async {
    final json = await _post('/balancing/revert', {'id': logId});
    return (json['conflicts'] as List).length;
  }

  /// The name the server knows this phone's token by; empty when it has none.
  Future<String> person() async => (await _getJson('/health', cached: false))['name'] as String? ?? '';

  Future<String> health() async {
    final json = await _getJson('/health', cached: false);
    // Without a valid token the bridge only says it is up, so a missing version means the token is wrong.
    final v = json['apiClientVersion'];
    if (v is! String) throw BridgeException('The server did not accept your token');
    return v;
  }
}
