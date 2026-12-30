import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'afford_screen.dart';
import 'budget_screen.dart';
import 'tidy_screen.dart';
import 'wrap_screen.dart';

/// Answers "how am I doing this week?": what needs doing, then what is left in each budget.
class WeekScreen extends StatefulWidget {
  const WeekScreen({super.key, required this.data, required this.onSort, required this.onAhead});
  final AppData data;
  final VoidCallback onSort, onAhead;
  @override
  State<WeekScreen> createState() => _WeekScreenState();
}

class _WeekScreenState extends State<WeekScreen> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.data,
        builder: (context, _) => Scaffold(
          body: SafeArea(
            bottom: false,
            child: SlotView(slot: widget.data.week, onRetry: widget.data.loadAll, builder: _page),
          ),
          bottomNavigationBar: widget.data.week.value == null
              ? null
              : BottomAction(
                  child: FilledButton(
                    onPressed: () => open(context, AffordScreen(data: widget.data)),
                    child: const Text('Can I afford it?'),
                  ),
                ),
        ),
      );

  String _headline(List<CategoryWeek> active) {
    final left = active.where((b) => b.remainingThisWeek >= 100).length;
    if (active.isEmpty) return 'Nothing planned this week';
    if (left == 0) return 'No money left this week';
    if (left == active.length) return active.length == 1 ? 'Money left in your budget' : 'Money left in all $left budgets';
    return 'Money left in $left of ${active.length} budgets';
  }

  String _daysLeft(WeekView w) => switch (daysBetween(today, w.end)) {
        < 0 => 'These numbers are from last week',
        0 when w.endsMonth => 'Last day of ${monthName(w.end)}. ${monthName(DateTime(w.end.year, w.end.month + 1))} starts fresh tomorrow',
        0 => 'Last day of the week',
        final n when w.startsMonth && w.days < 7 => '${monthName(w.date)} started fresh. ${plural(n, 'day')} to go this week',
        final n when w.endsMonth => '${plural(n, 'day')} to go in ${monthName(w.date)}',
        final n => '${plural(n, 'day')} to go this week',
      };

  Widget _page(BuildContext context, WeekView w) {
    final data = widget.data;
    final active = w.active.where((b) => !b.monthly).toList();
    final wrap = data.wrap.value;
    final toSort = data.sorter.unsorted;
    final fc = data.forecast.value;
    final move = fc?.moveFromSavings ?? 0;
    return Refreshable(
      data: data,
      child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 12), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 6),
                Semantics(header: true, child: Text(_headline(active), style: context.text.headlineMedium)),
                const SizedBox(height: 4),
                Text(data.week.loading ? 'Checking for changes…' : _daysLeft(w), style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
              ]),
            ),
            RefreshButton(data: data, slot: data.week),
          ]),
        ),
        OfflineNote(data: data, slot: data.week),
        for (final m in data.months)
          if (m.due)
            _Todo(
              text: m.ended ? 'Close ${monthOf(m.month)} when you’re ready' : '${monthOf(m.month)} ends today. Close it?',
              onTap: () => open(context, TidyScreen(data: data, month: m.month, onSort: widget.onSort)),
            ),
        if (wrap != null && wrap.waiting)
          _Todo(text: 'Wrap up last week: ${WrapScreen.note(wrap)}', onTap: () => open(context, WrapScreen(data: data, onSort: widget.onSort))),
        if (toSort > 0) _Todo(text: '${plural(toSort, 'purchase')} to sort', onTap: widget.onSort),
        if (data.checkingAlert)
          _Todo(
            text: move > 0
                ? 'Move ${dollarsUp(move)} to Checking ${fc!.moveBy == today ? 'today' : 'by ${monthDay(fc.moveBy!)}'}'
                : 'Checking may run short',
            careful: true,
            onTap: widget.onAhead,
          ),
        for (final g in w.groups) ...[
          _GroupHead(g: g, open: !data.closed.contains(g.name), onTap: () => data.fold(g.name)),
          if (!data.closed.contains(g.name))
            for (final b in g.budgets) _BudgetRow(b: b, onTap: () => open(context, BudgetScreen(data: data, id: b.id))),
        ],
      ]),
    );
  }
}

class _Todo extends StatelessWidget {
  const _Todo({required this.text, required this.onTap, this.careful = false});
  final String text;
  final VoidCallback onTap;
  final bool careful;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Material(
          color: careful ? context.tones.carefulPanel : context.scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 12, 10),
                child: Row(children: [
                  Expanded(child: Text(text, style: context.text.bodyLarge!.copyWith(fontWeight: FontWeight.w500))),
                  const Icon(Icons.chevron_right),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// A heading from Actual that folds its budgets away. Folded, it still says when one of them is over.
class _GroupHead extends StatelessWidget {
  const _GroupHead({required this.g, required this.open, required this.onTap});
  final BudgetGroup g;
  final bool open;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
    return MergeSemantics(
      child: Semantics(
        header: true,
        button: true,
        expanded: open,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.fromLTRB(12, 12, 20, 6),
            child: Row(children: [
              AnimatedRotation(
                turns: open ? .25 : 0,
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: const Icon(Icons.chevron_right),
              ),
              const SizedBox(width: 4),
              Expanded(child: Text(g.name, style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w700))),
              if (!open) ...[
                const SizedBox(width: 12),
                g.over > 0 ? Text('${g.over} over', style: muted.copyWith(color: context.tones.over)) : Text('${dollars(g.left)} left', style: muted),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _BudgetRow extends StatelessWidget {
  const _BudgetRow({required this.b, required this.onTap});
  final CategoryWeek b;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = BudgetTone(context, b);
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
          child: Column(children: [
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Expanded(child: Text(b.name, style: context.text.bodyLarge)),
              const SizedBox(width: 12),
              Text(t.amount, style: context.text.titleLarge!.copyWith(fontSize: 20, fontWeight: FontWeight.w700, color: t.color, fontFeatures: const [FontFeature.tabularFigures()])),
              SizedBox(
                width: MediaQuery.textScalerOf(context).scale(38),
                child: Text(t.word, textAlign: TextAlign.end, style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
              ),
            ]),
            if (b.monthly)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text('this month', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
              )
            else ...[
              const SizedBox(height: 5),
              Meter(fraction: t.used, color: t.color ?? context.scheme.primary),
            ],
          ]),
        ),
      ),
    );
  }
}
