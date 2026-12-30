import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../data/reminders.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';

/// Last week in one question: cover what went over with what other budgets had left, or carry it all over.
class WrapScreen extends StatefulWidget {
  const WrapScreen({super.key, required this.data, required this.onSort});
  final AppData data;
  final VoidCallback onSort;

  /// How last week stands, in a few words.
  static String note(WeekWrap w) => w.decision != null
      ? w.decision!.moved
          ? 'Last week is covered'
          : 'Last week was carried over'
      : w.freshMonth
          ? 'A new month started fresh'
          : w.over.isEmpty
          ? 'Nothing was over last week'
          : '${dollarsUp(w.totalOver)} over in ${plural(w.over.length, 'budget')}';

  @override
  State<WrapScreen> createState() => _WrapScreenState();
}

class _WrapScreenState extends State<WrapScreen> {
  AppData get _data => widget.data;
  bool _starting = true, _busy = false, _more = false;
  String? _problem, _planFor;
  late CoverPlan _plan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _data.loadWrap();
      if (mounted) setState(() => _starting = false);
    });
  }

  Future<void> _do(Future<void> Function() change) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await change();
      _more = false;
    } on BridgeException catch (e) {
      _problem = '${e.message}.';
    }
    await _data.budgetsChanged();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _change(WeekWrap w, WrapBudget over) async {
    final sources = await Navigator.of(context).push(
      MaterialPageRoute<Map<String, int>>(builder: (_) => _CoverScreen(over: over, left: w.left, plan: _plan)),
    );
    if (sources == null || !mounted) return;
    if (w.key != _planFor) return say(context, 'The numbers just changed. Have another look first.');
    setState(() => _plan = _plan.having(over.id, sources));
  }

  void _sort() {
    Navigator.of(context).popUntil((r) => r.isFirst);
    widget.onSort();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _data,
        builder: (context, _) {
          final w = _starting ? null : _data.wrap.value;
          if (w != null && w.key != _planFor) {
            _plan = w.suggested;
            _planFor = w.key;
          }
          final asking = w != null && w.over.isNotEmpty && (w.decision == null || _more);
          return Scaffold(
            appBar: AppBar(title: const Text('Weekly wrap-up'), actions: [RefreshButton(data: _data, slot: _data.wrap), const SizedBox(width: 4)]),
            body: _starting
                ? const Center(child: CircularProgressIndicator(semanticsLabel: 'Loading'))
                : SlotView(
                    slot: _data.wrap,
                    onRetry: _data.loadWrap,
                    builder: (context, w) => Refreshable(data: _data, child: asking ? _question(w) : _done(w)),
                  ),
            bottomNavigationBar: asking ? _answers(w) : null,
          );
        },
      );

  Widget _question(WeekWrap w) {
    final one = w.over.length == 1 ? w.over.first : null;
    final left = w.left.where((l) => !l.savings).fold(0, (s, l) => s + l.amount);
    final givers = w.left.where((l) => _plan.given(l.id) > 0).toList();
    return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
      Semantics(
        header: true,
        child: Text(
          one != null ? '${one.name} was ${dollarsUp(one.amount)} over at the end of last week. Cover it?' : '${w.over.length} budgets were ${dollarsUp(w.totalOver)} over at the end of last week. Cover it?',
          style: context.text.headlineMedium,
        ),
      ),
      const SizedBox(height: 10),
      Text(
        left == 0
            ? 'No other budget had money left, so it comes off this week.'
            : left < w.totalOver
                ? 'Other budgets had ${dollars(left)} left, so that covers part of it.'
                : 'Other budgets had ${dollars(left)} left, so that’s enough.',
        style: context.text.bodyLarge,
      ),
      if (w.unsorted > 0)
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Panel(
            color: context.tones.carefulPanel,
            padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${plural(w.unsorted, 'purchase')} from last week ${w.unsorted == 1 ? 'isn’t' : 'aren’t'} sorted yet, so these numbers can still change.', style: context.text.bodyLarge),
              Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(onPressed: _sort, child: const Text('Sort first'))),
            ]),
          ),
        ),
      const SizedBox(height: 22),
      for (final o in w.over) Padding(padding: const EdgeInsets.only(bottom: 10), child: _overTile(w, o)),
      if (givers.isNotEmpty) ...[
        const SizedBox(height: 14),
        Semantics(header: true, child: Text('What the others start this week with', style: context.text.titleMedium)),
        const SizedBox(height: 4),
        for (final g in givers) _giver(g),
      ],
    ]);
  }

  Widget _overTile(WeekWrap w, WrapBudget o) {
    final from = _plan.into(o.id);
    final names = {for (final l in w.left) l.id: l.name};
    final rest = o.amount - _plan.covered(o.id);
    final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
    final can = w.left.isNotEmpty;
    return Material(
      color: context.scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: !can || _busy ? null : () => _change(w, o),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
              Text(o.name, style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
              Text('${dollarsUp(o.amount)} over', style: context.text.titleMedium!.copyWith(color: context.tones.over)),
            ]),
            for (final e in from.entries)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Expanded(child: Text('From ${names[e.key] ?? 'another budget'}', style: context.text.bodyLarge)),
                  Text(money(e.value), style: context.text.bodyLarge!.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                ]),
              ),
            if (from.isEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Not covered', style: context.text.bodyLarge)),
            const SizedBox(height: 8),
            Text(_startsWith(o.usual - rest, -rest), style: muted),
            if (can)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('Change where it comes from', style: context.text.labelLarge!.copyWith(color: context.scheme.primary)),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _giver(WrapBudget g) {
    final rest = g.amount - _plan.given(g.id);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: MergeSemantics(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${g.name} gives ${money(_plan.given(g.id))}', style: context.text.bodyLarge),
          Text(
            g.savings ? '${dollars(rest)} stays in your ${g.name} budget' : _startsWith(g.usual + rest, rest),
            style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant),
          ),
        ]),
      ),
    );
  }

  Widget _answers(WeekWrap w) {
    final total = _plan.total;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(liveRegion: true, child: Text(_problem!, textAlign: TextAlign.center, style: context.text.bodyLarge!.copyWith(color: context.tones.over))),
            ),
          if (total > 0)
            FilledButton(
              onPressed: _busy ? null : () => _do(() => _data.client.applyWrap(w, _plan)),
              child: Text(_busy ? 'One moment…' : total >= w.totalOver ? 'Yes, cover it all' : 'Yes, cover ${dollars(total)}', textAlign: TextAlign.center),
            ),
          if (total > 0)
            TextButton(onPressed: _busy ? null : () => _leave(w), child: const Text('No, carry it all over'))
          else
            FilledButton(onPressed: _busy ? null : () => _leave(w), child: Text(_busy ? 'One moment…' : 'Carry it over')),
        ]),
      ),
    );
  }

  void _leave(WeekWrap w) => w.decision != null ? setState(() => _more = false) : _do(() => _data.client.leaveWrap(w));

  Widget _done(WeekWrap w) {
    final d = w.decision, plan = _data.plans[Repeating.wrap]!;
    final who = d == null || d.by.isEmpty || d.by == _data.me ? 'You' : d.by;
    final back = w.left.where((l) => !l.savings).toList();
    final (title, message) = w.freshMonth
        ? ('${monthName(today)} started fresh', 'What ${monthOf(w.to)} left or went over by isn’t carried into it. Closing ${monthOf(w.to)}, under More, settles that.')
        : d == null
        ? (
            'Nothing was over last week',
            back.isEmpty ? 'Every budget starts on its usual week.' : 'What was left is yours to spend this week: ${nameList([for (final b in back) '${dollars(b.amount)} more in ${b.name}'])}.',
          )
        : d.moved
            ? (
                w.over.isEmpty ? 'Last week is covered' : '${dollars(d.total)} covered',
                w.over.isEmpty
                    ? '$who moved ${dollars(d.total)}, so the budgets that went over are back on their usual week.'
                    : '$who moved ${dollars(d.total)}. The other ${dollarsUp(w.totalOver)} comes off this week.',
              )
            : (
                'Carried over',
                [
                  if (w.over.isNotEmpty) '${nameList([for (final b in w.over) b.name])} ${w.over.length == 1 ? 'starts' : 'start'} this week with less.',
                  if (back.isNotEmpty) '${nameList([for (final b in back) b.name])} ${back.length == 1 ? 'starts' : 'start'} with more.',
                ].join(' '),
              );
    return DoneView(title: title, message: message, actions: [
      if (_problem != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(liveRegion: true, child: Text(_problem!, textAlign: TextAlign.center, style: context.text.bodyLarge!.copyWith(color: context.tones.over))),
        ),
      FilledButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Done')),
      if (d != null && d.moved && w.over.isNotEmpty && w.left.isNotEmpty) TextButton(onPressed: _busy ? null : () => setState(() => _more = true), child: const Text('Cover more')),
      if (d != null)
        TextButton(
          onPressed: _busy
              ? null
              : () => _do(() async {
                    if (d.logId != null) {
                      await _data.client.revertBalancing(d.logId!);
                    } else {
                      await _data.client.leaveWrap(w, again: true);
                    }
                  }),
          child: Text(_busy ? 'One moment…' : 'Undo'),
        ),
      const SizedBox(height: 12),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Remind me every week', style: context.text.titleMedium),
        subtitle: Text('${planWhen(plan)}. Change it in Settings.', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
        value: plan.on,
        onChanged: (on) async {
          final ok = await _data.setPlan(Repeating.wrap, plan.having(on: on));
          if (!ok && mounted) say(context, 'Allow notifications for Weekly Grind in your phone’s settings first.');
        },
      ),
    ]);
  }
}

/// "Starts this week with $40, $30 less than usual".
String _startsWith(int cents, int difference) {
  final start = cents < 0 ? 'Starts this week ${dollarsUp(cents)} over' : 'Starts this week with ${dollars(cents)}';
  if (difference.abs() < 100) return '$start, as usual';
  return cents < 0 ? start : '$start, ${difference < 0 ? '${dollarsUp(difference)} less' : '${dollars(difference)} more'} than usual';
}

/// How much of one budget's overspending each of the others covers. Hands back the amounts, or null.
class _CoverScreen extends StatefulWidget {
  const _CoverScreen({required this.over, required this.left, required this.plan});
  final WrapBudget over;
  final List<WrapBudget> left;
  final CoverPlan plan;
  @override
  State<_CoverScreen> createState() => _CoverScreenState();
}

class _CoverScreenState extends State<_CoverScreen> {
  late final Map<String, TextEditingController> _fields = {
    for (final l in widget.left) l.id: TextEditingController(text: typedMoney(widget.plan.into(widget.over.id)[l.id] ?? 0)),
  };

  @override
  void dispose() {
    for (final f in _fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  int _cents(WrapBudget l) => parseCents(_fields[l.id]!.text) ?? 0;

  /// What [l] had left, without what it already gives to the other budgets.
  int _free(WrapBudget l) => l.amount - (widget.plan.given(l.id) - (widget.plan.into(widget.over.id)[l.id] ?? 0));

  @override
  Widget build(BuildContext context) {
    final o = widget.over;
    final total = widget.left.fold(0, (s, l) => s + _cents(l));
    final rest = o.amount - total;
    final tooMuch = widget.left.any((l) => _cents(l) > _free(l));
    return Scaffold(
      appBar: AppBar(title: Text('Cover ${o.name}')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
        Semantics(header: true, child: Text('Where should the ${money(o.amount)} come from?', style: context.text.headlineMedium)),
        const SizedBox(height: 10),
        Text('You don’t have to cover all of it. The rest comes off this week.', style: context.text.bodyLarge),
        const SizedBox(height: 18),
        for (final l in widget.left) _source(l, rest),
      ]),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), // stays above the keyboard
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  rest < 0
                      ? 'That’s ${money(-rest)} more than it went over.'
                      : tooMuch
                          ? 'One of them doesn’t have that much left.'
                          : _startsWith(o.usual - rest, -rest),
                  textAlign: TextAlign.center,
                  style: context.text.bodyLarge!.copyWith(color: rest < 0 || tooMuch ? context.tones.over : null),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: rest < 0 || tooMuch ? null : () => Navigator.pop(context, {for (final l in widget.left) l.id: _cents(l)}),
                child: const Text('Use these amounts'),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _source(WrapBudget l, int rest) {
    final free = _free(l), now = _cents(l);
    final most = (now + rest).clamp(0, free < 0 ? 0 : free);
    final name = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l.name, style: context.text.titleMedium),
      Text(l.savings ? '${money(free)} in this budget' : '${money(free)} left', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
    ]);
    final amount = Row(mainAxisSize: MainAxisSize.min, children: [
      TextButton(
        onPressed: most == now ? null : () => setState(() => _fields[l.id]!.text = typedMoney(most)),
        child: const Text('Max'),
      ),
      const SizedBox(width: 4),
      SizedBox(
        width: MediaQuery.textScalerOf(context).scale(104).clamp(104, 170),
        child: TextField(
          controller: _fields[l.id],
          textAlign: TextAlign.end,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,6}(\.\d{0,2})?'))],
          style: context.text.titleMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          decoration: InputDecoration(
            prefixText: '\$',
            hintText: '0',
            isDense: true,
            border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            enabledBorder: now > free ? OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: context.tones.over, width: 2)) : null,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
    ]);
    return Semantics(
      container: true,
      label: 'From ${l.name}',
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.scheme.outlineVariant))),
        child: largeText(context)
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 8), Align(alignment: AlignmentDirectional.centerEnd, child: amount)])
            : Row(children: [Expanded(child: name), const SizedBox(width: 8), amount]),
      ),
    );
  }
}
