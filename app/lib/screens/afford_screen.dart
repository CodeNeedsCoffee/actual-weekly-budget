import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'give_screen.dart';

/// "Can I afford it?": a price, a budget, and an answer that follows along while typing.
class AffordScreen extends StatefulWidget {
  const AffordScreen({super.key, required this.data, this.budgetId});
  final AppData data;
  final String? budgetId;
  @override
  State<AffordScreen> createState() => _AffordScreenState();
}

class _AffordScreenState extends State<AffordScreen> {
  static const _few = 8;
  final _amount = TextEditingController();
  final _focus = FocusNode();
  late String? _id = widget.budgetId;
  late final List<String> _order = _sorted();
  bool _all = false;

  @override
  void dispose() {
    _amount.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The budgets used most first, and the picked one always in sight.
  List<String> _sorted() {
    final w = widget.data.week.value!;
    final often = widget.data.inbox.value?.frequent ?? const <String>[];
    int rank(CategoryWeek b) => often.contains(b.id) ? often.indexOf(b.id) : often.length;
    final list = [...w.active, ...w.quiet];
    final at = {for (final (i, b) in list.indexed) b.id: i};
    list.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : at[a.id]! - at[b.id]!);
    final ids = [for (final b in list) b.id];
    if (_id != null && ids.remove(_id)) ids.insert(0, _id!);
    return ids;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.data,
        builder: (context, _) {
          final w = widget.data.week.value!;
          final byId = {for (final b in w.budgets) b.id: b};
          final shown = [for (final id in _order) ?byId[id]];
          final few = _all || shown.length <= _few + 1 ? shown : shown.take(_few).toList();
          return Scaffold(
            appBar: AppBar(title: const Text('Can I afford it?'), actions: [RefreshButton(data: widget.data, slot: widget.data.week), const SizedBox(width: 4)]),
            body: Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 16), children: [
                  Text('How much is it?', style: context.text.titleMedium),
                  TextField(
                    controller: _amount,
                    focusNode: _focus,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textInputAction: TextInputAction.done,
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,6}(\.\d{0,2})?'))],
                    style: context.text.displaySmall!.copyWith(fontSize: 52),
                    decoration: InputDecoration(
                      prefixText: '\$',
                      prefixStyle: context.text.displaySmall!.copyWith(fontSize: 52),
                      hintText: '0',
                      hintStyle: context.text.displaySmall!.copyWith(fontSize: 52, color: context.scheme.outline),
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      semanticCounterText: '',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 22),
                  Text('What for?', style: context.text.titleMedium),
                  const SizedBox(height: 12),
                  TileGrid(tiles: [
                    for (final b in few)
                      ChoiceTile(
                        label: b.name,
                        center: true,
                        selected: b.id == _id,
                        onTap: () {
                          setState(() => _id = b.id);
                          if (_amount.text.isNotEmpty) _focus.unfocus();
                        },
                      ),
                  ]),
                  if (few.length < shown.length) TextButton(onPressed: () => setState(() => _all = true), child: const Text('Something else')),
                ]),
              ),
              _answer(context, w, byId[_id]),
            ]),
          );
        },
      );

  /// Another budget pays for what this one is short. The answer changes with the numbers.
  Future<void> _cover(CategoryWeek b, int short) async {
    _focus.unfocus();
    final log = await Navigator.of(context).push(MaterialPageRoute<String>(builder: (_) => GiveScreen(data: widget.data, budgetId: b.id, amount: short)));
    if (log == null || !mounted) return;
    say(context, 'Moved ${money(short)} to ${b.name}', undo: () async {
      String said = 'Moved back';
      try {
        await widget.data.client.revertBalancing(log);
      } on BridgeException catch (e) {
        said = '${e.message}.';
      }
      await widget.data.budgetsChanged();
      if (mounted) say(context, said);
    });
  }

  Widget _answer(BuildContext context, WeekView w, CategoryWeek? b) {
    final cents = parseCents(_amount.text) ?? 0;
    final month = monthName(w.date);
    final (String? head, String why, Color bg, Color fg) = cents == 0 || b == null
        ? (null, cents == 0 ? 'Type a price to get an answer.' : 'Now pick what it’s for.', context.scheme.surfaceContainer, context.scheme.onSurface)
        : switch (afford(cents, b)) {
            Verdict.yes => (
                'Yes',
                'You would still have ${dollars(b.remainingThisWeek - cents)} for ${b.name} ${b.monthly ? 'in $month' : 'until ${weekday(w.end)}'}.',
                context.tones.goodPanel,
                context.tones.good,
              ),
            Verdict.tight => (
                'Yes, but',
                cents > b.monthRemaining
                    ? 'It takes ${dollarsUp(cents - (b.monthRemaining < 0 ? 0 : b.monthRemaining))} of the ${dollars(b.saved)} that was left from before $month.'
                    : w.endsMonth
                        ? 'It puts you ${dollarsUp(b.remainingThisWeek - cents)} over this week.'
                        : 'It puts you ${dollarsUp(b.remainingThisWeek - cents)} over this week, and next week starts that much lower. You would have ${dollars(b.monthRemaining - cents)} left for $month.',
                context.tones.carefulPanel,
                context.tones.careful,
              ),
            Verdict.no => (
                'Better not',
                b.monthRemaining + b.saved < 100
                    ? '${b.name} has already run out for $month.'
                    : '${b.name} only has ${dollars(b.monthRemaining + b.saved)} left for $month${b.saved >= 100 ? ', with what was left from before' : ''}.',
                context.tones.overPanel,
                context.tones.over,
              ),
          };
    final short = cents == 0 || b == null ? null : shortFor(cents, b);
    final help = short != null && canGive(short, w, except: b!.id).isNotEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Semantics(
          liveRegion: true,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
            width: double.infinity,
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .35),
            padding: EdgeInsets.symmetric(horizontal: 22, vertical: head == null ? 18 : 20),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(24)),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (head != null) Text(head, style: context.text.headlineMedium!.copyWith(fontSize: 34, color: fg)),
                if (head != null) const SizedBox(height: 4),
                Text(why, style: context.text.bodyLarge),
                if (help)
                  TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: AlignmentDirectional.centerStart),
                    onPressed: () => _cover(b, short),
                    child: Text('Cover the missing ${money(short)}'),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
