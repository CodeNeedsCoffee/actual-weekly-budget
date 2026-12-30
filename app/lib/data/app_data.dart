import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'bridge_client.dart';
import 'demo.dart';
import 'format.dart';
import 'models.dart';
import 'reminders.dart';
import 'sorter.dart';

/// One thing loaded from the server. The old value stays while a new one is on its way or after it failed.
class Slot<T> {
  T? value;
  String? error;
  bool loading = false;
  int _turn = 0;
}

/// Everything the screens show, in one place, so a change on one screen reaches the others.
class AppData extends ChangeNotifier {
  AppData(this.client, {Reminders? reminders}) : reminders = reminders ?? (client.demo ? DemoReminders() : PhoneReminders()) {
    sorter.addListener(notifyListeners);
  }

  final BridgeClient client;
  final Reminders reminders;
  late final sorter = Sorter(client, onSaved: _sorted, onFailed: loadInbox);

  final week = Slot<WeekView>();
  final inbox = Slot<Inbox>();
  final categories = Slot<List<BudgetCategory>>();
  final forecast = Slot<Forecast>();
  final payoff = Slot<Payoff?>();
  final accounts = Slot<List<AccountSync>>();
  final tidy = Slot<TidyPlan>();
  final wrap = Slot<WeekWrap>();
  final deposits = Slot<List<Deposit>>(); // read when its page is opened
  final history = Slot<List<BalanceLogEntry>>();
  final purchases = Slot<PurchaseList>(); // of the budget whose purchases are open
  String? _listed;
  bool syncing = false;
  int bankHours = 0; // how often the server asks the banks itself; 0: it does not
  DateTime? loadedAt;
  DateTime? _remindAt;
  String me = ''; // the name this phone's token goes by
  bool _gone = false, _quiet = false;

  @override
  void notifyListeners() {
    if (!_gone) super.notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    sorter.dispose();
    super.dispose();
  }

  Future<void> _fill<T>(Slot<T> s, Future<T> Function() get, {Future<T?> Function()? saved}) async {
    final turn = ++s._turn;
    if (!_quiet || s.value == null) {
      s.loading = true;
      notifyListeners();
    }
    if (saved != null && s.value == null) {
      unawaited(saved().then((v) {
        if (v == null || s.value != null || !s.loading || s._turn != turn) return;
        s.value = v;
        notifyListeners();
      }));
    }
    try {
      final v = await get();
      if (s._turn != turn) return; // a newer load is on its way
      s.value = v;
      s.error = null;
    } catch (e) {
      if (s._turn != turn) return;
      s.error = e is BridgeException ? e.message : 'The server sent something unexpected';
    }
    s.loading = false;
    notifyListeners();
  }

  Future<void> loadWeek() => _fill(week, client.weekly, saved: client.savedWeekly);

  Future<void> loadWrap() => _fill(wrap, client.wrap);

  Future<void> loadDeposits() => _fill(deposits, client.deposits);

  /// After a deposit went to other budgets. When it could only be taken apart it is back in Sort.
  Future<void> depositsChanged() => Future.wait([loadDeposits(), loadWeek(), loadWrap(), loadTidy(), loadInbox()]);

  /// Reads what went into a budget. Another budget's list is dropped first, so it never shows under the wrong name.
  Future<void> loadPurchases(String budgetId) {
    if (_listed != budgetId) {
      _listed = budgetId;
      purchases
        ..value = null
        ..error = null;
    }
    return _fill(purchases, () => client.purchases(budgetId));
  }

  /// After a sorted purchase went to other budgets. When it could only be taken apart it is back in Sort.
  Future<void> purchasesChanged() => Future.wait([_loadListed(), loadWeek(), loadWrap(), loadTidy(), loadInbox(), if (deposits.value != null) loadDeposits()]);

  Future<void> _loadListed() async {
    if (_listed != null) await loadPurchases(_listed!);
  }

  void _sorted() {
    loadWeek();
    if (deposits.value != null) loadDeposits();
    loadWrap(); // what was sorted may be from last week
  }

  Future<void> loadInbox() async {
    await Future.wait([_fill(inbox, client.uncategorized), if (categories.value == null) _fill(categories, client.categories)]);
    if (!_gone && inbox.error == null && inbox.value != null) sorter.update(inbox.value!.items);
  }

  Future<void> loadAhead() async {
    await Future.wait([_fill(forecast, client.forecast, saved: client.savedForecast), _fill(payoff, client.payoff)]);
    await _reminderRead;
    if (moveDone && reminderSet != null) await cancelReminder(); // someone else took care of it
  }

  Future<void> _loadMe() async {
    try {
      me = await client.person();
      notifyListeners();
    } on BridgeException catch (_) {}
  }

  Future<void> loadAccounts() => _fill(accounts, () async {
        final s = await client.syncStatus();
        bankHours = s.everyHours;
        return s.accounts;
      });
  Future<void> loadHistory() => _fill(history, () async => (await client.balancingLog()).reversed.toList());

  /// The months waiting to be closed.
  List<ClosingMonth> months = const [];
  String? _closing;

  /// Looks at another month in [tidy].
  Future<void> look(String month) {
    _closing = month;
    tidy.value = null;
    return loadTidy();
  }

  Future<void> loadTidy() => _fill(tidy, () async {
        months = await client.months();
        final closing = months.where((m) => m.month == _closing).firstOrNull ?? months.where((m) => m.due).firstOrNull ?? months.firstOrNull;
        final month = closing?.month;
        final r = await Future.wait<Object?>([
          client.balancingProposal(month: month),
          client.rebalanceProposal(includeSavings: false, month: month),
          client.sweepProposal(month: month).then<SweepProposal?>((s) => s, onError: (_) => null),
          client.recovery(),
        ]);
        return TidyPlan(closing: closing, extra: r[0] as BalanceProposal, spare: r[1] as RebalanceProposal, sweep: r[2] as SweepProposal?, recovery: r[3] as Recovery);
      });

  /// Someone else may have changed things since, so a look at the app starts from fresh numbers.
  void refreshIfOld() {
    final loaded = loadedAt;
    if (loaded == null || client.offlineSince.value != null) {
      loadAll();
      return;
    }
    final age = clock().difference(loaded);
    if (age < const Duration(minutes: 1)) return;
    _quiet = age < const Duration(minutes: 5); // nearly fresh: no need to say it is being checked
    loadAll();
    _quiet = false; // every load above has started by now
  }

  Future<void> loadAll() async {
    loadedAt = clock();
    unawaited(_loadPhone());
    await Future.wait([_loadMe(), loadWeek(), loadWrap(), loadInbox(), loadAhead(), loadAccounts(), loadTidy(), loadHistory(), _loadListed(), if (deposits.value != null) loadDeposits()]);
  }

  /// After budgets were changed by the tidy-up, the wrap-up or an undo.
  Future<void> budgetsChanged() => Future.wait([loadWeek(), loadWrap(), loadTidy(), loadHistory()]);

  /// Asks the banks for new purchases. Returns what went wrong, if anything.
  Future<String?> sync() async {
    if (syncing) return null;
    syncing = true;
    notifyListeners();
    try {
      final r = await client.sync();
      accounts
        ..value = r.accounts
        ..error = null;
      unawaited(Future.wait([loadWeek(), loadWrap(), loadInbox(), loadAhead(), loadTidy()]));
      return r.ok ? null : 'Some of your banks didn’t answer. Try again later.';
    } on BridgeException catch (e) {
      return '${e.message}.';
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  int get staleAccounts => accounts.value?.where((a) => a.stale).length ?? 0;

  // ---- Kept on this phone: which groups are folded, and the repeating reminders ----

  final closed = <String>{};
  final plans = {Repeating.month: const ReminderPlan(day: ReminderPlan.monthEnd, minutes: 18 * 60), Repeating.wrap: const ReminderPlan(day: DateTime.sunday, minutes: 10 * 60), Repeating.sort: const ReminderPlan(day: 0, minutes: 19 * 60)};
  bool _phoneRead = false;
  String get _phoneKey => '${client.baseUrl}#phone';

  Future<void> _loadPhone() async {
    if (_phoneRead) {
      // The phone cannot repeat "the last day of the month" by itself, so the next one is set whenever the app is used.
      final p = plans[Repeating.month]!;
      try {
        if (p.on) await reminders.repeat(Repeating.month, p.next(clock()), ask: false);
      } catch (_) {}
      return;
    }
    _phoneRead = true;
    try {
      final saved = await client.cache?.get(_phoneKey);
      if (saved == null) return;
      final j = jsonDecode(saved.body) as Map<String, dynamic>;
      closed.addAll([for (final g in j['closed'] as List) g as String]);
      if (j['sundays'] == true) plans[Repeating.wrap] = plans[Repeating.wrap]!.having(on: true); // saved before 1.6
      for (final what in Repeating.values) {
        plans[what] = ReminderPlan.read((j['reminders'] as Map?)?[what.name]) ?? plans[what]!;
      }
      notifyListeners();
      for (final MapEntry(key: what, value: p) in plans.entries) {
        if (p.on) await reminders.repeat(what, p.next(clock()), daily: p.day == 0, ask: false);
      }
    } catch (_) {}
  }

  Future<void> _savePhone() async {
    notifyListeners();
    try {
      await client.cache?.put(_phoneKey, jsonEncode({'closed': closed.toList(), 'reminders': {for (final e in plans.entries) e.key.name: e.value}}));
    } catch (_) {}
  }

  void fold(String group) {
    if (!closed.remove(group)) closed.add(group);
    _savePhone();
  }

  /// Turns a repeating reminder on or off, or changes when it comes. False when the phone does not allow notifications.
  Future<bool> setPlan(Repeating what, ReminderPlan p) async {
    try {
      if (p.on) {
        if (!await reminders.repeat(what, p.next(clock()), daily: p.day == 0)) return false;
      } else if (plans[what]!.on) {
        await reminders.cancelRepeating(what);
      }
    } catch (_) {
      return false;
    }
    plans[what] = p;
    await _savePhone();
    return true;
  }

  // ---- Moving money to Checking ----

  /// Someone in the household said the money was moved, and the bank has had less than a week to show it.
  bool get moveDone {
    final fix = forecast.value?.moveFromSavings, moved = forecast.value?.moved;
    if (fix == null || moved == null) return false;
    return fix <= moved.amount * 1.1 && clock().difference(moved.at) < const Duration(days: 7);
  }

  /// Checking needs attention: it could drop under the cushion and nothing was done about it yet.
  bool get checkingAlert => forecast.value != null && forecast.value!.status != 'ok' && !moveDone;

  /// When a reminder still helps: 9 AM on the last day to move it, or 5 PM when that has passed.
  DateTime? get remindTime {
    final by = forecast.value?.moveBy;
    if (by == null) return null;
    for (final hour in const [9, 17]) {
      final t = DateTime(by.year, by.month, by.day, hour);
      if (t.isAfter(clock())) return t;
    }
    return null;
  }

  DateTime? get reminderSet => _remindAt != null && _remindAt!.isAfter(clock()) ? _remindAt : null;

  String get _reminderKey => '${client.baseUrl}#move';

  late final _reminderRead = _loadReminder();
  Future<void> _loadReminder() async {
    try {
      final saved = await client.cache?.get(_reminderKey);
      final at = saved == null ? null : (jsonDecode(saved.body) as Map<String, dynamic>)['remindAt'] as String?;
      if (at != null) _remindAt = DateTime.parse(at);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _setReminder(DateTime? at) async {
    _remindAt = at;
    notifyListeners();
    try {
      await client.cache?.put(_reminderKey, jsonEncode({'remindAt': at?.toIso8601String()}));
    } catch (_) {}
  }

  /// False when the phone does not allow notifications.
  Future<bool> remind(DateTime at) async {
    try {
      if (!await reminders.schedule(at)) return false;
    } catch (_) {
      return false;
    }
    await _setReminder(at);
    return true;
  }

  Future<void> cancelReminder() async {
    try {
      await reminders.cancel();
    } catch (_) {}
    await _setReminder(null);
  }

  /// Both return what went wrong, if anything: the others only hear about it when the server does.
  Future<String?> movedIt() => _tellMoved(forecast.value?.moveFromSavings);
  Future<String?> notMoved() => _tellMoved(null);

  Future<String?> _tellMoved(int? amount) async {
    try {
      await client.setMoved(amount);
    } on BridgeException catch (e) {
      return '${e.message}.';
    }
    await loadAhead();
    return null;
  }
}
