import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';

enum _Kind { extra, spare, sweep, savings }

/// Closing a month: what can still be settled as yes-or-no questions, then the month is marked as done. After every yes
/// the plan is worked out again, so each question is about the budget as it stands.
class TidyScreen extends StatefulWidget {
  const TidyScreen({super.key, required this.data, required this.onSort, this.month});
  final AppData data;
  final VoidCallback onSort;
  final String? month; // "2026-12"; without it the newest that is not closed

  /// How closing stands, in a few words.
  static String note(TidyPlan p) {
    final c = p.closing, asks = p.questions == 0 ? null : plural(p.questions, 'quick question');
    if (c == null) return asks == null ? 'Nothing to do right now' : '$asks for you';
    final month = monthOf(c.month);
    if (c.closed) return '$month is closed';
    return asks == null ? '$month can be closed' : '$month: $asks';
  }

  @override
  State<TidyScreen> createState() => _TidyScreenState();
}

class _TidyScreenState extends State<TidyScreen> {
  AppData get _data => widget.data;
  final _answered = <_Kind>{};
  final _applied = <String>[]; // log entries of this visit, oldest first
  int _caughtUp = 0, _toSavings = 0; // cents, this visit
  int? _overBefore;
  bool _starting = true, _busy = false, _allMoves = false;
  bool _reopened = false; // looking at what a closed month can still settle
  String? _problem;
  RebalanceProposal? _fromSavings; // only asked for when the person wants to use Savings
  SweepProposal? _customSweep;
  int? _sweepAmount;

  @override
  void initState() {
    super.initState();
    // The numbers may be from when the app was opened. After this frame, because it tells other screens too.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final waiting = widget.month ?? _data.months.where((m) => m.due).firstOrNull?.month ?? _data.months.firstOrNull?.month;
      await (waiting == null ? _data.loadTidy() : _data.look(waiting));
      if (mounted) setState(() => _starting = false);
    });
  }

  List<_Kind> _open(TidyPlan p) => [
        if (_fromSavings != null) _Kind.savings,
        if (p.hasExtra) _Kind.extra,
        if (p.hasSpare) _Kind.spare,
        if (p.hasSweep) _Kind.sweep,
      ].where((k) => !_answered.contains(k)).toList();

  void _answer(_Kind k) => setState(() {
        _answered.add(k);
        _allMoves = false;
        _problem = null;
        if (k == _Kind.savings) _fromSavings = null;
      });

  Future<void> _yes(_Kind k, TidyPlan p) async {
    setState(() {
      _busy = true;
      _problem = null;
      _overBefore ??= p.closing == null ? p.recovery.overspentNow : _overAt(p, p.closing!.month);
    });
    final c = _data.client;
    try {
      final sweep = _customSweep ?? p.sweep;
      final id = await switch (k) {
        _Kind.extra => c.applyBalancing(p.extra),
        _Kind.spare => c.applyRebalance(p.spare),
        _Kind.savings => c.applyRebalance(_fromSavings!),
        _Kind.sweep => c.applySweep(sweep!, amount: _sweepAmount),
      };
      if (id != null) _applied.add(id);
      if (k == _Kind.sweep) {
        _toSavings += sweep!.total;
      } else {
        _caughtUp += switch (k) { _Kind.extra => p.extra.total, _Kind.spare => p.spare.total, _ => _fromSavings!.total };
      }
      await _data.budgetsChanged();
      if (mounted) _answer(k);
    } on BridgeException catch (e) {
      await _data.budgetsChanged(); // a failed change may have left something to undo, or the plan moved on
      if (mounted) setState(() => _problem = '${e.message}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close(ClosingMonth m, {bool again = false}) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _data.client.closeMonth(m.month, again: again);
    } on BridgeException catch (e) {
      _problem = '${e.message}.';
    }
    await _data.loadTidy();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (again) _answered.clear();
    });
  }

  void _sort() {
    Navigator.of(context).popUntil((r) => r.isFirst);
    widget.onSort();
  }

  void _lookAt(ClosingMonth m) {
    setState(() {
      _answered.clear();
      _applied.clear();
      _caughtUp = _toSavings = 0;
      _overBefore = null;
      _fromSavings = null;
      _customSweep = null;
      _sweepAmount = null;
      _problem = null;
    });
    _data.look(m.month);
  }

  Future<void> _undoAll() async {
    final closing = _data.tidy.value?.closing;
    setState(() => _busy = true);
    var left = 0;
    String? problem;
    try {
      if (closing != null && closing.closed) await _data.client.closeMonth(closing.month, again: true);
      while (_applied.isNotEmpty) {
        left += await _data.client.revertBalancing(_applied.last);
        _applied.removeLast();
      }
    } on BridgeException catch (e) {
      problem = '${e.message}.';
    }
    await _data.budgetsChanged();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (problem == null) {
        _answered.clear();
        _caughtUp = _toSavings = 0;
        _overBefore = null;
      }
    });
    say(context, problem ?? (left == 0 ? 'Undone. Your budgets are back to how they were' : '${plural(left, 'budget')} changed since and ${left == 1 ? 'was' : 'were'} left alone'));
  }

  Future<void> _lookAtSavings() async {
    setState(() => _busy = true);
    try {
      final r = await _data.client.rebalanceProposal(includeSavings: true, month: _data.tidy.value?.closing?.month);
      if (!mounted) return;
      if (r.total > 0) {
        setState(() {
          _answered.remove(_Kind.savings);
          _fromSavings = r;
        });
      } else {
        say(context, 'Savings has nothing to spare');
      }
    } on BridgeException catch (e) {
      if (mounted) say(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeAmount(SweepProposal s) async {
    final field = TextEditingController();
    final cents = await showDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('How much to Savings?'),
        content: TextField(
          controller: field,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(prefixText: '\$', helperText: 'Up to ${dollars(s.free)}'),
          onSubmitted: (v) => Navigator.pop(dialog, parseCents(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, parseCents(field.text)), child: const Text('Use this')),
        ],
      ),
    );
    if (cents == null || cents == 0 || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await _data.client.sweepProposal(amount: cents, month: _data.tidy.value?.closing?.month);
      if (mounted) {
        setState(() {
          _customSweep = r;
          _sweepAmount = cents;
        });
      }
    } on BridgeException catch (e) {
      if (mounted) say(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _data,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Text(_data.tidy.value?.closing == null ? 'Close the month' : 'Close ${monthOf(_data.tidy.value!.closing!.month)}'), actions: [RefreshButton(data: _data, slot: _data.tidy), const SizedBox(width: 4)]),
          body: _starting
              ? const Center(child: CircularProgressIndicator(semanticsLabel: 'Loading'))
              : SlotView(
                  slot: _data.tidy,
                  onRetry: _data.loadTidy,
                  builder: (context, p) {
                    final open = _open(p), closing = p.closing;
                    final closed = closing != null && closing.closed && _fromSavings == null && !_reopened;
                    return Refreshable(data: _data, child: closed ? _closed(p, closing) : open.isEmpty ? _done(p) : _question(p, open));
                  },
                ),
        ),
      );

  /// How much [m] ended over by, all budgets together.
  static int _overAt(TidyPlan p, String m) => p.recovery.months.where((x) => x.month == m).firstOrNull?.overspent ?? 0;

  Widget _closed(TidyPlan p, ClosingMonth c) {
    final month = monthOf(c.month), next = nextMonthOf(c.month), over = _overAt(p, c.month);
    final who = c.closedBy.isEmpty || c.closedBy == _data.me ? 'You' : c.closedBy;
    final other = _data.months.where((m) => m.month != c.month && m.due).firstOrNull;
    return DoneView(
      title: '$month is closed',
      message: [
        '$who closed it ${pastDayInline(c.closedAt!)}.',
        c.ended ? '$next started fresh.' : '$next starts fresh tomorrow.',
        if (over >= 100) 'Your budgets ended ${dollarsUp(over)} over in total. That stays in Actual, and out of $next’s numbers.',
        if (c.unsorted > 0) '${plural(c.unsorted, 'purchase')} from $month came in and ${c.unsorted == 1 ? 'isn’t' : 'aren’t'} sorted yet.',
      ].join(' '),
      actions: [
        _problemLine(),
        FilledButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Done')),
        if (c.unsorted > 0) TextButton(onPressed: _busy ? null : _sort, child: const Text('Sort them')),
        if (other != null) TextButton(onPressed: _busy ? null : () => _lookAt(other), child: Text('Close ${monthOf(other.month)} too')),
        if (p.questions > 0) TextButton(onPressed: _busy ? null : () => setState(() => _reopened = true), child: Text('See what $month can still settle', textAlign: TextAlign.center)),
        TextButton(onPressed: _busy ? null : (_applied.isEmpty ? () => _close(c, again: true) : _undoAll), child: Text(_busy ? 'One moment…' : _applied.isEmpty ? 'Open it again' : 'Undo')),
      ],
    );
  }

  Widget _problemLine() => _problem == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(liveRegion: true, child: Text(_problem!, textAlign: TextAlign.center, style: context.text.bodyLarge!.copyWith(color: context.tones.over))),
        );

  /// What could still change the numbers of the month, before anything is settled.
  Widget? _notice(ClosingMonth? c) {
    if (c == null || (c.unsorted == 0 && c.ended)) return null;
    final month = monthOf(c.month);
    return Panel(
      color: context.tones.carefulPanel,
      padding: EdgeInsets.fromLTRB(20, 14, c.unsorted > 0 ? 8 : 20, c.unsorted > 0 ? 6 : 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          c.unsorted > 0
              ? '${plural(c.unsorted, 'purchase')} from $month ${c.unsorted == 1 ? 'isn’t' : 'aren’t'} sorted yet, so these numbers can still change.'
              : 'What you buy today still counts for $month. You can come back to this any time in ${nextMonthOf(c.month)}.',
          style: context.text.bodyLarge,
        ),
        if (c.unsorted > 0) Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(onPressed: _sort, child: const Text('Sort first'))),
      ]),
    );
  }

  Widget _done(TidyPlan p) {
    final c = p.closing;
    final over = c == null ? p.recovery.overspentNow : _overAt(p, c.month);
    final savingsHelps = over > 0 && p.spare.overspentAfter < 0 && !_answered.contains(_Kind.savings);
    final (title, message) = _applied.isNotEmpty
        ? (
            _caughtUp == 0
                ? '${dollars(_toSavings)} set aside'
                : over == 0
                    ? 'You’re all caught up'
                    : 'Nice, that’s a dent',
            [
              if (_caughtUp > 0) over == 0 ? 'Nothing is over budget any more.' : 'You went from ${dollarsUp(_overBefore ?? over)} over to ${dollarsUp(over)} over.',
              if (_toSavings > 0) 'Your Savings budget went up by ${dollars(_toSavings)}. Move the money at your bank too.',
            ].join(' '),
          )
        : _answered.isNotEmpty
            ? ('Nothing changed', 'You can come back to this any time.')
            : (
                'Nothing to tidy up',
                over == 0 ? 'No budget is over. Come back when ${monthName(today)} ends.' : 'You’re ${dollarsUp(over)} over in total. Extra income or spare money will show up here.',
              );
    final ready = c != null && !c.closed;
    final notice = ready ? _notice(c) : null;
    final settled = _applied.isNotEmpty ? '$message ' : '';
    return DoneView(
        title: ready && _applied.isEmpty ? 'Ready to close ${monthOf(c.month)}' : title,
        message: ready
            ? '$settled${over >= 100 && _applied.isEmpty ? 'Your budgets are ${dollarsUp(over)} over in total. ' : ''}${nextMonthOf(c.month)} ${c.ended ? 'started' : 'starts'} fresh either way.'
            : message,
        actions: [
      if (notice != null) Padding(padding: const EdgeInsets.only(bottom: 16), child: notice),
      _problemLine(),
      if (ready)
        FilledButton(onPressed: _busy ? null : () => _close(c), child: Text(_busy ? 'One moment…' : 'Close ${monthOf(c.month)}'))
      else
        FilledButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Done')),
      if (savingsHelps) TextButton(onPressed: _busy ? null : _lookAtSavings, child: const Text('Use Savings to catch up')),
      if (_applied.isNotEmpty)
        TextButton(onPressed: _busy ? null : _undoAll, child: Text(_busy ? 'Undoing…' : 'Undo'))
      else if (_answered.isNotEmpty)
        TextButton(onPressed: () => setState(_answered.clear), child: Text(ready ? 'Go through it again' : 'Start again')),
    ]);
  }

  Widget _question(TidyPlan p, List<_Kind> open) {
    final kind = open.first;
    final month = monthOf(p.spare.to);
    final sweep = _customSweep ?? p.sweep;
    final (head, why, yes, moves, after) = switch (kind) {
      _Kind.extra => _extra(p.extra),
      _Kind.spare => _spare(p.spare, month),
      _Kind.savings => (
          'Use ${dollarsUp(_fromSavings!.total)} from Savings to catch up?',
          'This lowers what you’ve set aside in your Savings budget.',
          'Yes, use Savings',
          _into(_fromSavings!),
          _fromSavings!.overspentAfter.abs() as int?,
        ),
      _Kind.sweep => (
          'You have ${dollars(sweep!.total)} to spare. Add it to Savings?',
          'It was set aside in $month and never spent. This changes your budget. Moving the money itself is up to you, at your bank.',
          'Yes, add ${dollars(sweep.total)}',
          [for (final t in sweep.takes) (t.name, -t.amount)],
          null,
        ),
    };
    final before = _overAt(p, p.spare.to);
    final notice = kind == _Kind.savings ? null : _notice(p.closing);
    final cash = kind == _Kind.sweep ? sweep!.cash : null;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: IntrinsicHeight(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (kind != _Kind.savings && _answered.length + open.length > 1)
                  Text('Question ${_answered.length + 1} of ${_answered.length + open.length}', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
                if (notice != null) Padding(padding: const EdgeInsets.only(top: 8, bottom: 12), child: notice),
                const SizedBox(height: 8),
                Semantics(header: true, child: Text(head, style: context.text.headlineMedium)),
                const SizedBox(height: 10),
                Text(why, style: context.text.bodyLarge),
                const SizedBox(height: 22),
                if (cash != null && !cash.safe)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Panel(
                      color: context.tones.carefulPanel,
                      child: Text(
                        'Careful: if you move the money too, Checking could get ${cash.lowAfter < 0 ? '${dollarsUp(cash.lowAfter)} short' : 'down to ${dollars(cash.lowAfter)}'} on ${longDay(DateTime.parse(cash.lowDate))}.',
                        style: context.text.bodyLarge,
                      ),
                    ),
                  ),
                Panel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (after != null && before > after) ...[
                      Text(p.closing?.ended == false ? 'Over budget in $month' : 'Over budget at the end of $month', style: context.text.titleMedium),
                      const SizedBox(height: 14),
                      _Bar(label: 'Now', cents: before, of: before, color: context.tones.over),
                      const SizedBox(height: 14),
                      _Bar(label: 'After', cents: after, of: before, color: context.scheme.primary),
                      const SizedBox(height: 18),
                    ],
                    Text(kind == _Kind.sweep ? 'Where it comes from' : 'Where it goes', style: context.text.titleMedium),
                    const SizedBox(height: 4),
                    for (final (name, amount) in _allMoves ? moves : moves.take(3))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(children: [
                          Expanded(child: Text(name, style: context.text.bodyLarge)),
                          Text('${amount < 0 ? '-' : '+'}${money(amount.abs())}', style: context.text.bodyLarge!.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                        ]),
                      ),
                    if (!_allMoves && moves.length > 3)
                      TextButton(onPressed: () => setState(() => _allMoves = true), child: Text('Show ${moves.length - 3} more')),
                  ]),
                ),
                if (kind == _Kind.sweep) TextButton(onPressed: _busy ? null : () => _changeAmount(sweep!), child: const Text('Change the amount')),
                const SizedBox(height: 20),
                const Spacer(),
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(liveRegion: true, child: Text(_problem!, textAlign: TextAlign.center, style: context.text.bodyLarge!.copyWith(color: context.tones.over))),
                  ),
                FilledButton(onPressed: _busy ? null : () => _yes(kind, p), child: Text(_busy ? 'One moment…' : yes, textAlign: TextAlign.center)),
                const SizedBox(height: 4),
                TextButton(onPressed: _busy ? null : () => _answer(kind), child: const Text('Not now')),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  (String, String, String, List<(String, int)>, int?) _extra(BalanceProposal e) {
    final sums = <String, int>{};
    for (final m in e.months) {
      for (final v in m.moves) {
        sums[v.name] = (sums[v.name] ?? 0) + v.add;
      }
    }
    final moves = _biggest(sums);
    final one = moves.length == 1;
    return (
      'You earned ${dollars(e.total)} extra. Use it to catch up?',
      one ? '${moves[0].$1} is the budget that’s over, so it would go there.' : 'It would go to the budgets that are over, starting with ${moves[0].$1}.',
      one ? 'Yes, put it on ${moves[0].$1}' : 'Yes, use it',
      moves,
      e.months.last.month == widget.data.tidy.value!.spare.to ? e.months.last.overspentAfter.abs() : null,
    );
  }

  (String, String, String, List<(String, int)>, int?) _spare(RebalanceProposal r, String month) {
    final from = <String, int>{};
    for (final m in r.moves) {
      from[m.from] = (from[m.from] ?? 0) + m.amount;
    }
    final names = [for (final f in _biggest(from)) f.$1];
    final to = _into(r);
    return (
      '${nameList(names)} ${names.length == 1 ? 'has' : 'have'} ${dollars(r.total)} to spare. Use that to catch up?',
      'It was set aside in $month and never spent.',
      to.length == 1 ? 'Yes, move it to ${to[0].$1}' : 'Yes, move it',
      to,
      r.overspentAfter.abs(),
    );
  }

  static List<(String, int)> _into(RebalanceProposal r) {
    final to = <String, int>{};
    for (final m in r.moves) {
      to[m.to] = (to[m.to] ?? 0) + m.amount;
    }
    return _biggest(to);
  }

  static List<(String, int)> _biggest(Map<String, int> sums) => [for (final e in sums.entries) (e.key, e.value)]..sort((a, b) => b.$2 - a.$2);
}

class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.cents, required this.of, required this.color});
  final String label;
  final int cents, of;
  final Color color;
  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Column(children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(alignment: WrapAlignment.spaceBetween, children: [
              Text(label, style: context.text.bodyMedium),
              Text(cents == 0 ? 'Nothing over' : '${dollarsUp(cents)} over', style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
          const SizedBox(height: 6),
          Meter(fraction: cents / of, color: color, height: 14),
        ]),
      );
}
