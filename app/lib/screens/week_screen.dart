import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'afford_screen.dart';
import 'budget_screen.dart';

/// Answers "how am I doing this week?": what needs doing, then what is left in each budget.
class WeekScreen extends StatefulWidget {
  const WeekScreen({super.key, required this.data, required this.onSort, required this.onAhead});
  final AppData data;
  final VoidCallback onSort, onAhead;
  @override
  State<WeekScreen> createState() => _WeekScreenState();
}

class _WeekScreenState extends State<WeekScreen> {
  bool _quiet = false;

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
        0 => 'Last day of the week',
        final n => '${plural(n, 'day')} to go this week',
      };

  Widget _page(BuildContext context, WeekView w) {
    final data = widget.data;
    final active = w.active, quiet = w.quiet;
    final toSort = data.sorter.unsorted;
    final fc = data.forecast.value;
    final move = fc?.moveFromSavings ?? 0;
    return RefreshIndicator(
      onRefresh: data.loadAll,
      child: ListView(padding: const EdgeInsets.only(bottom: 12), children: [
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
            IconButton(tooltip: 'Refresh', onPressed: data.week.loading ? null : data.loadAll, icon: const Icon(Icons.refresh)),
          ]),
        ),
        OfflineNote(data: data, slot: data.week),
        if (toSort > 0) _Todo(text: '${plural(toSort, 'purchase')} to sort', onTap: widget.onSort),
        if (data.checkingAlert)
          _Todo(
            text: move > 0
                ? 'Move ${dollarsUp(move)} to Checking ${fc!.moveBy == today ? 'today' : 'by ${monthDay(fc.moveBy!)}'}'
                : 'Checking may run short',
            careful: true,
            onTap: widget.onAhead,
          ),
        for (final b in active) _BudgetRow(b: b, onTap: () => open(context, BudgetScreen(data: data, id: b.id))),
        if (quiet.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _quiet = !_quiet),
                child: Text(_quiet ? 'Hide the rest' : '${plural(quiet.length, 'more budget')} with nothing this week'),
              ),
            ),
          ),
          if (_quiet)
            for (final b in quiet) _BudgetRow(b: b, onTap: () => open(context, BudgetScreen(data: data, id: b.id))),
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
            const SizedBox(height: 5),
            Meter(fraction: t.used, color: t.color ?? context.scheme.primary),
          ]),
        ),
      ),
    );
  }
}
