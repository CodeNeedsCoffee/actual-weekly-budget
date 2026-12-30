import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'afford_screen.dart';
import 'purchases_screen.dart';

/// One budget: what is left this week, and what that means for the month.
class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key, required this.data, required this.id});
  final AppData data;
  final String id;
  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  AppData get data => widget.data;
  String get id => widget.id;
  bool? _monthly; // while it is being saved

  Future<void> _setMonthly(bool on) async {
    setState(() => _monthly = on);
    try {
      await data.client.setPace(id, monthly: on);
      await Future.wait([data.loadWeek(), data.loadWrap()]);
    } on BridgeException catch (e) {
      if (mounted) say(context, '${e.message}.');
    }
    if (mounted) setState(() => _monthly = null);
  }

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
    final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
    final monthLine = b.overspent > 0
        ? '${dollarsUp(b.overspent)} over for $month.'
        : b.monthRemaining < 100
            ? 'Nothing left for $month.'
            : '${dollars(b.monthRemaining)} left for the rest of $month.';
    final tips = [
      if (w.endsMonth)
        '${monthName(DateTime(w.end.year, w.end.month + 1))} starts fresh, whatever is left or over here.'
      else if (!b.monthly)
        b.remainingThisWeek < 0 ? 'Next week starts that much lower, unless you cover it in the weekly wrap-up.' : 'What you don’t spend this week is added to the next.',
      if (b.older <= -100) 'It is also ${dollarsUp(b.older)} over from before $month. That isn’t in these numbers: closing the month, under More, helps you catch up.',
      if (b.saved >= 100) 'There is also ${dollars(b.saved)} left from before $month, for when this runs out.',
    ];
    return [
      MergeSemantics(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(t.amount, style: context.text.displayLarge!.copyWith(color: t.color))),
          Text(
            b.monthly
                ? t.over ? 'over for $month' : 'left for $month'
                : t.over ? 'over for this week' : 'left until ${weekday(w.end)}',
            style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w400)),
        ]),
      ),
      if (!b.monthly) ...[
        const SizedBox(height: 22),
        Meter(fraction: t.used, color: t.color ?? context.scheme.primary, height: 16),
        const SizedBox(height: 14),
        _Line(w.days < 7 ? 'This week’s share, for ${plural(w.days, 'day')}' : 'A usual week', b.usual),
        if (b.carry.abs() >= 100) _Line(b.carry < 0 ? 'Over from earlier weeks' : 'Left from earlier weeks', b.carry, signed: true),
        _Line('Spent this week', -b.spentThisWeek, signed: true),
      ],
      const SizedBox(height: 10),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('See what it went to', style: context.text.titleMedium),
        subtitle: Text('Purchases in $month', style: muted),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => open(context, PurchasesScreen(data: data, budgetId: id, name: b.name)),
      ),
      const SizedBox(height: 14),
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!b.monthly) Text(monthLine, style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
          if (b.monthly) Text('This one is counted by the month, so it stays out of the weekly numbers.', style: context.text.bodyLarge),
          for (final tip in tips) Padding(padding: const EdgeInsets.only(top: 6), child: Text(tip, style: context.text.bodyLarge)),
        ]),
      ),
      const SizedBox(height: 12),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Count it by the month', style: context.text.titleMedium),
        subtitle: Text('For bills and savings', style: muted),
        value: _monthly ?? b.monthly,
        onChanged: _monthly != null ? null : _setMonthly,
      ),
    ];
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.cents, {this.signed = false});
  final String label;
  final int cents;
  final bool signed;
  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: context.text.bodyLarge)),
            const SizedBox(width: 12),
            Text(
              '${cents < 0 ? '−' : signed && cents > 0 ? '+' : ''}${money(cents.abs())}',
              style: context.text.bodyLarge!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ]),
        ),
      );
}
