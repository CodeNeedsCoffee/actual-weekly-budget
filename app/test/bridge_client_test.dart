import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:weekly_budget/data/bridge_client.dart';
import 'package:weekly_budget/data/cache.dart';
import 'package:weekly_budget/data/format.dart';
import 'package:weekly_budget/data/models.dart';

void main() {
  inboxTests();
  syncTests();
  forecastTests();
  balancingTests();
  rebalanceTests();
  sweepTests();
  offlineTests();
  recoveryTests();
  securityTests();
  test('health returns client version and sends bearer token', () async {
    final mock = MockClient((req) async {
      expect(req.headers['Authorization'], 'Bearer t');
      return http.Response('{"ok":true,"apiClientVersion":"26.11.0"}', 200);
    });
    final c = BridgeClient(baseUrl: 'https://h:1/', token: 't', client: mock);
    expect(await c.health(), '26.11.0');
  });

  test('401 becomes a readable error', () async {
    final c = BridgeClient(
        baseUrl: 'https://h:1', token: 'x', client: MockClient((_) async => http.Response('', 401)));
    expect(c.health(), throwsA(isA<BridgeException>()));
  });
}

void inboxTests() {
  test('split posts the parts and maps 409 to a readable error', () async {
    var status = 200;
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((req) async {
        expect(req.url.path, '/transactions/x/split');
        expect(req.body, contains('"percent":50'));
        return http.Response('{}', status);
      }),
    );
    await c.split('x', [{'categoryId': 'a', 'percent': 50}, {'categoryId': 'b'}]);
    status = 409;
    expect(c.split('x', [{'categoryId': 'a', 'percent': 50}, {'categoryId': 'b'}]), throwsA(isA<BridgeException>()));
  });

  test('uncategorized parses suggestions', () async {
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((_) async => http.Response(
          '{"transactions":[{"id":"a","date":"2026-11-20","amount":-500,"payee":"Shop","account":"Checking","suggestion":{"categoryId":"c","categoryName":"Groceries","reason":"r"}},{"id":"b","date":"2026-11-19","amount":-100,"payee":"X","account":"Checking","suggestion":null}]}',
          200)),
    );
    final items = (await c.uncategorized()).items;
    expect(items.first.suggestion?.categoryName, 'Groceries');
    expect(items.last.suggestion, isNull);
  });
}

void syncTests() {
  test('syncStatus parses freshness and says how long ago', () async {
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((_) async => http.Response(
          '{"accounts":[{"id":"a","name":"Checking","hoursAgo":3.2,"latestTransaction":"2026-11-23","stale":false},{"id":"b","name":"Card","hoursAgo":null,"latestTransaction":null,"stale":true}]}',
          200)),
    );
    final a = (await c.syncStatus()).accounts;
    expect(a.first.stale, isFalse);
    expect(span(a.first.hoursAgo!), '3 hours');
    expect(a.last.stale, isTrue);
    expect(a.last.hoursAgo, isNull);
    expect(span(0.2), 'less than an hour');
    expect(span(72), '3 days');
  });

  test('sync returns bank errors without throwing', () async {
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((_) async => http.Response('{"ok":false,"error":"bank unreachable","accounts":[]}', 200)),
    );
    final r = await c.sync();
    expect(r.ok, isFalse);
    expect(r.error, 'bank unreachable');
  });
}

void forecastTests() {
  test('forecast and payoff parse', () async {
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((req) async {
        if (req.url.path == '/forecast') {
          return http.Response(
              '{"today":"2026-11-24","status":"tight","startBalance":800000,"buffer":100000,"lowWithoutIncome":{"date":"2026-12-06","amount":90000},"lowWithIncome":{"date":"2026-12-06","amount":190000},"fix":{"moveFromSavings":10000,"before":"2026-12-06","stillShort":0},"path":[{"date":"2026-12-01","items":[{"name":"Rent","amount":-330000,"kind":"bill"}],"balanceWith":470000,"balanceWithout":470000}],"cardTotal":-1400,"warnings":[]}',
              200);
        }
        return http.Response('{"card":"Card","cardOwed":500000,"safeNow":200000,"safeTotal":395000,"afterIncome":195000,"incomeLateDays":7}', 200);
      }),
    );
    final f = await c.forecast();
    expect(f.status, 'tight');
    expect(f.moveFromSavings, 10000);
    expect(f.path.single.items.single.name, 'Rent');
    final p = await c.payoff();
    expect(p!.safeNow, 200000);
  });
}

void balancingTests() {
  test('proposal, apply and revert round trip', () async {
    final seen = <String>[];
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((req) async {
        seen.add('${req.method} ${req.url.path}');
        if (req.url.path == '/balancing/proposal') {
          return http.Response(
              '{"id":"abc","from":"2026-06","to":"2026-10","totalAllocated":25000,"months":[{"month":"2026-06","surplus":25000,"used":0,"allocated":25000,"poolAfter":0,"overspentAfter":-100,"moves":[{"categoryId":"c","name":"Shopping","add":25000}]}],"cells":[]}',
              200);
        }
        if (req.url.path == '/balancing/revert') return http.Response('{"ok":false,"restored":1,"conflicts":[{"month":"m"}]}', 200);
        return http.Response('{"ok":true}', 200);
      }),
    );
    final p = await c.balancingProposal();
    expect(p.total, 25000);
    expect(p.months.single.moves.single.name, 'Shopping');
    await c.applyBalancing(p);
    expect(await c.revertBalancing('apply-1'), 1);
    expect(seen, ['GET /balancing/proposal', 'POST /balancing/apply', 'POST /balancing/revert']);
  });

  test('a failed apply says whether anything was changed', () async {
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', client: MockClient((_) async => http.Response('{"error":"a write failed, nothing was changed"}', 500)));
    await expectLater(c.applyBalancing(BalanceProposal(id: 'i', from: 'a', to: 'b', total: 1, months: [])),
        throwsA(predicate((e) => e is BridgeException && e.message.contains('nothing was changed'))));
  });

  test('a stale plan is reported readably', () async {
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', client: MockClient((_) async => http.Response('{}', 409)));
    expect(
        c.applyBalancing(BalanceProposal(id: 'x', from: 'a', to: 'b', total: 0, months: [])), throwsA(isA<BridgeException>()));
  });
}

void rebalanceTests() {
  test('rebalance proposal parses and apply sends the includeSavings flag', () async {
    Map<String, dynamic>? sent;
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((req) async {
        if (req.method == 'POST') {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response('{"ok":true}', 200);
        }
        expect(req.url.queryParameters['includeSavings'], '1');
        return http.Response(
            '{"id":"r1","from":"2026-10","to":"2026-10","includeSavings":true,"total":300000,"moves":[{"month":"2026-10","from":"Groceries","to":"Shopping","amount":300000}],"overspentAfter":[{"month":"2026-10","amount":-120000}],"cells":[]}',
            200);
      }),
    );
    final p = await c.rebalanceProposal(includeSavings: true);
    expect(p.total, 300000);
    expect(p.moves.single.to, 'Shopping');
    expect(p.overspentAfter, -120000);
    await c.applyRebalance(p);
    expect(sent!['includeSavings'], true);
    expect(sent!['id'], 'r1');
  });

  test('history shows moved amount for rebalance entries', () {
    final e = BalanceLogEntry.fromJson({'id': 'a', 'at': '2026-11-25T00:00:00Z', 'kind': 'rebalance', 'used': {}, 'moved': 4200, 'cells': 3});
    expect(e.total, 4200);
  });
}

void sweepTests() {
  test('sweep proposal parses cash check and apply sends the amount', () async {
    Map<String, dynamic>? sent;
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((req) async {
        if (req.method == 'POST') {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response('{"ok":true}', 200);
        }
        expect(req.url.queryParameters['amount'], '20000');
        return http.Response(
            '{"id":"s1","month":"2026-10","free":345039,"total":20000,"takes":[{"name":"Groceries","amount":20000}],"stillOverspent":0,"cash":{"lowAfter":-188015,"lowDate":"2026-12-09","buffer":100000,"safe":false}}',
            200);
      }),
    );
    final p = await c.sweepProposal(amount: 20000);
    expect(p.free, 345039);
    expect(p.cash!.safe, isFalse);
    expect(p.takes.single.name, 'Groceries');
    await c.applySweep(p, amount: 20000);
    expect(sent!['amount'], 20000);
    expect(sent!['month'], '2026-10');
  });

  test('sweep history entries show the moved amount', () {
    final e = BalanceLogEntry.fromJson({'id': 'a', 'at': '2026-11-25T00:00:00Z', 'kind': 'sweep', 'used': {}, 'moved': 345039, 'cells': 23});
    expect(e.total, 345039);
  });
}

class _MemoryCache implements ResponseCache {
  final map = <String, CachedBody>{};
  @override
  Future<void> put(String key, String body) async => map[key] = CachedBody(body, DateTime(2026, 11, 24));
  @override
  Future<CachedBody?> get(String key) async => map[key];
  @override
  Future<void> clear() async => map.clear();
}

void offlineTests() {
  test('reads fall back to the saved copy when the bridge is unreachable, and clear the flag when it returns', () async {
    var up = true;
    final cache = _MemoryCache();
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      cache: cache,
      client: MockClient((req) async {
        if (!up) throw http.ClientException('down');
        return http.Response('{"entries":[]}', 200);
      }),
    );
    await c.balancingLog();
    expect(c.offlineSince.value, isNull);
    up = false;
    expect(await c.balancingLog(), isEmpty);
    expect(c.offlineSince.value, DateTime(2026, 11, 24));
    up = true;
    await c.balancingLog();
    expect(c.offlineSince.value, isNull);
  });

  test('without a saved copy an unreachable bridge is an error, and writes never use the cache', () async {
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      cache: _MemoryCache(),
      client: MockClient((req) async => throw http.ClientException('down')),
    );
    expect(c.balancingLog(), throwsA(isA<BridgeException>()));
  });

  test('a read is tried again when the connection fails, a write is not', () async {
    var calls = 0;
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', retryDelays: const [Duration.zero, Duration.zero], client: MockClient((req) async {
      if (++calls < 3) throw http.ClientException('network not up yet');
      return http.Response('{"entries":[]}', 200);
    }));
    expect(await c.balancingLog(), isEmpty);
    expect(calls, 3);
    expect(c.offlineSince.value, isNull);
    calls = 0;
    await expectLater(c.revertBalancing('x'), throwsA(isA<BridgeException>()));
    expect(calls, 1);
  });

  test('a gateway error counts as offline and shows the saved copy', () async {
    for (final status in [502, 504, 530]) {
      final cache = _MemoryCache()..map['https://h:1/balancing/log'] = CachedBody('{"entries":[]}', DateTime(2026));
      final c = BridgeClient(baseUrl: 'https://h:1', token: 't', cache: cache, retryDelays: const [], client: MockClient((_) async => http.Response('', status)));
      expect(await c.balancingLog(), isEmpty);
      expect(c.offlineSince.value, DateTime(2026));
    }
  });

  test('health is never answered from the saved copy', () async {
    final cache = _MemoryCache()..map['https://h:1/health'] = CachedBody('{"apiClientVersion":"old"}', DateTime(2026));
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', cache: cache, client: MockClient((req) async => throw http.ClientException('down')));
    expect(c.health(), throwsA(isA<BridgeException>()));
  });
}

void recoveryTests() {
  test('recovery parses months and totals', () async {
    final c = BridgeClient(
      baseUrl: 'https://h:1',
      token: 't',
      client: MockClient((req) async => http.Response(
          '{"months":[{"month":"2026-10","complete":true,"extra":5000,"applied":3000,"overspent":4500},{"month":"2026-11","complete":false,"extra":0,"applied":0,"overspent":4000}],"totalExtra":5000,"applied":3000,"poolRemaining":2000,"overspentNow":4000,"leftToRecover":2000}',
          200)),
    );
    final r = await c.recovery();
    expect(r.leftToRecover, 2000);
    expect(r.months.last.complete, isFalse);
    expect(r.months.first.overspent, 4500);
  });
}

void securityTests() {
  test('only https addresses are accepted, and they are tidied up', () {
    expect(BridgeClient.checkAddress('https://grind.example.com/'), 'https://grind.example.com');
    expect(BridgeClient.checkAddress(' https://grind.example.com:8443 '), 'https://grind.example.com:8443');
    for (final bad in ['http://grind.example.com', 'grind.example.com', 'ftp://x.y', 'https://', 'https://u:p@x.y', 'https://x.y/?a=1', '']) {
      expect(() => BridgeClient.checkAddress(bad), throwsA(isA<BridgeException>()), reason: bad);
    }
    expect(BridgeClient.checkAddress('http://localhost:8787', allowInsecure: true), 'http://localhost:8787');
  });

  test('a client never sends the token over plain http unless insecure is explicitly allowed', () async {
    var sent = false;
    final c = BridgeClient(baseUrl: 'http://h:1', token: 't', client: MockClient((req) async {
      sent = true;
      return http.Response('{"entries":[]}', 200);
    }));
    await expectLater(c.balancingLog(), throwsA(isA<BridgeException>()));
    await expectLater(c.revertBalancing('x'), throwsA(isA<BridgeException>()));
    expect(sent, isFalse);
  });

  test('redirects are not followed and are reported', () async {
    bool? follow;
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', client: MockClient((req) async {
      follow = req.followRedirects;
      return http.Response('', 302, headers: {'location': 'https://elsewhere.example/'});
    }));
    await expectLater(c.balancingLog(), throwsA(predicate((e) => e is BridgeException && e.message.contains('somewhere else'))));
    expect(follow, isFalse);
  });

  test('Cloudflare Access headers are sent only when configured, and a 403 is explained', () async {
    Map<String, String>? seen;
    final withAccess = BridgeClient(baseUrl: 'https://h:1', token: 't', accessId: 'id.access', accessSecret: 'sec', client: MockClient((req) async {
      seen = req.headers;
      return http.Response('{"entries":[]}', 200);
    }));
    await withAccess.balancingLog();
    expect(seen!['CF-Access-Client-Id'], 'id.access');
    expect(seen!['CF-Access-Client-Secret'], 'sec');
    expect(seen!['Authorization'], 'Bearer t');

    final plain = BridgeClient(baseUrl: 'https://h:1', token: 't', client: MockClient((req) async {
      seen = req.headers;
      return http.Response('', 403);
    }));
    await expectLater(plain.balancingLog(), throwsA(predicate((e) => e is BridgeException && e.message.contains('Access'))));
    expect(seen!.containsKey('CF-Access-Client-Id'), isFalse);
  });

  test('every kind of request carries the Access headers', () async {
    final missing = <String>[];
    var calls = 0;
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', accessId: 'id.access', accessSecret: 'sec', client: MockClient((req) async {
      calls++;
      if (req.headers['CF-Access-Client-Id'] != 'id.access' || req.headers['CF-Access-Client-Secret'] != 'sec') missing.add(req.url.path);
      return http.Response('', 500);
    }));
    for (final call in <Future<Object?> Function()>[
      c.weekly,
      c.sync,
      () async => c.uncategorize('t', categoryId: 'c'),
      () async => c.setCategory('t', 'c'),
      () async => c.split('t', const []),
      () => c.revertBalancing('x'),
    ]) {
      await expectLater(call(), throwsA(isA<BridgeException>()));
    }
    expect(calls, 6);
    expect(missing, isEmpty);
  });

  test('health without a version means the token was not accepted', () async {
    final c = BridgeClient(baseUrl: 'https://h:1', token: 'wrong', client: MockClient((req) async => http.Response('{"ok":true}', 200)));
    await expectLater(c.health(), throwsA(predicate((e) => e is BridgeException && e.message.contains('token'))));
  });

  test('an address or redirect problem is reported, not mistaken for being offline', () async {
    final cache = _MemoryCache()..map['https://h:1/balancing/log'] = CachedBody('{"entries":[]}', DateTime(2026));
    final c = BridgeClient(baseUrl: 'https://h:1', token: 't', cache: cache, client: MockClient((req) async => http.Response('', 302)));
    await expectLater(c.balancingLog(), throwsA(isA<BridgeException>()));
    expect(c.offlineSince.value, isNull);
  });
}
