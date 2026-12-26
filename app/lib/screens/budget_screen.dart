import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'afford_screen.dart';

/// One budget: what is left this week, and what that means for the month.
class BudgetScreen extends StatelessWidget {
  const BudgetScreen({super.key, required this.data, required this.id});
  final AppData data;
  final String id;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: data,
        builder: (context, _) {
          final w = data.week.value!;
          final b = w.budgets.where((x) => x.id == id).firstOrNull;
          if (b == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('This budget is no longer there')));
          return Scaffold(
            appBar: AppBar(title: Text(b.name), actions: [RefreshButton(data: data, slot: data.week), const SizedBox(width: 4)]),
            body: Refreshable(data: data, child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), children: _body(context, w, b))),
            bottomNavigationBar: BottomAction(
              child: FilledButton(onPressed: () => open(context, AffordScreen(data: data, budgetId: id)), child: const Text('Can I afford it?')),
            ),
          );
        },
      );

  List<Widget> _body(BuildContext context, WeekView w, CategoryWeek b) {
    final t = BudgetTone(context, b);
    final month = monthName(w.date);
    final spent = b.spentThisWeek == 0
        ? b.allowance == 0
            ? 'Nothing is set aside for this week, and nothing was spent.'
            : 'Nothing spent yet of this week’s ${dollars(b.allowance)}.'
        : b.allowance == 0
            ? 'You’ve spent ${dollarsUp(b.spentThisWeek)}, and nothing was set aside for this week.'
            : 'You’ve spent ${dollarsUp(b.spentThisWeek)} of this week’s ${dollars(b.allowance)}.';
    final (monthLine, tip) = b.overspent > 0
        ? ('${dollarsUp(b.overspent)} over for $month.', 'The monthly tidy-up, under More, can help you catch up.')
        : b.monthRemaining < 100
            ? ('Nothing left for $month.', null)
            : w.endsMonth
                ? ('${dollars(b.monthRemaining)} left for the rest of $month.', null)
                : ('${dollars(b.monthRemaining)} left for the rest of $month.', 'Go over this week and later weeks get less.');
    return [
      MergeSemantics(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(t.amount, style: context.text.displayLarge!.copyWith(color: t.color))),
          Text(t.over ? 'over for this week' : 'left until ${weekday(w.end)}', style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w400)),
        ]),
      ),
      const SizedBox(height: 22),
      Meter(fraction: t.used, color: t.color ?? context.scheme.primary, height: 16),
      const SizedBox(height: 10),
      Text(spent, style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
      const SizedBox(height: 26),
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(monthLine, style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
          if (tip != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(tip, style: context.text.bodyLarge)),
        ]),
      ),
    ];
  }
}
