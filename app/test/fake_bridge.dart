import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:weekly_budget/data/bridge_client.dart';
import 'package:weekly_budget/data/cache.dart';
import 'package:weekly_budget/data/reminders.dart';

class FakeReminders implements Reminders {
  DateTime? at;
  @override
  Future<bool> schedule(DateTime t) async {
    at = t;
    return true;
  }

  @override
  Future<void> cancel() async {
    at = null;
  }

  final repeating = <Repeating, (DateTime, bool)>{}; // first time, daily
  @override
  Future<bool> repeat(Repeating what, DateTime first, {bool daily = false, bool ask = true}) async {
    repeating[what] = (first, daily);
    return true;
  }

  @override
  Future<void> cancelRepeating(Repeating what) async => repeating.remove(what);
}

Map cat(String n, String g, int allow, int spent, int month, {int carry = 0, int older = 0, bool monthly = false}) => {
  'usual': allow - carry,
  'carry': carry,
  'older': older,
  'pace': monthly ? 'monthly' : 'weekly',
  'id': n,
  'name': n,
  'group': g,
  'allowance': allow,
  'spentThisWeek': spent,
  'remainingThisWeek': allow - spent,
  'monthRemaining': month,
  'overspent': month < 0 ? -month : 0,
};
final cats = [
  cat('Rent', 'Home', 0, 0, 0, monthly: true),
  cat('Electric', 'Home', 2200, 0, 2200, monthly: true),
  cat('Internet', 'Home', 0, 0, 0),
  cat('Household items', 'Home', 3400, 5210, 1890),
  cat('Groceries', 'Food', 14200, 8635, 21400),
  cat('Eating out', 'Food', 6000, 4875, 7100, carry: -4500, older: -20000),
  cat('Coffee', 'Food', 1800, 1450, 2300),
  cat('Shopping', 'Everyday', 0, 6420, -38215),
  cat('Gas', 'Everyday', 4500, 1200, 8100),
  cat('Gym', 'Everyday', 0, 0, 0),
  cat('Gifts', 'Everyday', 5200, 2600, 7800),
];
Map day(String d, List items, int w, int wo) => {'date': d, 'items': items, 'balanceWith': w, 'balanceWithout': wo};
Map it(String n, int a, String k) => {'name': n, 'amount': a, 'kind': k};

/// A bridge with made-up numbers. Applying a tidy-up step changes the later answers, as the real one does.
class FakeBridge {
  FakeBridge({this.cache});
  final ResponseCache? cache;
  var applied = <String>[];
  var forecast = 'tight';
  var down = false;
  int reads = 0;
  bool failWrites = false;
  List deposit = [
    {'categoryId': 'Electric', 'name': 'Electric', 'amount': 30000},
  ];
  List spent = [ // what the purchase in Eating out is made of
    {'categoryId': 'Eating out', 'name': 'Eating out', 'amount': -2375},
  ];
  int again = 0; // more purchases from the first shop
  String? conflictNow; // set: someone else was first, and it is now here
  Map? moved; // what either person said about moving money
  String me = 'Ann';
  Map? wrapped; // the decision about last week
  Map<String, dynamic>? rent; // a payment with an emailed statement, and what the bridge says about it
  List? months; // what can be closed; null: a server from before closing
  String date = '2026-12-23';
  bool freshMonth = false;
  bool nothingOver = false, transfers = false;
  int unsorted = 0;
  final sent = <String>[]; // every write, as "path body"
  List path() {
    final ev = {
      '2026-12-26': [it('Phone', -8500, 'bill')],
      '2026-12-29': [it('Payday', 150000, 'income')],
      '2026-12-30': [it('Electric', -12500, 'bill'), it('Internet', -7000, 'bill')],
      '2027-01-01': [it('Rent', -189000, 'bill')],
    };
    var w = 284000, o = 284000;
    if (forecast == 'bounce') w = o = 200000;
    if (forecast == 'ok') w = o = 500000;
    return [
      for (var i = 0; i <= 14; i++)
        () {
          final d = DateTime(2026, 12, 23 + i).toIso8601String().substring(0, 10);
          final items = ev[d] ?? [];
          for (final e in items) {
            w += e['amount'] as int;
            if ((e['amount'] as int) < 0) o += e['amount'] as int;
          }
          w -= 1700;
          o -= 1700;
          return day(d, items, w, o);
        }(),
    ];
  }

  Object? body(http.Request r) {
    final u = r.url;
    if (r.method == 'POST') {
      sent.add('${u.path} ${r.body}');
      if (u.path == '/deposits/v') {
        deposit = [for (final p in (jsonDecode(r.body) as Map)['parts'] as List) {...p as Map, 'name': p['categoryId']}];
      }
      if (u.path == '/purchases/p') {
        spent = [for (final p in (jsonDecode(r.body) as Map)['parts'] as List) {...p as Map, 'name': p['categoryId']}];
      }
      if (u.path == '/budgets/move') return {'ok': true, 'logId': 'move'};
      if (u.path == '/wrap/apply') {
        final total = ((jsonDecode(r.body) as Map)['moves'] as List).fold<int>(0, (s, m) => s + ((m as Map)['amount'] as int));
        wrapped = {'how': 'moved', 'by': me, 'total': total, 'logId': 'wrap'};
        return {'ok': true, 'logId': 'wrap'};
      }
      if (u.path == '/months/close') {
        final j = jsonDecode(r.body) as Map;
        for (final m in months!) {
          if (m['month'] != j['month']) continue;
          m['closed'] = j['again'] == true ? null : {'at': '2026-12-31T20:00:00', 'by': me};
          m['due'] = j['again'] == true;
        }
      }
      if (u.path == '/wrap/leave') wrapped = (jsonDecode(r.body) as Map)['again'] == true ? null : {'how': 'left', 'by': me};
      if (u.path.endsWith('revert') && (jsonDecode(r.body) as Map)['id'] == 'wrap') wrapped = null;
      if (u.path.endsWith('/apply')) {
        final k = u.path.split('/')[1];
        applied.add(k);
        return {'ok': true, 'logId': k};
      }
      if (u.path.endsWith('revert')) {
        applied.remove((jsonDecode(r.body) as Map)['id']);
        return {'conflicts': []};
      }
      if (u.path == '/forecast/moved') {
        final amount = (jsonDecode(r.body) as Map)['amount'];
        moved = amount == null ? null : {'amount': amount, 'at': '2026-12-23T08:00:00', 'by': me};
      }
      return {'ok': true};
    }
    final over = 38215 - (applied.contains('balancing') ? 24000 : 0) - (applied.contains('rebalance') ? 9300 : 0);
    return switch (u.path) {
      '/health' => {'ok': true, 'apiClientVersion': '1', 'name': me},
      '/weekly' => {'date': date, 'categories': cats},
      '/months' => months == null ? null : {'months': months},
      '/wrap' => () {
        final covered = wrapped?['total'] as int? ?? 0;
        return {
          'from': '2026-12-13',
          'to': '2026-12-19',
          'over': [
            if (!nothingOver && covered < 4500) {'id': 'Eating out', 'name': 'Eating out', 'amount': 4500 - covered, 'usual': 10500},
          ],
          'left': [
            if (covered < 4500) {'id': 'Groceries', 'name': 'Groceries', 'amount': 4500 - covered, 'usual': 9700, 'savings': false},
            {'id': 'Gas', 'name': 'Gas', 'amount': 2000, 'usual': 2500, 'savings': false},
            {'id': 'Savings', 'name': 'Savings', 'amount': 15000, 'usual': 0, 'savings': true},
          ],
          'suggested': [
            if (!nothingOver && covered < 4500) {'fromId': 'Groceries', 'toId': 'Eating out', 'amount': 4500 - covered},
          ],
          'unsorted': unsorted,
          'freshMonth': freshMonth,
          'decision': wrapped,
        };
      }(),
      '/purchases' => {
        'week': '2026-12-20',
        'purchases': [
          for (final p in spent)
            if (p['categoryId'] == u.queryParameters['category'])
              {'id': 'p', 'date': '2026-12-22', 'amount': -2375, 'here': p['amount'], 'payee': 'TST* NOODLE HOUSE', 'account': 'Rewards card', 'notes': 'Lunch with Kim', 'parts': spent, 'fixed': false},
          if (u.queryParameters['category'] == 'Eating out')
            {'id': 'q', 'date': '2026-12-10', 'amount': -5000, 'here': -5000, 'payee': 'Loan', 'account': 'Checking', 'notes': '', 'parts': [{'categoryId': 'Eating out', 'name': 'Eating out', 'amount': -5000}], 'fixed': true},
        ],
      },
      '/deposits' => {
        'deposits': [
          {'id': 'v', 'date': '2026-12-18', 'amount': 30000, 'payee': 'Transfer from friends', 'account': 'Checking', 'parts': deposit},
        ],
      },
      '/categories' => {
        'categories': [
          for (final c in cats) {...c, 'isIncome': false},
          {'id': 'Pay', 'name': 'Pay', 'group': 'Income', 'isIncome': true},
        ],
      },
      '/transactions/uncategorized' => {
        'frequent': ['Groceries', 'Eating out', 'Coffee', 'Gas', 'Household items', 'Shopping'],
        'accounts': [
          {'id': 'chk', 'name': 'Checking'},
          {'id': 'card', 'name': 'Rewards card'},
          {'id': 'sav', 'name': 'Savings account'},
        ],
        'transactions': [
          if (rent != null)
            {
              'id': 'rent',
              'date': '2026-12-22',
              'amount': -210000,
              'payee': 'Example Apartments',
              'account': 'Checking',
              'accountId': 'chk',
              'suggestion': {'categoryId': 'Rent', 'categoryName': 'Rent', 'reason': 'x'},
              ...rent!,
            },
          if (transfers) ...[
            {'id': 'out', 'date': '2026-12-21', 'amount': -6400, 'payee': 'Card payment', 'account': 'Checking', 'accountId': 'chk', 'transfer': {'id': 'into', 'account': 'Rewards card', 'date': '2026-12-19'}},
            {'id': 'into', 'date': '2026-12-19', 'amount': 6400, 'payee': 'Payment received', 'account': 'Rewards card', 'accountId': 'card', 'transfer': {'id': 'out', 'account': 'Checking', 'date': '2026-12-21'}},
          ],
          {
            'id': '1',
            'accountId': 'chk',
            'date': '2026-12-21',
            'amount': -6418,
            'payee': 'SQ *CORNER MARKET #0412',
            'account': 'Checking',
            'suggestion': {'categoryId': 'Groceries', 'categoryName': 'Groceries', 'reason': 'x'},
          },
          for (var i = 0; i < again; i++)
            {'id': 'again$i', 'date': '2026-12-18', 'amount': -1000 - i, 'payee': 'SQ *CORNER MARKET #03$i', 'account': 'Checking', 'accountId': 'chk', 'notes': i == 0 ? 'Party snacks' : ''},
          {
            'id': '2',
            'date': '2026-12-20',
            'amount': -8240,
            'payee': 'BIG BOX STORE #1187 SPRINGFIELD',
            'account': 'Rewards card',
            'suggestion': {'categoryId': 'Shopping', 'categoryName': 'Shopping', 'reason': 'x'},
            'splitSuggestion': {
              'label': 'Split 50% Groceries + Household items',
              'parts': [
                {'categoryId': 'Groceries', 'percent': 50},
                {'categoryId': 'Household items'},
              ],
            },
          },
          {'id': '3', 'date': '2026-12-12', 'amount': 1899, 'payee': 'Refund 88213', 'account': 'Rewards card'},
        ],
      },
      '/forecast' => () {
        final p = path();
        final lo = p.reduce((a, b) => b['balanceWithout'] < a['balanceWithout'] ? b : a),
            lw = p.reduce((a, b) => b['balanceWith'] < a['balanceWith'] ? b : a);
        final low = lo['balanceWithout'] as int;
        final first = p.where((d) => d['balanceWithout'] < 100000).firstOrNull;
        return {
          'today': '2026-12-23',
          'status': low < 0
              ? 'bounce'
              : low < 100000
              ? 'tight'
              : 'ok',
          'startBalance': p.first['balanceWith'],
          'buffer': 100000,
          'lowWithoutIncome': {'date': lo['date'], 'amount': low},
          'lowWithIncome': {'date': lw['date'], 'amount': lw['balanceWith']},
          'fix': low < 100000 ? {'moveFromSavings': 100000 - low, 'before': first!['date'], 'stillShort': 0} : null,
          'cardTotal': -14300,
          'warnings': ['Schedule "Water" has no account, so it is counted against Checking'],
          'path': p,
          'moved': moved,
        };
      }(),
      '/payoff' => {
        'card': 'Rewards card',
        'cardOwed': 128400,
        'safeNow': 0,
        'safeTotal': 90000,
        'afterIncome': 90000,
        'incomeLateDays': 7,
      },
      '/balancing/proposal' => {
        'id': 'a',
        'from': '2026-10',
        'to': '2026-11',
        'totalAllocated': applied.contains('balancing') ? 0 : 24000,
        'months': [
          {
            'month': '2026-10',
            'surplus': 10000,
            'used': 0,
            'allocated': 10000,
            'overspentAfter': -21000,
            'moves': [
              {'name': 'Shopping', 'add': 10000},
            ],
          },
          {
            'month': '2026-11',
            'surplus': 14000,
            'used': 0,
            'allocated': 14000,
            'overspentAfter': -14215,
            'moves': [
              {'name': 'Shopping', 'add': 14000},
            ],
          },
        ],
      },
      '/balancing/log' => {
        'entries': [
          {'id': 'x', 'at': '2026-12-01T20:00:00Z', 'by': 'Ben', 'kind': 'rebalance', 'used': {}, 'moved': 6200, 'cells': 4},
          {
            'id': 'y',
            'at': '2026-12-01T20:01:00Z',
            'kind': 'apply',
            'used': {'2026-09': 12000},
            'cells': 4,
          },
        ],
      },
      '/rebalance/proposal' =>
        u.query.endsWith('1')
            ? {
                'id': 'r2',
                'from': '2026-11',
                'to': '2026-11',
                'includeSavings': true,
                'total': over,
                'moves': [
                  {'month': '2026-11', 'from': 'Savings', 'to': 'Shopping', 'amount': over},
                ],
                'overspentAfter': [
                  {'month': '2026-11', 'amount': 0},
                ],
              }
            : applied.contains('rebalance')
            ? {
                'id': 'r',
                'from': '2026-11',
                'to': '2026-11',
                'includeSavings': false,
                'total': 0,
                'moves': [],
                'overspentAfter': [
                  {'month': '2026-11', 'amount': -over},
                ],
              }
            : {
                'id': 'r',
                'from': '2026-11',
                'to': '2026-11',
                'includeSavings': false,
                'total': 9300,
                'moves': [
                  {'month': '2026-11', 'from': 'Gas', 'to': 'Shopping', 'amount': 5200},
                  {'month': '2026-11', 'from': 'Gifts', 'to': 'Shopping', 'amount': 4100},
                ],
                'overspentAfter': [
                  {'month': '2026-11', 'amount': -(over - 9300)},
                ],
              },
      '/sweep/proposal' => {'id': 's', 'month': '2026-11', 'free': 0, 'total': 0, 'takes': [], 'stillOverspent': -28915},
      '/recovery' => {
        'months': [
          {'month': '2026-11', 'complete': true, 'extra': 14000, 'applied': 0, 'overspent': over},
          {'month': '2026-12', 'complete': false, 'extra': 0, 'applied': 0, 'overspent': over},
        ],
        'totalExtra': 24000,
        'applied': 0,
        'poolRemaining': 24000,
        'overspentNow': over,
        'leftToRecover': 14215,
      },
      '/sync/status' => {
        'accounts': [
          {'id': '1', 'name': 'Checking', 'hoursAgo': 6.0, 'latestTransaction': '2026-12-22', 'stale': false},
          {'id': '2', 'name': 'Savings', 'hoursAgo': 6.0, 'latestTransaction': '2026-12-18', 'stale': false},
          {'id': '3', 'name': 'Rewards card', 'hoursAgo': 74.0, 'latestTransaction': '2026-12-20', 'stale': true},
        ],
      },
      _ => null,
    };
  }

  late final client = BridgeClient(
    baseUrl: 'https://budget.example.com',
    token: 't',
    cache: cache,
    retryDelays: const [],
    client: MockClient((r) async {
      if (down || (failWrites && r.method == 'POST')) return http.Response('', 502);
      if (conflictNow != null && r.url.path.startsWith('/transactions/')) return http.Response(jsonEncode({'error': 'already sorted', 'now': conflictNow}), 409);
      if (r.method == 'GET') reads++;
      final b = body(r);
      return http.Response.bytes(utf8.encode(jsonEncode(b ?? {})), b == null ? 404 : 200);
    }),
  );
}
