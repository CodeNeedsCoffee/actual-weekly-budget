import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/path_chart.dart';
import '../widgets/states.dart';

/// "Am I fine for the next two weeks?" and, if not, the one thing to do about it.
class AheadScreen extends StatelessWidget {
  const AheadScreen({super.key, required this.data});
  final AppData data;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: data,
        builder: (context, _) => Scaffold(
          body: SafeArea(bottom: false, child: SlotView(slot: data.forecast, onRetry: data.loadAhead, builder: _page)),
        ),
      );

  Widget _page(BuildContext context, Forecast fc) {
    final story = AheadStory(fc);
    final p = data.payoff.value;
    return Refreshable(
      data: data,
      child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Semantics(header: true, child: Text(story.title, style: context.text.headlineMedium))),
              RefreshButton(data: data, slot: data.forecast),
            ]),
            const SizedBox(height: 8),
            Text(story.detail, style: context.text.bodyLarge),
          ]),
        ),
        OfflineNote(data: data, slot: data.forecast),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PathChart(fc: fc, label: '${story.title}. ${story.detail}'),
            const SizedBox(height: 14),
            if (fc.moveFromSavings != null) Padding(padding: const EdgeInsets.only(bottom: 18), child: _MoveCard(data: data, fc: fc)),
            if (story.events.isEmpty)
              Text('No bills or paydays in the next two weeks.', style: context.text.bodyLarge)
            else
              for (final (day, item) in story.events) _EventRow(day: day, item: item),
            if (fc.cardTotal != 0) ...[
              const SizedBox(height: 14),
              Text('Another ${dollarsUp(fc.cardTotal)} goes on your cards, so it isn’t counted here yet.', style: _muted(context)),
            ],
            if (p != null && p.cardOwed > 0) ...[
              const SizedBox(height: 22),
              Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    p.safeNow > 0 ? 'You can pay ${dollars(p.safeNow)} on your ${p.card} now' : 'Wait before paying your ${p.card}',
                    style: context.text.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      'You owe ${dollarsUp(p.cardOwed)}.',
                      if (p.afterIncome > 0) p.safeNow > 0 ? 'After payday you can pay ${dollars(p.afterIncome)} more.' : 'After payday you can pay ${dollars(p.afterIncome)}.',
                      if (p.safeNow > 0) 'That’s safe even if your pay is ${plural(p.incomeLateDays, 'day')} late.' else if (p.afterIncome == 0) 'Checking needs what it has for bills.',
                    ].join(' '),
                    style: context.text.bodyLarge,
                  ),
                ]),
              ),
            ],
            for (final w in fc.warnings) Padding(padding: const EdgeInsets.only(top: 14), child: Text('$w.', style: _muted(context))),
          ]),
        ),
      ]),
    );
  }

  TextStyle _muted(BuildContext context) => context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
}

/// Puts a forecast into words.
class AheadStory {
  AheadStory(this.fc);
  final Forecast fc;

  List<(DateTime, ForecastItem)> get events => [for (final d in fc.path) for (final i in d.items) (DateTime.parse(d.date), i)];

  /// The first day Checking is under zero, or under the cushion.
  ForecastDay? get _dip {
    final limit = fc.status == 'bounce' ? 0 : fc.buffer;
    return fc.path.where((d) => d.balanceWithout < limit).firstOrNull;
  }

  /// The biggest bill that day, if there is one.
  String? _bill(ForecastDay d) {
    final bills = d.items.where((i) => i.amount < 0).toList()..sort((a, b) => a.amount - b.amount);
    return bills.firstOrNull?.name;
  }

  bool get _payMatters => fc.path.any((d) => d.items.any((i) => i.amount > 0));

  String get title {
    final dip = _dip;
    if (fc.status == 'ok' || dip == null) return 'You’re fine for the next two weeks';
    final day = DateTime.parse(dip.date);
    final when = daysBetween(fc.today, day) <= 0 ? 'today' : 'on ${longDay(day)}';
    if (fc.status == 'bounce') return 'Checking could run out $when';
    if (when == 'today') return 'Checking is getting low';
    final bill = _bill(dip);
    return bill == null ? 'You’re fine until ${longDay(day)}' : 'You’re fine until $bill $when';
  }

  String get detail {
    final low = DateTime.parse(fc.lowDate);
    if (fc.status == 'ok') return 'Checking has ${dollars(fc.startBalance)} now. The lowest it should get is ${dollars(fc.lowAmount)}, on ${longDay(low)}.';
    final late = _payMatters && fc.lowWithAmount >= fc.buffer;
    final start = late ? 'If your pay is late, ' : '';
    String cap(String s) => late ? s : s[0].toUpperCase() + s.substring(1);
    if (fc.lowAmount < 0) return '$start${cap('you would be ${dollarsUp(fc.lowAmount)} short by ${longDay(low)}.')}';
    return '$start${cap('checking could get down to ${dollars(fc.lowAmount)} on ${longDay(low)}.').replaceFirst('checking', 'Checking')}';
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.day, required this.item});
  final DateTime day;
  final ForecastItem item;
  @override
  Widget build(BuildContext context) {
    final income = item.amount > 0, large = largeText(context);
    final date = Text(shortDay(day), style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant));
    final name = Text(item.name, style: context.text.bodyLarge);
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: context.scheme.outlineVariant))),
        child: Row(children: [
          if (!large) SizedBox(width: MediaQuery.textScalerOf(context).scale(104), child: date),
          Expanded(child: large ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [date, name]) : name),
          const SizedBox(width: 12),
          Text(
            income ? '+${dollars(item.amount)}' : '-${dollarsUp(item.amount)}',
            style: context.text.bodyLarge!.copyWith(fontWeight: FontWeight.w700, color: income ? context.tones.good : null, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ]),
      ),
    );
  }
}

/// What to move, by when, and a way to be reminded or to say it is done.
class _MoveCard extends StatelessWidget {
  const _MoveCard({required this.data, required this.fc});
  final AppData data;
  final Forecast fc;

  Future<void> _remind(BuildContext context, DateTime at) async {
    final ok = await data.remind(at);
    if (!ok && context.mounted) say(context, 'Your phone has notifications turned off for Weekly Grind. You can turn them on in the phone’s settings.');
  }

  Future<void> _tell(BuildContext context, Future<String?> Function() what) async {
    final problem = await what();
    if (problem != null && context.mounted) say(context, problem);
  }

  @override
  Widget build(BuildContext context) {
    final move = fc.moveFromSavings!, by = fc.moveBy!;
    final cushion = 'your usual ${dollars(fc.buffer)} cushion';
    if (data.moveDone) {
      final done = fc.moved!, other = done.by.isNotEmpty && done.by != data.me;
      return Panel(
        color: context.tones.goodPanel,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(other ? '${done.by} moved ${dollarsUp(done.amount)}' : 'Nice, you moved ${dollarsUp(done.amount)}', style: context.text.titleMedium),
          const SizedBox(height: 4),
          Text('This page catches up when your bank sends it over.', style: context.text.bodyLarge),
          TextButton(style: _flush, onPressed: () => _tell(context, data.notMoved), child: Text(other ? 'It wasn’t moved' : 'I didn’t move it')),
        ]),
      );
    }
    if (move <= 0) {
      return Panel(
        color: context.tones.carefulPanel,
        child: Text('Savings can’t cover this. You would be ${dollarsUp(fc.stillShort)} under $cushion.', style: context.text.titleMedium),
      );
    }
    final set = data.reminderSet, at = data.remindTime;
    return Panel(
      color: context.tones.carefulPanel,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Move ${dollarsUp(move)} from Savings ${by == fc.today ? 'today' : 'by ${longDay(by)}'}.', style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(fc.stillShort > 0 ? 'That’s all Savings has. You would still be ${dollarsUp(fc.stillShort)} under $cushion.' : 'That keeps $cushion.', style: context.text.bodyLarge),
        const SizedBox(height: 14),
        if (set != null)
          Row(children: [
            Icon(Icons.notifications_active_outlined, color: context.tones.careful),
            const SizedBox(width: 10),
            Expanded(child: Text('You’ll get a reminder ${shortDay(set) == 'Today' ? 'today' : shortDay(set) == 'Tomorrow' ? 'tomorrow' : weekday(set)} around ${set.hour % 12} ${set.hour < 12 ? 'AM' : 'PM'}.', style: context.text.bodyMedium)),
            TextButton(onPressed: data.cancelReminder, child: const Text('Cancel')),
          ]),
        OverflowBar(
          spacing: 8,
          overflowSpacing: 4,
          children: [
            if (set == null && at != null) FilledButton(onPressed: () => _remind(context, at), child: const Text('Remind me')),
            TextButton(onPressed: () => _tell(context, data.movedIt), child: const Text('I moved it')),
          ],
        ),
      ]),
    );
  }

  static final _flush = TextButton.styleFrom(padding: EdgeInsets.zero, alignment: AlignmentDirectional.centerStart);
}
