import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:weekly_budget/data/bridge_client.dart';
import 'package:weekly_budget/data/cache.dart';
import 'package:weekly_budget/screens/home_shell.dart';

class _Saved implements ResponseCache {
  @override
  Future<void> put(String key, String body) async {}
  @override
  Future<CachedBody?> get(String key) async =>
      key.endsWith('/weekly') ? CachedBody('{"categories":[]}', DateTime.now()) : null;
  @override
  Future<void> clear() async {}
}

void main() {
  testWidgets('the offline banner offers a retry and goes away once the bridge answers', (t) async {
    var up = false;
    final client = BridgeClient(
      baseUrl: 'https://h.example',
      token: 't',
      cache: _Saved(),
      retryDelays: const [],
      client: MockClient((r) async => up && r.url.path == '/weekly' ? http.Response('{"categories":[]}', 200) : http.Response('', 502)),
    );
    await t.pumpWidget(MaterialApp(home: HomeShell(client: client)));
    await t.pumpAndSettle();
    expect(find.textContaining('Offline'), findsOneWidget);
    up = true;
    await t.tap(find.descendant(of: find.ancestor(of: find.textContaining('Offline'), matching: find.byType(Row)), matching: find.text('Try again')));
    await t.pumpAndSettle();
    expect(find.textContaining('Offline'), findsNothing);
  });
}
