import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'bridge_client.dart';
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

/// What the person did about moving money to Checking.
class MoveNote {
  MoveNote({this.moved, this.at, this.remindAt});
  factory MoveNote.fromJson(Map<String, dynamic> j) => MoveNote(
        moved: j['moved'] as int?,
        at: j['at'] == null ? null : DateTime.parse(j['at'] as String),
        remindAt: j['remindAt'] == null ? null : DateTime.parse(j['remindAt'] as String),
      );
  final int? moved; // cents they said they moved
  final DateTime? at, remindAt;
  Map<String, dynamic> toJson() => {'moved': moved, 'at': at?.toIso8601String(), 'remindAt': remindAt?.toIso8601String()};
}

/// Everything the screens show, in one place, so a change on one screen reaches the others.
class AppData extends ChangeNotifier {
  AppData(this.client, {Reminders? reminders}) : reminders = reminders ?? PhoneReminders() {
    sorter.addListener(notifyListeners);
  }

  final BridgeClient client;
  final Reminders reminders;
  late final sorter = Sorter(client, onSaved: loadWeek, onFailed: loadInbox);

  final week = Slot<WeekView>();
  final inbox = Slot<Inbox>();
  final categories = Slot<List<BudgetCategory>>();
  final forecast = Slot<Forecast>();
  final payoff = Slot<Payoff?>();
  final accounts = Slot<List<AccountSync>>();
  final tidy = Slot<TidyPlan>();
  final history = Slot<List<BalanceLogEntry>>();
  bool syncing = false;
  DateTime? loadedAt;
  MoveNote move = MoveNote();
  bool _gone = false;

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
    s.loading = true;
    notifyListeners();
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

  Future<void> loadInbox() async {
    await Future.wait([_fill(inbox, client.uncategorized), if (categories.value == null) _fill(categories, client.categories)]);
    if (!_gone && inbox.error == null && inbox.value != null) sorter.update(inbox.value!.items);
  }

  Future<void> loadAhead() => Future.wait([_fill(forecast, client.forecast, saved: client.savedForecast), _fill(payoff, client.payoff)]);
  Future<void> loadAccounts() => _fill(accounts, client.syncStatus);
  Future<void> loadHistory() => _fill(history, () async => (await client.balancingLog()).reversed.toList());

  Future<void> loadTidy() => _fill(tidy, () async {
        final r = await Future.wait<Object?>([
          client.balancingProposal(),
          client.rebalanceProposal(includeSavings: false),
          client.sweepProposal().then<SweepProposal?>((s) => s, onError: (_) => null),
          client.recovery(),
        ]);
        return TidyPlan(extra: r[0] as BalanceProposal, spare: r[1] as RebalanceProposal, sweep: r[2] as SweepProposal?, recovery: r[3] as Recovery);
      });

  Future<void> loadAll() async {
    loadedAt = clock();
    await Future.wait([_loadMove(), loadWeek(), loadInbox(), loadAhead(), loadAccounts(), loadTidy(), loadHistory()]);
  }

  /// After budgets were changed by the tidy-up or an undo.
  Future<void> budgetsChanged() => Future.wait([loadWeek(), loadTidy(), loadHistory()]);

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
      unawaited(Future.wait([loadWeek(), loadInbox(), loadAhead(), loadTidy()]));
      return r.ok ? null : 'Some of your banks didn’t answer. Try again later.';
    } on BridgeException catch (e) {
      return '${e.message}.';
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  int get staleAccounts => accounts.value?.where((a) => a.stale).length ?? 0;

  // ---- Moving money to Checking ----

  /// They said the money was moved, and the bank has had less than a week to show it.
  bool get moveDone {
    final fix = forecast.value?.moveFromSavings, moved = move.moved, at = move.at;
    if (fix == null || moved == null || at == null) return false;
    return fix <= moved * 1.1 && clock().difference(at) < const Duration(days: 7);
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

  DateTime? get reminderSet => move.remindAt != null && move.remindAt!.isAfter(clock()) ? move.remindAt : null;

  // Kept in the encrypted copy, because it holds an amount.
  String get _moveKey => '${client.baseUrl}#move';

  Future<void> _loadMove() async {
    try {
      final saved = await client.cache?.get(_moveKey);
      if (saved != null) move = MoveNote.fromJson(jsonDecode(saved.body) as Map<String, dynamic>);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _setMove(MoveNote m) async {
    move = m;
    notifyListeners();
    try {
      await client.cache?.put(_moveKey, jsonEncode(m.toJson()));
    } catch (_) {}
  }

  /// False when the phone does not allow notifications.
  Future<bool> remind(DateTime at) async {
    try {
      if (!await reminders.schedule(at)) return false;
    } catch (_) {
      return false;
    }
    await _setMove(MoveNote(remindAt: at));
    return true;
  }

  Future<void> _dropReminder() async {
    try {
      await reminders.cancel();
    } catch (_) {}
  }

  Future<void> cancelReminder() async {
    await _dropReminder();
    await _setMove(MoveNote());
  }

  Future<void> movedIt() async {
    final amount = forecast.value?.moveFromSavings;
    if (amount == null) return;
    if (reminderSet != null) await _dropReminder();
    await _setMove(MoveNote(moved: amount, at: clock()));
  }

  Future<void> notMoved() => _setMove(MoveNote());
}
