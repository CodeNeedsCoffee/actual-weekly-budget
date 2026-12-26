import 'package:flutter/foundation.dart';

import 'bridge_client.dart';
import 'format.dart';
import 'models.dart';

/// Where a purchase goes: one category, or a split.
class Choice {
  const Choice.category(String this.categoryId, this.label) : parts = null;
  const Choice.split(List<Map<String, dynamic>> this.parts, this.label) : categoryId = null;
  final String? categoryId;
  final List<Map<String, dynamic>>? parts;
  final String label;
}

class SortStep {
  SortStep(this.item, this.choice);
  final InboxTransaction item;
  final Choice? choice; // null = skipped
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
    final open = {for (final t in fresh) if (!_want.containsKey(t.id)) t.id: t};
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
      _want[t.id] = c;
      _settle(t);
    }
    notifyListeners();
  }

  void undo() {
    if (log.isEmpty) return;
    final last = log.removeLast();
    problem = null;
    queue.insert(0, last.item);
    if (last.choice != null) {
      _want.remove(last.item.id);
      _settle(last.item);
    }
    notifyListeners();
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
          await _client.uncategorize(t.id, categoryId: has.categoryId);
        } on BridgeConflict {
          return _leave(t, '${shopName(t.payee)} was changed on another phone, so it stays as it is now.');
        }
        _saved.remove(t.id);
        _changed = true;
      }
      final want = _want[t.id];
      if (want == null) return;
      await (want.parts == null ? _client.setCategory(t.id, want.categoryId!) : _client.split(t.id, want.parts!));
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
        problem = '${shopName(t.payee)} is still in ${still.label}. $why.';
      } else {
        _want.remove(t.id);
        queue.add(t);
        problem = '${shopName(t.payee)} wasn’t saved, so it’s back in the list. $why.';
      }
    }
  }

  /// Someone else dealt with [t] first: their choice stands, and it is not asked again here.
  void _leave(InboxTransaction t, String why) {
    _failed = _changed = true; // read both lists again
    _saved.remove(t.id);
    _want.remove(t.id);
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
