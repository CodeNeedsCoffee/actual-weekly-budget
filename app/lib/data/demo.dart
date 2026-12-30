import 'dart:convert';

import 'package:http/http.dart' as http;

import 'bridge_client.dart';
import 'format.dart';
import 'reminders.dart';

/// The app with a made-up household, for a look around without a server.
BridgeClient demoClient() => BridgeClient(baseUrl: 'https://demo.invalid', token: '', client: DemoBridge(), demo: true);

/// Nothing in the demo is real, so it never puts a notification on the phone.
class DemoReminders implements Reminders {
  @override
  Future<bool> schedule(DateTime at) async => true;
  @override
  Future<void> cancel() async {}
  @override
  Future<bool> repeat(Repeating what, DateTime first, {bool daily = false, bool ask = true}) async => true;
  @override
  Future<void> cancelRepeating(Repeating what) async {}
}

class _Budget {
  _Budget(this.id, this.name, this.group, {this.usual = 0, this.spent = 0, this.carry = 0, this.left = 0, this.monthly = false});
  final String id, name, group;
  final int usual; // what a week gets, in cents
  int spent, carry;
  int left; // of the month, for those counted by the month
  bool monthly;
}

typedef _Part = ({String? id, int amount}); // signed like the money: spending is negative
typedef _Move = ({String from, String to, int amount});

/// Stands in for the server, inside the app: every request is answered here and none reaches the network.
/// Changes work and can be undone, and are gone when the demo is left. Dates follow today's.
class DemoBridge extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final text = request is http.Request ? request.body : '';
    final body = text.isEmpty ? const <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
    final answer = request.method == 'POST' ? _change(request.url.pathSegments, body) : _read(request.url);
    final bytes = utf8.encode(jsonEncode(answer ?? {'error': 'not found'}));
    return http.StreamedResponse(Stream.value(bytes), answer == null ? 404 : 200, contentLength: bytes.length, request: request);
  }

  // ---- The household ----

  final _budgets = [
    _Budget('rent', 'Rent', 'Home', monthly: true),
    _Budget('electric', 'Electric', 'Home', monthly: true, left: 9000),
    _Budget('household', 'Household items', 'Home', usual: 3000, spent: 3640),
    _Budget('groceries', 'Groceries', 'Food', usual: 12500, spent: 6820, carry: 2350),
    _Budget('eating-out', 'Eating out', 'Food', usual: 5000, spent: 2400, carry: -1800),
    _Budget('coffee', 'Coffee', 'Food', usual: 1500, spent: 1120),
    _Budget('gas', 'Gas', 'Everyday', usual: 4500, spent: 1900, carry: 1100),
    _Budget('shopping', 'Shopping', 'Everyday', usual: 4000, spent: 1500),
    _Budget('gifts', 'Gifts', 'Everyday', usual: 2500),
    _Budget('rainy-day', 'Rainy day', 'Savings', monthly: true, left: 15000),
  ];
  /// A month starts fresh, so in its first week nothing comes from the week before.
  DemoBridge() {
    if (!_freshMonth) return;
    for (final b in _budgets) {
      b.carry = 0;
    }
  }

  _Budget _budget(String id) => _budgets.firstWhere((b) => b.id == id);
  String? _name(String? id) => _budgets.where((b) => b.id == id).firstOrNull?.name;

  static const _accounts = [('checking', 'Checking'), ('card', 'Rewards card'), ('savings', 'Savings account')];

  late final _purchases = <Map<String, Object?>>[
    _purchase('market', 0, -6418, 'SQ *CORNER MARKET #0412', 'checking', suggest: 'groceries'),
    {
      ..._purchase('box', 1, -5240, 'BIG BOX STORE #1187', 'card', suggest: 'shopping'),
      'splitSuggestion': {
        'label': 'Half Groceries, half Household items',
        'parts': [
          {'categoryId': 'groceries', 'percent': 50},
          {'categoryId': 'household'},
        ],
      },
    },
    _purchase('noodles', 1, -2375, 'TST* NOODLE HOUSE', 'card', suggest: 'eating-out'),
    {
      ..._purchase('friend', 2, -1800, 'PAYMENT APP 4471', 'checking'),
      'notes': 'Movie tickets',
    },
    _purchase('market-2', 2, -2140, 'SQ *CORNER MARKET #0398', 'checking', suggest: 'groceries'),
    {
      ..._purchase('payment', 2, -7800, 'Card payment', 'checking'),
      'transfer': {'id': 'received', 'account': 'Rewards card', 'date': _day(-1)},
    },
    {
      ..._purchase('received', 1, 7800, 'Payment received', 'card'),
      'transfer': {'id': 'payment', 'account': 'Checking', 'date': _day(-2)},
    },
    _purchase('refund', 3, 1899, 'Refund 88213', 'card'),
  ];

  Map<String, Object?> _purchase(String id, int daysAgo, int amount, String payee, String account, {String? suggest}) => {
        'id': id,
        'date': _day(-daysAgo),
        'amount': amount,
        'payee': payee,
        'account': _accounts.firstWhere((a) => a.$1 == account).$2,
        'accountId': account,
        if (suggest != null) 'suggestion': {'categoryId': suggest, 'categoryName': _name(suggest), 'reason': 'demo'},
      };

  final _sorted = <String, List<_Part>>{}; // by purchase; empty for money that only changed accounts
  final _pairs = <String, String>{};

  late final _deposits = <String, ({int daysAgo, int amount, String payee, List<_Part> parts})>{
    'friends': (daysAgo: 4, amount: 6400, payee: 'Transfer from friends', parts: [(id: 'shopping', amount: 6400)]),
    'marketplace': (daysAgo: 9, amount: 1500, payee: 'Marketplace sale', parts: [(id: 'gifts', amount: 1500)]),
  };

  /// What was already sorted this week. It adds up to what each budget starts with as spent.
  late final _past = <String, ({int daysAgo, int amount, String payee, List<_Part> parts})>{
    for (final (id, daysAgo, budget, amount, payee) in const [
      ('p1', 1, 'groceries', -4385, 'SQ *CORNER MARKET #0412'),
      ('p2', 2, 'groceries', -2435, 'GREEN BASKET #88'),
      ('p3', 2, 'household', -3640, 'BIG BOX STORE #1187'),
      ('p4', 1, 'eating-out', -2400, 'TST* TACO CORNER'),
      ('p5', 0, 'coffee', -520, 'SQ *BEAN THERE'),
      ('p6', 2, 'coffee', -600, 'SQ *BEAN THERE'),
      ('p7', 1, 'gas', -1900, 'FUEL STOP 214'),
      ('p8', 2, 'shopping', -1500, 'BOOK NOOK'),
    ])
      id: (daysAgo: daysAgo, amount: amount, payee: payee, parts: [(id: budget, amount: amount)]),
  };

  Map<String, Object?>? _wrapped; // what was decided about last week
  Map<String, Object?>? _closed; // the month before, once it is closed
  int _moves = 0;
  final _undo = <String, void Function()>{};
  late final _log = <Map<String, Object?>>[_entry('earlier', 'rebalance', 4200, at: today.subtract(const Duration(days: 21)))];

  /// What earlier months are short, and what has been put towards it.
  static const _shortfall = 21000, _extraPay = 12000, _spare = [(from: 'Gas', amount: 3500), (from: 'Gifts', amount: 2500)];
  int _extraUsed = 0, _caughtUp = 0;
  int get _short => _shortfall - _extraUsed - _caughtUp;
  bool _spareUsed = false;

  Map<String, Object?>? _moved; // money moved to Checking
  double _bankHours = 5;

  // ---- Days ----

  static String _iso(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
  static DateTime _add(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);
  static String _day(int fromToday) => _iso(_add(today, fromToday));
  static String get _lastMonth => _iso(DateTime(today.year, today.month - 1)).substring(0, 7);

  /// The first day of this week: Sunday, or the first of the month.
  static DateTime get _weekStart => _add(_lastWeekEnd, 1);
  static bool get _freshMonth => _weekStart.day == 1;

  /// The last day of the week before: weeks start on Sunday, and with the month.
  static DateTime get _lastWeekEnd {
    final sunday = _add(today, -(today.weekday % 7)), first = DateTime(today.year, today.month);
    return _add(sunday.isBefore(first) ? first : sunday, -1);
  }

  /// Sundays still to come this month, each the start of another week's money.
  static int get _weeksAfter {
    final monthEnd = DateTime(today.year, today.month + 1, 0).day;
    return (monthEnd - today.day + today.weekday % 7) ~/ 7;
  }

  // ---- Reading ----

  Object? _read(Uri u) => switch (u.path) {
        '/health' => {'ok': true, 'apiClientVersion': 'demo', 'name': ''},
        '/weekly' => {'date': _day(0), 'categories': [for (final b in _budgets) _week(b)]},
        '/categories' => {
            'categories': [
              for (final b in _budgets) {'id': b.id, 'name': b.name, 'group': b.group, 'isIncome': false},
            ],
          },
        '/transactions/uncategorized' => {
            'transactions': [
              for (final p in _purchases)
                if (!_sorted.containsKey(p['id'])) p,
            ],
            'frequent': ['groceries', 'eating-out', 'coffee', 'gas', 'household', 'shopping'],
            'accounts': [for (final (id, name) in _accounts) {'id': id, 'name': name}],
          },
        '/deposits' => {
            'deposits': [
              for (final MapEntry(key: id, value: d) in _deposits.entries)
                {
                  'id': id,
                  'date': _day(-d.daysAgo),
                  'amount': d.amount,
                  'payee': d.payee,
                  'account': 'Checking',
                  'parts': [for (final p in d.parts) {'categoryId': p.id, 'name': _name(p.id), 'amount': p.amount}],
                },
            ],
          },
        '/purchases' => _listed(u.queryParameters['category']!),
        '/wrap' => _wrap(),
        '/forecast' => _forecast(),
        '/payoff' => {'card': 'Rewards card', 'cardOwed': 42800, 'safeNow': 0, 'safeTotal': 42800, 'afterIncome': 42800, 'incomeLateDays': 7},
        '/months' => {
            'months': [
              {
                'month': _lastMonth,
                'ended': true,
                'closed': _closed,
                'due': _closed == null && today.day <= 7,
                'unsorted': 0,
              },
            ],
          },
        '/balancing/proposal' => _extra(),
        '/rebalance/proposal' => _rebalance(savings: u.queryParameters['includeSavings'] == '1'),
        '/sweep/proposal' => {'id': 'sweep', 'month': _lastMonth, 'free': 0, 'total': 0, 'takes': <Object>[], 'stillOverspent': -_short},
        '/recovery' => {
            'months': [
              {'month': _lastMonth, 'complete': true, 'extra': _extraPay, 'applied': _extraUsed, 'overspent': _short},
              {'month': _day(0).substring(0, 7), 'complete': false, 'extra': 0, 'applied': 0, 'overspent': _short},
            ],
            'totalExtra': _extraPay,
            'applied': _extraUsed,
            'poolRemaining': _extraPay - _extraUsed,
            'overspentNow': _short,
            'leftToRecover': (_short - (_extraPay - _extraUsed)).clamp(0, _shortfall),
          },
        '/balancing/log' => {'entries': _log},
        '/sync/status' => _banks(),
        _ => null,
      };

  Map<String, Object?> _listed(String budget) {
    // Early in the week the made-up days would fall in the week before, where their amounts do not belong.
    String day(int daysAgo) {
      final d = _add(today, -daysAgo);
      return _iso(d.isBefore(_weekStart) ? _weekStart : d);
    }

    final all = [
      for (final p in _purchases)
        if (_sorted[p['id']] case final parts? when parts.isNotEmpty) {...p, 'date': day(daysBetween(DateTime.parse(p['date']! as String), today)), 'parts': parts},
      for (final MapEntry(key: id, value: p) in _past.entries)
        {'id': id, 'date': day(p.daysAgo), 'amount': p.amount, 'payee': p.payee, 'account': 'Rewards card', 'parts': p.parts},
    ]..sort((a, b) => (b['date']! as String).compareTo(a['date']! as String));
    int here(Map<String, Object?> p) => (p['parts']! as List<_Part>).fold(0, (s, x) => s + (x.id == budget ? x.amount : 0));
    return {
      'week': _iso(_weekStart),
      'purchases': [
        for (final p in all)
          if (here(p) != 0) {...p, 'here': here(p), 'parts': [for (final x in p['parts']! as List<_Part>) {'categoryId': x.id, 'name': _name(x.id), 'amount': x.amount}]},
      ],
    };
  }

  Map<String, Object?> _week(_Budget b) {
    final allowance = b.monthly ? b.left + b.spent : b.usual + b.carry;
    final left = allowance - b.spent;
    final month = b.monthly ? b.left : left + b.usual * _weeksAfter;
    return {
      'id': b.id,
      'name': b.name,
      'group': b.group,
      'pace': b.monthly ? 'monthly' : 'weekly',
      'allowance': allowance,
      'usual': b.monthly ? allowance : b.usual,
      'carry': b.monthly ? 0 : b.carry,
      'spentThisWeek': b.spent,
      'remainingThisWeek': left,
      'monthRemaining': month,
      'overspent': month < 0 ? -month : 0,
    };
  }

  Map<String, Object?> _wrap() {
    if (_freshMonth) {
      return {'to': _iso(_lastWeekEnd), 'freshMonth': true, 'over': <Object>[], 'left': <Object>[], 'suggested': <Object>[], 'unsorted': 0, 'decision': null};
    }
    final weekly = [for (final b in _budgets) if (!b.monthly) b];
    final over = [for (final b in weekly) if (b.carry < 0) b];
    final left = [for (final b in weekly) if (b.carry > 0) b]..sort((a, b) => b.carry.compareTo(a.carry));
    final spare = {for (final b in left) b.id: b.carry};
    final savings = _budget('rainy-day');
    return {
      'to': _iso(_lastWeekEnd),
      'over': [for (final b in over) {'id': b.id, 'name': b.name, 'amount': -b.carry, 'usual': b.usual}],
      'left': [
        for (final b in left) {'id': b.id, 'name': b.name, 'amount': b.carry, 'usual': b.usual, 'savings': false},
        if (savings.left > 0) {'id': savings.id, 'name': savings.name, 'amount': savings.left, 'usual': 0, 'savings': true},
      ],
      'suggested': [
        for (final b in over)
          for (final (from, amount) in _cover(-b.carry, spare)) {'fromId': from, 'toId': b.id, 'amount': amount},
      ],
      'unsorted': 0,
      'decision': _wrapped,
    };
  }

  /// Takes [need] from what is spare, the most first, and marks it as taken.
  static List<(String, int)> _cover(int need, Map<String, int> spare) => [
        for (final id in spare.keys.toList())
          if (need > 0 && spare[id]! > 0)
            () {
              final take = need < spare[id]! ? need : spare[id]!;
              need -= take;
              spare[id] = spare[id]! - take;
              return (id, take);
            }(),
      ];

  /// Two weeks of Checking, with pay on time and with pay a week late. The late one dips under the cushion.
  Map<String, Object?> _forecast() {
    const cushion = 50000, late = 7;
    const bills = {3: ('Phone', -8500), 8: ('Electric', -9000), 9: ('Rent', -145000), 10: ('Internet', -7000)};
    const payday = 6, pay = 150000;
    var onTime = 230000, careful = 230000;
    final path = <Map<String, Object?>>[];
    for (var i = 0; i <= 14; i++) {
      final bill = bills[i];
      if (i > 0) {
        onTime -= 1700;
        careful -= 1700;
      }
      if (bill != null) {
        onTime += bill.$2;
        careful += bill.$2;
      }
      if (i == payday) onTime += pay;
      if (i == payday + late) careful += pay;
      path.add({
        'date': _day(i),
        'items': [
          if (bill != null) {'name': bill.$1, 'amount': bill.$2, 'kind': 'bill'},
          if (i == payday) {'name': 'Payday', 'amount': pay, 'kind': 'income'},
        ],
        'balanceWith': onTime,
        'balanceWithout': careful,
      });
    }
    Map<String, Object?> low(String line) {
      final d = path.reduce((a, b) => (b[line]! as int) < (a[line]! as int) ? b : a);
      return {'date': d['date'], 'amount': d[line]};
    }

    final lowest = low('balanceWithout'), short = cushion - (lowest['amount']! as int);
    return {
      'today': _day(0),
      'status': short <= 0 ? 'ok' : short <= cushion ? 'tight' : 'bounce',
      'startBalance': 230000,
      'buffer': cushion,
      'lowWithoutIncome': lowest,
      'lowWithIncome': low('balanceWith'),
      'fix': short <= 0 ? null : {'moveFromSavings': short, 'before': path.firstWhere((d) => (d['balanceWithout']! as int) < cushion)['date'], 'stillShort': 0},
      'cardTotal': -14300,
      'warnings': <String>[],
      'path': path,
      'moved': _moved,
    };
  }

  Map<String, Object?> _extra() {
    final use = _extraUsed > 0 ? 0 : _extraPay.clamp(0, _short);
    return {
      'id': 'extra',
      'from': _lastMonth,
      'to': _lastMonth,
      'totalAllocated': use,
      'months': [
        {
          'month': _lastMonth,
          'surplus': _extraPay,
          'used': _extraUsed,
          'allocated': use,
          'overspentAfter': use - _short,
          'moves': [if (use > 0) {'name': 'Shopping', 'add': use}],
        },
      ],
    };
  }

  List<_Move> _catchUp({required bool savings}) {
    var need = _short;
    final moves = <_Move>[];
    for (final s in [if (!_spareUsed) ..._spare, if (savings) (from: 'Rainy day', amount: _shortfall)]) {
      final take = need < s.amount ? need : s.amount;
      if (take > 0) moves.add((from: s.from, to: 'Shopping', amount: take));
      need -= take;
    }
    return moves;
  }

  Map<String, Object?> _rebalance({required bool savings}) {
    final moves = _catchUp(savings: savings);
    final total = moves.fold(0, (s, m) => s + m.amount);
    return {
      'id': 'rebalance',
      'from': _lastMonth,
      'to': _lastMonth,
      'includeSavings': savings,
      'total': total,
      'moves': [for (final m in moves) {'month': _lastMonth, 'from': m.from, 'to': m.to, 'amount': m.amount}],
      'overspentAfter': [
        {'month': _lastMonth, 'amount': total - _short},
      ],
    };
  }

  Map<String, Object?> _banks() => {
        'everyHours': 12,
        'accounts': [
          for (final (id, name) in _accounts) {'id': id, 'name': name, 'hoursAgo': _bankHours, 'latestTransaction': _day(-1), 'stale': false},
        ],
      };

  // ---- Changing ----

  static const _done = {'ok': true};

  Object? _change(List<String> path, Map<String, dynamic> body) {
    switch (path) {
      case ['transactions', final id, 'category']:
        return _sort(id, [(id: body['categoryId'] as String, amount: _amount(id))]);
      case ['transactions', final id, 'split']:
        return _sort(id, _shares(_amount(id), body['parts'] as List));
      case ['transactions', final id, 'transfer']:
        final other = body['otherId'] as String?;
        if (other != null) {
          _pairs[id] = other;
          _sorted[other] = const [];
        }
        return _sort(id, const []);
      case ['transactions', final id, 'uncategorize']:
        for (final p in _sorted.remove(id) ?? const <_Part>[]) {
          _spend(p, back: true);
        }
        _sorted.remove(_pairs.remove(id));
        return _done;
      case ['deposits', final id]:
        final d = _deposits[id]!;
        final parts = [for (final p in body['parts'] as List) (id: (p as Map)['categoryId'] as String?, amount: p['amount'] as int)];
        for (final p in d.parts) {
          _spend(p, back: true);
        }
        parts.forEach(_spend);
        _deposits[id] = (daysAgo: d.daysAgo, amount: d.amount, payee: d.payee, parts: parts);
        return _done;
      case ['purchases', final id]:
        final parts = [for (final p in body['parts'] as List) (id: (p as Map)['categoryId'] as String?, amount: p['amount'] as int)];
        final past = _past[id];
        for (final p in past?.parts ?? _sorted[id]!) {
          _spend(p, back: true);
        }
        parts.forEach(_spend);
        if (past != null) {
          _past[id] = (daysAgo: past.daysAgo, amount: past.amount, payee: past.payee, parts: parts);
        } else {
          _sorted[id] = parts;
        }
        return _done;
      case ['budgets', 'move']:
        final m = (from: body['fromId'] as String, to: body['toId'] as String, amount: body['amount'] as int);
        _give(m);
        final id = _remember('move', m.amount, () => _give((from: m.to, to: m.from, amount: m.amount)));
        _log.last['names'] = [_name(m.from), _name(m.to)];
        return {'ok': true, 'logId': id};
      case ['budgets', final id, 'pace']:
        final b = _budget(id), monthly = body['pace'] == 'monthly';
        if (b.monthly != monthly) {
          if (monthly) b.left = b.usual + b.carry - b.spent + b.usual * _weeksAfter;
          b.monthly = monthly;
        }
        return _done;
      case ['forecast', 'moved']:
        final amount = body['amount'] as int?;
        _moved = amount == null ? null : {'amount': amount, 'at': clock().toIso8601String(), 'by': ''};
        return _done;
      case ['sync']:
        _bankHours = 0;
        return {..._banks(), 'ok': true, 'error': null};
      case ['months', 'close']:
        _closed = body['again'] == true ? null : {'at': clock().toUtc().toIso8601String(), 'by': ''};
        return _done;
      case ['wrap', 'leave']:
        _wrapped = body['again'] == true ? null : {'how': 'left', 'by': ''};
        return _done;
      case ['wrap', 'apply']:
        final moves = [
          for (final m in body['moves'] as List) (from: (m as Map)['fromId'] as String, to: m['toId'] as String, amount: m['amount'] as int),
        ];
        final total = moves.fold(0, (s, m) => s + m.amount);
        moves.forEach(_give);
        final id = _remember('wrap', total, () {
          for (final m in moves) {
            _give((from: m.to, to: m.from, amount: m.amount));
          }
          _wrapped = null;
        });
        _wrapped = {'how': 'moved', 'by': '', 'total': total, 'logId': id};
        return {'ok': true, 'logId': id};
      case ['balancing', 'apply']:
        final use = _extra()['totalAllocated']! as int;
        _extraUsed += use;
        return {'ok': true, 'logId': _remember('apply', use, () => _extraUsed -= use)};
      case ['rebalance', 'apply']:
        final savings = body['includeSavings'] == true, before = _spareUsed;
        final total = _rebalance(savings: savings)['total']! as int;
        _caughtUp += total;
        _spareUsed = true;
        return {
          'ok': true,
          'logId': _remember('rebalance', total, () {
            _caughtUp -= total;
            if (!before) _spareUsed = false; // this was the change that used it
          }),
        };
      case ['balancing', 'revert']:
        _undo.remove(body['id'])?.call();
        _log.removeWhere((e) => e['id'] == body['id']);
        return {'conflicts': <Object>[]};
    }
    return null;
  }

  int _amount(String id) => _purchases.firstWhere((p) => p['id'] == id)['amount']! as int;

  Object _sort(String id, List<_Part> parts) {
    parts.forEach(_spend);
    _sorted[id] = parts;
    return _done;
  }

  /// Exact amounts, or percents where the part without one gets the rest, as on the real server.
  static List<_Part> _shares(int amount, List parts) {
    final given = <int?>[for (final p in parts) (p as Map)['amount'] as int? ?? (p['percent'] == null ? null : (amount * (p['percent'] as num) / 100).round())];
    var open = given.indexOf(null);
    if (open < 0) open = given.length - 1;
    final rest = amount - [for (final (i, g) in given.indexed) if (i != open) g!].fold<int>(0, (a, b) => a + b);
    return [for (final (i, p) in parts.indexed) (id: (p as Map)['categoryId'] as String, amount: i == open ? rest : given[i]!)];
  }

  void _spend(_Part p, {bool back = false}) {
    if (p.id == null) return;
    final b = _budget(p.id!), amount = back ? -p.amount : p.amount;
    b.spent -= amount;
    if (b.monthly) b.left += amount;
  }

  void _give(_Move m) {
    void add(_Budget b, int amount) => b.monthly ? b.left += amount : b.carry += amount;
    add(_budget(m.from), -m.amount);
    add(_budget(m.to), m.amount);
  }

  String _remember(String kind, int total, void Function() undo) {
    final id = 'change-${++_moves}';
    _undo[id] = undo;
    _log.add(_entry(id, kind, total, at: clock()));
    return id;
  }

  static Map<String, Object?> _entry(String id, String kind, int total, {required DateTime at}) =>
      {'id': id, 'at': at.toUtc().toIso8601String(), 'kind': kind, 'by': '', 'used': {_lastMonth: total}, 'moved': total, 'cells': 2};
}
