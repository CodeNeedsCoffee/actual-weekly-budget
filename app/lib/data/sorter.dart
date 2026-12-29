import 'package:flutter/foundation.dart';

import 'bridge_client.dart';
import 'format.dart';
import 'models.dart';

/// Where a purchase goes: one category, a split, or nowhere because the money only changed accounts.
class Choice {
  const Choice.category(String this.categoryId, this.label) : parts = null, otherId = null, accountId = null;
  const Choice.split(List<Map<String, dynamic>> this.parts, this.label) : categoryId = null, otherId = null, accountId = null;

  /// Linked to its other side ([otherId]), or to an account where that has not shown up yet.
  const Choice.transfer(this.label, {this.otherId, this.accountId}) : categoryId = null, parts = null;
  final String? otherId, accountId;
  bool get isTransfer => otherId != null || accountId != null;
  final String? categoryId;
  final List<Map<String, dynamic>>? parts;
  final String label;
}

class SortStep {
  SortStep(this.item, this.choice, {this.batch});
  final InboxTransaction item;
  final Choice? choice; // null = skipped
  final int? batch; // sorted along with others from the same shop, and undone with them
}

/// Goes through the purchases one at a time. Choices are saved in the background, in order, so the next
/// purchase shows at once; one that could not be saved comes back to the list.
class Sorter extends ChangeNotifier {
  Sorter(this._client, {this.onSaved, this.onFailed});
  final BridgeClient _client;
  final VoidCallback? onSaved, onFailed; // called when the last waiting save is done

  List<InboxTransaction> queue = [];
  List<SortStep> log = [];
  String? problem;

  final _want = <String, Choice>{}; // what the person chose
  final _pairs = <String, InboxTransaction>{}; // the other side of a transfer, settled along with it
  final _saved = <String, Choice>{}; // what the server has
  Future<void> _tail = Future.value();
  int _waiting = 0;
  bool _changed = false, _failed = false, _gone = false;

  InboxTransaction? get current => queue.firstOrNull;
  int get total => queue.length + log.length;
  int get skipped => log.where((s) => s.choice == null).length;
  int get unsorted => queue.length + skipped;
  bool isSaved(InboxTransaction t) => _saved.containsKey(t.id);

  /// Takes in a fresh list without losing the place: what is being looked at stays in front.
  void update(List<InboxTransaction> fresh) {
    final settled = {for (final p in _pairs.values) p.id};
    final open = {for (final t in fresh) if (!_want.containsKey(t.id) && !settled.contains(t.id)) t.id: t};
    if (queue.isEmpty) log = []; // a finished round starts over, skipped ones included
    for (final s in log) {
      open.remove(s.item.id);
    }
    queue = [for (final t in queue) ?open.remove(t.id), ...open.values];
    notifyListeners();
  }

  void pick(Choice c) => _next(c);
  void skip() => _next(null);

  void _next(Choice? c) {
    final t = queue.removeAt(0);
    problem = null;
    log.add(SortStep(t, c));
    if (c != null) {
      if (c.otherId != null) {
        final other = queue.where((x) => x.id == c.otherId).firstOrNull ?? log.where((s) => s.item.id == c.otherId).firstOrNull?.item;
        if (other != null) _pairs[t.id] = other;
        queue.removeWhere((x) => x.id == c.otherId);
        log.removeWhere((s) => s.item.id == c.otherId); // skipped earlier
      }
      _want[t.id] = c;
      _settle(t);
    }
    notifyListeners();
  }

  /// The other purchases from the shop that was sorted last, when it went to one budget.
  List<InboxTransaction> get alike {
    final last = log.lastOrNull;
    if (last?.choice?.categoryId == null) return const [];
    final shop = shopName(last!.item.payee).toLowerCase();
    return [
      for (final t in queue)
        if (shopName(t.payee).toLowerCase() == shop &&
            (t.amount < 0) == (last.item.amount < 0) &&
            t.transfer == null &&
            t.statement == null &&
            !(t.splitSuggestion?.fromStatement ?? false))
          t,
    ];
  }

  /// Puts [alike] in the same budget.
  void pickAlike() {
    final same = alike;
    if (same.isEmpty) return;
    final choice = log.last.choice!, batch = log.length;
    problem = null;
    for (final t in same) {
      queue.remove(t);
      log.add(SortStep(t, choice, batch: batch));
      _want[t.id] = choice;
      _settle(t);
    }
    notifyListeners();
  }

  /// How many the last step sorted at once.
  int get lastCount => log.lastOrNull?.batch == null ? 1 : log.where((s) => s.batch == log.last.batch).length;

  void undo() {
    if (log.isEmpty) return;
    final batch = log.last.batch;
    do {
      _undoOne();
    } while (batch != null && log.lastOrNull?.batch == batch);
    notifyListeners();
  }

  void _undoOne() {
    final last = log.removeLast();
    problem = null;
    queue.insert(0, last.item);
    final other = _pairs.remove(last.item.id);
    if (other != null) queue.insert(1, other);
    if (last.choice != null) {
      _want.remove(last.item.id);
      _settle(last.item);
    }
  }

  /// Goes back to the skipped ones.
  void again() {
    queue = [for (final s in log) if (s.choice == null) s.item, ...queue];
    log = [];
    problem = null;
    notifyListeners();
  }

  void _settle(InboxTransaction t) {
    _waiting++;
    _tail = _tail.then((_) => _bringInLine(t)).whenComplete(() {
      _waiting--;
      if (_gone) return;
      if (_waiting == 0) {
        if (_changed) onSaved?.call();
        if (_failed) onFailed?.call();
        _changed = _failed = false;
      }
      notifyListeners();
    });
  }

  /// Makes the server match what was chosen last for [t].
  Future<void> _bringInLine(InboxTransaction t) async {
    final has = _saved[t.id];
    if (identical(has, _want[t.id])) return;
    try {
      if (has != null) {
        try {
          await _client.uncategorize(t.id, categoryId: has.categoryId, transfer: has.isTransfer);
        } on BridgeConflict {
          return _leave(t, '${shopName(t.payee)} was changed on another phone, so it stays as it is now.');
        }
        _saved.remove(t.id);
        _changed = true;
      }
      final want = _want[t.id];
      if (want == null) return;
      await (want.isTransfer
          ? _client.transfer(t.id, otherId: want.otherId, accountId: want.accountId)
          : want.parts == null
              ? _client.setCategory(t.id, want.categoryId!)
              : _client.split(t.id, want.parts!));
      _saved[t.id] = want;
      _changed = true;
    } on BridgeConflict catch (e) {
      _leave(t, '${shopName(t.payee)} was already sorted${e.now == null ? '' : ' into ${e.now}'}, so it stays there.');
    } catch (e) {
      final why = e is BridgeException ? e.message : 'Something went wrong';
      _failed = true;
      queue.removeWhere((x) => x.id == t.id);
      log.removeWhere((s) => s.item.id == t.id);
      final still = _saved[t.id];
      if (still != null) {
        _want[t.id] = still;
        log.add(SortStep(t, still));
        problem = still.isTransfer ? '${shopName(t.payee)} is still a transfer. $why.' : '${shopName(t.payee)} is still in ${still.label}. $why.';
      } else {
        _want.remove(t.id);
        queue.add(t);
        final other = _pairs.remove(t.id);
        if (other != null) queue.add(other);
        problem = '${shopName(t.payee)} wasn’t saved, so it’s back in the list. $why.';
      }
    }
  }

  /// Someone else dealt with [t] first: their choice stands, and it is not asked again here.
  void _leave(InboxTransaction t, String why) {
    _failed = _changed = true; // read both lists again
    _saved.remove(t.id);
    _want.remove(t.id);
    _pairs.remove(t.id); // comes back with the next list if it is still open
    queue.removeWhere((x) => x.id == t.id);
    log.removeWhere((s) => s.item.id == t.id);
    problem = why;
  }

  @override
  void dispose() {
    _gone = true; // saves still under way finish on their own
    super.dispose();
  }
}
